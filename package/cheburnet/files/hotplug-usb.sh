#!/bin/sh
[ "$ACTION" = "add" ] || exit 0
[ -e "/sys/class/net/$INTERFACE/device/driver" ] || exit 0
ucode -R /usr/share/cheburnet/engine/steps/uplink/apply.uc usb "$INTERFACE" >/dev/null 2>&1
exit 0
