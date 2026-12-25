#!/bin/bash
set -e -u -o pipefail
. "$(dirname "$0")/lib.sh"

vm_lib_init
vm_prepare_image
LAB_DISK="$WORK/lab.img"
rm -f "$LAB_DISK"; truncate -s 128M "$LAB_DISK"; mkfs.ext4 -q "$LAB_DISK"
vm_qemu_args -drive "file=$LAB_DISK,format=raw,if=virtio" -netdev "user,id=net1,net=10.0.3.0/24" -device virtio-net,netdev=net1
vm_start
vm_boot_and_setup
vm_check_dns
vm_ssh "cp /root/.ssh/authorized_keys /etc/dropbear/authorized_keys; chmod 600 /etc/dropbear/authorized_keys"

apk_try "apk update" || { echo "✗ apk update"; exit 1; }
apk_try "apk add ucode ucode-mod-fs ucode-mod-uci ucode-mod-ubus rpcd rpcd-mod-file nftables ip-full https-dns-proxy uhttpd uhttpd-mod-ubus dnsmasq-full kmod-veth libustream-mbedtls ca-bundle curl" \
    || { echo "✗ не встали зависимости пакета"; exit 1; }

vm_awg_prepare || exit 1
for attempt in 1 2 3; do
    vm_ssh "PATH=/tmp/awgbin:\$PATH sh /tmp/awg-install.sh -n -e > /tmp/awg-install.log 2>&1 || true"
    if vm_ssh "modprobe amneziawg 2>/dev/null; lsmod | grep -q '^amneziawg'"; then break; fi
    [ "$attempt" = 3 ] && { echo "✗ модуль amneziawg не встал"; exit 1; }
done

echo "→ Сервер VLESS+Reality — отдельная копия Xray, на роутере компонента ещё нет"
apk_try "apk add xray-core" || { echo "✗ xray-core не скачался"; exit 1; }
vm_ssh "mkdir -p /mnt/lab; mount /dev/vdb /mnt/lab && cp /usr/bin/xray /mnt/lab/reality-srv; apk del xray-core >/dev/null 2>&1; rm -rf /etc/xray; ! command -v xray" \
    || { echo "✗ стенд: компонент остался на роутере"; exit 1; }

vm_ssh "mkdir -p /usr/share/cheburnet /etc/cheburnet /tmp/cheburnet /usr/libexec/rpcd /usr/share/rpcd/acl.d"
tar -C "$REPO_ROOT" --exclude='engine/*/tests' --exclude='engine/*/*/tests' --exclude='*README.md' \
    -cf - engine | vm_ssh "tar -C /usr/share/cheburnet -xf -"
vm_scp "$REPO_ROOT/package/cheburnet/files/rpcd-cheburnet.sh" /usr/libexec/rpcd/cheburnet
vm_scp "$REPO_ROOT/package/cheburnet/files/cheburnet-xray.init" /etc/init.d/cheburnet-xray
vm_scp "$REPO_ROOT/engine/ubus/rpcd-acl.json" /usr/share/rpcd/acl.d/cheburnet.json
vm_scp "$REPO_ROOT/tests/qemu/vless-world.init" /etc/init.d/world
vm_scp "$REPO_ROOT/tests/qemu/vless-guest.sh" /root/vless-guest.sh
vm_ssh "chmod +x /usr/libexec/rpcd/cheburnet /etc/init.d/cheburnet-xray /etc/init.d/world"
vm_start_firewall
vm_ssh "sh /root/vless-guest.sh prepare; sync; reboot" || true
sleep 8
vm_wait_ssh 90 || { echo "✗ ssh не вернулся"; exit 1; }

vm_ssh "sh /root/vless-guest.sh main"

reboot_and_wait() {
    echo "→ $1"
    vm_ssh "sync; reboot" || true
    sleep 8
    vm_wait_ssh 90 || { echo "✗ ssh не вернулся после перезагрузки"; exit 1; }
}
reboot_and_wait "Перезагрузка поверх работающего VLESS"
vm_ssh "sh /root/vless-guest.sh after"
reboot_and_wait "Перезагрузка после сброса"
vm_ssh "sh /root/vless-guest.sh clean"
echo "✓ T3p pass"
