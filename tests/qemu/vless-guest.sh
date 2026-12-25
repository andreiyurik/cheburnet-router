#!/bin/sh
ENGINE=/usr/share/cheburnet/engine
SITE=http://198.51.100.80/cgi-bin/ip
ID=11111111-2222-3333-4444-555555555555
fails=0
mkdir -p /tmp/cheburnet
check() {
	title="$1"; shift
	if "$@" >/tmp/check.log 2>&1; then echo "  ✓ $title"; else echo "  ✗ $title"; tail -3 /tmp/check.log | cut -c1-300; fails=$((fails + 1)); fi
}
refuse() { ! "$@"; }
within() { n="$1"; shift; while [ "$n" -gt 0 ]; do "$@" >/dev/null 2>&1 && return 0; n=$((n - 1)); sleep 1; done; "$@"; }
rpc() { ubus -t 60 call cheburnet "$@"; }
operation() {
	rpc "$@" > /tmp/op.json || return 1
	[ -z "$(jsonfilter -q -i /tmp/op.json -e '@.error')" ] || { cat /tmp/op.json; return 1; }
	for _ in $(seq 240); do
		rpc install_progress > /tmp/progress.json
		[ "$(jsonfilter -i /tmp/progress.json -e '@.done')" = true ] && break
		sleep 1
	done
	[ "$(jsonfilter -i /tmp/progress.json -e '@.result')" = ok ] || { tail -4 /tmp/cheburnet/install.log; return 1; }
}
reason_like() { jsonfilter -q -i /tmp/progress.json -e '@.reason' | grep -q "$1"; }
client_exit() { ip netns exec home uclient-fetch -q -T 5 -O - "$SITE"; }
exits_as() { client_exit | grep -q "$1"; }
through_tunnel() { exits_as '^198\.51\.100\.\|^10\.8\.0\.'; }
direct() { exits_as '^203\.0\.113\.'; }
silent() { ! client_exit; }
health_is() { [ "$(rpc status | jsonfilter -e '@.tunnel_health')" = "$1" ]; }
protocol_is() { [ "$(rpc status | jsonfilter -e '@.protocol')" = "$1" ]; }
profile() { jq_name="$1"; printf '{"name":"%s","conf":"%s"}' "$jq_name" "$(sed ':a;N;$!ba;s/\n/\\n/g' "$2")"; }
finish() { echo "провалов: $fails"; [ "$fails" = 0 ]; exit $?; }

