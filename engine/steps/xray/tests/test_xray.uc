import { test, eq, ok, deep_eq, summary } from "../../../lib/assert.uc";
import { parse_link, build_check_config, CHECK_PORT, build_config, build_tun_config, owned_sections, build_iface_ops, build_arm_ops, NET_IFACE, TUN } from "../xray.uc";
import { tunnel_info } from "../../../install/install.uc";

const ID = "11111111-2222-3333-4444-555555555555";
const REALITY = `vless://${ID}@de.example.com:443?type=tcp&security=reality&pbk=PUBKEY&sid=ab12&sni=www.example.com&fp=firefox&flow=xtls-rprx-vision&spx=%2F#%D0%93%D0%B5%D1%80%D0%BC%D0%B0%D0%BD%D0%B8%D1%8F`;

function stream(query) {
	return parse_link(`vless://${ID}@a.example.com:443?security=tls&sni=b.example.com&${query}`).outbound?.streamSettings;
}

function refused(text, part) {
	let link = parse_link(text);
	ok(!link.ok, "должно быть отклонено: " + text);
	ok(index(link.error ?? "", part) >= 0, sprintf("«%s» не содержит «%s»", link.error, part));
}

test("ссылка Reality разбирается полностью", () => {
	let link = parse_link("  " + REALITY + "\n");
	deep_eq([ link.ok, link.name, link.host, link.port ], [ true, "Германия", "de.example.com", 443 ]);
	deep_eq(link.outbound.settings.vnext,
		[ { address: "de.example.com", port: 443, users: [ { id: ID, encryption: "none", flow: "xtls-rprx-vision" } ] } ]);
	deep_eq(link.outbound.streamSettings, { network: "raw", security: "reality", realitySettings: {
		serverName: "www.example.com", fingerprint: "firefox", password: "PUBKEY", shortId: "ab12", spiderX: "/" } });
});

test("транспорты tcp, ws, httpupgrade, grpc, xhttp", () => {
	eq(stream("type=raw").network, "raw");
	eq(stream("").network, "raw");
	deep_eq(stream("type=ws&path=%2Fp&host=h.example.com").wsSettings, { path: "/p", host: "h.example.com" });
	deep_eq(stream("type=httpupgrade&path=%2Fp").httpupgradeSettings, { path: "/p", host: "b.example.com" });
	deep_eq(stream("type=grpc&serviceName=s&mode=multi").grpcSettings, { serviceName: "s", multiMode: true });
	deep_eq(stream("type=xhttp&path=%2Fp&mode=packet-up&extra=%7B%22xPaddingBytes%22%3A%221-2%22%7D").xhttpSettings,
		{ path: "/p", host: "b.example.com", mode: "packet-up", extra: { xPaddingBytes: "1-2" } });
});

test("TLS: alpn, имя сервера по умолчанию, неизвестный отпечаток", () => {
	deep_eq(stream("alpn=h2%2Chttp%2F1.1&fp=netscape").tlsSettings,
		{ serverName: "b.example.com", fingerprint: "chrome", alpn: [ "h2", "http/1.1" ] });
	eq(parse_link(`vless://${ID}@a.example.com:443?security=tls`).outbound.streamSettings.tlsSettings.serverName, "a.example.com");
});

test("адрес сервера: имя, IPv4, IPv6, косая черта после порта", () => {
	for (let pair in [ [ "192.0.2.7", "192.0.2.7" ], [ "[2001:db8::1]", "2001:db8::1" ], [ "vpn-1.example.com", "vpn-1.example.com" ] ])
		eq(parse_link(`vless://${ID}@${pair[0]}:8443/?security=tls`).host, pair[1]);
});

test("шифрование самого VLESS допускает работу без TLS", () => {
	let link = parse_link(`vless://${ID}@192.0.2.7:443?encryption=mlkem768x25519plus.native.0rtt.KEY&security=none`);
	ok(link.ok, link.error);
	deep_eq(link.outbound.streamSettings, { network: "raw" });
	eq(link.outbound.settings.vnext[0].users[0].encryption, "mlkem768x25519plus.native.0rtt.KEY");
});

