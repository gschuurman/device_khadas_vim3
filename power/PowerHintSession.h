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

#pragma once

#include <aidl/android/hardware/power/BnPowerHintSession.h>
#include <aidl/android/hardware/power/SessionHint.h>
#include <aidl/android/hardware/power/SessionMode.h>
#include <aidl/android/hardware/power/SessionTag.h>
#include <aidl/android/hardware/power/WorkDuration.h>

#include <chrono>
#include <mutex>
#include <vector>

namespace aidl::android::hardware::power::impl::vim3 {

// Nice value given to the threads of an active HWUI or SystemUI hint session: the
// TOP_APP_PRIORITY_BOOST ActivityManager gives a top app's main thread. On this head
// unit the launcher and SystemUI are only "foreground" (Maps, embedded in the launcher,
// counts as the top app), so their UI threads ran at nice 0 and queued behind Maps'
// render threads (nice -4) and the Assistant's speech thread (nice -16).
constexpr int kBoostNice = -10;

// Which session tags get the boost: HWUI (an app window's UI thread + RenderThread) and SYSUI.
// HintManagerService tags SystemUI's sessions SYSUI, but not the launcher's: isUidLauncher()
// compares against the home app's user-0 uid, and on this headless-system-user car build the
// launcher runs as user 10, so its sessions arrive as plain HWUI. Boosting HWUI is safe: the
// booster never lowers a thread already at kBoostNice or better (a top app's UI thread is at
// -10 from ActivityManager), and HintManagerService pauses the sessions of background apps, so
// this lifts visible-but-not-top windows such as the launcher behind Maps' task.
// APP/GAME sessions (an app's own threads, e.g. a game loop) are left alone; SurfaceFlinger is
// SCHED_FIFO.
bool isBoostedTag(SessionTag tag);

class PowerHintSession : public BnPowerHintSession {
  public:
    PowerHintSession(int32_t tgid, SessionTag tag, const std::vector<int32_t>& threadIds);
    ~PowerHintSession() override;

    ndk::ScopedAStatus updateTargetWorkDuration(int64_t targetDurationNanos) override;
    ndk::ScopedAStatus reportActualWorkDuration(
            const std::vector<WorkDuration>& durations) override;
    ndk::ScopedAStatus pause() override;
    ndk::ScopedAStatus resume() override;
    ndk::ScopedAStatus close() override;
    ndk::ScopedAStatus sendHint(SessionHint hint) override;
    ndk::ScopedAStatus setThreads(const std::vector<int32_t>& threadIds) override;
    ndk::ScopedAStatus setMode(SessionMode mode, bool enabled) override;
    ndk::ScopedAStatus getSessionConfig(SessionConfig* _aidl_return) override;

  private:
    void boostLocked();
    void unboostLocked();

    std::mutex mLock;
    const int32_t mTgid;
    const SessionTag mTag;
    const int64_t mId;
    std::vector<int32_t> mTids;
    bool mPaused = false;
    bool mClosed = false;
    bool mBoosted = false;
    std::chrono::steady_clock::time_point mLastRefresh;
};

}  // namespace aidl::android::hardware::power::impl::vim3