prepare() {
	mkdir -p /root/www/cgi-bin
	printf '#!/bin/sh\nprintf "Content-Type: text/plain\\r\\n\\r\\n%%s\\n" "$REMOTE_ADDR"\n' > /root/www/cgi-bin/ip
	chmod +x /root/www/cgi-bin/ip
	keys="$(/mnt/lab/reality-srv x25519)"
	private="$(echo "$keys" | sed -n '1s/.*: *//p')"; public="$(echo "$keys" | sed -n '2s/.*: *//p')"
	/mnt/lab/reality-srv tls cert -domain=www.example.com -file=/root/site >/dev/null 2>&1
	cat > /root/server.json <<-J
	{"log":{"loglevel":"warning"},"dns":{"servers":["10.0.3.3"]},"inbounds":[
	{"listen":"198.51.100.10","port":443,"protocol":"vless","settings":{"clients":[{"id":"$ID","flow":"xtls-rprx-vision"}],"decryption":"none"},
	"streamSettings":{"network":"raw","security":"reality","realitySettings":{"target":"127.0.0.1:8443","serverNames":["www.example.com"],"privateKey":"$private","shortIds":["ab12"]}}},
	{"listen":"127.0.0.1","port":8443,"protocol":"vless","settings":{"clients":[{"id":"$ID"}],"decryption":"none"},
	"streamSettings":{"network":"raw","security":"tls","tlsSettings":{"alpn":["h2","http/1.1"],"certificates":[{"certificateFile":"/root/site.crt","keyFile":"/root/site.key"}]}}},
	{"listen":"198.51.100.80","port":443,"protocol":"vless","settings":{"clients":[{"id":"$ID"}],"decryption":"none","fallbacks":[{"dest":"198.51.100.80:81"}]},
	"streamSettings":{"network":"raw","security":"tls","tlsSettings":{"alpn":["http/1.1"],"certificates":[{"certificateFile":"/root/sub.crt","keyFile":"/root/sub.key"}]}}}],
	"outbounds":[{"protocol":"freedom","streamSettings":{"sockopt":{"domainStrategy":"UseIPv4"}},"settings":{"finalRules":[{"action":"allow"}]}}]}
	J
	link="@198.51.100.10:443?type=tcp&security=reality&pbk=$public&sid=ab12&sni=www.example.com&fp=chrome&flow=xtls-rprx-vision"
	printf 'vless://%s%s#Lab' "$ID" "$link" > /root/good.link
	printf 'vless://%s%s#Dead' 99999999-2222-3333-4444-555555555555 "$link" > /root/dead.link
	mkdir -p /root/sub
	/mnt/lab/reality-srv tls cert -ca -domain=sub.example.net -file=/root/sub >/dev/null 2>&1
	cat /root/sub.crt >> /etc/ssl/certs/ca-certificates.crt
	echo "198.51.100.80 sub.example.net" >> /etc/hosts
	peer() { printf '{"remarks":"%s","outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"198.51.100.10","port":443,"users":[{"id":"%s","encryption":"none","flow":"xtls-rprx-vision"}]}]},"streamSettings":{"network":"tcp","security":"reality","tcpSettings":{},"realitySettings":{"serverName":"www.example.com","publicKey":"%s","shortId":"ab12","fingerprint":"firefox"},"finalmask":{"tcp":[%s]}}},{"protocol":"freedom"}]}' "$1" "$2" "$public" "$3"; }
	split='{"type":"fragment","settings":{"packets":"tlshello","length":"10-20","delay":"0"}}'
	header='{"type":"header-custom","settings":{"clients":[],"servers":[[{"rand":256}]]}}'
	lost=99999999-2222-3333-4444-555555555555
	echo "[$(peer Main "$ID" "$split"),$(peer Spare "$ID" "$split"),$(peer Header "$ID" "$header")]" > /root/sub/list
	echo "[$(peer Main "$lost" "$split"),$(peer Fresh "$ID" "$split")]" > /root/sub/changed
	umask 077
	awg genkey > /root/wg-server.key; awg genkey > /root/wg-client.key
	umask 022
	cat > /root/awg.conf <<-S
	[Interface]
	PrivateKey = $(cat /root/wg-client.key)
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
	PublicKey = $(awg pubkey < /root/wg-server.key)
	AllowedIPs = 0.0.0.0/0
	Endpoint = 198.51.100.10:51820
	PersistentKeepalive = 5
	S
	uci -q delete network.wan6
	uci batch <<-U
	set network.lan.defaultroute=0
	set network.lan.peerdns=0
	set network.wan=interface
	set network.wan.proto=dhcp
	set network.wan.device=cable0
	add_list network.@device[0].ports=home0
	commit network
	U
	/etc/init.d/world enable
}

