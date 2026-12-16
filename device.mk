TARGET_VIM3 := true
TARGET_DEV_BOARD := vim3

# =============================================================================
# Core product setup
# =============================================================================

$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)

ifndef TARGET_KERNEL_USE
TARGET_KERNEL_USE := 6.12
endif

# =============================================================================
# Feature areas
# =============================================================================

$(call inherit-product, device/khadas/vim3/vehicle.mk)
$(call inherit-product, device/khadas/vim3/wireless.mk)
$(call inherit-product, device/khadas/vim3/gnss.mk)
$(call inherit-product, device/khadas/vim3/telephony.mk)
$(call inherit-product, device/khadas/vim3/developer.mk)

# =============================================================================
# Vendor binary packages (WiFi/BT firmware, GPU, video, bootloader)
# =============================================================================

include device/khadas/vim3/vendor-package-ver.mk
$(call inherit-product-if-exists, $(VENDOR_VIM3_PATH)/vendor.mk)

# =============================================================================
# Soong namespaces
# =============================================================================

PRODUCT_SOONG_NAMESPACES += device/khadas/vim3
PRODUCT_SOONG_NAMESPACES += hardware/amlogic/yukawa

PRODUCT_ART_TARGET_INCLUDE_DEBUG_BUILD := false
PRODUCT_MINIMIZE_JAVA_DEBUG_INFO := true

# =============================================================================
# Platform runtime and feature base
# =============================================================================

$(call inherit-product, $(SRC_TARGET_DIR)/product/updatable_apex.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/emulated_storage.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/virtual_ab_ota/android_t_baseline.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/generic_ramdisk.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/developer_gsi_keys.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base.mk)
# car.mk adds android.car.builtin/android.car to PRODUCT_BOOT_JARS. A17 dex2oat needs the ART jars (core-oj)
# FIRST on the boot classpath, and the product config keeps the LAST inherit of a duplicated parent
# (default_art_config.mk comes in again via updatable_apex/full_base above), so car.mk must be inherited after those.
$(call inherit-product, device/khadas/vim3/car.mk)

PRODUCT_VIRTUAL_AB_COMPRESSION_METHOD := lz4
PRODUCT_RUNTIMES := runtime_libart_default
OVERRIDE_PRODUCT_COMPRESSED_APEX := false
PRODUCT_SYSTEM_SERVER_COMPILER_FILTER := speed-profile

# =============================================================================
# Product identity
# =============================================================================

PRODUCT_IS_AUTOMOTIVE := true
PRODUCT_CHARACTERISTICS := automotive
PRODUCT_DISPLAY_DENSITY := 100
PRODUCT_INIT_BOOT_IMAGE_HEADER_VERSION := 4

PRODUCT_MODEL := AAOS on VIM3
PRODUCT_BRAND := Khadas
PRODUCT_MANUFACTURER := KHADAS
# gcar_identity.mk sets its own; a product list keeps the first definition of a key, so skip ours there.
ifneq ($(VIM3_GCAR_IDENTITY),true)
PRODUCT_VENDOR_PROPERTIES += \
    ro.soc.manufacturer=KHADAS \
    ro.soc.model=VIM3
endif

VENDOR_SECURITY_PATCH = $(PLATFORM_SECURITY_PATCH)
# Boot image patch level; KeyMint's HAL reports it in the attestation root of trust (else it falls back to
# the OS patch level).
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.boot_security_patch=$(PLATFORM_SECURITY_PATCH)
BOOT_SECURITY_PATCH = $(PLATFORM_SECURITY_PATCH)
PRODUCT_SHIPPING_API_LEVEL := 36
PRODUCT_PRODUCT_VNDK_VERSION := current

TARGET_NO_TELEPHONY := true

# =============================================================================
# AB / OTA
# =============================================================================

PRODUCT_PACKAGES += \
    otapreopt_script \
    cppreopts.sh \
    update_engine \
    update_engine_sideload \
    update_verifier \
    sg_write_buffer \
    f2fs_io \
    check_f2fs \
    checkpoint_gc

PRODUCT_PACKAGES_DEBUG += \
    bootctl \
    update_engine_client \
    apply_ota

PRODUCT_PACKAGES += \
    com.android.hardware.boot \
    android.hardware.boot-service.default_recovery

PRODUCT_BUILD_SUPER_PARTITION := true
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_USE_DYNAMIC_PARTITION_SIZE := true

PRODUCT_PACKAGES += \
    android.hardware.fastboot@1.1 \
    android.hardware.fastboot@1.1-impl-mock \
    fastbootd

PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.software.verified_boot.xml:system/etc/permissions/android.software.verified_boot.xml

# =============================================================================
# fstab
# =============================================================================