test("неподходящий текст отклоняется с понятной причиной", () => {
	refused("", "вставьте ссылку");
	refused("привет", "не ссылка vless://");
	refused("[Interface]\nPrivateKey = x", "не ссылка vless://");
	refused("https://sub.example.com/abc", "подписка");
	refused("trojan://p@a.example.com:443", "другого протокола");
	refused(REALITY + "\n" + REALITY, "несколько ссылок");
	refused(`vless://${ID}@a.example.com`, "обрезана");
	refused(`vless://not-a-uuid@a.example.com:443?security=tls`, "UUID");
	refused(`vless://${ID}@a.example.com:70000?security=tls`, "порт");
	refused(`vless://${ID}@999.1.1.1:443?security=tls`, "адрес");
	refused(`vless://${ID}@a_b..com:443?security=tls`, "адрес");
	refused(`vless://${ID}@a.example.com:443?type=ws`, "нет шифрования");
	refused(`vless://${ID}@a.example.com:443?security=none&encryption=none`, "нет шифрования");
	refused(`vless://${ID}@a.example.com:443?security=reality&sni=x`, "Reality");
	refused(`vless://${ID}@a.example.com:443?security=tls&type=kcp`, "kcp");
	refused(`vless://${ID}@a.example.com:443?security=tls&type=xhttp&extra=%7Bbad`, "xhttp");
	refused(`vless://${ID}@a.example.com:443?security=tls&path=%0Aevil`, "недопустимые символы");
});

test("соединение с сервером помечено — оно не должно попасть в туннель", () => {
	let config = build_config(parse_link(`vless://${ID}@192.0.2.7:443?security=tls`));
	eq(length(config.outbounds), 1);
	deep_eq(config.outbounds[0].streamSettings.sockopt, { mark: 2 });
	eq(config.dns, null, "у адреса спрашивать имя не нужно");
	eq(config.log.access, "none", "посещённые адреса не пишем в журнал");
	eq(config.inbounds[0].listen, "127.0.0.1", "прокси не виден из домашней сети");
});

test("имя сервера узнаётся мимо туннеля", () => {
	let config = build_config(parse_link(REALITY));
	eq(config.outbounds[0].streamSettings.sockopt.domainStrategy, "UseIPv4");
	deep_eq(config.outbounds[1], { tag: "direct", protocol: "freedom", streamSettings: { sockopt: { mark: 2 } } });
	deep_eq(config.routing.rules, [ { type: "field", inboundTag: [ config.dns.tag ], outboundTag: "direct" } ]);
});

test("до вооружения есть только интерфейс, после — маршруты и правила", () => {
	deep_eq(build_iface_ops(),
		[ "set network.xtun0=interface", "set network.xtun0.proto='none'", "set network.xtun0.device='xtun0'" ]);
	let ops = join("\n", build_arm_ops());
	for (let part in [ "target='0.0.0.0/1'", "target='128.0.0.0/1'", "table='52'", "suppress_prefixlength='0'",
	                   "mark='2'", "invert='1'", "lookup='52'", "priority='20001'" ])
		ok(index(ops, part) >= 0, part);
	for (let name in owned_sections())
		ok(index(ops, "network." + name + "=") >= 0, name);
	eq(length(owned_sections()), 5);
	eq(build_tun_config().tunnel.name, "xtun0");
});

test("интерфейс туннеля, устройство и каталог протоколов — одно имя: по нему firewall собирает зону", () => {
	eq(NET_IFACE, TUN.device);
	eq(tunnel_info("vless").tunnel_if, NET_IFACE);
	ok(index(join("\n", build_iface_ops()), "network." + NET_IFACE + "=interface") >= 0);
});

test("маскировка и отпечаток из ссылки доезжают до Xray, битая маскировка отклоняется", () => {
	let base = "vless://11111111-2222-3333-4444-555555555555@192.0.2.7:443?security=reality&pbk=K&sni=a.example.com";
	let mask = { tcp: [ { type: "fragment", settings: { packets: "tlshello" } } ] };
	let stream = (text) => parse_link(text).outbound.streamSettings;
	deep_eq(stream(base + "&fm=" + replace(replace(sprintf("%J", mask), " ", "%20"), "\"", "%22")).finalmask, mask);
	ok(!exists(stream(base), "finalmask"));
	eq(parse_link(base + "&fm=%7Bx").ok, false);
	eq(parse_link(base + "&fm=1").ok, false);
	eq(stream(base + "&fp=hellofirefox_120").realitySettings.fingerprint, "hellofirefox_120");
	eq(stream(base + "&fp=netscape").realitySettings.fingerprint, "chrome");
});

test("проверочная копия Xray: свой порт и метка мимо туннеля, рабочие настройки не меняются", () => {
	let link = parse_link("vless://11111111-2222-3333-4444-555555555555@h.example.com:443?security=tls");
	let config = build_check_config(link, 1);
	eq(config.inbounds[0].port, CHECK_PORT);
	for (let outbound in config.outbounds) eq(outbound.streamSettings.sockopt.mark, 1);
	eq(build_config(link).outbounds[0].streamSettings.sockopt.mark, 2);
});

exit(summary());
