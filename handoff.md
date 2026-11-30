# VIM3 AAOS — Handoff

**Consolidated 2026-09-29.** Replaces the older topic handoffs (`handoff-aaos-apps.md`, `handoff-keymint-optee.md`,
`handoff-nvme.md`, `handoff-mesa26-kernel618.md`, `handoff-vulkan-android-profiles.md`, `handoff-2026-09-29.md`);
their full history is in git (`git log -- device/khadas/vim3/handoff-*.md`). Longer background per topic lives in the
Claude memory notes (`~/.claude/projects/-home-glenn-android-lineage23/memory/`).

Pick work from **§2**. §1 is the current state, §3 the reference for how to work on this board.

---

## 000. RESUME HERE (2026-11-18 ~16:45; latest update 2026-11-22: power key fixed, see TODO list): deep sleep on the mainboard HANGS — audio DMA suspect, test pending

> **2026-11-30 (late): on slot _b, all pushed.** Mesa 26.3.1 + our patches (branch `vim3-26.3.1`, vendor prebuilts 88233a4):
> GLES 3.1, Vulkan 1.4 (152 ext), `cmd gpu vkprofiles` = baseline 2021/2022 + Android 15 SUPPORTED, Android 16 only misses
> protected memory (dropped on purpose). `vkprofiles` needed a gpuservice sepolicy rule (sepolicy-vendor/gpuservice.te).
> frameworks/base and Car/SystemUI are plain LineageOS now (forks dropped; ShutdownThread, Vim3TouchWakePolicy, Transitions,
> DisplayPolicy fixes removed): TEST in the car: ACC off + touch the screen must stay off; SystemUI must not crash.
> MCU 0.2.11 flashed (all buttons via HW_KEY_INPUT, untested: button bar broken). BayLibre repos are gone: thermal/hdmi/usb
> mirrored to gschuurman/android_hardware_amlogic_yukawa_*; fork inventory in `.repo/local_manifests/FORKS.md`, upgrade plan
> in `.repo/local_manifests/LINEAGE24_PLAN.md` (decided: finish A16 testing first, then a shallow lineage-24.0 tree).

> **2026-11-30 (buttons: pushed to android-16 / lineage-23.2 up to MCU 0.2.10; 0.2.11 + HeadUnitDebug local):** MCU 0.2.10 flashed (boot brightness from the BH1750, backlight held off until the first lux sample; VHAL no longer pushes a default brightness) + OTA on slot _a. Real TYPE_LIGHT sensor (`android.hardware.sensors-service.vim3`, lux from the VHAL, vehicle_interfaces `automotive/sensors`) + Android adaptive brightness; VHAL auto-brightness removed. MCU 0.2.11 (committed, NOT flashed/OTA'd/pushed): every button bar key except Screen goes MCU_PROP_HW_KEY -> VHAL -> HW_KEY_INPUT (CarInputService), no HID keys any more (key layout removed). Verified over HID with 0.2.9: lines U/D/M + combos U+D, D+M, U+M. Line S (Screen/Home/Voice) dead on the bar in use. Not verified: HW_KEY path, cover-the-sensor, persistence after reboot/user switch, Assistant on Voice, cold-start brightness in the dark.

**State of the device (bench, lab PSU, slot _b, MCU flat 0.2.2):** everything from §00 below is in.
For the pending test the I2S PCMs are blocked: `chmod 000 /dev/snd/pcmC0D0p /dev/snd/pcmC0D3c` + audio
HAL restarted → no audio until reboot (or `chmod 660` + kill the HAL pid). A live capture loop may still run on
the PC: scratchpad `.../6a2359d0-.../scratchpad/acctest/cap.sh` (logcat.txt / dmesg.txt; `pkill -f acctest/cap.sh`).

**ACC-off test results (2026-11-18, twice):** ACC off → garage mode (~12 s) → DEEP_SLEEP_ENTRY → MCU
`suspended` (deep_sleep flag set, handshake fine) → FINISHED → kernel `PM: suspend entry (deep)` → USB gone.
Then: ~5 W draw (should be < 1 W), VIM3 never comes back on USB, MCU cuts power ~1 min later, ACC on = cold boot.
- The cut itself = MCU **low-battery guard**: PSU was ~11.5 V (`battery_mv 11527`) < LOW_BATT_MV 12200 for
  60 s with ACC off → start_wake(for_shutdown) → 3× XPWR 15 s apart (screen flash = backlight in WAKING) → cut.
  Correct behaviour; **run tests with the PSU at 12.6 V**.
- The real bug: **the VIM3 does not reach deep / does not resume.** XPWR is ignored, rails stay up (5 W).
  Hypothesis: BL30 hangs waiting for DDR self-refresh (the "DMC_DRAM_STAT11: 0x24" loop seen on the bench
  11-16) because a DMA master still accesses DRAM: the I2S audio HAL keeps `pcmC0D0p` (OutputMixer
  keep-alive) and `pcmC0D3c` open permanently, and `sound/soc/meson/axg-card.c` has **no
  `.pm = &snd_soc_pm_ops`** → streams are not suspended. The 11-16 success was a bare VIM3 without the
  audio module.

**UPDATE ~17:30: audio hypothesis REFUTED** — with both PCMs blocked (no PCM open) it is still 5 W and
no wake (ACC on doesn't wake it either; MCU LED fast-flash = WAKING pressing XPWR). Lab PSU now 13.2 V (MCU
reads 12.73 V: 0.5 V lower; R10 senses VBAT_P *before* D1 so not a diode drop — ADC/divider error or PSU
lead drop; user to measure at ISO A4/A8 before adding an offset). **MCU 0.2.3 flashed** (vehicle_interfaces
`a582bc4`, ~/android/mcu-fw/carradio_mcu-0.2.3-diag.uf2): logs `t<s> in acc/vim3/svc/usbsusp/lowbat/vbat`
edges + `t<s> power <state> vbat`, held until VHAL hello (lines were lost before: sent before hidraw open),
16-deep queue, no K-line lines while link down. Next test: after it comes back, `logcat | grep "MCU: t"` —
does `vim3` go 0 after `power suspended`? 0 = real deep reached (rails cut) → resume problem; stays 1 = hang
before (BL30 DDR / kernel late suspend). VIM3 powered off 17:31 for the night (MCU LATCHED_OFF until ACC cycles).

**UPDATE ~18:20 (MCU 0.2.3 logs + pstore after VIM3 reset button): ROOT CAUSES FOUND, deep NOT usable yet;
reverted to s2idle (`persist.vendor.vehicle.deep_suspend=0` set on the device).**
- The VIM3 3V3 rail (MCU `vim3`) **never dropped** in any run: the SoC never reached BL30's real deep sleep.
- **Spurious falling edge on GPIOAO_7 (acc-wake, irq 14) at every deep attempt**, exactly when Linux takes
  down the non-boot CPUs (`Disabling non-boot CPUs` → `pm_system_irq_wakeup: 14 triggered acc-wake`, count +1
  per attempt). Nobody presses: ACC 0 and no MCU `power key`. Doesn't happen in s2idle (no CPU offlining).
  Suspects: PSCI CPU_OFF via BL31/SCPI → BL30 (re)configuring GPIOAO_7 / power-key pinmux or pull, or the VIM3
  STM8 MCU on the same power-key net. → CPMS loops (suspend, abort, garage mode again ~15 s apart) = the
  "reboots" the user saw. Also some attempts abort on `alarmtimer -EBUSY` (alarm < 2 s away; harmless retry).
- With the gpio-keys-wake wakeup disabled (`/sys/devices/platform/gpio-keys-wake/power/wakeup`) PSCI
  SYSTEM_SUSPEND returns after ~80 ms anyway (the latched edge is pending), and that resume then **HUNG in
  device resume** right after `stmmaceth ... PTP not supported` (pstore console-ramoops, copy in scratchpad
  acctest/pstore-hang.txt): USB host back (MCU usbsusp 0) but no thaw, no VHAL/adb, 3.85 W; ACC on → XPWR did
  nothing → MCU went RUNNING-without-link (wake_nolink 45 s) and the VIM3 stayed hung until the reset button.
  The earlier 5 W "hangs" are probably the same hang.
- MCU firmware flaw found: in WAKING with ACC on, rail up, USB not suspended but no link → enter_running
  after 45 s and nothing ever recovers a hung VIM3. Needs a "no VHAL hello within N min while RUNNING after a
  wake → cut and cold boot" watchdog.
- Draw (lab PSU 13.2 V): 7 W running screen on, 5 W garage mode / hung, 3.85 W hung after PSCI return.
  s2idle on the mainboard NOT measured yet (do this next: it is the car mode now).
- Next for deep: (a) find the GPIOAO_7 edge source: read GPIOAO_7 level/pinmux/pull (AO_GPIO regs
  0xff800024.., AO_RTI_PIN_MUX) before/after hot-unplugging CPUs 1-5 at runtime (`echo 0 > cpuN/online`) — does
  hotplug alone fire irq 14? (b) `echo 1 > /sys/power/pm_print_times` before a deep attempt to name the driver
  whose resume hangs after stmmaceth; (c) consider masking/clearing the gpio_intc pending bit in TF-A before
  SYSTEM_SUSPEND, or arming the wake only in BL30.

**UPDATE ~19:15 — narrowed to the firmware, car config set:**
- pm_test (framework stopped, alarms otherwise abort with alarmtimer -EBUSY): devices / platform /
  processors / core all pass with NO acc-wake edge; runtime CPU hotplug neither. The edge only happens
  once BL31 SYSTEM_SUSPEND hands over to BL30/bl301.
- MCU 0.2.4 times VIM3 3V3 dips in an edge IRQ: **during the deep attempts the header 3V3 never dipped**;
  it DOES dip on a VIM3 reset (maskrom: 2.2 s, 1 s), so it is the switched VCC3V3 (user confirms). =>
  bl301 never ran its rail cut, the abort is BEFORE bl301 `enter_suspend`.
- bl301 RE (vims-pie collection, loaded at 0x1000a000; disasm in scratchpad bl301/bl301.dis):
  enter_suspend 0x1000b500 = power_off_at_24M (0x1000a318: GPIOH_8 EN_N bit8, GPIOAO_4 low, TEST_N
  AO_GPIO_O bit31 low, VDDEE) → power_off_at_mcu (0x1000a506, power-off only) → detect_key (0x1000b31c,
  irq slot 14 + AO_GPIO_I bit7 low = reason 6) → power_on_at_24M (0x1000a3aa) → print exit_reason.
  vendor/khadas/vim3 d50a36b adds BL301_KEEP=3v3|5v to the FIP script; test FIPs in ~/android/fip-test
  (fip-keep-3v3/5v/baseline). **Probably pointless now** (the rail cut is never reached); keep for later.
- **Next: UART console** (BL30/bl301 + kernel): J2 pad 37 = VIM3 pin 19 Linux_TX (unrouted on the
  mainboard) + GND → Pico Debug Probe "U" RX (yellow), 115200 → /dev/ttyACM0. Needs the user's tools.
- MCU **0.2.5** (vehicle_interfaces e6e61e7, flashed over SWD): RUNNING after a wake without VHAL link
  for 3 min → cut + cold boot; wake with no answer after 3 presses → cut regardless of ACC.
- SWD: Pico Debug Probe on J22 + RPi OpenOCD in ~/android/pico/openocd; `~/android/pico/mcu-swd-peek.sh`
  reads log queue / dip ring / power state live (symbols from the newest ELF). Flash: clean `reboot -p`,
  then `openocd … -c "program <elf> verify reset exit"`.
- Maskrom with the mainboard: Function 3× resets the VIM3, the 3V3 is off > 2 s and the MCU latches off
  (supply cut; VIM3 then lives on USB-C only and the RAM-booted FIP is lost on the next supply switch-over).
  Fit the SERVICE jumper JP1 before maskrom, remove it for the ACC test. Maskrom enumerated on the AMD port
  1-6 on the 2nd try and the RAM-boot worked there.
- **Car config 19:10 (user):** deep OFF (`persist.vendor.vehicle.deep_suspend=0`, s2idle) and
  `persist.vendor.vehicle.off_delay_s=1800` (30 min, then the MCU powers the VIM3 off, ~0.1 W).

**UPDATE 2026-11-20 — UART console (bare VIM3, Bus Pirate 5 bridge /dev/ttyACM1, 115200, logger
scratchpad uart/log.sh): BOTH ROOT CAUSES FOUND.**
1. **Spurious wake = Wake-on-LAN check in bl301:** `exit_reason:0x0d` 22 ms after "Enter ddr suspend".
   detect_key 0x1000b43c: if suspend_from != 0 and GPIOZ_14 (RTL8211F PHY INTB, PREG_PAD GPIOZ_I 0xff634478
   bit 14) is low → reason 13. Our PHY has an interrupt pending → immediate wake, before any rail cut (hence no
   3V3 dip). **Fix: bl301 patch `noeth`** (bpl→nop at file offset 0x1448 / 0x1000b448), BL301_KEEP=noeth in
   generate-g12b-optee-fip.sh (vendor/khadas/vim3, uncommitted edit on top of d50a36b). Test FIP
   ~/android/fip-test/fip-noeth.bin (+ fip-noeth-cnt.bin with BL31 printing CNTPCT; TF-A g12b_pm.c edit
   uncommitted). With it: real deep sleep for minutes, wake on power key (`exit_reason:0x06`), RTC
   (`0x03`, Android alarms via meson-vrtc rtc1; bl301 prints `alarm=NNNS`) and BT host-wake (`0x04`).
   CNTPCT keeps counting through deep (not the hang cause).
2. **Resume hang = cpufreq after BL30 touched the CPU clocks:** with cpufreq pinned to min: 14/14 deep
   cycles clean; at max/conservative: 2 hangs in 4; switching to max/performance after the cycles froze the
   board instantly (no suspend involved). BL30 sets the CPU clocks itself (`Little/Big core clk resume rate
   1000000000 / 1398000000`) behind the clk framework's back; the next cpufreq transition programs PLL/mux on
   stale cached state → silent hard hang. **Fix plan (kernel):** `opp-suspend` OPP in the DT (cpufreq-dt
   sets it before suspend) and resync/NOCACHE the G12B CPU clocks after resume; then retest the loop at
   max/conservative. Loop scripts: /data/local/tmp/loop2.sh (vrtc +20 s wake per cycle, pins min freq).
- Side notes: BOOTTIME/uptime does not include the deep sleep time (kernel doesn't read meson-vrtc on
  resume); Android's own system-suspend also enters deep once mem_sleep=deep.
- Maskrom on the bare VIM3: USB-C must be a data connection to the PC; the ROM USB window is short →
  scratchpad ramboot.sh polls lsusb 5×/s and retries. Stopping U-Boot over the UART (spaces) gives the user
  time to reach the board. MCU 0.2.6 (vehicle_interfaces 9eda80f): service jumper also stops the BOOTING
  timeout cut (no rail sense with the ribbon unplugged).

**UPDATE 2026-11-20 evening — DEEP SUSPEND WORKS (bare VIM3, UART-verified):**
- **Bootloader FLASHED** (fastboot, after RAM-boot tests): `fip-noeth.bin` = BL31 a138b29bb + U-Boot
  7d30544539f + OP-TEE + BL30 DDR patch + **bl301 noeth**; copy + md5 74d772f4… in
  ~/android/fip-flashed/u-boot_kvim3_ab_optee-noeth-20261120.bin. FIP script default is now noeth
  (vendor/khadas/vim3 55584fb), so the build's u-boot_kvim3_ab_optee.bin carries it too.
- **Kernel fix** (kernel/khadas/vim3 516aa623a9f, pushed to gschuurman lineage-23.0): opp-suspend on the
  1 GHz OPPs + g12a.c G12B syscore hook that saves sys_pll/sys1_pll/CPU mux registers and restores the PLLs
  after resume. Log line `g12b-clkc: resume: ...` shows BL30 leaves BOTH PLLs in reset/off every time
  (d80104b8 → 280104b8). OTA (lineage-23.2-20261120) applied via apply_ota → **slot _a**.
- **Result:** 10/10 deep cycles with cpufreq free + CPU load after each resume (both clusters at 1.8/2.208 GHz
  on the PLLs), then performance governor: alive. Before: hard hang on the first PLL step.
- Known leftovers: BL30 resumes the A53 cluster on the other dyn-mux half (64010400 vs Linux 00000001, both
  1 GHz): only a warning, harmless in all transitions. BOOTTIME doesn't include the sleep (vrtc not read on
  resume). Android alarms wake deep sleep via meson-vrtc (exit_reason 3), BT host-wake too (4).