# The eMMC and NVMe products share this device tree but not the block device path in the
# fstab (soc/ffe07000.mmc vs soc/fc000000.pcie) -- see build/fstab/Android.bp and the matching
# androidboot.boot_devices / fstab_suffix in BoardConfig.mk.
ifeq ($(TARGET_PRODUCT),lineage_vim3_nvme)
PRODUCT_PACKAGES += \
    fstab.vim3.nvme.avb \
    fstab.vim3.nvme.avb.vendor_ramdisk
else
PRODUCT_PACKAGES += \
    fstab.vim3.mmc.avb \
    fstab.vim3.mmc.avb.vendor_ramdisk
endif

# =============================================================================
# Init scripts and ueventd
# =============================================================================

PRODUCT_COPY_FILES += \
    device/khadas/vim3/init.vim3.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/init.vim3.rc \
    device/khadas/vim3/init.vim3.usb.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/init.vim3.usb.rc \
    device/khadas/vim3/init.vim3.cpuset.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/init.vim3.cpuset.rc \
    device/khadas/vim3/init.recovery.hardware.rc:$(TARGET_COPY_OUT_RECOVERY)/root/init.recovery.vim3.rc \
    device/khadas/vim3/ueventd.rc:$(TARGET_COPY_OUT_VENDOR)/etc/ueventd.rc

# =============================================================================
# Platform permissions
# =============================================================================

PRODUCT_COPY_FILES += \
    device/khadas/vim3/permissions/vim3.xml:/system/etc/sysconfig/vim3.xml

PRODUCT_COPY_FILES += \
    device/khadas/vim3/permissions/android.software.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.xml \
    frameworks/native/data/etc/android.software.cts.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.cts.xml \
    frameworks/native/data/etc/android.software.app_widgets.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.app_widgets.xml \
    frameworks/native/data/etc/android.software.backup.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.backup.xml \
    frameworks/native/data/etc/android.software.voice_recognizers.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.voice_recognizers.xml \
    frameworks/native/data/etc/android.hardware.ethernet.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.ethernet.xml \
    frameworks/native/data/etc/android.software.device_admin.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.device_admin.xml \
    frameworks/native/data/etc/android.software.secure_lock_screen.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.secure_lock_screen.xml \
    frameworks/native/data/etc/android.software.activities_on_secondary_displays.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.activities_on_secondary_displays.xml \
    frameworks/native/data/etc/android.software.companion_device_setup.xml:$(TARGET_COPY_OUT_SYSTEM)/etc/permissions/android.software.companion_device_setup.xml

# Features the hardware has but the image didn't declare (compared with Google's car image): GNSS HAL, BT LE,
# Vulkan compute, and background audio while driving (implemented by our Car SystemUI). Not declared on
# purpose: vulkan.deqp.level (claims a passed dEQP level) and car display_compatibility.safe_app_area (needs
# framework support we don't have).
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.location.gps.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.location.gps.xml \
    frameworks/native/data/etc/android.hardware.bluetooth_le.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.bluetooth_le.xml \
    frameworks/native/data/etc/android.hardware.vulkan.compute-0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.compute-0.xml \
    device/khadas/vim3/permissions/com.android.car.background_audio_while_driving.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/com.android.car.background_audio_while_driving.xml

# =============================================================================
# Input keylayout
# =============================================================================

PRODUCT_COPY_FILES += \
    device/khadas/vim3/input/Generic.kl:$(TARGET_COPY_OUT_VENDOR)/usr/keylayout/Generic.kl \
    device/khadas/vim3/input/Vendor_2e8a_Product_ca50.idc:$(TARGET_COPY_OUT_VENDOR)/usr/idc/Vendor_2e8a_Product_ca50.idc

# =============================================================================
# HALs
# =============================================================================

$(call inherit-product, device/khadas/vim3/hal/graphics/device_vendor.mk)
$(call inherit-product, device/khadas/vim3/hal/connectivity/device_vendor.mk)
$(call inherit-product, device/khadas/vim3/hal/camera/camera.mk)
$(call inherit-product, device/khadas/vim3/hal/audio/device_vendor.mk)
$(call inherit-product, device/khadas/vim3/hal/media/device_vendor.mk)
$(call inherit-product, device/khadas/vim3/hal/display/display_wake.mk)
$(call inherit-product, device/khadas/vim3/hal/broadcastradio/device_vendor.mk)

# Thermal HAL
PRODUCT_PACKAGES += \
    com.android.hardware.thermal.rs.generic.v3
PRODUCT_VENDOR_PROPERTIES += \
    vendor.thermal.hardware=g12

# DRM
PRODUCT_PACKAGES += \
    android.hardware.drm@latest-service.clearkey

