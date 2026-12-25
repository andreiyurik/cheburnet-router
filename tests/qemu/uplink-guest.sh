#!/bin/sh
ENGINE=/usr/share/cheburnet/engine
fails=0
mkdir -p /tmp/cheburnet
check() {
	title="$1"; shift
	if "$@" >/dev/null 2>&1; then echo "  ✓ $title"; else echo "  ✗ $title"; fails=$((fails + 1)); fi
}
refuse() { ! "$@"; }
within() { n="$1"; shift; while [ "$n" -gt 0 ]; do "$@" >/dev/null 2>&1 && return 0; n=$((n - 1)); sleep 1; done; return 1; }
rpc() { ubus -t 60 call cheburnet "$@"; }
field() { rpc status | jsonfilter -q -e "@.uplink.$1"; }
active_is() { [ "$(field active)" = "$1" ]; }
operation() {
	rpc "$@" > /tmp/op.json || return 1
	[ -z "$(jsonfilter -q -i /tmp/op.json -e '@.error')" ] || { cat /tmp/op.json; return 1; }
	for _ in $(seq 120); do
		rpc install_progress > /tmp/progress.json
		[ "$(jsonfilter -i /tmp/progress.json -e '@.done')" = true ] && break
		sleep 1
	done
	[ "$(jsonfilter -i /tmp/progress.json -e '@.result')" = ok ]
}
reason_is() { [ "$(jsonfilter -q -i /tmp/progress.json -e '@.reason')" = "$1" ]; }
direct_via() { ip -4 route show table 100 | grep -q "default .*dev $1"; }
endpoint_via() { ip -4 route get 198.51.100.1 | grep -q "dev $1"; }
tunnel_answers() { ping -c 1 -W 2 -I awg0 10.8.0.1; }
join_args() { printf '{"ssid":"Cafe Мята","band":"%s","security":"psk2","key":"%s"%s}' "$1" "$2" "${3:-}"; }

world_link() {
	ip link add "$1" type veth peer name "$2" netns "$3"
}
dhcp_server() {
	ip netns exec "$1" dnsmasq -C /dev/null "--interface=$2" --bind-interfaces --port=0 \
		"--dhcp-range=$3.100,$3.150" "--dhcp-option=3,$3.1" "--dhcp-leasefile=/tmp/$1-$2.leases" --user=root "--pid-file=/tmp/$1-$2.pid"
}

echo "→ Мир вокруг роутера: провайдер, соседний Wi-Fi, телефон и VPN-сервер"
for ns in world cafe phone; do ip netns add $ns; ip -n $ns link set lo up; ip netns exec $ns sysctl -qw net.ipv4.ip_forward=1; done
world_link cable0 up0 world
ip -n world addr add 203.0.113.1/24 dev up0; ip -n world link set up0 up; ip link set cable0 up
dhcp_server world up0 203.0.113
subnet=1
for ns in cafe phone; do
	ip -n world link add "to-$ns" type veth peer name out0 netns $ns
	ip -n world addr add "10.99.$subnet.1/30" dev "to-$ns"; ip -n world link set "to-$ns" up
	ip -n $ns addr add "10.99.$subnet.2/30" dev out0; ip -n $ns link set out0 up
	ip -n $ns route add default via "10.99.$subnet.1"
	subnet=$((subnet + 1))
done
ip -n world route add 192.168.50.0/24 via 10.99.1.2
ip -n world route add 172.20.10.0/24 via 10.99.2.2
for address in 198.51.100.1 1.1.1.1; do ip -n world addr add $address/32 dev lo; done

PHY="$(basename "$(ls -d /sys/devices/virtual/mac80211_hwsim/hwsim2/ieee80211/phy*)")"
iw phy "$PHY" set netns name cafe
ip netns exec cafe iw phy "$PHY" interface add cafe0 type managed
printf 'interface=cafe0\ndriver=nl80211\nssid=Cafe Мята\nhw_mode=g\nchannel=6\nwpa=2\nwpa_key_mgmt=WPA-PSK\nrsn_pairwise=CCMP\nwpa_passphrase=cafe pass 1\n' > /tmp/cafe.conf
ip netns exec cafe hostapd -B /tmp/cafe.conf >/dev/null
ip -n cafe addr add 192.168.50.1/24 dev cafe0
dhcp_server cafe cafe0 192.168.50

umask 077
awg genkey > /tmp/server.key; awg genkey > /tmp/client.key
umask 022
ip -n world link add wg type amneziawg
ip -n world addr add 10.8.0.1/24 dev wg
ip netns exec world awg set wg listen-port 51820 private-key /tmp/server.key jc 4 jmin 40 jmax 70 s1 20 s2 30 h1 11 h2 12 h3 13 h4 14 \
	peer "$(awg pubkey < /tmp/client.key)" allowed-ips 10.8.0.2/32