- **Next:** mainboard back on → `persist.vendor.vehicle.deep_suspend=1` → ACC-off test (MCU log: vim3 3V3
  should now really drop in deep) + ACC wake + 12 V draw → then the off delay. Car config until then:
  deep_suspend=0 (persist), off_delay_s=1800 (but mem_sleep is `deep` until the next boot after the loop tests).

**UPDATE 2026-11-20 night — mainboard test, DEEP ENABLED, end-of-day state:**
- Device: slot `_a` (kernel 516aa623a9f), bootloader fip-noeth (flashed), MCU **0.2.7** (vehicle_interfaces
  0ad60aa, flashed over SWD). `persist.vendor.vehicle.deep_suspend=1`, `off_delay_s=1800`,
  `suspend_save=3` (all set in Android). Unit powered off for the night (user checks the J5 lead).
- **ACC-off on the mainboard works:** garage mode → deep. Draw at 13.2 V: 7 W running (screen on), 5 W
  garage, **2.56 W deep** → 2.30 W with TPS55288 PFM → **2.26 W with hub 1 parked** (suspend_save bits,
  set live via SWD; only ~0.1 W together). The VIM3 header 3V3 does NOT drop in deep (MCU: vim3 1, no dips):
  bl301's TEST_N cut doesn't switch that rail on this VIM3, so VIM3 peripherals stay powered.
  Self-wakes happen (Android RTC alarms; MCU sends it back to sleep).
- **ACC wake FAILS on the mainboard — hardware:** MCU 150 ms presses missed (fixed anyway: 0.2.7 uses
  500 ms out of deep, deep_sleep kept until Android is back), but then also no wake. SWD test with the VIM3
  AWAKE: forcing GPIO15 (MCU_PWR_KEY) high via IO_BANK0 GPIO15_CTRL OUTOVER (0x4002807c = 0x3005, status
  0x04022200 = driven high) gives NO edge on GPIOAO_7 (acc-wake count unchanged, no key event). The VIM3's
  own power button works. → Q1/J5 path broken: **user suspects the J5 power-key lead/connector**. Measure J5
  pin 1: ~3.3 V idle, ~0 V while pressing (the SWD press can be repeated with the openocd command above).
  Until fixed, the MCU falls back after 3 presses to cut + cold boot (that is what happened in the tests).
- **VHAL bug — FIXED in vehicle_interfaces 26748df (built, NOT yet on the device: next OTA or bind-mount test):** after an MCU restart the MCU shows off_delay_s 43200 and suspend_save 0 although
  the persist props are 1800/3 — the VHAL reads them before /data persist props are loaded and never
  rechecks. Fix: compare the MCU-reported MCU_PROP_OFF_DELAY_S / SUSPEND_SAVE with the props (e.g. on every
  MCU report / in the housekeeping loop) and resend on mismatch. Until then: `mcutool set off_delay_s 1800;
  mcutool set suspend_save 3` after an MCU restart.
- **Google Maps blank after a deep resume** (seen once, after the power-button wake): not yet investigated
  (Wi-Fi was up afterwards; check SurfaceFlinger/panfrost/Maps logs right after the next real resume).
- **Power fine-tuning options** (analysed, not done): Wi-Fi BCM4359 has `keep-power-in-suspend` in the DTS
  (chip stays powered for WoWLAN) → drop it (fragile brcmfmac re-init, test) or make sure Android turns
  Wi-Fi off (check what system_power_policy_suspend_prep really does on this build); BT has shutdown-gpios
  (GPIOX_17), off if Android disables BT (BT host-wake woke deep once, exit_reason 4); NVMe power state in
  suspend (check APST/PS); GNSS is already off (MCU); VIM3 USB: hub 1 parked, VIM3 USB-A VBUS via GPIOH_8 off.
  Rev 0.7 hardware: load switches for the panel 5 V and SDR_VBUS (both hang on +5V_SYS now).
- Tools: Pico Debug Probe on J22 (SWD) — mcu-swd-peek.sh takes the ELF as arg (default newest in
  ~/android/mcu-fw); Bus Pirate 5 bridge for the VIM3 UART (J2 pad 37 + GND), logger scratchpad uart/log.sh.

**UPDATE 2026-11-22 — power-key path FIXED:** the missing MCU → VIM3 power key was a cold solder joint
(user resoldered). SWD press (GPIO15 OUTOVER, command above) now gives the acc-wake edge on GPIOAO_7
(`BTN_TRIGGER_HAPPY`) + a 520 ms `KEY_POWER`. Gotcha seen: pressing while the VIM3 is **awake** makes
Android shut down → rail drops with ACC on → MCU `latched_off` → VIM3_PWR_EN (GPIO23) low, so further
presses hit an unpowered board until ACC goes low. That rail drop ~23 s after a short press looked like a
full shutdown, not a suspend; check the logs of that boot (~15:15 on 11-22) if it matters. Unit powered off.

**TODO at the next power-on (decided 2026-11-20 night, still open 2026-11-22):**
0. **Real ACC wake test** on the mainboard: ACC off → garage → deep → ACC on → MCU's 500 ms press wakes it
   (needs 0.2.7+ on the MCU). Then check Maps after the resume (blank once before).