main() {
	within 40 sh -c 'ifstatus wan | grep -q 203.0.113.1' || { echo "✗ стенд: нет адреса от провайдера"; ifstatus wan; exit 1; }
	within 30 direct || { echo "✗ стенд: домашнее устройство не выходит в сеть"; ip addr; exit 1; }
	within 20 nslookup downloads.openwrt.org || { echo "✗ стенд: нет DNS"; exit 1; }

	curl -fsS -m 10 https://sub.example.net/list -o /dev/null || { echo "✗ стенд: подписка не отдаётся"; ls -l /root/sub*; curl -sv -m 10 https://sub.example.net/list -o /dev/null 2>&1 | tail -12; ip netns exec world netstat -lnt; exit 1; }

	echo "→ Установка с VLESS через панель"
	check "компонента на роутере нет, но он поместится" sh -c "! sh $ENGINE/steps/xray/component.sh --ready && sh $ENGINE/steps/xray/component.sh --fits"
	echo vless-token > /etc/cheburnet/install-token
	SUB=https://sub.example.net/list
	check "подписка отдаёт имена серверов" sh -c "ubus -t 60 call cheburnet setup_subscription '{\"url\":\"$SUB\",\"token\":\"vless-token\"}' | grep -q Spare"
	check "установка завершилась успехом" operation install "$(printf '{"protocol":"vless","server":"Main","vless_link":"%s","root_password":"qemu-pass-1","domains":["example.com"],"accept_risk":true,"token":"vless-token"}' "$SUB")"
	[ "$fails" = 0 ] || { tail -30 /tmp/cheburnet/install.log; tail -5 /tmp/server.log; finish; }
	check "протокол записан" protocol_is vless
	check "панель: туннель работает" within 25 health_is up
	check "сайты домашних устройств идут через сервер" through_tunnel
	check "ссылка с доступом не видна в статусе" refuse sh -c "ubus call cheburnet status | grep -q '$ID'"
	check "ссылка с доступом не видна в журнале" refuse sh -c "logread | grep -q '$ID' || grep -q '$ID' /tmp/cheburnet/install.log"
	check "настройки закрыты от чужих глаз" sh -c "ls -l /etc/cheburnet/xray.json | grep -q '^-rw-------'"
	check "SOCKS слушает только сам роутер" sh -c "netstat -lnt | grep ':10808' | grep -q '127.0.0.1' && ! netstat -lnt | grep ':10808' | grep -qv '127.0.0.1'"
	check "проба через SOCKS проходит" ucode -R $ENGINE/steps/xray/probe.uc
	check "дорога к серверу не заворачивает в туннель" sh -c 'ip route get 198.51.100.10 mark 2 | grep -q "dev cable0"'

	echo "→ Сайты напрямую"
	check "имя из списка попадает в набор" within 15 sh -c 'ip netns exec home nslookup example.com 10.0.2.15 >/dev/null; nft list set inet fw4 direct | grep -q elements'
	nft add element inet fw4 direct '{ 198.51.100.80 }'
	check "адрес из набора идёт мимо туннеля" direct
	nft delete element inet fw4 direct '{ 198.51.100.80 }'
	check "убрали из набора — снова туннель" through_tunnel

	echo "→ Сбои"
	kill -9 "$(pidof xray)"
	check "Xray упал — поднялся сам" within 20 through_tunnel
	kill -9 "$(pidof hev-socks5-tunnel)"
	check "hev упал — поднялся сам" within 20 through_tunnel
	/etc/init.d/cheburnet-xray stop
	check "служба стоит — трафик не утекает мимо туннеля" silent
	check "панель видит поломку" within 25 health_is down
	check "«Починить» возвращает связь" rpc service_restart '{"service":"vpn"}'
	check "после починки туннель работает" within 25 through_tunnel
	/etc/init.d/network restart; sleep 5
	check "перезапуск сети туннель пережил" within 40 through_tunnel

	echo "→ Аварийный режим"
	check "пауза" rpc pause_protection
	check "на паузе — напрямую" within 15 direct
	check "возврат" rpc resume_protection
	check "после паузы — снова туннель" within 25 through_tunnel

	echo "→ Подписка"
	names() { rpc list_profiles | jsonfilter -e '@.profiles[*].name' | tr '\n' ' '; }
	named() { [ "$(names)" = "$1" ] || { names; return 1; }; }
	active() { [ "$(rpc list_profiles | jsonfilter -e '@.profiles[@.active=true].name')" = "$1" ]; }
	sub_id() { rpc list_profiles | jsonfilter -e "@.profiles[@.name=\"$1\"].id"; }
	check "остальные серверы в запасе, выбранный подключён" sh -c "ubus call cheburnet list_profiles | grep -q '\"auto\": true'"
	check "список серверов" named "Main Spare Header "
	check "подключён выбранный" active Main
	check "адрес подписки закрыт от чужих глаз" sh -c "ls -l /etc/cheburnet/subscription | grep -q '^-rw-------' && ! ubus call cheburnet list_profiles | grep -q list"
	conf="$(sub_id Header)"
	check "Xray понимает второй вид маскировки" sh -c "cp /etc/cheburnet/xray.json /tmp/x.json; ucode -R $ENGINE/steps/xray/apply.uc --conf-only < /etc/cheburnet/profiles/$conf.conf; rc=\$?; cp /tmp/x.json /etc/cheburnet/xray.json; /etc/init.d/cheburnet-xray restart; exit \$rc"
	within 25 through_tunnel
	check "переключение на запасной" operation activate_profile "{\"id\":\"$(sub_id Spare)\"}"
	check "трафик идёт через запасной" within 25 through_tunnel
	check "и обратно" operation activate_profile "{\"id\":\"$(sub_id Main)\"}"
	check "обновление без изменений" operation refresh_subscription
	check "список тот же" named "Main Spare Header "
	cp /root/sub/changed /root/sub/list
	/etc/init.d/cheburnet-xray stop
	check "туннель стоит — подписка обновилась напрямую" operation refresh_subscription
	/etc/init.d/cheburnet-xray start
	check "пропавшие убраны, новый добавлен" named "Main Fresh "
	check "негодная замена подключённого не принята, связь есть" within 40 through_tunnel
	check "новый сервер работает" operation activate_profile "{\"id\":\"$(sub_id Fresh)\"}"
	check "трафик идёт через новый" within 25 through_tunnel
	rm /root/sub/list
	check "подписка недоступна — отказ" refuse operation refresh_subscription
	check "причина словами" reason_like '^subscription:VPN-сервис не признал'
	check "серверы прежние" named "Main Fresh "
	check "подписка удалена, подключённый остался" rpc delete_subscription
	check "один сервер" named "Fresh "

	echo "→ Замена ссылки и смена протокола"
	check "сервер с чужим доступом отклонён" refuse operation replace_conf "$(printf '{"conf":"%s"}' "$(cat /root/dead.link)")"
	check "прежний сервер вернулся" within 25 through_tunnel
	profile AWG /root/awg.conf > /tmp/a.json; profile VLESS /root/good.link > /tmp/v.json; profile Dead /root/dead.link > /tmp/d.json
	for file in a v d; do rpc add_profile "$(cat /tmp/$file.json)" > /tmp/list.json; done
	id_of() { jsonfilter -i /tmp/list.json -e "@.profiles[@.name=\"$1\"].id"; }
	check "VLESS → AmneziaWG" operation activate_profile "{\"id\":\"$(id_of AWG)\"}"
	check "активен AmneziaWG" protocol_is awg
	check "трафик идёт через AmneziaWG" within 25 through_tunnel
	check "от VLESS ничего не осталось" refuse sh -c 'pidof xray hev-socks5-tunnel || uci show network | grep -q "xtun\|cheburnet_x" || ip rule | grep -q "lookup 52" || ls /etc/cheburnet/xray.json'
	check "AmneziaWG → мёртвый VLESS отклонён" refuse operation activate_profile "{\"id\":\"$(id_of Dead)\"}"
	check "причина — туннель" reason_like '^health:tunnel'
	check "AmneziaWG вернулся" within 30 through_tunnel
	check "после отката протокол прежний" protocol_is awg
	check "после отката следов VLESS нет" refuse sh -c 'pidof xray || ip rule | grep -q "lookup 52"'
	check "AmneziaWG → VLESS" operation activate_profile "{\"id\":\"$(id_of VLESS)\"}"
	check "трафик снова через VLESS" within 25 through_tunnel
	check "интерфейса AmneziaWG нет" refuse ip link show awg0

	echo "→ Проверка сервера, не трогая текущий"
	alive() { rpc check_profile "{\"id\":\"$(id_of "$1")\"}" | grep -q '"alive": true'; }
	dead() { rpc check_profile "{\"id\":\"$(id_of "$1")\"}" | grep -q '"alive": false'; }
	check "живой AmneziaWG виден" alive AWG
	check "живой VLESS виден" alive VLESS
	check "мёртвый VLESS виден" dead Dead
	check "туннель при проверках цел" through_tunnel
	check "следов проверки нет" refuse sh -c 'ip link show cbcheck0 || ls /tmp/cheburnet/check.conf /tmp/cheburnet/check.json || ip rule | grep "lookup 99"'
	rpc set_mode '{"mode":"travel"}' >/dev/null
	check "в поездке живой AmneziaWG виден" alive AWG
	check "в поездке живой VLESS виден" alive VLESS
	check "в поездке мёртвый VLESS виден" dead Dead
	rpc set_mode '{"mode":"home"}' >/dev/null
	check "дома туннель снова работает" within 20 through_tunnel

	echo "→ Сторож: уход на запасной, возврат, интернет без VPN"
	/etc/init.d/cron stop
	tick() { UPTIME_S=9999 ucode -R $ENGINE/watchdog/tick.uc; }
	ticks() { for _ in $(seq "$1"); do tick; done; }
	by_tick() { n="$1"; shift; for _ in $(seq "$n"); do tick; "$@" && return 0; done; return 1; }
	active_is() { rpc list_profiles | jsonfilter -e '@.profiles[@.active=true].name' | grep -qx "$1"; }
	open_mode() { [ "$(rpc status | jsonfilter -e '@.paused_auto')" = true ]; }
	stop_wg() { ip -n world link set wg down; }
	start_wg() { ip -n world link set wg up; }
	forget_handshake() { sleep 205; }
	rpc delete_profile "{\"id\":\"$(id_of Dead)\"}" >/dev/null
	rpc list_profiles | jsonfilter -e '@.profiles[*].name' | grep -vx 'AWG\|VLESS' | while read -r name; do
		rpc delete_profile "{\"id\":\"$(rpc list_profiles | jsonfilter -e "@.profiles[@.name=\"$name\"].id")\"}" >/dev/null; done
	check "автосмена включена" rpc set_failover '{"enabled":true}'
	check "на AmneziaWG" operation activate_profile "{\"id\":\"$(id_of AWG)\"}"
	check "трафик идёт" within 25 through_tunnel
	stop_wg; forget_handshake
	check "AmneziaWG умер — сам перешёл на VLESS" by_tick 6 active_is VLESS
	check "интернет через VLESS" within 25 through_tunnel
	ticks 2
	check "пока сервер лежит — не возвращаемся" active_is VLESS
	start_wg
	ticks 2
	check "ожил — ждём устойчивости" active_is VLESS
	check "сам вернулся на AmneziaWG" by_tick 4 active_is AWG
	check "трафик снова идёт" within 25 through_tunnel

	mv /root/server.json /root/server.off; ip netns pids world | while read -r p; do grep -q reality-srv "/proc/$p/cmdline" && kill "$p"; done
	stop_wg; forget_handshake
	ticks 4
	check "без разрешения мимо VPN ничего не идёт" silent
	check "разрешение" rpc set_open_fallback '{"enabled":true}'
	rm -f /tmp/cheburnet/failover.json
	check "все серверы молчат — интернет напрямую" by_tick 6 open_mode
	check "сайты открываются напрямую" within 20 direct
	start_wg
	within 30 alive AWG
	check "ожил — защита вернулась сама" by_tick 4 refuse open_mode
	check "трафик снова через туннель" within 40 through_tunnel
	mv /root/server.off /root/server.json
	ip netns exec world /mnt/lab/reality-srv run -config /root/server.json >/tmp/server.log 2>&1 &
	sleep 3
	check "обратно на VLESS" operation activate_profile "{\"id\":\"$(id_of VLESS)\"}"
	check "трафик через VLESS" within 25 through_tunnel
	/etc/init.d/cron start
	logread -e cheburnet-watchdog | cut -d: -f4- | tail -40
	finish
}

after() {
	check "после загрузки туннель поднялся сам" within 60 through_tunnel
	check "панель: туннель работает" within 30 health_is up
	check "протокол прежний" protocol_is vless
	check "порядок правил: напрямую раньше туннеля" sh -c 'ip rule | awk -F: "/lookup 100/{d=\$1} /lookup 52/{t=\$1} END{exit !(d && t && d+0 < t+0)}"'
	/etc/init.d/cheburnet-xray stop
	check "служба стоит — утечки нет" silent
	/etc/init.d/cheburnet-xray start
	check "туннель вернулся" within 25 through_tunnel
	check "сброс" operation factory_reset '{"confirm":"RESET"}'
	check "после сброса следов нет" refuse sh -c 'pidof xray || ip rule | grep -q "lookup 52" || ls /etc/cheburnet/xray.json || uci show | grep -q xtun'
	check "после сброса интернет напрямую" within 30 direct
	finish
}

clean() {
	check "перезагрузка после сброса: имена разрешаются" within 40 nslookup openwrt.org 127.0.0.1
	check "перезагрузка после сброса: интернет есть" within 30 direct
	finish
}

"$1"
