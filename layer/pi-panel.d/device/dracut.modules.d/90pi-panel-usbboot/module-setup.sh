#!/bin/bash
# pi-panel-usbboot: by-slot links when booted from USB (see usb-bootdev).
# rpi-bootdev (upstream's storage-binder) installs od, which usb-bootdev uses.
check() { return 0; }
depends() { echo "udev-rules rpi-bootdev"; }
install() {
   inst_script /usr/libexec/pi-panel/usb-bootdev
   inst_rules /usr/lib/udev/rules.d/99-rpi-03-pi-panel-usbboot.rules
}