1. Off delay **1 hour** — run
`adb shell setprop persist.vendor.vehicle.off_delay_s 3600` (the persisted 1800 overrides the defaults).
2. Flash MCU **0.2.8** over SWD (~/android/mcu-fw/carradio_mcu-0.2.8-1h.elf: default off delay 1 h, plus 0.2.7's
500 ms deep wake press).
3. Deploy the VHAL (26748df settings resync + 966af82 1 h default) by OTA or the
stop / VHAL bind-mount / start test. 
Battery math: 2.26 W ≈ 0.18 A → a 1 h stop ≈ 0.2 Ah; ~0.1 W after the cut.
4. Measure: unplug the USB video grabber (MS210x on the VIM3's own USB-A port) during deep sleep — if
the draw drops, VIM3 USB VBUS (GPIOH_8) isn't really cut either. Wi-Fi/BT are already off in sleep
(AAOS system_power_policy_suspend_prep: AUDIO, BLUETOOTH, WIFI, LOCATION, MICROPHONE, CPU; car-service
WifiManager.setWifiEnabled(false) / BluetoothAdapter.disable()) → keep `keep-power-in-suspend`.

**Next (old list, item 1–2 superseded by the updates above):**
1. Test (user, pending): PSU 12.6 V, PCMs blocked (as now), pull ACC, read draw ~30 s after dark, ACC on
   after ~1 min. Expect < 1 W and a resume in ~5 s. (After a reboot re-block the PCMs first.)
2. If confirmed: kernel `kernel/khadas/vim3` axg-card.c `.driver.pm = &snd_soc_pm_ops` (module
   snd-soc-meson-axg-sound-card.ko in vendor_dlkm). After resume the stream is SUSPENDED → pcm_write fails →
   OutputMixer already reopens (OutputMixer.cpp:355); check the capture path (alsa proxy) recovers too.
   Brunch + OTA, retest with audio running; then check HDMI after resume, Wi-Fi, NVMe; then measure 12 V draw → off delay.
3. If NOT confirmed: other DMA masters (VPU/HDMI scanout while screen "off", MS210x grabber, NVMe) or the
   mainboard rails; without a serial console (UART not broken out) only the draw + MCU logs tell.
4. MCU fw small fix: K-line "kline state" logs flood the 8-entry log queue while the link is down, so the
   `power …` lines (which would have shown this at once after reconnect) are dropped. Don't log K-line
   state changes while the link is down / prioritise power logs; also log IN_SBC (VIM3 3V3) edges.

## 00. 2026-11-18: deep suspend wired to the mainboard; MCU 0.2.1 flashed; car test next

**Device:** bench, rev 0.6 mainboard **connected** (MCU `2e8a:ca50`, ACC reads on), VIM3 also on USB-C
from the PC (adb `CE88ECF8D115`). Bootloader = the deep-capable FIP flashed 2026-11-16 (unchanged).

**Mainboard rails vs deep suspend (from `PCB/rev0.6/layout/schematic/gen5.py`):** the MCU's VIM3-on
sense R7/R8 taps `VIM3_3V3` = VIM3 header pins 20/27 = `VCC_3V3`, which the stock KVIM3 bl301 switches
off in deep suspend (TEST_N); `VIM3_5V` (pins 1/2 = `VCC_5V`, GPIOH_8) goes off too but only feeds the
DAC LDOs/audio header. CH334R hubs are not on VIM3 rails. (VIM3 side read from the DTS regulator names;
no VIM3 schematic on disk.) So the old MCU firmware would have cut the supply 2 s into a deep sleep.

**Done today (all pushed):**
- vehicle_interfaces `9a21fa1`: power_sm `deep_sleep` flag from `DEEP_SLEEP_ENTRY` until the rail is
  back: a low rail in SUSPENDED/WAKING is "asleep", keep pressing XPWR while USB is gone, cut (→ cold
  boot with ACC on) if it never resumes. 3 new host tests, all 12 pass.
- `ba28ecc` + `a392d71`: **MCU fw 0.2.1** = 0.2.0 + that fix, *without* the A/B work, IMAGE_DEF version
  inverted (65535.65022) + hashed so it beats the 0.3.0 in slot B. **Flashed on this MCU**, runs from
  slot A, VHAL link up. Image: `~/android/mcu-fw/carradio_mcu-0.2.1-a392d71.uf2`.
- device `f8e720d`: `persist.vendor.vehicle.deep_suspend=1` → `/sys/power/mem_sleep` deep for the
  ACC-off sleep (default off = s2idle).
- vehicle_interfaces `280ef4b` + device `76b5492`: `/vendor/bin/mcu_flash FILE.uf2` (BOOTSEL install
  from the VIM3, syncs first, two runs).
- MCU A/B WIP moved to the **local** branch `mcu-ab-wip` (`522348a`, not pushed) so OTAs don't ship the
  untested McuFwUpdater; the main checkout is back on `android-16`.

**Gotcha:** BOOTSEL from the VIM3 reboots the VIM3 even on USB-C power (R72 pull-down cuts the supply,
the switch-over browns it out), and again when the new firmware powers it back; an unsynced `adb push`
is lost. R72 → 10k pull-up to `+3V3_MCU` fixes it (next board).

**OTAs 2026-11-18:** (1) deep-sleep build on `_a` (merged); `persist.vendor.vehicle.deep_suspend=1`
set (mem_sleep `[deep]`). (2) K-line VHAL + CarStatus build on **`_b`** (current, merged). USB `adb push` of the 1.1 GB zip hung adb twice (PC AMD port, usb 1-6): transfer over Wi-Fi
instead (`python3 -m http.server` on the PC + detached `curl -C -` on the device, check md5), run
`apply_ota` detached (`nohup … &`), adb over Wi-Fi `192.168.1.172:5555`.

**K-line / MEMS 1.9 + engine alarm (plan: vehicle_interfaces `mcu/kline-mems-plan.md`), all pushed:**
- MCU fw 0.2.2 `2055120`: K-line transport for `PCB/kline_module_r01` (L9637D, GPIO28 = K-line side
  power), raw frames → VHAL. Host-tested against a simulated ECU. **Flashed 2026-11-18 as a flat
  image** (`8fe360d`: A/B partition table erased with `mcu/firmware/tools/erase-partition-table.py`,
  A/B dropped; WIP only on local branch `mcu-ab-wip`). Runs; K-line state RETRY without module.
- VHAL `45b7a44`: MemsDecoder → ENGINE_COOLANT_TEMP/ENGINE_RPM, VENDOR_MEMS_LIVE 0x21610614,
  VENDOR_MEMS_RAW 0x21700615, KLINE_STATE/MODE/CMD; snapshot request on every MCU (re)open.
- CarStatus app `88f97f6` (device `20e6b6c`): persistent priv-app, alarm service in user 0.
  **Verified on `_b`:** starts at boot; fake 112 °C → full-screen red overlay above everything incl.
  status bar on the driver's screen, YouTube Music PLAYING → PAUSED, Acknowledge hides it. Test hook:
  `setprop debug.carstatus.fake 1` + `am startservice --user 0 -n com.gschuurman.carstatus/.alarm.AlarmService -a com.gschuurman.carstatus.FAKE --ef coolant 112`
  (`…FAKE_END` resets). `ro.debuggable` reads 0 on this build; adb-installed platform apps don't get
  android signature perms (A15+), so test such apps only via OTA.
- Next: session logging (raw frames + decoded + GNSS, CSV export), dashboard polish, HeadUnitDebug
  raw-frame page; flash MCU 0.2.2 when the module arrives, capture real frames to confirm offsets.

**Other today:** rear camera default scale `stretch` (RearViewCamera `fa8f271`, set on the device);
rev 0.7 audio board mic uses the existing DTS/HAL capture path (pins 30/35), nothing to change.

**Next (needs the user):** ACC-off test with deep enabled (switchable ACC, long sleep, ACC on → check
screen, Wi-Fi, NVMe; black HDMI after resume only seen on the bench with ACC floating, fix only if it
shows), 12 V current in deep vs running, then the off delay (MCU `off_delay_s`, now 900 s).

## 00-old. 2026-11-16, evening: deep suspend works, bootloader flashed; MCU A/B update WIP

**Device:** the car VIM3 is on the bench: rev 0.6 mainboard *disconnected* (so no MCU, no audio module,
the ACC line floats), Pico debug probe on the VIM3 debug UART (`/dev/ttyACM0`, 115200, log it with a
plain `cat`, read-only), USB-C to the PC for adb and maskrom. Android slot `_b` (OTA 2026-11-16).
**Bootloader flashed 2026-11-16 ~19:40:** the new OP-TEE FIP (copy + md5 in `~/android/fip-flashed/`,
`u-boot_kvim3_ab_optee-syssuspend-20261116.bin` 7da30861…): RAM-booted first, then
`fastboot flash bootloader`, verified booting from eMMC (BL31 built 19:22:21, OP-TEE, KeyMint, slot _b).

**Suspend work (detail: `plan-cpu-suspend.md`, RE: `re-stock-bl31-suspend.md`):**
- *Phase B, PSCI SYSTEM_SUSPEND ("deep"): WORKS on the bench.* Linux → BL31 (CPU0, css OFF) → BL30 DDR
  self-refresh → wake → DDR resume → BL31 → Linux; NVMe, KeyMint, all 6 cores fine after resume.
  Needed a 2x2-byte BL30 patch: the vims-pie BL30 waits for DMC state 0/4 before self-refresh and after
  resume, the BL2 of the same collection leaves state 2 (it looped on `DMC_DRAM_STAT11/STAT3: 0x24`).
- *In the regular build and pushed:* TF-A `a138b29bb` (G12B_SYSTEM_SUSPEND), vendor `9437876` (BL31 flag +
  BL30 patch at FIP build time, original bytes checked), U-Boot `7d30544539f` (appends
  `mem_sleep_default=s2idle` when BL31 has SYSTEM_SUSPEND: the kernel would otherwise make deep the
  default). **The ACC-off sleep still uses s2idle**; deep only via `echo deep > /sys/power/mem_sleep`.
- `out/.../u-boot_kvim3_ab_optee.bin` from the latest `m u-boot_kvim3_ab_optee` has a *rebuilt* OP-TEE
  (same commit + same TA key, 4 KB smaller): RAM-boot it before ever flashing it.
- *Phase A, CPU_SUSPEND (cpuidle core/cluster power-down): parked.* Works on up to two cores; with more,
  BL30 loses suspended A73 cores (and then even SYSTEM_RESET hangs: manual reset only). Amlogic never
  enabled it on G12B. Code stays in TF-A behind `G12B_CPU_SUSPEND` (off).
- **Open (phase B):** black HDMI after a deep resume (DRM says the output is on); wake was immediate on
  the bench (`14 acc-wake`, ACC floats) so a long sleep and the RTC wake are untested; the stock bl301
  board task cuts KVIM3 rails (5V/3V3/VCCK) — check against the car mainboard, probably our own bl301;
  12 V current measurement; then Android opt-in to deep for the ACC-off sleep.

**MCU firmware (rev 0.6 board):** the car MCU was flashed with **0.2.0** (fc41ccd) from the VIM3 (BOOTSEL
drive, VIM3 on USB-C power). The *bench* session then installed an A/B partition table + plain 0.3.0
(WIP) on it: the A/B try-before-you-buy update from Android is partly built and **uncommitted** in
vendor/gschuurman/vehicle_interfaces (protocol FW_* messages, firmware fw_update.c + host tests, TBYB
logic, McuFwUpdater, `mcutool fw`). Blocker: writing the other slot crashes the MCU and leaves the
running slot unbootable — needs SWD (the Pico probe on J22) to debug. Bootrom TBYB pitfalls are in the
memory note `project_mcu_ab_tbyb`. Not started: mcu.bin in /vendor, VHAL properties, HeadUnitDebug UI.
Reinstall 0.2.0 or plain 0.3.0 before the car if the A/B work isn't finished.

**Bench gotchas (learned the hard way):**
- Maskrom: `boot-g12.py` needs `PYTHONPATH=~/khadas-flashing/lib/python3.12/site-packages` (the pipx venv
  broke with the Python 3.14 upgrade). On the PC's AMD root port (`usb 1-6`) transfers often fail
  (-71 / I/O error); a failed first write wedges the ROM: power-cycle, don't retry blindly.
- Only RAM-boot FIPs **with our OP-TEE** (a stock-BL31 FIP without OP-TEE stalls Android on keystore2),
  and ask before changing what the board boots.
- A board hung in BL30 (deep suspend loop) never resets by itself, even on panic: manual power cycle.
- No `/dev/mem` on GKI; read SoC registers from BL31 (EL3) instead.

Still open from earlier today: OTA of vehicle_interfaces `fc41ccd` (12 h off delay for MCU fw 0.2.0),
Wi-Fi not reconnecting after resume with the screen off.

## 0. State 2026-10-14, evening

**Device (2026-10-14 ~19:55, powered off at handoff):** slot `_a` = 2026-10-14 17:43 UTC build (boot marked
successful, SELinux enforcing): everything below *except* CarRadioApp `90261b2`. Slot `_b` = 15:47 build. AA receiver is
out of the image (HUR is the AA app). The radio app runs from /system again (`pm uninstall-system-updates` removed the
adb test install). Test leftovers in user 10 (Demo/Road/Daft Punk/Cover Artist tones, "Mix.m3u8", "Road trip.m3u8",
5 stale MediaStore rows) still need cleaning up.

**Radio, first on-air test (64 cm vertical DAB dipole; RTL-SDR on port 1-1.2, sound card behind hub 1-1.4):**
- Full scan under enforcing: **3 FM (88.3, 98.0, 104.1) + 29 DAB** (9C 15 services, 11C 14). 25 of 29 DAB services
  are named; the 4 "DAB" entries are 9C services whose labels didn't arrive within the 30 s budget, and they get named once tuned.
  12C syncs (SNR ~5) but almost no FIBs. Reception is marginal (FIB pass rate 1–6 %): try the antenna higher or at a window.
- FM 104.1: **STEREO + RDS PI 0x8806, PTY 27, TP decoded on air** (`dumpsys broadcastradio` infoFlags=117). The PS name
  hadn't arrived after ~30 s (weak signal; the polling was interrupted). Offline: `rtl_sdr` IQ capture (10 s @1.152 MS/s) run
  through libfmdemod on the host (`fmfile.cpp` in the session scratchpad) also locks stereo after 1 s; RDS there gave
  `valid=1, pi=0000`, which is worth a look (valid set without a PI?).
- Fixed today (all local, not pushed): device `ea72400` (sepolicy proc_asound dir search: under enforcing every tune
  failed "Loopback card not found"; FM meter updates mid-seek made the app mute and cancel the seek), `be5a09b` (DAB scan
  re-publishes when service labels arrive, dwells up to 30 s `vendor.broadcastradio.dab.label_dwellms`); CarRadioApp
  `e474827` (DAB phase ends only on HAL "done"; FM seek timeout 20 s), `4a10089` (**StationName table, DB v3 +
  MIGRATION_2_3**: learned DAB/RDS names persist by primary id and survive rescans and clears; Browse, Now Playing, mini player and Favorites
  use them; ensemble name and RadioText no longer used as a station name), `90261b2` (**NOT COMPILED yet**: Browse dial
  stuck at 98.0/96.0 because it parsed the localised "104,1"; now reads the selector. FM shows one decimal, the row frequency
  column is 76 dp on one line, the FM seek timeout is per seek; a stale timeout ended the FM phase 3 s into a seek). Next: `m CarRadioApp`, then build + OTA.
- Not done yet: listening test (audible audio, stereo image, RDS PS/RT in the UI), DAB audio on 9C/11C.
- **Gotchas:** scrcpy with audio (shell uid, REMOTE_SUBMIX capture) moves STRATEGY_MEDIA to r_submix, so the tuner
  patch fails (AF "invalid source combination", startAudioSource -38) and the loopback spams "busy". Use `scrcpy --no-audio`.
  `adb install -r` of CarRadioApp while it is the media source **crashed CarService** (UsageStatsService
  reportUserInteraction IllegalArgumentException), which left SystemUI u10 crash-looping ("window type 2040 exists"). Only a reboot
  recovers it. Deploy the app via bind mount or OTA. The same crash could plausibly hit Play updates of the active media app.
- GMS AppOps "com.android.phone does not belong to uid 1010094" + "Timeout Waiting for CellInfo" = harmless (GMS asks
  for cell location, there's no modem).

**Repos not pushed:** device/khadas/vim3 (14 ahead), packages/apps/Car/Radio (4 ahead), vendor/gschuurman/
vehicle_interfaces (5 ahead: CarMusic, CarAudioTuner EQ), hardware/amlogic/yukawa/audio (10-band EQ `b251974`, branch
`optee-audio-sync`, no upstream), vendor/google/gapps_auto (**uncommitted**, 22 changes: Play versions + receiver removal).
Push all after the user's tests (user: "push after the receiver test"; the receiver has been dropped since).

**User's evening tests still open:** HUR Android Auto, CarMusic with a real USB stick, EQ listening, radio listening.

---

## 0b. Earlier 2026-10-14 (midday state)

**Device (2026-10-14 11:30):** slot `_b` = 2026-10-14 build (updated Google apps in the image, see below), `oem format`
the same day, setup + Google sign-in done, **certified** (`uncertified_status=1` both users, no registration needed).
New GSF IDs user 0 `3664123509167330977`, user 10 `4145514122090683456` (old IDs 4189…/4549… went uncertified=3 after
GMS downgrade cycling — see memory project_gms_certification_flip; never downgrade GMS on the real identity).
Slot `_a` = 2026-10-13 evening build (pcie_bus_perf, old Google apps). Friendly name **"vim 3"**. Assistant role and
Google keyboard verified by default after the fresh setup.

**2026-10-14 vendor/google/gapps_auto (UNCOMMITTED, built + on slot `_b` except the AA receiver):**
- Google apps updated to the Play versions: GMS 26.39.33, Play Store 53.4.24, Maps 26.09.280001.E, Car Assistant 13.1.788,
  keyboard 26.34, templates host 1.007.951929592, WebView 154. GMS / Play Store / Maps ship as Play's full split set
  (`android_app_set` + `.apks` from `tools/make_apks.py`; `*.apks` added to LFS). Reason: Google rotated the GMS key
  (lineage f0fd6c5b → 7ce83c1b → 5f239127); Play's split-only installs onto the old-key image APK failed with
  `INSTALL_FAILED_INVALID_APK: Existing signatures are inconsistent` (image GMS had only ~150 strings per non-English
  locale → mostly English UI). Play Store had the same rotation.
- privapp allowlist: GMS + `INSTALL_LOCATION_PROVIDER`, Car Assistant + `EXECUTE_APP_FUNCTIONS` (missing platform
  privileged permissions = system_server boot loop "Signature|privileged permissions not in privileged permission
  allowlist"). Check every app update: requested permissions with protection `privileged` whose defining package is
  `android` must be allowlisted (script in the 2026-10-14 session; aapt2 dump permissions + `pm list permissions -f`).
- Car Assistant: `skip_preprocessed_apk_checks` (Play APK has compressed dex).
- **Android Auto receiver** (`com.google.android.embedded.projection` 1.4.604945098) now shipped as priv-app;
  the old `AndroidAutoReceiverStubPrebuilt.apk` had a stripped v2/v3 signature (PackageManager ignored it) — removed.
  Verified via bind-mount: starts, "AvailableIcon", location prompt. For wireless AA it has CarService start a
  projection soft AP → Wi-Fi client goes down (BCM4359, no STA+AP concurrency). User wants to test it instead of HUR.
  Build with it running (brunch 2026-10-14 ~11:35); then OTA + phone test.
- Push of gapps_auto (~600 MB LFS) pending.
- Play auto-updates: `apps/IdleMaintenance` (device 1cdff84) gives JobScheduler idle; Play's install still waits for
  its own internal task delay (hours) — `cmd jobscheduler run` does not bypass it (Play reschedules internally).

**Never `fastboot oem format` right after `apply_ota`:** Virtual A/B COW lives in /data → new slot dm-verity
corrupt. Boot new slot, `bootctl mark-boot-successful`, wait `snapshotctl dump` = none, THEN oem format.

**In this build (all committed 2026-10-13):** nav/GAS toggles `nav.mk` + `nav_sku.mk` (`VIM3_NAV_APP=google|organic`,
`VIM3_GOOGLE_ASSISTANT=true|false`; default Google Maps + Assistant = SKU `gas_full`, Dicio only when Assistant off);
NlpConsentKeeper (consent persisted, verified); `com.android.oem.tokens` lib; HUR 3.5.0-beta4 with patches 0001
(APP_MAPS filter, D4 fixed+verified) + 0002 (NAVIGATE/geo/maps link filters); SystemUI D7 fixes (frameworks/base
Transitions + DisplayPolicy stale singleton window) and D8 (gmscore_app USBDEVFS disconnect ioctls denied) — NOT yet
tested on HW; RTL-SDR HAL sepolicy (`radio_loopback_device`, verified label); ACC: kernel gpio_keys of_irq_get +
meson-gpio irq_set_wake (wake source registered, verified) + VHAL resume decision/debounce/IGNITION restore (untested)
+ `sysfs_wakeup` genfs label; VHAL touch/ACC poll loops reopen on POLLHUP (was 100% CPU spin after USB re-enum —
verified 0.8%); governor conservative freq_step 25 / up_threshold 60 / sampling_down_factor 2 (cold starts −8..20%,
= performance governor); libteflon from Mesa 6fb80f48f7c; triple buffering (=3).

**Afternoon 2026-10-13 (uncommitted unless noted):**
- **Kernel moved to the CI-rebased base** (GKI android16-6.12.94, `ca3f1d12d1f3`, 32 fork commits incl. ACC fixes;
  old local state = branch `backup/pre-ci-rebase-2026-10-13`). Full brunch with it SUCCEEDED, NOT yet OTA'd/tested
  (check NVMe/PCIe, panfrost+Vulkan, Wi-Fi/BT, USB audio + touch, OP-TEE/KeyMint, ACC wake source, avc, dmesg).
- **Map card red/black = AOSP debug behaviour:** `CarLauncherViewModel.sAutoRestartOnCrash = Build.IS_USER` — on
  userdebug the card does NOT restart Maps when its task vanishes (Play update, LMK, crash, Maps opened elsewhere)
  and paints it RED. Fixed in packages/apps/Car/Launcher (always auto-restart; unused Build import dropped).
  Launcher is plain AOSP `android-16.0.0_r4` = newest tag = what the LineageOS manifest pins (nothing newer
  upstream). **Needs a fork** (gschuurman/android_packages_apps_Car_Launcher + local_manifest entry) before commit —
  ask the user before creating the GitHub repo. Workaround until then: force-stop Maps + Home.
- **Dicio removed from the image** (car.mk package + models copy, nav.mk DicioAssistantOverlay;
  `VIM3_GOOGLE_ASSISTANT=false` now = no assistant). Module/models stay in vehicle_interfaces.
- **Keyboard:** Driver user fell back to CarLatinIME after Play updated the Google car keyboard (09:10). Set back with
  `ime set --user 10 com.google.android.apps.automotive.inputmethod/.InputMethodService`. The Google keyboard module
  (vendor/google/gapps_auto Android.bp) now `overrides: ["CarLatinIME", "LatinIME"]`, so they're not installed (Google's
  car image ships only the Google keyboard). A BoardConfig filter-out does NOT work: PRODUCT_PACKAGES is readonly there.
- **Maps not listed in Play search / Mijn apps** while Assistant, keyboard and templates host are: Play's local DBs
  (localappstate.db, library.db, user 10) are identical for all four (owned, auto_update=1, updated by Play — Maps
  is now 26.09.280001.E from Play). So it's Google's server-side car catalogue (Maps shares the phone listing), not
  the build. Direct link `market://details?id=com.google.android.apps.maps` works and offers updates. Not fixable here.
- Build helper lesson: never put the pgrep pattern in a watcher's own command line (`pgrep -f "brunch vim3_nvme"`
  matched the watcher itself and dead-locked vim3-m).

**Evening 2026-10-13 — installed + tested:**
- Slot `_a` = full build incl. CI kernel 6.12.94, CarLauncher auto-restart, Dicio removal (0852925), Google keyboard
  only, `pci=pcie_bus_perf` (0bbba06). Slot `_b` = same minus pcie_bus_perf. Both booted; on `_b`: enforcing, root,
  0 avc in dmesg, NVMe/OP-TEE/keystore2/gatekeeper/panfrost up, only Google IME for user 10, no Dicio.
- **D3 display glitch SOLVED:** triggered by NVMe *writes* only (not CPU load, not reads). Not fixed by: pinned CPU
  freq, NVMe PS2 (1.7 W, tool `nvmeps` = small static aarch64 admin-cmd binary in the session scratchpad), live
  config-space MPS/MRRS 128/256/512/2048. Fixed by booting with `pci=pcie_bus_perf` (root port + SN520 MPS 256 /
  MRRS 256), user-verified with a 3 GB dd. Watch for the old heavy-I/O memory corruption that peer2peer was once
  added for (may have been bring-up/power); if oopses return, revert 0bbba06.
- **"Maps bailed out" = USB hub 1-1.4 reset**, not a Maps crash: during NVMe writes the hub (Terminus 1a40:0101:
  touch, sound card = HID keyboard, capture) drops → keyboard/touchscreen config change relaunches all activities →
  on re-attach `android.car.usb.handler/.UsbHostManagementActivity` pops over Maps. Cause NOT confirmed: 5 V sag
  (12 V → buck/boost → 5 V into VIN), hub backfeed, or an interaction with the shared USB3/PCIe PHY under PCIe
  traffic. User: will be addressed in the next hardware design revision. Software mitigations worth doing: suppress the car USB handler for these known devices.

**2026-10-14 afternoon (committed locally, NOT pushed; not yet in an image unless noted):**
- **10-band EQ** — HAL `b251974` (hardware/amlogic/yukawa/audio: 31 Hz–16 kHz octave bands, Q √2, `car.eq.preamp`,
  anti-clip from the sampled curve peak + 0.1 dB, 5-band settings reset once via `eq_layout=2`) + CarAudioTuner
  `57023cc` (graphic EQ screen: curve from the HAL math, Pre + 10 vertical sliders, car-ui preset dialog; sizes for the
  100 dpi panel). HAL is in the slot `_a` OTA; the new CarAudioTuner runs via bind mount. Verified on HW (props,
  HAL restart persistence, presets, reset); not listened to yet.
- **CarMusic** (vehicle_interfaces `automotive/carmusic`, `c9a6f95` `c480858` `b004f5d`; device `4007d64` adds it to
  vehicle.mk, overrides LocalMediaPlayer): MediaBrowserService for the Driver user's Music folder — tabs Playlists /
  Songs / Albums / Artists / Folders (RRO `CarMusicMediaOverlay`: car Media max_tabs 5, max_visible_actions 3),
  shuffle items + Now Playing shuffle/repeat/favorite custom actions, Favorites/Recently played/Recently added, M3U/PLS
  playlists (MediaProvider resolves members), search, resume after reboot. USB import (ImportActivity + ImportService +
  MEDIA_MOUNTED notification): copies audio + playlists (entries rewritten, written as .m3u — MediaProvider appends the
  MIME extension) + folder covers (app files dir, `Covers`). Album art: embedded → folder cover → CoverFetchJob
  (MusicBrainz + Cover Art Archive front-500, unmetered, daily + after import, 1 req/s, 503 backoff, 30-day miss
  memory, artist/album from folders for untagged files). Gotchas found: service needs meta-data
  `androidx.car.app.launchable=true` (else the Media app skips it as "non media template app"); icon URIs must be
  `android.resource://pkg/drawable/name` (numeric ids crash the Media app); an app first installed without INTERNET gets
  LineageOS `REJECT_ALL` net policy (restricted_networking_mode=1) — reinstall fixes it. Verified via fake-USB folders
  (adb test installs); real USB stick + tagged files with embedded art still to test. Test leftovers in user 10's library
  (Demo/Road/Daft Punk/Cover Artist tones, "Mix.m3u8", "Road trip.m3u8", 5 stale rows) — clean up after the image build.
- **Google Android Auto receiver: DROPPED (user, 2026-10-14)** — reports an evaluation device and wireless AA doesn't
  work. Removed from gapps-core.mk together with the AARECEIVER(_WIRELESS) features (else Play installs it as a normal
  app, which crashes); modules stay in Android.bp. On the board (slot `_a` still has it): `pm disable-user` for users 0
  and 10, HUR re-enabled. Android Auto = HUR (C2/C3).

**Next steps (in order):**
1. Hub 1-1.4 resets under NVMe writes (above): next HW revision; recheck with dd + `dmesg | grep "1-1.4: USB disconnect"`.
3. **Map card does NOT auto-restart Maps (user, 2026-10-14) — open.** Pushed 2026-10-13: device tree + gapps_auto
   `b9072b4`. The CarLauncher `sAutoRestartOnCrash = true` patch is in the image but did not fix it; it stays only in
   the working tree (+ `~/android/carlauncher-autorestart.patch`). **User does NOT want a Car/Launcher fork** for
   this — find a fix in repos we already own (frameworks/base, Car/SystemUI, vehicle_interfaces) or drop the patch.
   Restart logic (packages/services/Car/car-lib `ControlledRemoteCarTaskView`): restart on `onTaskVanished` only while
   the host is visible; else `showEmbeddedTask()` on host-appeared restarts it if `getTaskInfo()==null`.
   `startActivityInternal` silently gives up (no retry) when the user isn't unlocked or the display is not ON.
   Next: reproduce with logcat (`CarTaskView|ControlledRemoteCarTaskView|MapsTaskView|wm_` + `logcat -b events`) and
   decide which case it is: (a) Maps task still present but its surface black — e.g. after the activity relaunch caused
   by the hub 1-1.4 reset (config change keyboard/touchscreen); no vanish → no restart; (b) restart attempted with
   display off, never retried; (c) start failed (intent → chooser / BAL block). Original "black screen on the home
   screen" report fits (a).
4. Hardware tests with the user: D7 (SystemUI crash recovery) / D8 (FIDO, re-enable flow), ACC desk test (POWER
   button, USB adb; procedure in the 2026-10-13 ACC notes below/C1), USB + wireless Android Auto with the phone
   (HUR 3.5.0-beta4), RTL-SDR FM/DAB under enforcing (plug into a different hub than the sound card, D2).
5. **GMS LocationAccuracyNonwearableActivity crash (H10) — GMS bug, parked.** Still crashes on GMS 26.39.33
   (2026-10-14). Cause: the activity themes itself in code with `Theme.SubSettingsBase(.Expressive)` (settings theme),
   but in uimode car the `(car)` variant of `layout/preference_footer` is used, whose TextView styles
   (`theme.GmsCore.Automotive.Body3.OnSurfaceVariant`, `...TextLink`) need `?attr/common_automotive_color_*`, defined
   only by GMS's automotive themes. An RRO can't fix it: GMS declares `<overlayable>` (only car-ui-lib, rotary-ui,
   QuickStart, OTA config) → idmap2 "no resources were overlaid". Only remaining fix would be a frameworks/base hack
   (apply GMS's automotive theme non-forced when GMS applies its settings theme) — not done; consent is kept by
   NlpConsentKeeper. Recheck after GMS updates.
6. **Play never updated the preinstalled Google apps — FIXED in tree (2026-10-14), needs OTA.** All Play update jobs
   need JobScheduler IDLE; on automotive `CarIdlenessTracker` is idle only in Garage Mode, when forced, or on
   `com.android.server.ACTION_TRIGGER_IDLE` while the screen is off — this board never got any, so GMS stayed at the
   image's 26.18.33. Verified: forcing idle (`am broadcast --user 0 -a com.android.server.jobscheduler.FORCE_IDLE`)
   started Play's "garage mode install" (`Finsky … GMI:`) → GMS 26.18.33 → 26.37.37 → 26.39.33, WebView 154, Play
   Store, Maps, Car Assistant, keyboard, templates host all updated (then UNFORCE_IDLE). New system app
   `apps/IdleMaintenance` (system uid, persistent, in lineage_vim3.mk) sends ACTION_TRIGGER_IDLE after 10 min
   screen-off; screen-on ends idle (both paths verified by hand via broadcast). After the OTA check
   `logcat | grep IdleMaintenance` and `dumpsys jobscheduler | grep mIdle:` after 10 min screen-off. Note: idle jobs
   write to the NVMe → may trigger the hub 1-1.4 reset (D3/§0) while the screen is off.

**Remaining feature requests (user's list, in priority order):**
- ~~15. Graphic EQ~~ — DONE 2026-10-14 as a **10-band** octave EQ + preamp (user's choice, not 15): HAL `b251974`,
  CarAudioTuner `57023cc` (see §0). Listening test open.
- ~~16. Local music player~~ — DONE 2026-10-14: CarMusic (see §0), incl. USB import, playlists, covers, search.
  Real-USB-stick test open.
- **17. Radio polish** — DONE 2026-10-14 without RTL-SDR (CarRadioApp `abfb9a4`, HAL `686bd05`): DAB scan progress per
  block (HAL `getParameters` "com.gschuurman.dab.scan.*" → wizard progress bar "Block n of N · 8A · …"; DAB phase ends
  on HAL "done"; `vendor.broadcastradio.dab.scan_test_delay_ms` simulates per-block dwell without a tuner), scan
  without reception keeps the saved list (FM landings need signal > 0), RadioText shown (FM RT and DAB DLS both arrive
  as RDS_RT; were never shown), genre from PTY, "87,5 MHz" (was "87,5 FM MHz"), "FM" monogram (was "8F"), single
  signal meter, empty state when nothing is tuned. To verify with a dongle: real scan progress + gain/dwell stages.
- **18. FM stereo + RDS** — DONE in code, host-tested (device `f6bbf67`, HAL `686bd05`): pilot PLL stereo decoder +
  RDS (PS/RT/PI/PTY/TP/TA) in libfmdemod; host test `fmdemod_test` (synthetic broadcast): separation 30/26 dB, RDS
  robust at high noise, no false RDS. HAL publishes RDS metadata (rdsPs/programName/rdsRt/rdsPty, RDS_PI, TP/TA flags).
  On-air test with the RTL-SDR still open (plug it into another hub than the sound card, D2); DAB stereo end-to-end
  check also still open.
- The radio libraries (librtlsdr, welle-io core, libfmdemod) were unversioned in external/; now in the device tree under
  `hal/broadcastradio/{rtl-sdr,welle-io,fmdemod}` (`d1a83c0`, `a7aeb81`, `f6bbf67`), module names unchanged.
- E4 (Whisper in Dicio) is moot while Dicio is out of the image. Phone GPS into AAOS (E5) dropped: the next hardware
  iteration gets a much better GPS module.

## 1. Current state

**Board:** Khadas VIM3 (A311D, 4 GB), Android 16 / LineageOS 23.2 AAOS, product `lineage_vim3_nvme`, boots from NVMe
(M2X + WD SN520). USB adb serial `CE88ECF8D115`. Driver user = 10, headless system user = 0.
- Slot `_b` (OTA 2026-09-30, active): same kernel/Mesa + gralloc leak fix, CarRadioApp fix, Dicio with Whisper.
- Slot `_a` (OTA 2026-09-29): kernel `6.12.93-4k-g0dd64554038e` (GKI android16-6.12.93 + fork, panfrost uapi 1.6),
  Mesa 26.2.3 + our patches `a67490155ea` (prebuilts vendor `692793c`). Slot `_b` = previous OTA (same kernel,
  older Mesa) as fallback.
- Bootloader: inline-built `u-boot_kvim3_ab_optee.bin` (U-Boot + from-source TF-A g12b + OP-TEE 4.10) in eMMC boot0.
- Security: KeyMint on OP-TEE (Rust TA), OP-TEE gatekeeper with persisted failure records, HUK from efuse, HW RNG.
  SELinux **permissive** on the running build; the next build boots **enforcing** (see G2).
- Google: Play Store works; device registered as uncertified-exempt for user 0 and user 10 (2026-10-11). Google Maps
  draws a black map — blocked on the GMS device key, see §2 H.
- GPU: GLES 3.1 (panfrost), Vulkan 1.4 (panvk v7); `VP_ANDROID_15_minimums` SUPPORTED, `16_minimums` fails only on
  protected memory. Installed-system CTS: subset14 0 Fail, reconvergence 6237/6237, GLES = baseline.
- Apps: LineageOS SetupWizard (car flow), Organic Maps (map card + nav banner, release-signed), Dicio assistant,
  CarRadioApp (FM + DAB via RTL-SDR, redesigned UI baked in), HeadUnit Revived. Google Maps currently only as a
  Play Store install for user 10; the next build adds MapsCarPrebuilt back (see G2).

**Repos** (pushed 2026-09-30; **uncommitted as of 2026-10-11:** device/khadas/vim3 SELinux/enforcing/ro.secure/SKU
changes + this handoff, vendor/google/gapps_auto `gapps-core.mk` — see G2):
| Path | Remote / branch | Notes |
|---|---|---|
| device/khadas/vim3 | gschuurman/device_khadas_vim3 `lineage-23.2` | |
| vendor/khadas/vim3 | gschuurman/vendor_khadas_vim3 `lineage-23.2` | **plain checkout** (not repo-managed) |
| kernel/khadas/vim3 | gschuurman/android_kernel_yukawa `lineage-23.0` @ 0dd64554038e9 | safety branch `backup-pre-panfrost16` |
| kernel/khadas/vim3_overlay | gschuurman/kernel_overlay_amlogic_yukawa `main` | config fragment, aic8800 |
| u-boot/khadas/vim3 | gschuurman/u-boot `master` @ 7428383a2ba | **plain checkout**; local branch name `optee-bl31-2019-ramboot-test` = master |
| bootloader/arm-trusted-firmware, bootloader/optee_os | gschuurman forks `g12b-vim3` | |
| vendor/mesa3d-upstream | gschuurman/mesa `vim3-26.2.3` @ 6fb80f48f7c | 28 commits on mesa-26.2.3 (latest two: etnaviv ML padding, not in prebuilts: the image's libteflon.so is vendor 27ccf94 from 2026-09-25, rebuild it from 6fb80f48f7c) |
| external/minigbm | gschuurman/external_minigbm `lineage-23.2` | YUV rendering |
| vendor/gschuurman/vehicle_interfaces | gschuurman `android-16` | VHAL, audiocontrol, GNSS, apps |
| hardware/amlogic/yukawa/audio | gschuurman `lineage-23.0` | audio HAL fork |
| ~/android/mesa-mr (worktree) | gschuurman/mesa `mr/*` | upstream MR branches, see §2 A1 |

Plain checkouts (`vendor/khadas/vim3`, `u-boot/khadas/vim3`): `repo sync --force-sync` would replace their `.git` —
check `git rev-list @{u}..HEAD` is empty first.

---

## 2. Open work — pick from here

Legend: 🖥 doable from the desk over adb · 🚗 needs peripherals / the car / a phone · ⏳ long-running

### A. Graphics / GPU
1. **Upstream Mesa MRs (in progress)** 🖥⏳ — branches `mr/*` on upstream main `02035145136`, pushed to
   github.com/gschuurman/mesa as backup; notes + evidence in `~/android/mesa-mr-notes.md`. Mesa policy
   (`docs/submittingpatches.rst`): commit messages/comments/GitLab text in your own words, disclose AI with
   `Assisted-by:`/`Generated-by:` (branches have `Generated-by: Claude Code (Claude Opus 5.5)` + placeholder bodies),
   no autonomous submission. Priority: bi-last-tuple-writes, cmd-queue-initial-buffer, panvk-jm-instance-offset
   (repro `~/android/vk12-wip/instattr-test`: main 2/8, fixed 8/8), nir-fadd-fneg-nan, bi-fp16-ftz,
   panvk-ahb-memory-report, panvk-bifrost-reconvergence.
   - Testing DONE (results in the notes): upstream main 21 Fail → main+fixes 0 Fail, no GPU faults; upstream's
     8b03ae787f4 covers subgroups.arithmetic, so our 05f5f33 is not needed upstream (drop it at the next Mesa rebase).
     `command_buffer_secondary` is state-dependent: run it alone (unfixed 3/3 Crash, fixed 3/3 Pass).
     **Remaining: you write the commit messages/MR text and submit.**
2. **JM index min/max remainder upstream** 🖥 — repro done 2026-09-30 (`~/android/vk12-wip/indexbounds-test`):
   `indexCount = 0` indirect draws hang the GPU on upstream main (sched timeout + reset each); fixed by the null-job
   part of our 28e01e5eff9 → new MR branch `mr/panvk-jm-indexed-indirect-empty` (fbdaa938e08, local in
   ~/android/mesa-mr, TODO body like the others; notes §8). The bounded-loads part isn't MR material: indices past the
   buffer are invalid usage without robustBufferAccess2 (panvk: v11+), and the tiler faults on them anyway.
3. ~~GPU soak test~~ — DONE 2026-09-30: 12 min CarLauncher + Organic Maps + RVC settings + radio, 0 GPU faults.
   It exposed a gralloc leak: minigbm gbm_mesa left `bo->handle` at 0, so all buffers shared one refcount and were
   never freed (1.99 GB of dma-bufs, CmaFree 0, lmkd kills). Fixed in minigbm `113f471` (per-bo handle); re-soak:
   58 MB dma-bufs, CMA ~220 MB free. Also fixed a CarRadioApp NPE on every relaunch (`a987a34`). Both verified via
   bind-mount only → **need an OTA** (see G1). Soak script: `soak.sh` in the 2026-09-30 session scratchpad (cycle:
   home 8s, OM + 8 swipes, RVC settings, radio; samples dmesg/crash/GPU freq/temps/CmaFree).
4. **NPU (etnaviv + Teflon)** 🖥 — classification works (MobileNet v1 6.7 ms, 4.9× CPU). All three V7 coefficient
   encoders now pad their phantom kernels (Mesa fork 6fb80f48f7c; patch `~/android/teflon/etnaviv-v7-pad-kernel.patch`).
   **Detection is broken:** SSD MobileNet v1 and SSDLite MobileDet run (MobileDet 23.5 ms with upstream main) but give
   wrong boxes. Per-layer CPU-vs-NPU harness `~/android/npu-run/layercmp.c` (+ Mesa's per-layer test models): every
   failing layer is a standalone residual ADD, flaky ~80%; Mesa's own CI skips exactly those layers and the full
   MobileDet model (`src/etnaviv/ci/etnaviv-vipnano-skips.txt`). ADD on the CPU still leaves the full model wrong →
   cross-partition issue. Kernel etnaviv and the NPU DT node already match mainline. Next: bisect partitions of the full
   model (dump intermediate tensors), or report upstream. App exposure of libteflon (public.libraries + renderD129
   label) parked until detection works.
5. **Protected memory (Vulkan item 6)** — parked. Research only: stock BL2 decompiled
   (`~/android/optee-fip-test/re/stock_bl2_decomp.c`, Ghidra project `re/proj2`, JDK `prebuilts/jdk/jdk21`),
   DMC secure ranges at 0xff639000 programmed by BL2, Mali = DMC port 1, Amlogic's kbase has no protected-mode glue;
   whether G52 protected-mode traffic is distinguishable at the DMC is unproven. Not CTS-enforced on Android 16.
   Memory note `project_vulkan_protected_memory`.
6. **Weekly GKI CI** — DONE: default branch is `ci`, scheduled runs succeed (2026-10-05, 2026-10-12). Reworked 2026-09-30: the workflow moved to the new **`ci` branch** (de474ea54aadf, orphan,
   only `.github` + README); `lineage-23.0` no longer carries it (397331d7446ad). It checks out `lineage-23.0` into
   `kernel/`, replays the fork range without `.github` (the old push failed: plain push after a rebase, and replayed
   workflow-file commits the default token may not push) and force-pushes with a lease. Local dry run against today's
   upstream (353 commits): 27 patches, clean `git am`, verify ok. **You: set the repo's default branch to `ci`**
   (GitHub → Settings → General → Default branch), otherwise the schedule won't find the workflow. Then run it once by
   hand (Actions → Weekly GKI rebase → Run workflow). After it pushes: build + test the new GKI kernel before the next
   OTA, and `git reset --hard gschuurman/lineage-23.0` locally.

7. **panvk renders Organic Maps wrong** 🖥 — found 2026-09-30 in the head-unit harness. OM picks Vulkan on its own
   (`support_manager.cpp:33 Init(): Renderer = Mali-G52 MC2 | Api = Vulkan | Version = API:1.4.354/Driver:26.2.3`).
   - Symptom: map card at boot fully red, or top half black, or big green/yellow/cyan garbage polygons over
     world-level geometry (North America, Caribbean, Pacific, Antarctica). Intermittent, on any launch (seen on
     session 75), not only the first.
   - A/B same boot, relaunching the card (force-stop OM + CarLauncher, HOME): Vulkan 3/3 corrupt, OpenGL ES 3.1
     (panfrost) clean. No GPU faults / sched timeouts in dmesg, no VK errors in logcat → silent wrong output, not a
     hang. Only noise: minigbm `Unsupported format 0x3b` (R10G10B10A10 probe during swapchain setup, harmless).
   - This replaces the 2026-09-29 "first-launch corruption" analysis: everything ruled out then was a GLES library
     (Mesa GL prebuilts, Mesa 25.3 GL, ANGLE) that OM wasn't using. The OM fork branch
     `aaos-issue-first-launch-corruption` blames our AAOS surface changes — that is wrong; fix or delete its README.
     Still possibly useful from that session: `debug.mesa.pan.mesa.debug nocache` raised the rate, clearing the
     shader cache once gave a clean run; scoring script (count of g>200,b<80 pixels) + screens in
     `~/android/vk12-wip/soak/`.
   - **Workaround (device only):** `VulkanForbidden=true` appended to `/data/user/10/app.organicmaps/files/settings.ini`
     (backup `/data/local/tmp/om_settings.bak`). Lost on `oem format`. For the image: add Mali-G52 + panvk to OM's
     ban list in `libs/drape/support_manager.cpp` (`IsVulkanForbidden`, kBannedDevices/kBannedConfigurations) in our
     OM fork.
   - Next steps to find the driver bug: (1) repro loop = toggle the settings.ini key + relaunch + screencap +
     pixel score; (2) swap only `vulkan.panfrost` via bind-mount (see "Mesa / GPU loop"): upstream main
     (`~/android/mesa-mr-build`) vs our fork, to see whether one of our local panvk patches causes it; then older
     Mesa panvk; (3) run OM with the Khronos validation layer (app-side misuse vs driver); (4) gfxreconstruct capture
     of a bad frame → replay offline on fixed drivers and bisect draw calls; OM drape Vulkan code is in
     `~/android/organicmaps/libs/drape/vulkan/`. Suspects given the world-level geometry: vertex/index buffer
     updates in place (buffer sync / JM batch flushing), texture-array fallback, pipeline-cache reuse.

### B. Security / firmware
1. ~~Cold-boot HUK fix~~ — confirmed fixed from flash (2026-10-11; optee_os dea8b8656).
2. **SELinux enforcing** 🚗 — started 2026-10-11. Denials from one boot (graphics, apps, storage) fixed in the tree:
   `/dev/dri/card2` + `renderD129` (etnaviv NPU) → `gpu_device`; vendor `libui.so` + `android.hardware.graphics.allocator@[234].0.so`
   → `same_process_hal_file` (libEGL_mesa/vulkan.mesa → libui → HIDL allocators; zygote/surfaceflinger/bootanim were
   denied); appdomain `sysfs_gpu` dir search + lnk_file read; vold `allowxperm` NVMe ioctl `0x4e41` on userdata;
   dontaudit gmscore_app→adbd_prop and untrusted_app_all→custom_version_prop (`sepolicy-private/`). BoardConfig
   `TARGET_SELINUX_ENFORCE := true`. **Next:** after the build, sweep with peripherals attached (audio, RTL-SDR radio,
   GNSS, camera/RVC, BT, wireless AA, OP-TEE/KeyMint, Dicio); `adb shell setenforce 0` restores function meanwhile.
   Prerequisite for a later user build (wanted, but postponed while root is still needed).
3. **Root of trust / AVB / RPMB / TA key / attestation** — state 2026-09-30: AVB on with our own key
   (`avb/vim3_avb.pem`, RSA-4096) but the device is **unlocked** (orange); KeyMint RoT from HAL props; TAs signed with
   OP-TEE's public `default_ta.pem`; no RPMB device exposed. Plan, in order (each needs a new FIP → RAM-boot → you at the
   board; nothing irreversible until step 4):
   1. Own TA signing key — **DONE in tree 2026-10-12 (uncommitted), build pending RAM-boot verify.** Keys
      `vendor/khadas/vim3/optee/keys/vim3_ta_signing.pem` (RSA-4096, private, **gitignored**) + `_pub.pem`
      (committed); user generated them in `~/tee_signing`. Wiring: `BoardConfig.mk` `VIM3_TA_SIGN_KEY` (abspath of
      the gitignored key, empty if absent → stock key) → `bootloader/Android.mk` passes it as arg 8 to
      `build-g12b-optee-fip.sh`, which builds OP-TEE core with `TA_SIGN_KEY=/TA_PUBLIC_KEY=<key>` and copies the key
      over the exported dev kit's `keys/default_ta.pem` so **every** from-source TA (KeyMint, gatekeeper, xtest) is
      re-signed with it — downstream scripts (`build-optee-ta.sh`, `build-keymint-ta.sh`) unchanged. All-or-nothing:
      OP-TEE loads only TAs signed with this key, and all our TAs are built from source each build, so they stay
      consistent. TA secure storage is keyed by HUK+UUID, not the signing key → `/metadata/vendor/tee` stays
      readable, no re-provision. Key added as a FIP prerequisite so it retriggers the build. **Verify at board:**
      RAM-boot the new `u-boot_kvim3_ab_optee.bin` (do NOT flash first), confirm `/dev/tee0`, `keymint_aidl_test`,
      lockscreen (gatekeeper) and FBE unlock all still work; power-cycle reverts to the current good FIP if a TA
      fails to load.
   2. RoT from the bootloader: U-Boot passes boot state + vbmeta digest + OS version/patch level to OP-TEE (DT node
      or SMC), KeyMint TA reads it instead of HAL props (today `…/keymint/aidl/default/hal/lib.rs` reads them from
      `ro.boot.vbmeta.*`/`verifiedbootstate` — userspace, and `public_key_digest` is missing → zero key).
   3. Lock/unlock mechanism — **IMPLEMENTED in tree 2026-10-12 (uncommitted U-Boot edits), build/RAM-boot verify
      pending.** The green/orange decision in `boot/bootmeth_android.c` was already complete and gated solely on
      `read_is_device_unlocked()`, and the baked-in `avb_root_pub` (common/avb_verify.c) is confirmed **byte-identical
      to our `device/khadas/vim3/avb/vim3_avb_pub.bin`** — so locking genuinely verifies images against our key and
      earns green honestly. Changes (u-boot/khadas/vim3, a plain checkout):
      - `common/avb_verify.c` `read_is_device_unlocked()`: reads `env_get_yesno("avb_device_locked")` (added
        `#include <env.h>`); default (unset) = unlocked, so an un-provisioned board is unchanged until locked.
      - `drivers/fastboot/fb_command.c` + `include/fastboot.h`: new `fastboot flashing lock` / `flashing unlock`
        commands (enum entries, table entries gated on `CONFIG_IS_ENABLED(AVB_VERIFY)`, handlers `flashing_lock`/
        `flashing_unlock`) that set `avb_device_locked` in the env (`CONFIG_ENV_IS_IN_MMC`, persists) + `env_save()`.
      - **DEV DEVIATION (requested):** `flashing unlock` does **NOT wipe userdata**, so the full system can be tested
        with data intact. This breaks Android's unlock-wipe protection; re-enable before any production/locked ship.
      - Validated: standalone U-Boot build compiles clean and `u-boot.bin` contains the new commands/strings.
      - Storage caveat: env is not tamper-resistant → RPMB-backed lock state is the step-4 hardening.
      - **Userdata-intact implications (checked):** FBE class keys wrap via HUK + credential (gatekeeper), not the
        verified-boot RoT, so flipping lock state does NOT orphan userdata; and TA secure storage is HUK+UUID-keyed so
        the step-1 TA-key swap keeps `/metadata/vendor/tee` readable. Locking flips KeyMint's RoT device_locked→locked
        and verifiedbootstate→green (correct, feeds attestation) without re-wrapping FBE → data survives.
      - **Build note:** uncommitted U-Boot edits don't retrigger the Android u-boot/FIP module (keyed on `.git`
        refs); force it with `rm -rf $OUT/obj/UBOOT_OBJ $OUT/obj/UBOOT_OPTEE_OBJ` + the FIP intermediate, then
        `m u-boot_kvim3_ab_optee`.
      - **Verify at board:** RAM-boot the FIP, `fastboot flashing lock` → reboot → `getprop ro.boot.verifiedbootstate`
        = `green` and `ro.boot.vbmeta.device_state` = `locked`; `fastboot flashing unlock` → back to `orange`/`unlocked`
        with data intact. A locked device that fails verification refuses to boot — keep the unlock path proven first.
      - **2026-10-12 HW result: step 1 VERIFIED, lock BRICKED the device (accepted risk).** Flashed the new FIP
        (`fastboot flash bootloader`, no RAM-boot — user accepted brick, has maskrom) → booted slot `_a` ORANGE/unlocked,
        **KeyMint + gatekeeper + keystore2 all running, FBE unlocked, 0 denials** → step 1 (own TA key) proven on HW.
        Then `fastboot flashing lock` → OKAY → reboot → **device does not enumerate at all** (no adb, no fastboot, no
        USB) = hard brick, needs maskrom.
      - **Cause analysis (not fully pinned, needs serial which user lacks right now):** NOT the AVB key — the signing
        key's public key (`avbtool extract_public_key device/khadas/vim3/avb/vim3_avb.pem`) is byte-identical to
        baked-in `avb_root_pub`/`vim3_avb_pub.bin`. `read_rollback_index` returns 0/OK without the TA, so not rollback.
        Two live hypotheses: (A) strict AVB (`allow_verification_error=false`) of `_a` returns non-OK so U-Boot refuses
        and reset-loops before USB (a clean refusal should still give fastboot — it didn't, which argues against A);
        (B) `env_save()` to eMMC **boot1** (CONFIG_ENV_MMC_EMMC_HW_PARTITION=2) during `flashing lock` corrupted a
        boot-critical region → BL2/U-Boot dies before USB. `_a` boots fine UNLOCKED (orange tolerates
        ERROR_VERIFICATION/PUBLIC_KEY_REJECTED), only LOCKED dies.
      - **Recovery (maskrom, physical):** Function ×3 via USB-2.0 hub → `~/.local/bin/boot-g12.py <FIP>` RAM-boots
        U-Boot bypassing eMMC → get to fastboot → `fastboot flashing unlock` (clears the env flag) and re-`fastboot
        flash bootloader`. Safest to RAM-boot a recovery FIP that forces unlocked (revert the read_is_device_unlocked
        env read) so it boots regardless of the stuck lock flag.
      - **Build AVB proven clean (host, 2026-10-12):** `avbtool verify_image --image vbmeta.img --key vim3_avb.pem
        --follow_chain_partitions` verifies the whole chain OK (vbmeta struct; chained boot/init_boot/vbmeta_system_dlkm/
        vbmeta_vendor_dlkm all our key; hash/hashtree for dtbo/vendor_boot/system/vendor/system_dlkm/vendor_dlkm). So
        the lock brick is NOT a signing/vbmeta fault — it is device-side U-Boot `avb_slot_verify` returning non-OK
        (tolerated→orange unlocked, fatal→refuse locked). `requested_partitions = {boot, vendor_boot}`; NVMe reads work
        (unlocked produced a result, so not an IO error). Exact failing result is unknown without serial (it prints via
        `str_avb_slot_error`). Host-side causes RULED OUT: key matches; `read_rollback_index` returns 0/OK; avbtool
        passes the whole chain; `read/write_persistent_value` + their op-wiring are both inside `#ifdef
        CONFIG_OPTEE_TA_AVB` (NOT set) → those ops are NULL and uninvolved for our non-persistent-digest descriptors.
        The failing result must be read from the serial console on the next locked boot.
      - **Before locking again (MANDATORY): attach the serial console** (Bus Pirate on /dev/ttyACM0, 115200) to read
        the `avb_slot_verify` result string on the locked boot. Do NOT lock blind again.
      - **Before locking again:** confirm `_a` strictly verifies
        (RESULT_OK, not just tolerated-orange); and reconsider lock-flag storage if env_save to boot1 is implicated
        (hypothesis B) — e.g. a dedicated store, not the eMMC env.
      - Not done: `fastboot getvar unlocked`/`get_unlock_ability`; and the latent `avb_verify.c` `AVB_ORANGE`
        fall-through to `AVB_RED` (missing `break`) in `avb_set_state` is still there (cosmetic — ORANGE still sets its
        cmdline before falling through).
   4. RPMB rollback protection (**irreversible**: programs the eMMC RPMB key once): expose `mmcblk0rpmb`, OP-TEE
      `CFG_RPMB_FS=y` with a derived key. Decide first whether the eMMC stays in use.
   5. Attestation: without Google RKP provisioning only a self-signed chain is possible (limited value).
4. ~~U-Boot USB3/PCIe PHY fix~~ (`bd205d88d25`, `68e5d22a4e8`) — confirmed in practice (2026-09-30): the NVMe was
   provisioned and flashed through U-Boot fastboot (incl. `oem format`, `7428383a2ba`) and has booted from it since —
   the exact path (`fastboot usb 0` killing the PCIe link) the fix addresses.

### C. Car features — verify on hardware
1. **ACC-line suspend-to-RAM** 🚗 — VHAL implementation (vehicle_interfaces `1ba64cf`) + kernel wakeup-source DTS;
   never tested (needs the Pico / ACC line, or the power button as stand-in).
2. **OpenHeadunit** (USB Android Auto picker, `packages/apps/OpenHeadunit`) 🚗 — wired into the build but untested;
   currently not installed on the board.
3. **Wireless Android Auto** 🚗 — live test with the phone as P2P group owner (both BoardConfig fixes are in).
4. **Rear view camera with the real grabber** 🚗 — 2026-09-30, MS210x grabber attached, no camera on it: camera 100
   opens, Camera2 streams 720×480@30 (381 frames, two buffer-request timeouts at start only), black image as expected,
   clean close. Settings panel fixed (RearViewCamera `1dd9592`, bind-mount verified, needs OTA): back button over the
   image, back arrow in the panel header, list settings as tap-to-apply pick lists (the car UI list page only saved on
   Back, and the panel's back handler swallowed it → choices were lost). Open: a real camera image, and the reverse
   trigger itself: `cmd car_service inject-vhal-event GEAR_SELECTION 2` does NOT start it — GearMonitorService polls
   the VHAL, which reads only the GPIO (`ro.vendor.vehicle.gear.gpio.*` = gpiochip0/51, header pin 32 high = reverse).
5. **Native FM radio (RTL-SDR)** 🚗 — live FM listening test; stereo decode and RDS are TODO.
6. **DAB** 🚗 — app-side "tune to default" built+deployed but the verify tap was never done; physical antenna unplug
   path untested.

### D. Bugs
0. ~~Organic Maps first-launch corruption~~ — root-caused 2026-09-30 to panvk (Vulkan), see A.7.
1. ~~Bluetooth~~ — appears fixed (2026-10-11, user: A2DP stop / call audio / MapClient after reboot OK; wireless AA
   stays under C3). Watch for regressions. History: 2026-09-30 with the Pixel 9 Pro XL: pairing, A2DP sink, AVRCP, HFP, MAP, PBAP and PAN
   (internet via the phone's Bluetooth tethering) all connect — verified via bind-mount + setprop, **needs an OTA**:
   - HFP never connected: RFCOMM collision left the HF client block half-open and every later incoming connection was
     refused. Fixed in the BT fork `8c79330045` (take the block over, drop our own outgoing port).
   - BT process abort on reconnect ("No prior connection request", classic_impl.h): the BCM4359 reports our page
     as failed + the phone's as success; fixed `a10e0318f6` (unmatched success = incoming connection).
   - The head unit also advertised phone-side roles (HFP AG, LE Audio servers, …) → collisions; removed in device
     `1c2f217` (car_product/properties/bluetooth.prop provides the car-side roles).
   - MapClient crash-loop fix `ed6655a2ec`.
2. **DAB choppy audio** 🚗 — RTL-SDR (4 MB/s) starves the 8-ch USB sound card on the shared hub 1-1.4: move the
   dongle to another hub (audio code proven clean).
3. ~~**Video glitching**~~ — SOLVED 2026-10-13: NVMe writes; fixed by `pci=pcie_bus_perf` (§0). History: seen 2026-09-21 under first-boot load (CmaFree ~6 MB of 576 MB during dexopt/Play
   Store) and again 2026-10-12 (user). 2026-10-12 check: no meson-drm/HDMI errors in dmesg, CmaFree 230 of 768 MB,
   no allocation failures (only two `binder_alloc ... no address space`, unrelated). Still needs a symptom
   description/photo to split: sparkles/snow/lines/whole-frame dropouts = HDMI signal (cable/connector/EMI, try
   another cable + ferrite); wrong/stale blocks or one app only (e.g. map) = GPU/driver (cf. panvk OM corruption A.7).
   RAM corruption would also show crashes/reboots — none seen.
   **2026-10-12 later:** new HDMI cable/routing → still twitches. **scrcpy (SurfaceFlinger composition) shows NO
   glitch** → frames are clean, problem is after composition (scanout). Ruled out: cable, late vsync IRQ (pinned
   IRQ 43 `meson` to CPU5 via `/proc/irq/43/smp_affinity` → no change, reverted), OP-TEE memory overlap
   (`/proc/iomem` reserves 0x05000000-0x072fffff = TZDRAM+SHM; CMA at 0xbda5a000+). All layers are CLIENT
   (GPU-composed), only the FB target is scanned out. meson_crtc.c updates the OSD1 canvas address in the vsync IRQ
   (takes effect immediately) and sends the flip event in the same IRQ. Panel = Waveshare 7" HDMI LCD (C) (touch
   WS170120, EDID ADA/0004, one DTD 1024x600@59.85 49.00 MHz, htotal 1312, vtotal 624 → **vblank only 24 lines /
   0.64 ms**); output matches exactly (49.10 MHz PLL). Remaining suspects: FB-target reuse race with only 2 buffers
   (test: triple buffer, in tree), display underflow (DDR bandwidth), panel receiver. Next if triple buffer
   doesn't help: static-screen test (no redraws), another HDMI monitor. First seen 2026-09-21 = day the TF-A+OP-TEE
   FIP went in (BL2/DDR blob unchanged though).
4. **Default app choice ("Always") doesn't stick** 🖥 — reported 2026-10-12: choosing Google Maps or Organic Maps as
   default with "Always" in the resolver is forgotten; the next time the home screen opens (CarLauncher map card) the
   same chooser appears again. **Mechanism found (2026-10-12):** "Always" IS saved (user 10 package-restrictions:
   APP_MAPS → Google Maps, `always="true"`, set = OM MapCardActivity + Google Maps + MapsPlaceholder). But any APP_MAPS
   query whose result is not a subset of that set makes PMS downgrade it in memory to a "last chosen" entry
   (`ComputerEngine.java` ~3474, logs `Result set changed, dropping preferred activity`; debug-resolution then shows
   `Skipping mAlways=false entry` → CarResolverActivity in the map card). Extra candidate: OpenHeadunit/HUR
   `MainActivity` declares MAIN + APP_MAPS + APP_NAVIGATION **without** DEFAULT, so it shows up in every query without
   `MATCH_DEFAULT_ONLY` (e.g. `cmd package resolve-activity` with flags 0 — which also triggered it once during the
   investigation). CarLauncher itself resolves with MATCH_DEFAULT_ONLY; the real-world flags-0 caller is still unknown
   (not in Car SystemUI/Launcher/CarService/Settings source → likely a prebuilt). Disk keeps `always=true`, so a reboot
   restores it until the next such query. Fix options: drop APP_MAPS/APP_NAVIGATION from HUR's filter (repackage
   `vendor/gschuurman/vehicle_interfaces/automotive/openheadunit/OpenHeadunit.apk` or patch the source), and/or find
   the caller: pick "Always", then `logcat | grep "Result set changed"` and match the pid/time against the event log.

5. **Brightness control dead after boot** 🚗 (note 2026-10-12: the backlight chip number moves between boots —
   `pwmchip1/pwm1` one boot, `pwmchip0/pwm1` the next; both scripts look it up by the ffd19000 address) — 2026-10-12: backlight PWM (`/sys/class/pwm/pwmchip1/pwm1`) found
   with period 3666 ns + enable 0 after boot although `init.vehicle.sh` (exit 0 at ~24 s) and the VHAL's `initPwm()`
   both write 30518 / 1; every brightness write (duty > period) is then rejected by the kernel. Reproduced on reboot;
   a display off/on cycle later restored it. Writer of 3666 not found (nothing in our tree). Fix pushed:
   vehicle_interfaces `26e11f0` — `writePwm()` re-runs `initPwm()` when period/enable are wrong. Not on the device
   until the next OTA; verify, and still find the culprit (`cat period` right after boot, then after each step).
6. **App performance / Google Maps laggy** 🖥 — reported 2026-10-12. To do: profile Maps (`dumpsys gfxinfo
   com.google.android.apps.maps framestats`, Perfetto trace with sched/freq/gpu), check CPU governor + big-core
   use, GPU freq (min is pinned 285 MHz in init.vim3.rc), whether Maps runs GL or Vulkan (panvk) and on which
   renderer (`dumpsys SurfaceFlinger`, HWC overlay vs client composition), memory/LMK pressure (4 GB, zram),
   dex2oat state of Maps (`cmd package compile -m speed-profile`), and app density/scaling (CarDisplayCompat 0.7).

7. **SystemUI crash → RescueParty reboot** 🖥 — 2026-10-12: one SystemUI crash in WM Shell
   (`Transitions.onFinish` IndexOutOfBounds -1, under post-boot load while launching an app) → every restart fails
   `KeyguardService` create: `BadTokenException ... another window of type 2040 already exists`
   (`SystemUIOverlayWindowController.attach`): the dead instance's car overlay window is still registered → 5 crashes
   → `reboot,rescueparty`. Any single SystemUI crash becomes a reboot. Look at CarSystemUI overlay window removal on
   process death / WM token cleanup (packages/apps/Car/SystemUI fork). dropbox `system_app_crash` has both traces.
8. **GMS FIDO grabs USB HID devices → touchscreen drops, all activities relaunch** 🖥 — 2026-10-12: when a sign-in
   page offers a passkey, GMS `Fido2FullScreenActivity`/`UsbRequestController` probes every USB device for a security
   key and detaches the kernel HID driver (`usbfs: process … did not claim interface`): WaveShare touchscreen and the
   USB sound card's HID buttons disappear/reappear every ~2.3 s → global config change → every activity relaunches →
   `CarMinuteMaidActivity` (sign-in) crashes "Required value was null". Workaround: disable that activity for user 10.
   Real fix ideas: deny GMS USB host access to HID devices (USB permission/denylist), or make those devices not look
   like FIDO candidates.

### E. Features to implement
1. ~~Bake the CarRadioApp redesign into the image~~ — already done (checked 2026-09-29): repo-managed
   (`gschuurman/packages_apps_Car_Radio` `main` @ 9f792f5, manifest line 12), built into `/system/priv-app/CarRadioApp`
   (on-device APK == build output), installed for driver user 10. Open: DAB reception (see C6/D2).
2. ~~Car audio EQ + balance/fader~~ — DONE 2026-09-29 (audio HAL 80b5a81, device f8be257/b778e6f, vehicle_interfaces
   9d106fc): parameter parser service, 5-band EQ in the HAL, persist.vendor.audio.car.*, Settings → Sound entries.
   Listening test DONE 2026-09-30 in the harness (USB card): EQ audible on a steady tone (a cycling tone sweep was too
   short to judge), balance + fader follow. Tone tool: `Tone.java` in the 2026-09-30 session scratchpad (AudioTrack
   USAGE_MEDIA via `CLASSPATH=/data/local/tmp/tone.dex app_process /system/bin Tone <secs> <Hz>[,<Hz>...]`).
   **Next: graphic EQ UI** like github.com/igogrek/equalizer-apo-ui (user's reference, 2026-09-30): preamp slider +
   15 vertical band sliders at 25/40/63/100/160/250/400/630/1k/1.6k/2.5k/4k/6.3k/10k/16k Hz with the combined
   response curve drawn filled behind them, Reset button. Needs HAL: `PrimaryMixer::kEqBands` 5 → 15 at those
   frequencies (Q ≈ 2.15 for 2/3-octave spacing), a manual `car.eq.preamp` (dB) alongside the auto headroom,
   persist props for the new bands (migrate the 5 old ones or reset). UI: new Equalizer screen in CarAudioTuner
   (touch-sized for 1024×600, curve from `CarEqualizer::responseDb` logic reimplemented in the app).
3. **Radio polish** — stereo/RDS (C5), per-block DAB scan progress in the scan wizard.
4. **Whisper speech recognition in Dicio** 🚗 — built 2026-09-30 for mixed-language commands (Dutch with English
   names; Vosk models are one language each). Dicio fork `gschuurman/dicio-android` `preinstalled-models` @ 3a6a897
   (whisper.cpp submodule + JNI, `WhisperInputDevice` with energy end-of-speech, default when
   `/product/usr/share/dicio/whisper/*.bin` exists), vehicle_interfaces 04ca5de (APK + ggml-base-q5_1, 60 MB).
   ~1.3 s per command on the A311D (greedy, audio_ctx ≥ 384, 64-token cap). Verified via bind-mount up to the
   microphone (none attached). Open: **live test** with a mic — set Dicio's language to Dutch (it follows the system
   language, English on the board), say "Speel Bohemian Rhapsody van Queen"; tune the end-of-speech thresholds in car
   noise if needed. Benchmarks + test tool: `~/android/whisper`, `dicio_whisper_test` (app/src/main/cpp).
5. ~~**Phone GPS into AAOS**~~ — DROPPED 2026-10-14 (user): the next hardware iteration gets a much better GPS module. Was deferred; options A (BT-NMEA → mock provider) / B (2nd NMEA source in the GNSS HAL),
   memory `project_phone_gps_into_aaos`.

6. **Local music player** (wish, 2026-09-30) — play music from the Music folder on the NVMe (plenty of space);
   should show up as a media source in the car media UI (MediaBrowserService), like the radio.

### H. Google Maps / GMS (2026-10-11) — detail in `~/android/lineage23/handoff.md`
1. **Certification — fixed without a build.** GMS certification is per Android user: Driver (user 10) GSF ID
   `4293328587998073264`, user 0 `4567343427325516544`; both registered at google.com/android/uncertified, then
   `adb shell am broadcast --user <u> -a android.server.checkin.CHECKIN` → `uncertified_status=1`. Re-register both
   after a wipe. The Android-15 `gms_spoof_*.prop` route stays rejected (`0a998b8`).
2. **Black map = no location → no tiles.** The u-blox clone has no fix. Google location accuracy consent is
   `network_location_opt_in` in `content://com.google.settings/partner`; GmsCoreAuto 26.18.33 resets it to 0 on every
   location-module init (`LocationModuleInitIntentOperation` → `bpei.k(ctx,false,…)`), and its settings screen crashes
   in the car UI. Workaround until the next GMS restart:
   `adb shell content insert --user 10 --uri content://com.google.settings/partner --bind name:s:network_location_opt_in --bind value:s:1`.
3. **Real blocker: no GMS device key.** The location server answers "Application credential header not valid"
   (`X-Goog-Spatula`, from `IAppCertService`), because `android.googleapis.com/auth/devicekey` (DroidGuard-attested)
   returns an HTML error. Runtime `setenforce 1` didn't help. Suspects: `ro.boot.selinux=permissive`, `ro.secure=0`
   (both changed in the next build), unlocked bootloader (B3), userdebug/test-keys.
   **2026-10-12 build (slot `_b`) did NOT fix it:** enforcing, `ro.secure=1`, `ro.adb.secure=0` (product),
   GAS SKU features (google.software.gas.maps/playstore/components), `ro.com.google.locationfeatures=1`, GMS framework
   RRO (persistentData/integrity/activity recognizer → gms), A15 GAS configs + default grants — devicekey still
   returns HTML ("Parsing Exception", ~80 ms). Remaining suspects: KeyMint attestation chain (AOSP software root in
   our TA, `tee/optee/ta/keymint/src/software/attest.rs`), unlocked/orange bootloader (B3), userdebug/test-keys,
   missing `ro.boot.vbmeta.public_key_digest` / `androidboot.flash.locked` (U-Boot). Cheapest next test: KeyMint
   without attestation keys.
5. **2026-10-12 results.** Device now locked + green (`5e5d3b9cd76`), enforcing, `ro.secure=1`. After reflash +
   account setup Maps draws tiles and routes with live traffic; new GSF IDs user 10 `4555187659033306144`, user 0
   `4468879502998419076`, both `uncertified_status=1` without registering. Device key STILL refused, so network
   location stays dead (consent set → provider enabled, Wi-Fi scans sent, GLS rejects the header). Play Integrity
   (SPIC, sideloaded with `verifier_verify_adb_installs=0`): no `deviceRecognitionVerdict` at all, everything
   UNEVALUATED. Runtime spoof test (resetprop, all partitions → A15 sdk_gcar identity, framework restart, GMS NOT
   cleared): no change. Play attaches a KeyMint key attestation (our OP-TEE root) to each request.
   Mock location works fully in Maps (`cmd location providers add-test-provider gps|network|fused` +
   `set-test-provider-location`; lost on framework restart).
6. **Build-time spoof test (2026-10-12, uncommitted):** `gcar_identity.mk` (included last by lineage_vim3_nvme.mk,
   flag `VIM3_GCAR_IDENTITY` read by device.mk) + `gcar_identity.prop` (BoardConfig, `PRODUCT_BRAND=google`) make
   every partition report the Google car image identity (values extracted from its partitions; SDK 36 / release 16 /
   patch kept real — KeyMint rollback otherwise). Verified on the generated build.props, no Khadas leaks. Plan: OTA →
   clear GMS/GSF/Play Store data (users 0+10) → reboot → test devicekey + Play Integrity. If it fails, the
   attestation chain is the wall; Magisk-in-init_boot + PIF can at best reach basic integrity (no leaked keyboxes).
7. **Build-time spoof RESULT (2026-10-12): no effect.** Spoofed build on slot `_b`, verified on-device (no Khadas
   leaks), `pm clear` GMS/GSF/Play (users 0+10) + reboot, later full `fastboot oem format`: devicekey still refused
   (same Parsing Exception), Play Integrity still no deviceRecognitionVerdict. User 10 kept GSF ID
   `4555187659033306144` across the pm clear. Conclusion: build identity is not the blocker → KeyMint attestation
   chain (own OP-TEE root). Magisk+PIF spoofs the same values → not expected to help. And the spoof BROKE the QR
   sign-in (H8) → spoof removed from the product (files kept).
8. **QR ("sign in with your phone") sign-in** — worked with the real identity on builds WITHOUT CompanionDevice
   (that APK was never in gapps_auto, only its googlecarui RRO); with the emulator identity there was no QR → the
   spoofed identity is what hid it (server-side choice). GMS also logs `SecondDeviceSignInUrlFeature: Connector could
   not connect` (no service for `com.google.android.connecteddevice.api.BIND_FEATURE_COORDINATOR_FG` = Google
   CompanionDevice, product/priv-app/CompanionDevice in the A15 car image); that is NOT what hides the QR.
   adb-installing CompanionDevice made the feature connect but brought no QR on the spoofed build. Expect the QR back
   with the real identity; shipping CompanionDevice is optional (phone companion features), not required for QR.
9. Follow-ups: persist the consent at boot once the key works; decide Google Maps vs Organic Maps as default nav
   (`gas_maps_playstore` makes Maps the default); Google keyboard gets SERVICE_INVALID (not investigated).
10. **2026-10-13 status.** Consent persistence DONE + verified on HW: `NlpConsentKeeper` (device/khadas/vim3/apps,
    system uid, persistent) rewrites `network_location_opt_in=1` ~2 s after GMS resets it (tested: force-stop GMS +
    phenotype COMMITTED → 0 → 1, stable). Keyboard SERVICE_INVALID did not reproduce on the fresh build.
    **LocationAccuracyNonwearableActivity still crashes** even with `com.android.oem.tokens`
    (oem_token_shared_lib_vendor, now linked into GMS + SystemUI). Real error = "Failed to resolve attribute"
    for TextView textColor `?attr/common_automotive_color_on_surface_variant` → `?attr/oemColorOnSurfaceVariant`
    (unset in the theme GMS picks in code); the `0x7f06004a` NotFoundException is a red herring thrown by
    `Resources.Theme.toString()` while building that error message. GMS's `TokenInstaller` lifecycle callback only
    applies tokens if the theme has `oemTokenOverrideEnabled=true` (only `OemTokensBase` sets it). Google's
    `demo-token-rro-vendor.apk` (oem.brand.model.rro) is an EMPTY overlay — not the missing piece. Next: find which
    theme the activity sets in code and where Google's image gets oemTokenOverrideEnabled/oem* attrs (phenotype flag?
    car framework theme?). Low priority — consent is persisted without this screen.

### F. Housekeeping
1. ~~Commit this handoff~~, ~~kernel `tmp_pack_*` cleanup~~ — both done.

### G. Next build
1. ~~OTA with the 2026-09-30 fixes~~ — DONE: installed to slot `_b` and verified (gralloc leak gone: 36 MB dma-buf
   after 10 app switches, CMA 200 MB free; CarRadioApp + Dicio/Whisper from the image). Slot `_a` = previous build.
2. **Next build (planned 2026-10-12, uncommitted)** — `brunch vim3_nvme`, OTA via update_engine:
   - etnaviv sysfs label (`sepolicy/genfs_contexts`, fcb19af, committed).
   - SELinux fixes from B2 + **boot enforcing** (`TARGET_SELINUX_ENFORCE := true`).
   - `developer.mk`: `ro.secure=0` removed; root comes from `service.adb.root=1` (adbd is compiled debuggable on
     userdebug). If `adb shell id` isn't uid 0 after boot, roll back / restore `ro.secure=0`.
   - GAS SKU `gas_maps_playstore` (was `gas_playstore`) + `vendor/google/gapps_auto/gapps-core.mk`: MapsCarPrebuilt
     (priv-app) + its privapp perms, GoogleTemplatesHost + car-UI RRO, `gas_maps_playstore_overlay` instead of the
     gas_playstore + car_launcher overlays.
   - **Installed 2026-10-12 on slot `_a`: adb was off after boot.** With enforcing, init drops `vendor/build.prop`
     props that `vendor_init` may not set, so `ro.adb.secure=0`, `persist.sys.usb.config=adb`, `service.adb.root=1`
     and the tcp port were lost (permissive had hidden this). Also: Lineage's common.mk sets `ro.adb.secure=1` in
     system_ext and `ro.debuggable=0` on userdebug (adbd still allows `adb root` via compiled-in ANDROID_DEBUGGABLE).
     Fixed in tree: `developer.mk` uses `PRODUCT_PRODUCT_PROPERTIES` (product loads last, init context) → needs a
     rebuild. 17 vendor props were dropped in total (`logcat | grep "Do not have permissions to set"`): besides the
     adb ones also `persist.sys.timezone`, `persist.sys.powerstats.enabled` (developer.mk), `android.car.drawer.unlimited`,
     `android.car.hvac.demo`, `com.android.car.radio.demo[.dual]` (car.mk), `audio.usb.enabled`,
     `persist.audio.car_audio_service.enabled` (hal/audio/audio_properties.mk), `persist.wm.debug.predictive_back[_anim]`,
     `ro.product.device` (device.mk), `ro.surface_flinger.max_graphics_buffers` (hal/graphics/device_vendor.mk),
     `service.sf.prime_shader_cache` (source not found yet), `wifi.supplicant_scan_interval`
     (hal/connectivity/device_vendor.mk) → move to system/product props (or add vendor property_contexts where the
     prop really is vendor-owned). Only developer.mk is fixed so far.
   - USB adb on this board only comes up via init (`init.usb.rc:109` copies `persist.sys.usb.config` →
     `sys.usb.config` at boot; vendor rc then sets role `device`). The gadget HAL
     (hardware/amlogic/yukawa/usb/aidl) is a stub that never answers for ADB → toggling USB debugging in Settings
     does nothing ("Set functions timed out! no reply from usb hal"). Runtime recovery: wireless debugging →
     `adb root` → `setprop sys.usb.config adb`, then add the host key to `/data/misc/adb/adb_keys`.
   - Results on slot `_a`: Enforcing, `ro.secure=1`, SKU `gas_maps_playstore`, 0 avc denials so far (auditd works; no
     peripherals exercised yet). **GMS device key still fails** (`AppCertManager Exception while requesting key`).
     Device got IP 192.168.1.172 this boot.
   - OpenHeadunit (HUR) removed from `car.mk` PRODUCT_PACKAGES for now (D4 cause; module kept). Wireless/USB
     Android Auto (C2/C3) needs it back later.
   - After boot check: root, `getenforce`, new denials (sweep), `ro.secure`=1, `ro.boot.hardware.sku`, GMS device key
     (`logcat | grep -E "DeviceKeyStore|AppCertManager|Storing device key"`), then H2 workaround + Maps tiles.

---

## 3. Reference — how to work on this board

### Build
- bash only (zsh breaks envsetup): `bash -c 'source build/envsetup.sh; lunch lineage_vim3_nvme-bp4a-userdebug; m <target>'`.
  Full: `brunch vim3_nvme`. Release token `bp4a` is required; don't use trunk_staging (Baklava apks don't scan).
- `brunch vim3_nvme` builds the kernel (`kernel/khadas/vim3`, config fragment `kernel/khadas/vim3_overlay/vim3_extra.fragment`)
  and both FIPs (`vendor/khadas/vim3/bootloader/Android.mk`: `u-boot_kvim3_ab.bin` stock BL31, `u-boot_kvim3_ab_optee.bin`
  TF-A + OP-TEE = the one flashed). Uncommitted U-Boot edits don't trigger a rebuild (depends on .git refs).
- Targeted image rebuilds: `m bootimage vendorbootimage initbootimage dtboimage superimage vbmetaimage` (never
  `vendorbootimage vbmetaimage` alone: stale super vs new vbmeta breaks AVB).
- OTA: `m otapackage` → `out/target/product/vim3/lineage_vim3_nvme-ota.zip` (~9 min).

### Install
- **OTA over USB (normal path):** `unzip -o payload.bin payload_properties.txt` into `~/android/ota-mesa26`, run
  `python3 rangeserver.py 8765` there as a real background process, `adb reverse tcp:8765 tcp:8765` (lost on every
  reboot), push `payload_properties.txt` to `/data/local/tmp/pp.txt`, then
  `adb shell 'update_engine_client --update --follow --payload=http://127.0.0.1:8765/payload.bin --headers="$(cat /data/local/tmp/pp.txt)"'`
  (~3 min, writes the inactive slot), `adb reboot`. A reboot shows `sys.boot.reason=reboot,ota` — not a crash.
- **fastboot:** `device/khadas/vim3/flash.sh` (images, keeps data) / `--clean` (= `fastboot oem format` only; never
  erase/format partitions by hand; switching KeyMint implementation needs `--clean`).
- **Bootloader:** not in the OTA or flash.sh. RAM-boot every new FIP first (maskrom: Function key 3× within 2 s,
  through a USB-2.0 hub; `~/.local/bin/boot-g12.py <fip>`), then `fastboot flash bootloader
  out/target/product/vim3/u-boot_kvim3_ab_optee.bin`. Raw `mmc write`: block count = ceil(size/512) of the actual
  file, read back + `crc32`. Never `CONFIG_BOOTDELAY=0`. After U-Boot `ums` always `reset`.
- Slots: U-Boot fastboot's current-slot/set_active are unreliable — use `ro.boot.slot_suffix` + `bootctl`.
- After every boot: `adb shell input keyevent 223` (screen off, burn-in).
- Never `adb remount` / `disable-verity` (marks the slot unbootable). Test changes with bind-mounts + `stop`/`start`.
- Never restart the VHAL live (SystemUI crash loop); reboot instead. Don't `pkill` SystemUI (carwatchdog reboot).
- After a clean flash, re-push Organic Maps data (`~/android/om-world` → `/data/media/10/Android/data/app.organicmaps/files/260714`, owner = app uid).
- Serial console: Bus Pirate 5 on `/dev/ttyACM0` (UART mode), `screen /dev/ttyACM0 115200`, logs in `~/android/console-logs/`.

### Mesa / GPU loop
- Fast driver loop: edit `vendor/mesa3d-upstream` → copy changed files to `out/target/product/vim3/obj/MESON_MESA3D/<path>`
  → `PATH=~/android/teflon/venv/bin:/usr/bin:/bin ninja -C out/.../MESON_MESA3D/build src/panfrost/vulkan/libvulkan_panfrost.so`
  → `llvm-strip --strip-unneeded` → push to a new name in `/data/local/tmp` → `chcon u:object_r:same_process_hal_file:s0`.
  Check `diff -rq vendor/mesa3d-upstream/src out/.../MESON_MESA3D/src` first.
- Test without touching the system: `~/android/vk12-wip/run-ns.py <tag> <driver.so[@target]|-> <caselist> <outdir>`
  (private mount namespace). Caselists in `~/android/vk12-wip/` (subset14.txt regression, glsubset.txt GLES with
  `--deqp-surface-type=pbuffer --deqp-surface-width=256 --deqp-surface-height=256 --deqp-gl-config-name=rgba8888d24s8ms0`,
  draw.txt, recon.txt, subgroups.txt, mr.txt), full mustpass in `~/android/vk-cts-full/`. Always also
  `dmesg | grep -i "sched timeout\|fault\|INVALID_ENC"` (job faults are silent in CTS).
- Prebuilts: `VIM3_MESA_FROM_SOURCE=true m libgallium_dri libEGL_mesa libGLESv1_CM_mesa libGLESv2_mesa libgbm_mesa dri_gbm vulkan.panfrost`,
  then strip/copy per `vendor/khadas/vim3/gpu/mesa/README.md`. The build wipes and re-copies MESON_MESA3D/src at
  start — don't edit Mesa while it runs. Never flash a build made with the switch on.
- Upstream main device build: `~/android/mesa-mr-build` (host tools `~/android/mesa-mr-host-tools`).
- Profiles: `cmd gpu vkprofiles` runs in the GPU service — bind-mount the driver globally, `stop gpu; start gpu`,
  query, `umount -l`, restart gpu.
- Lessons: flush JM batches between a value and its availability flag; `suppress_prefetch` on jobs patched by other
  jobs; never load from address 0 in a shader; panvk meta passes replace the render state; JM dispatches can't be 0
  workgroups (size-1 fields).

### Dicio (prebuilt APK from our fork)
- `~/android/dicio-src` (branch `preinstalled-models`, submodules!): `JAVA_HOME=prebuilts/jdk/jdk21/linux-x86
  ANDROID_HOME=~/android/sdk ./gradlew assembleRelease -Porg.gradle.java.installations.paths=~/android/jdk17`
  (a subproject needs a JDK 17 toolchain), copy `app/build/outputs/apk/release/app-release-unsigned.apk` to
  `vendor/gschuurman/vehicle_interfaces/automotive/dicio/Dicio.apk`, `m Dicio` (signs + stores native libs
  uncompressed; output `system/product/app/Dicio/Dicio.apk`). Test: bind-mount it over `/product/app/Dicio/Dicio.apk`
  (`umount -l` first if already mounted) + `stop; start`.

### Kernel
- New kernel modules don't load into the running kernel (vermagic has the git SHA) → test via OTA.
- GKI update: `git rebase --onto android16-6.12.<N>_r00 $(cat .gki-fork-base) lineage-23.0`, bump `.gki-fork-base`.
- 6.18 move assessed and deferred (android17-6.18 panfrost is only uapi 1.4): memory `project_kernel_618_assessment`.

### OP-TEE / KeyMint
- TA sources: KeyMint `tee/optee/ta/keymint` (pinned) + overlays in `vendor/khadas/vim3/optee/keymint`; gatekeeper
  `vendor/khadas/vim3/optee/gatekeeper`. REE FS at `/metadata/vendor/tee`. TA `dev` self-test is opt-in
  (`VIM3_KEYMINT_TA_DEV=true`) — it deletes the production secure-deletion secret.
- OP-TEE uses dynamic SHM only (the static pool at 0x05000000 lies in a BL2-secured range → SError).
- Checks: `ls -l /dev/tee0`, `logcat -s keymint-hal-optee`, `keymint_aidl_test`.

### Reverse engineering GMS / APKs
- REA (github.com/morluto/rea) CLI, local install: `~/.local/bin/rea` (Node 24 in `~/.local/opt/node`, JDK
  `prebuilts/jdk/jdk21/linux-x86`, JADX bridge `~/.local/opt/rea/jadx-headless-mcp-0.7.1-all.jar`). Obfuscated classes
  are `defpackage.<name>`: `rea inspect-android-method <apk> defpackage.bpei k --json`, `trace-android-references`,
  `search-android-classes`. Huge methods JADX can't decompile → `out/host/linux-x86/bin/dexdump -d classesN.dex`.
- GMS APK: `adb pull /system/product/priv-app/com_google_android_gms/com_google_android_gms.apk`.

### Gotchas
- zsh: no word-splitting of `$var`, no `declare -A` → use bash for scripts. Never `pkill -f` a pattern that matches
  your own command line.
- Gitiles returns 503 for file fetches; use a `--filter=blob:none --sparse` clone.
- Mesa worktrees must live outside the Android tree (Soong picks up Android.bp in meson subprojects).
