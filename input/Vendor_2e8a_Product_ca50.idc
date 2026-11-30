# Built-in input device of the head unit (the HID consumer-control interface of the peripheral MCU).
# It no longer sends keys: since MCU 0.2.11 every button bar key reaches Android as VHAL
# HW_KEY_INPUT (CarInputService). Kept so the interface is never treated as an external keyboard.
device.internal = 1
