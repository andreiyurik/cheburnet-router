#!/bin/sh
set -u

PACKAGES="xray-core hev-socks5-tunnel kmod-tun"
FEED="${XRAY_FEED:-https://downloads.openwrt.org/}"
OVERLAY="${XRAY_OVERLAY:-/overlay}"
RETRIES="${XRAY_RETRIES:-3}"
PAUSE="${XRAY_PAUSE:-3}"
INITD="${INITD_DIR:-/etc/init.d}"
PACKED_KB=20480
PLAIN_KB=43008
MIN_RAM_KB=200000

ready() {
	command -v xray >/dev/null 2>&1 && command -v hev-socks5-tunnel >/dev/null 2>&1
}

fail() {
	echo "component:$1"
	exit 1
}

memory_kb() {
	awk '/^MemTotal:/{print $2}' "${XRAY_MEMINFO:-/proc/meminfo}"
}

needed_kb() {
	case "$(awk -v dir="$OVERLAY" '$2 == dir {print $3}' "${XRAY_MOUNTS:-/proc/mounts}" | tail -1)" in
		ubifs|jffs2) echo "$PACKED_KB" ;;
		*) echo "$PLAIN_KB" ;;
	esac
}

free_kb() {
	{ df -k "$OVERLAY" 2>/dev/null || df -k /; } | tail -1 | awk '{print $(NF-2)}'
}

stop_stock_services() {
	for name in xray hev-socks5-tunnel; do
		[ -x "$INITD/$name" ] || continue
		"$INITD/$name" stop >/dev/null 2>&1
		"$INITD/$name" disable >/dev/null 2>&1
	done
}

fits() {
	[ "$(memory_kb)" -ge "$MIN_RAM_KB" ] || fail ram
	[ "$(free_kb)" -ge "$(needed_kb)" ] || fail space
}

[ "${1:-}" != "--ready" ] || { ready; exit $?; }
if [ "${1:-}" = "--fits" ]; then
	ready || fits
	exit 0
fi
[ "${1:-}" != "--online" ] || { curl -s -m 8 -o /dev/null "$FEED"; exit $?; }

if ! ready; then
	fits
	attempt=1
	while [ "$attempt" -le "$RETRIES" ]; do
		apk update 2>&1
		# shellcheck disable=SC2086
		apk add $PACKAGES 2>&1 && break
		attempt=$((attempt + 1))
		[ "$attempt" -gt "$RETRIES" ] || sleep "$PAUSE"
	done
	ready || fail download
	stop_stock_services
fi
modprobe tun 2>/dev/null
echo "Компонент Xray готов."
