/*
 * Copyright (C) 2022 The Android Open Source Project
 * Copyright (C) 2026 Glenn Schuurman
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

#define LOG_TAG "power-vim3"

#include "PowerHintSession.h"

#include <android-base/logging.h>
#include <android-base/properties.h>
#include <errno.h>
#include <sys/resource.h>

#include <atomic>
#include <unordered_map>

#include "android/binder_auto_utils.h"

namespace aidl::android::hardware::power::impl::vim3 {

using namespace std::chrono_literals;
using ndk::ScopedAStatus;

namespace {

// Runtime switch for A/B measurements: `setprop vendor.power.ui_boost 0` restores every boosted
// thread at the next frame any boosted session reports (at most 200 ms later); unset or 1 = on.
bool boostEnabled() {
    return ::android::base::GetBoolProperty("vendor.power.ui_boost", true);
}

// Several sessions can name the same thread (an app with two windows has one UI thread),
// so boosts are reference counted per tid and the original nice is restored by the last one.
class ThreadBooster {
  public:
    void acquire(int32_t tid) {
        std::lock_guard<std::mutex> l(mLock);
        auto it = mTids.find(tid);
        if (it != mTids.end()) {
            it->second.refs++;
            return;
        }
        int cur;
        if (!getNice(tid, &cur)) return;
        mTids[tid] = {cur, 1};
        if (mEnabled) boost(tid, cur);
    }

    void release(int32_t tid) {
        std::lock_guard<std::mutex> l(mLock);
        auto it = mTids.find(tid);
        if (it == mTids.end()) return;
        if (--it->second.refs > 0) return;
        if (mEnabled) restore(tid, it->second.orig);
        mTids.erase(it);
    }

    // ActivityManager and HWUI set thread priorities themselves (process state changes,
    // RenderThread start-up); re-apply the boost and remember their value as the one to restore.
    void refresh(int32_t tid) {
        std::lock_guard<std::mutex> l(mLock);
        auto it = mTids.find(tid);
        if (it == mTids.end() || !mEnabled) return;
        int cur;
        if (getNice(tid, &cur) && cur > kBoostNice) {
            it->second.orig = cur;
            setNice(tid, kBoostNice);
        }
    }

    // Applies the runtime switch to every tracked thread, including those of sessions whose
    // window is not drawing (they never report, so they cannot notice the switch themselves).
    void setEnabled(bool enabled) {
        std::lock_guard<std::mutex> l(mLock);
        if (enabled == mEnabled) return;
        mEnabled = enabled;
        for (auto& [tid, e] : mTids) {
            if (enabled) {
                int cur;
                if (getNice(tid, &cur)) {
                    e.orig = cur;
                    boost(tid, cur);
                }
            } else {
                restore(tid, e.orig);
            }
        }
        LOG(INFO) << "UI thread boost " << (enabled ? "on" : "off") << " (" << mTids.size()
                  << " threads)";
    }

  private:
    static void boost(int32_t tid, int cur) {
        if (cur > kBoostNice) setNice(tid, kBoostNice);
    }

    // Only undo our own change: if someone else re-niced the thread since, keep theirs.
    static void restore(int32_t tid, int orig) {
        int cur;
        if (orig > kBoostNice && getNice(tid, &cur) && cur == kBoostNice) setNice(tid, orig);
    }

    struct Entry {
        int orig;
        int refs;
    };

    static bool getNice(int32_t tid, int* out) {
        errno = 0;
        int v = getpriority(PRIO_PROCESS, tid);
        if (v == -1 && errno != 0) return false;  // thread gone
        *out = v;
        return true;
    }

    static void setNice(int32_t tid, int nice) {
        if (setpriority(PRIO_PROCESS, tid, nice) != 0 && errno != ESRCH) {
            PLOG(WARNING) << "setpriority(" << tid << ", " << nice << ")";
        }
    }

    std::mutex mLock;
    std::unordered_map<int32_t, Entry> mTids;
    bool mEnabled = boostEnabled();
};

ThreadBooster& booster() {
    static ThreadBooster b;
    return b;
}

std::atomic<int64_t> gNextId{1};

}  // namespace

bool isBoostedTag(SessionTag tag) {
    return tag == SessionTag::HWUI || tag == SessionTag::SYSUI;
}

PowerHintSession::PowerHintSession(int32_t tgid, SessionTag tag,
                                   const std::vector<int32_t>& threadIds)
    : mTgid(tgid), mTag(tag), mId(gNextId++), mTids(threadIds) {
    std::lock_guard<std::mutex> l(mLock);
    boostLocked();
    LOG(DEBUG) << "session " << mId << " pid " << mTgid << " tag " << toString(mTag)
               << " threads " << mTids.size() << (mBoosted ? " boosted" : "");
}

PowerHintSession::~PowerHintSession() {
    std::lock_guard<std::mutex> l(mLock);
    unboostLocked();
}

void PowerHintSession::boostLocked() {
    if (mBoosted || mPaused || mClosed || !isBoostedTag(mTag)) return;
    for (int32_t tid : mTids) booster().acquire(tid);
    mBoosted = true;
    mLastRefresh = std::chrono::steady_clock::now();
}

void PowerHintSession::unboostLocked() {
    if (!mBoosted) return;
    for (int32_t tid : mTids) booster().release(tid);
    mBoosted = false;
}

ScopedAStatus PowerHintSession::updateTargetWorkDuration(int64_t) {
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::reportActualWorkDuration(const std::vector<WorkDuration>&) {
    // Called once per frame; re-check the switch and the threads at most every 200 ms.
    std::lock_guard<std::mutex> l(mLock);
    if (!mBoosted) return ScopedAStatus::ok();
    auto now = std::chrono::steady_clock::now();
    if (now - mLastRefresh < 200ms) return ScopedAStatus::ok();
    mLastRefresh = now;
    booster().setEnabled(boostEnabled());
    for (int32_t tid : mTids) booster().refresh(tid);
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::pause() {
    std::lock_guard<std::mutex> l(mLock);
    mPaused = true;
    unboostLocked();
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::resume() {
    std::lock_guard<std::mutex> l(mLock);
    mPaused = false;
    boostLocked();
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::close() {
    std::lock_guard<std::mutex> l(mLock);
    mClosed = true;
    unboostLocked();
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::sendHint(SessionHint) {
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::setThreads(const std::vector<int32_t>& threadIds) {
    if (threadIds.empty()) {
        return ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    std::lock_guard<std::mutex> l(mLock);
    bool wasBoosted = mBoosted;
    unboostLocked();
    mTids = threadIds;
    if (wasBoosted) boostLocked();
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::setMode(SessionMode, bool) {
    return ScopedAStatus::ok();
}

ScopedAStatus PowerHintSession::getSessionConfig(SessionConfig* _aidl_return) {
    _aidl_return->id = mId;
    return ScopedAStatus::ok();
}

}  // namespace aidl::android::hardware::power::impl::vim3