ip -n world link set wg up

cat > /etc/config/wireless <<'S'
config wifi-device 'radio0'
	option type 'mac80211'
	option path 'virtual/mac80211_hwsim/hwsim0'
	option band '2g'
	option channel '1'
	option htmode 'HT20'
	option country 'US'

config wifi-iface 'default_radio0'
	option device 'radio0'
	option network 'lan'
	option mode 'ap'
	option ssid 'Home'
	option encryption 'psk2'
	option key 'homepass1'

config wifi-device 'radio1'
	option type 'mac80211'
	option path 'virtual/mac80211_hwsim/hwsim1'
	option band '5g'
	option channel '36'
	option htmode 'HT20'
	option country 'US'

config wifi-iface 'default_radio1'
	option device 'radio1'
	option network 'lan'
	option mode 'ap'
	option ssid 'Home'
	option encryption 'psk2'
	option key 'homepass1'
S
uci batch <<'S'
set network.wan=interface
set network.wan.proto='dhcp'
set network.wan.device='cable0'
commit network
S
zone="$(uci show firewall | sed -n "s/^firewall\.\([^.]*\)\.name='wan'$/\1/p")"
iw reg set US; wifi down; /etc/init.d/network reload; wifi up; /etc/init.d/firewall reload >/dev/null 2>&1
within 30 sh -c 'ifstatus wan | grep -q 203.0.113.1' || { echo "✗ стенд: кабель не получил адрес"; ifstatus wan; exit 1; }
within 40 sh -c '[ "$(iw dev | grep -c "ssid Home")" = 2 ]' || { echo "✗ стенд: своя раздача не поднялась"; iw dev; logread | tail -30; exit 1; }

echo "→ Туннель поверх кабеля"
cat > /tmp/awg.conf <<S
[Interface]
PrivateKey = $(cat /tmp/client.key)
Address = 10.8.0.2/32
Jc = 4
Jmin = 40
Jmax = 70
S1 = 20
S2 = 30
H1 = 11
H2 = 12
H3 = 13
H4 = 14
[Peer]
PublicKey = $(awg pubkey < /tmp/server.key)
AllowedIPs = 0.0.0.0/0
Endpoint = 198.51.100.1:51820
PersistentKeepalive = 5
S
ucode -R $ENGINE/steps/vpn/apply.uc < /tmp/awg.conf >/dev/null
echo '{"protocol":"awg","routing_opts":{"mode":"home","tunnel_if":"awg0"},"domains":["example.com"]}' > /etc/cheburnet/install.json
ucode -R $ENGINE/install/reapply.uc
check "туннель отвечает" within 30 tunnel_answers
check "сайты напрямую идут кабелем" within 10 direct_via cable0
check "панель называет кабель" active_is cable

echo "→ Поиск и подключение к соседнему Wi-Fi"
check "поиск завершился" operation uplink_scan '{}'
jsonfilter -i /tmp/progress.json -e '@.log' > /tmp/scan.json
check "соседняя сеть найдена на 2,4 ГГц" sh -c 'jsonfilter -i /tmp/scan.json -e "@.networks[@.ssid=\"Cafe Мята\"].bands[\"2g\"].security" | grep -q psk2'
check "своя сеть в списке не показана" refuse grep -q Home /tmp/scan.json
cp /etc/config/wireless /tmp/wireless.before; cp /etc/config/network /tmp/network.before; cp /etc/config/firewall /tmp/firewall.before
check "неверный пароль — отказ" refuse operation uplink_join "$(join_args 2g wrong-password)"
check "названа причина: пароль" reason_is wrong_key
check "настройки возвращены точь-в-точь" sh -c 'cmp /etc/config/wireless /tmp/wireless.before && cmp /etc/config/network /tmp/network.before && cmp /etc/config/firewall /tmp/firewall.before'
check "туннель после отказа жив" within 30 tunnel_answers
check "короткий пароль отбивается сразу" refuse operation uplink_join "$(join_args 2g short)"
check "верный пароль — подключено" operation uplink_join "$(join_args 2g 'cafe pass 1')"
check "адрес в чужой сети получен" sh -c 'ifstatus cheburnet_wifi | grep -q 192.168.50.1'
check "панель показывает сеть и диапазон" sh -c '[ "$1$2" = "Cafe Мята2g" ]' sh "$(field wifi.ssid)" "$(field wifi.band)"
check "пароль чужой сети не виден в статусе" refuse sh -c 'ubus call cheburnet status | grep -q "cafe pass"'
check "своя раздача осталась на 5 ГГц" within 20 sh -c '[ "$(iw dev | grep -c "ssid Home")" = 1 ]'
check "пока есть кабель, главный — он" active_is cable
check "повторное подключение не плодит записи" operation uplink_join "$(join_args 2g 'cafe pass 1')"
check "неверный пароль при живом подключении — отказ" refuse operation uplink_join "$(join_args 2g wrong-password)"
check "прежнее подключение вернулось" within 40 sh -c 'ifstatus cheburnet_wifi | grep -q 192.168.50.1'
check "сеть в зоне wan ровно один раз" sh -c "[ \"\$(uci get firewall.$zone.network | tr ' ' '\n' | grep -c cheburnet_wifi)\" = 1 ]"