# PowerHAL: own IPower (device/khadas/vim3/power) that raises the UI threads in
# SystemUI / launcher hint sessions to nice -10 (they otherwise queue behind Maps' renderer);
# AOSP's example PowerStats as a plain vendor binary (it used to share the
# com.android.hardware.power APEX with the example IPower).
PRODUCT_PACKAGES += \
    android.hardware.power-service.vim3 \
    android.hardware.power.stats-service.example

# Adaptive brightness: shorter ambient-light windows (darkening ~4 s -> ~1 s); see the file.
# drm_hwcomposer's port is (DRM device index << 5) | connector index, and the DRM device order
# changes between boots, so the HDMI display is port 0 or port 32: install the file under both.
PRODUCT_COPY_FILES += \
    device/khadas/vim3/displayconfig/display_port_32.xml:$(TARGET_COPY_OUT_VENDOR)/etc/displayconfig/display_port_0.xml \
    device/khadas/vim3/displayconfig/display_port_32.xml:$(TARGET_COPY_OUT_VENDOR)/etc/displayconfig/display_port_32.xml

# HWUI opens a performance hint session per window (UI thread + RenderThread); off by default.
PRODUCT_VENDOR_PROPERTIES += \
    debug.hwui.use_hint_manager=true

# Health HAL (A17: Cuttlefish dropped the com.google.cf.health.storage APEX; use the plain vendor binary)
PRODUCT_PACKAGES += \
    com.google.cf.health \
    android.hardware.health-service.cuttlefish_recovery \
    android.hardware.health.storage-service.default

# Security HALs
# KeyMint: the OP-TEE-backed HAL (vendor/khadas/vim3/optee/keymint) is now the boot-time service --
# vold/keystore2 depend on OP-TEE/tee-supplicant at boot. Switched from the in-process nonsecure
# reference HAL (com.android.hardware.keymint.rust_nonsecure) once the TA was proven loading
# reliably across reboots with real dynamic SHM, a real HW RNG and an efuse-backed HUK. It's
# installed unconditionally by vendor/khadas/vim3/optee/optee.mk, so it isn't listed here.
# Gatekeeper is OP-TEE-backed too (vendor/khadas/vim3/optee/gatekeeper, also installed by optee.mk), so
# lock-screen verification and auth token minting happen in the TEE.
PRODUCT_PACKAGES += \
    com.android.hardware.authsecret

PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.keystore.app_attest_key.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.keystore.app_attest_key.xml

# USB HAL
# Local copy of the BayLibre USB HAL sepolicy. A17 (board API 202604) makes platform sysfs_typec usable
# by vendor policy, so the local sysfs_typec_info type and its genfscon are gone.
BOARD_VENDOR_SEPOLICY_DIRS += device/khadas/vim3/sepolicy-usb

PRODUCT_PACKAGES += \
    com.android.hardware.usb.generic

PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.usb.accessory.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.accessory.xml \
    frameworks/native/data/etc/android.hardware.usb.host.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.host.xml

# =============================================================================
# Virtualization (pKVM — VIM3 has 4 GB RAM)
# =============================================================================

$(call inherit-product, packages/modules/Virtualization/apex/product_packages.mk)

PRODUCT_VENDOR_PROPERTIES += ro.frp.pst=/dev/block/by-name/frp

# =============================================================================
# HDMI
# =============================================================================

PRODUCT_PROPERTY_OVERRIDES += \
    ro.hdmi.device_type=4 \
    persist.sys.hdmi.keep_awake=false

# Product: vendor_init may not set persist.wm.*
PRODUCT_PRODUCT_PROPERTIES += \
    persist.wm.debug.predictive_back=0 \
    persist.wm.debug.predictive_back_anim=0

# =============================================================================
# Ramdisk / first-stage boot packages
# =============================================================================

BOARD_VENDOR_RAMDISK_PACKAGES += \
    snapuserd \
    snapuserd_ramdisk \
    init_first_stage

PRODUCT_PACKAGES += \
    snapuserd \
    snapuserd_ramdisk \
    init_first_stage \
    snapuserd.vendor_ramdisk \
    bootctrl.default

# =============================================================================
# Miscellaneous
# =============================================================================

PRODUCT_COPY_FILES += \
    device/khadas/vim3/flash.sh:$(TARGET_OUT)/flash.sh

PRODUCT_PACKAGE_OVERLAYS += device/khadas/vim3/overlay

# Kernel module blocklist for ueventd/modprobe (see the file). The inline kernel build doesn't install
# one (BOARD_VENDOR_KERNEL_MODULES_BLOCKLIST is only used for prebuilt modules).
PRODUCT_COPY_FILES += \
    device/khadas/vim3/modules.blocklist:$(TARGET_COPY_OUT_VENDOR_DLKM)/lib/modules/modules.blocklist
