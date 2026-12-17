# =============================================================================
# Vehicle hardware integration — VHAL, GPIO, backlight, power policy
# =============================================================================

# Custom Schuurman VHAL service, mcutool to inspect the peripheral board MCU and mcu_flash to
# install its firmware over BOOTSEL (both adb root)
PRODUCT_PACKAGES += \
    android.hardware.automotive.vehicle@schuurman-service \
    mcutool \
    mcu_flash

# Head Unit Debug: live peripheral board (MCU) and GNSS status on the head unit
PRODUCT_PACKAGES += \
    HeadUnitDebug

# Car Status: engine dashboard (MEMS 1.9 over the K-line module) and the always-on overheat /
# coolant-loss alarm (persistent priv-app)
PRODUCT_PACKAGES += \
    CarStatus

# Home screen settings in Car Settings: maps left/right (Display) and hide apps (Apps).
# Also drops the AOSP DisplayCompat test apps (overrides).
PRODUCT_PACKAGES += \
    CarHomeSettings

# Handbrake wire on ISO A2: auto (use it once seen engaged, else GNSS speed) | wired | gnss
PRODUCT_VENDOR_PROPERTIES += \
    persist.vendor.vehicle.handbrake=auto

# Light sensor: the BH1750 on the peripheral board is a real TYPE_LIGHT sensor (sensors HAL
# ISensors/default, lux from the VHAL vendor property MCU_PROP_LUX). Android's own adaptive
# brightness (overlay config_autoBrightnessLevels) and its Settings switch drive the backlight; the
# VHAL has no brightness logic of its own any more.
PRODUCT_PACKAGES += \
    android.hardware.sensors-service.vim3
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.sensor.light.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.light.xml

# The GPIO and PWM settings below are for the old perfboard setup. With the rev 0.6 peripheral
# board the MCU drives the backlight and reads reverse; the VHAL no longer uses them.
# GPIO bus shared by vehicle controls
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.vehicle.gpio.chip=gpiochip0

# Backlight enable: GPIOA_4 (physical pin 33, SoC offset 53)
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.vehicle.backlight.enable.gpio.chip=gpiochip0 \
    ro.vendor.vehicle.backlight.enable.gpio.offset=53

# Reverse gear input: GPIOA_2 (physical pin 32, SoC offset 51)
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.vehicle.gear.gpio.chip=gpiochip0 \
    ro.vendor.vehicle.gear.gpio.offset=51

# PWM backlight — 32.768 kHz (30518 ns period)
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.vehicle.pwm.period_ns=30518 \
    ro.vendor.vehicle.pwm.force_write_period=false

# HDMI output connector used for DPMS-based display power
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.vehicle.display.dpms_path=/sys/class/drm/card1-HDMI-A-1/dpms

# Automotive power policy
PRODUCT_COPY_FILES += \
    device/khadas/vim3/power_policy.xml:$(TARGET_COPY_OUT_VENDOR)/etc/automotive/power_policy.xml

PRODUCT_SYSTEM_PROPERTIES += \
    ro.car.powerpolicy.group_id=default_group

# Car UX restrictions
PRODUCT_COPY_FILES += \
    device/khadas/vim3/car_ux_restrictions_config.xml:$(TARGET_COPY_OUT_VENDOR)/etc/car_ux_restrictions_config.xml

# Screen-off service (turns off display via DPMS when car is parked)
PRODUCT_PACKAGES += \
    ScreenOffService \
    Vim3PowerFrameworkOverlay \
    Vim3BluetoothOverlay \
    Vim3CarServiceOverlay

# First-boot setup: LineageOS SetupWizard with its Automotive flow (res/raw-car). vendor/lineage's
# common.mk only ships it on non-automotive products, so add it here; HOME while unprovisioned.
PRODUCT_PACKAGES += \
    LineageSetupWizard

# Volume control receiver (up / down / mute buttons in the system bar)
PRODUCT_PACKAGES += \
    VolumeControl

# Switches the driver's phone to USB tethering when plugged in, via the phone's adb over the cable
# (vehicle_interfaces automotive/phonetether). Needs USB debugging + one-time "Always allow".
PRODUCT_PACKAGES += \
    PhoneTether

# Local music player (car media source for the Music folder, import from USB). Replaces LocalMediaPlayer.
PRODUCT_PACKAGES += \
    CarMusic