STA="$(ifstatus cheburnet_wifi | jsonfilter -e '@.l3_device')"
echo "→ Кабель выдернули"
ip -n world link set up0 down
check "главный теперь Wi-Fi" within 15 active_is wifi
check "сайты напрямую переехали на Wi-Fi" within 25 direct_via "$STA"
check "дорога к VPN-серверу переехала на Wi-Fi" within 25 endpoint_via "$STA"
check "туннель ожил сам" within 40 tunnel_answers

echo "→ Подключили телефон по USB"
world_link usb9 tether0 phone
ip -n phone addr add 172.20.10.1/24 dev tether0; ip -n phone link set tether0 up
dhcp_server phone tether0 172.20.10
mkdir -p /tmp/sys/usb9/device /tmp/drivers/ipheth; ln -sfn /tmp/drivers/ipheth /tmp/sys/usb9/device/driver
SYS_NET=/tmp/sys ucode -R $ENGINE/steps/uplink/apply.uc usb usb9
check "телефон стал главным каналом" within 20 active_is usb
check "сайты напрямую идут через телефон" within 25 direct_via usb9
check "туннель ожил через телефон" within 40 tunnel_answers
ip link del usb9
check "телефон вынули — снова Wi-Fi" within 15 active_is wifi
check "туннель вернулся на Wi-Fi" within 40 tunnel_answers

echo "→ Кабель вернули"
ip -n world link set up0 up
check "главный снова кабель" within 20 active_is cable
check "сайты напрямую снова идут кабелем" within 25 direct_via cable0
check "туннель жив" within 40 tunnel_answers

echo "→ Совпали адреса сетей"
operation uplink_leave '{}'
kill "$(cat /tmp/cafe-cafe0.pid)"; ip -n cafe addr flush dev cafe0; ip -n cafe addr add 10.0.2.200/24 dev cafe0
dhcp_server cafe cafe0 10.0.2
check "чужая сеть с нашими адресами — отказ" refuse operation uplink_join "$(join_args 2g 'cafe pass 1')"
check "предложен свободный адрес" sh -c 'jsonfilter -i /tmp/progress.json -e "@.reason" | grep -q "^lan_conflict:192\.168\."'

echo "→ Забыть сеть"
check "записи и пароль стёрты" refuse sh -c 'uci show | grep -q "cheburnet_uplink\|cheburnet_wifi\|cheburnet_parked"'
check "раздача вернулась на оба диапазона" within 40 sh -c '[ "$(iw dev | grep -c "ssid Home")" = 2 ]'

echo "→ Смена адреса роутера"
uci batch <<'S'
set network.lan.proto='static'
delete network.lan.ipaddr
add_list network.lan.ipaddr='192.168.1.1/24'
add_list network.lan.ipaddr='10.0.2.15/24'
commit network
S
/etc/init.d/network reload
within 20 sh -c 'ip -4 addr show br-lan | grep -q 192.168.1.1/24' || { echo "✗ стенд: домашний адрес не встал"; ip -4 addr; exit 1; }
move_refused() { rpc set_lan_ip "{\"ip\":\"$1\"}" | jsonfilter -q -e '@.error' | grep -q .; }
check "адрес из мусора отбит" move_refused 8.8.8.8
check "нынешний адрес отбит" move_refused 192.168.1.1
check "смена адреса завершилась" operation set_lan_ip '{"ip":"192.168.77.1"}'
check "роутер на новом адресе" within 20 sh -c 'ip -4 addr show br-lan | grep -q 192.168.77.1/24'
check "старого адреса нет" refuse sh -c 'ip -4 addr show br-lan | grep -q 192.168.1.1/'
check "дополнительный адрес сохранён" sh -c 'uci get network.lan.ipaddr | grep -q 10.0.2.15/24'
check "DNS отвечает на новом адресе" within 20 nslookup -type=a localhost 192.168.77.1
check "сайты напрямую идут кабелем и после переезда" within 25 direct_via cable0
check "туннель жив после переезда" within 40 tunnel_answers

echo "провалов: $fails"
[ "$fails" = 0 ]
