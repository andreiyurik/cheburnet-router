#!/bin/bash
set -e -u -o pipefail
. "$(dirname "$0")/lib.sh"

vm_lib_init
vm_prepare_image
vm_start
vm_boot_and_setup
vm_check_dns

apk_try "apk update" || { echo "✗ apk update"; exit 1; }
for pkg in ucode ucode-mod-fs ucode-mod-uci ucode-mod-ubus rpcd rpcd-mod-file rpcd-mod-iwinfo nftables ip-full \
           https-dns-proxy dnsmasq-full kmod-veth iw iwinfo wifi-scripts wpad-basic-mbedtls kmod-mac80211-hwsim; do
    apk_try "apk add $pkg" || { echo "  ✗ не встал $pkg"; exit 1; }
done

vm_awg_prepare || exit 1
for attempt in 1 2 3; do
    vm_ssh "PATH=/tmp/awgbin:\$PATH sh /tmp/awg-install.sh -n -e > /tmp/awg-install.log 2>&1 || true"
    if vm_ssh "modprobe amneziawg 2>/dev/null; lsmod | grep -q '^amneziawg'"; then break; fi
    [ "$attempt" = 3 ] && { echo "✗ модуль amneziawg не встал"; exit 1; }
done

vm_ssh "mkdir -p /usr/share/cheburnet /etc/cheburnet /tmp/cheburnet /usr/libexec/rpcd /usr/share/rpcd/acl.d"
tar -C "$REPO_ROOT" --exclude='engine/*/tests' --exclude='engine/*/*/tests' --exclude='*README.md' \
    -cf - engine | vm_ssh "tar -C /usr/share/cheburnet -xf -"
vm_scp "$REPO_ROOT/package/cheburnet/files/rpcd-cheburnet.sh" /usr/libexec/rpcd/cheburnet
vm_scp "$REPO_ROOT/engine/ubus/rpcd-acl.json" /usr/share/rpcd/acl.d/cheburnet.json
vm_ssh "chmod +x /usr/libexec/rpcd/cheburnet"
vm_start_firewall
vm_ssh "uci set network.lan.defaultroute=0; uci commit network
        echo 'mac80211_hwsim radios=3' > /etc/modules.d/mac80211-hwsim; rm -f /etc/config/wireless
        sync; reboot" || true
sleep 12
vm_wait_ssh 90 || { echo "✗ ssh не вернулся"; exit 1; }
vm_scp "$REPO_ROOT/tests/qemu/uplink-guest.sh" /root/uplink-guest.sh
vm_ssh "sh /root/uplink-guest.sh"
