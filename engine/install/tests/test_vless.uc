import { test, eq, ok, summary } from "../../lib/assert.uc";
import { writefile, readfile, access, stat, mkdir } from "fs";

import { mk_sandbox, with_xray, run_uc, calls, cleanup, write_stub } from "./harness.uc";

const ID = "11111111-2222-3333-4444-555555555555";
const LINK = `vless://${ID}@192.0.2.7:443?security=tls&sni=a.example.com`;
const OTHER = `vless://${ID}@192.0.2.8:443?security=tls&sni=b.example.com`;
const REST = [ "dns", "doh", "wifi", "firewall" ];

function install(sb, extra) {
	writefile(sb.etc + "/install.json", sprintf("%J\n", { protocol: "vless", routing_opts: {} }));
	return run_uc(sb, "install/run.uc", null, sprintf("%J",
		{ protocol: "vless", vless_link: LINK, disable: REST, domains: [], routing_opts: {}, ...(extra ?? {}) }));
}

function server(sb) {
	return json(readfile(sb.etc + "/xray.json")).outbounds[0].settings.vnext[0].address;
}

function reason(sb) {
	return trim(readfile(sb.reason) ?? "");
}

function profiles(sb) {
	return json(readfile(sb.etc + "/profiles.json"));
}

test("установка: туннель проверен до того, как получил маршрут", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	let r = install(sb);
	eq(r.rc, 0, r.out);
	let log = calls(sb), probed = index(log, "socks5h://"), armed = index(log, "cheburnet_xrule_tunnel=rule");
	ok(probed > 0 && armed > probed, "сначала проба, потом маршрут");
	eq(stat(sb.etc + "/xray.json").perm.other_read, false, "настройки сервера не читаются посторонними");
	eq(json(readfile(sb.etc + "/install.json")).routing_opts.tunnel_if, "xtun0");
	eq(profiles(sb).profiles[0].protocol, "vless");
	ok(!access(sb.etc + "/xray.json.prev"));
	cleanup(sb);
});

const SUBSCRIPTION = { url: "https://sub.example.com/x", server: "B", servers: [ { name: "A", link: OTHER }, { name: "B", link: LINK } ] };

test("установка из подписки: выбранный активен, остальные в запасе, автосмена включена", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	let r = install(sb, { subscription: SUBSCRIPTION });
	eq(r.rc, 0, r.out);
	let st = profiles(sb);
	eq(join(" ", map(st.profiles, (p) => p.name)), "A B");
	eq(st.active, "p2");
	eq(st.auto, true);
	eq(trim(readfile(sb.etc + "/subscription")), SUBSCRIPTION.url);
	eq(trim(readfile(sb.etc + "/profiles/p1.conf")), OTHER);
	cleanup(sb);
	sb = mk_sandbox();
	with_xray(sb);
	eq(install(sb, { subscription: SUBSCRIPTION }).rc, 1);
	ok(!access(sb.etc + "/subscription") && !access(sb.etc + "/profiles.json"), "сервер молчит — ничего не сохранено");
	cleanup(sb);
});

test("установка сервером, который уже сохранён: второй такой же не появляется", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	mkdir(sb.etc + "/profiles", 0o700);
	writefile(sb.etc + "/profiles.json", sprintf("%J", { profiles: [ { id: "p1", name: "Мой", protocol: "vless" } ], next_id: 2 }));
	writefile(sb.etc + "/profiles/p1.conf", LINK + "\n");
	eq(install(sb).rc, 0);
	eq(length(profiles(sb).profiles), 1);
	eq(profiles(sb).active, "p1");
	cleanup(sb);
});

test("сервер молчит: установка откатывается, маршрут не менялся", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	let r = install(sb);
	eq(r.rc, 1, r.out);
	eq(reason(sb), "health:tunnel:fetch");
	ok(index(calls(sb), "cheburnet_xrule_tunnel=rule") < 0, "маршрут в туннель не ставился");
	ok(!access(sb.etc + "/xray.json"), "настройки убраны");
	ok(!access(sb.etc + "/profiles.json"), "сервер не сохранён как рабочий");
	cleanup(sb);
});

test("битая ссылка и отказ Xray: шаг падает, откат", () => {
	for (let broken in [ true, false ]) {
		let sb = mk_sandbox();
		with_xray(sb);
		if (!broken) writefile(sb.fake + "/xray_test.rc", "23");
		let r = install(sb, broken ? { vless_link: "vless://обрывок" } : {});
		eq(r.rc, 1, r.out);
		eq(reason(sb), "step:xray");
		ok(!access(sb.etc + "/xray.json"));
		ok(!access(sb.etc + "/xray.json.new.json"), "черновик с ключами не остаётся");
		cleanup(sb);
	}
});

test("AmneziaWG → VLESS не удалось: прежний протокол возвращён", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.etc + "/install.json.prev", sprintf("%J\n", { protocol: "awg", routing_opts: { wan_if: "eth0" } }));
	writefile(sb.config + "/network", "config interface 'awg0'\n");
	let r = install(sb);
	eq(r.rc, 1, r.out);
	eq(readfile(sb.config + "/network"), "config interface 'awg0'\n");
	eq(json(readfile(sb.etc + "/install.json")).protocol, "awg");
	cleanup(sb);
});

test("VLESS → AmneziaWG не удалось: сервер VLESS снова работает", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	eq(install(sb).rc, 0);
	writefile(sb.calls, "");
	writefile(sb.etc + "/install.json.prev", readfile(sb.etc + "/install.json"));
	let conf = "[Interface]\nPrivateKey = cHJpdmF0ZUtleVByaXZhdGVLZXlQcml2YXRlMTI=\nAddress = 10.8.0.2/32\n" +
		"[Peer]\nPublicKey = cHVibGljS2V5UHVibGljS2V5UHVibGljS2V5MTI=\nEndpoint = 192.0.2.10:51820\n";
	let r = run_uc(sb, "install/run.uc", null, sprintf("%J",
		{ protocol: "awg", awg_conf: conf, disable: REST, domains: [], routing_opts: {} }));
	eq(r.rc, 1, r.out);
	eq(server(sb), "192.0.2.7");
	ok(index(calls(sb), "cheburnet-xray restart") >= 0, "служба запущена обратно");
	ok(!access(sb.etc + "/xray.json.prev"));
	cleanup(sb);
});

test("замена сервера: рабочий остаётся, молчащий откатывается", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	eq(install(sb).rc, 0);
	eq(run_uc(sb, "install/replace_vpn.uc", null, OTHER).rc, 0);
	eq(server(sb), "192.0.2.8");
	writefile(sb.fake + "/probe.rc", "28");
	eq(run_uc(sb, "install/replace_vpn.uc", null, LINK).rc, 1);
	eq(server(sb), "192.0.2.8", "прежний сервер возвращён");
	eq(readfile(sb.etc + "/profiles/p1.conf"), OTHER);
	cleanup(sb);
});

test("сервер другого протокола не затирает активный профиль", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	writefile(sb.etc + "/profiles.json", sprintf("%J", { profiles: [ { id: "p1", name: "Дом" } ], active: "p1", next_id: 2 }));
	eq(install(sb).rc, 0);
	let st = profiles(sb);
	eq(length(st.profiles), 2);
	eq(st.active, "p2");
	eq(st.profiles[0].protocol, "awg", "старая запись без протокола — AmneziaWG");
	cleanup(sb);
});

function apk_installs(sb, rc) {
	write_stub(sb.bin, "apk", 'case "$*" in "add xray-core"*) ' + (rc == 0
		? 'printf "#!/bin/sh\\nexit 0\\n" | tee "$INITD_DIR/xray" > "$INITD_DIR/hev-socks5-tunnel"; chmod +x "$INITD_DIR/xray" "$INITD_DIR/hev-socks5-tunnel"; exit 0'
		: 'exit 1') + ' ;; esac\nexit 0');
	write_stub(sb.bin, "cheburnet-xray", "exit 0");
	writefile(sb.root + "/meminfo", "MemTotal:  500000 kB\n");
}

test("компонент скачивается один раз и до снимка", () => {
	let sb = mk_sandbox();
	apk_installs(sb, 0);
	writefile(sb.fake + "/pgrep.rc", "0");
	writefile(sb.fake + "/online.rc", "0");
	writefile(sb.fake + "/probe.rc", "0");
	writefile(sb.fake + "/xtun.out", "9: xtun0: <POINTOPOINT,UP> mtu 8500\n");
	let env = sprintf("XRAY_MEMINFO=%s/meminfo", sb.root);
	writefile(sb.etc + "/install.json", '{"routing_opts":{}}');
	let r = run_uc(sb, "install/run.uc", null, sprintf("%J",
		{ protocol: "vless", vless_link: LINK, disable: REST, domains: [], routing_opts: {} }), env);
	eq(r.rc, 0, r.out);
	ok(index(calls(sb), "apk add xray-core hev-socks5-tunnel kmod-tun") >= 0);
	cleanup(sb);
});

test("компонент не скачался: изменений нет, причина названа", () => {
	for (let c in [ { mem: 500000, df: null, want: "component:download" }, { mem: 120000, df: null, want: "component:ram" },
	                { mem: 500000, df: 9000, want: "component:space" } ]) {
		let sb = mk_sandbox();
		apk_installs(sb, 1);
		writefile(sb.root + "/meminfo", sprintf("MemTotal:  %d kB\n", c.mem));
		if (c.df) writefile(sb.fake + "/df.out", sprintf("Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/x 99999 1 %d 9%% /overlay\n", c.df));
		writefile(sb.etc + "/install.json", '{"routing_opts":{}}');
		let r = run_uc(sb, "install/run.uc", null, sprintf("%J", { protocol: "vless", vless_link: LINK, disable: REST,
			domains: [], routing_opts: {}, accept_risk: true }), sprintf("XRAY_MEMINFO=%s/meminfo", sb.root));
		eq(r.rc, 1, r.out);
		eq(reason(sb), c.want);
		ok(!access(sb.snap), "снимок убран");
		ok(!access(sb.etc + "/install.pending"), "откатывать нечего");
		ok(!access(sb.etc + "/install.json"));
		cleanup(sb);
	}
});

test("молчащий AmneziaWG не мешает скачать компонент: маршрут снят и возвращён", () => {
	let sb = mk_sandbox();
	apk_installs(sb, 1);
	writefile(sb.etc + "/install.json.prev", sprintf("%J", { protocol: "awg", routing_opts: {} }));
	writefile(sb.etc + "/install.json", '{"protocol":"vless","routing_opts":{}}');
	run_uc(sb, "install/run.uc", null, sprintf("%J", { protocol: "vless", vless_link: LINK, disable: REST,
		domains: [], routing_opts: {} }), sprintf("XRAY_MEMINFO=%s/meminfo", sb.root));
	let log = calls(sb), off = index(log, "delete network.awg0_route4lo"), fetch = index(log, "apk add xray-core");
	let on = rindex(log, "set network.awg0_route4lo=route");
	ok(off >= 0 && fetch > off && on > fetch, sprintf("снять %d → скачать %d → вернуть %d", off, fetch, on));
	cleanup(sb);
});

test("сброс снимает службу и настройки VLESS", () => {
	let sb = mk_sandbox();
	with_xray(sb);
	writefile(sb.fake + "/probe.rc", "0");
	eq(install(sb).rc, 0);
	run_uc(sb, "install/reset.uc");
	ok(!access(sb.etc + "/xray.json") && !access(sb.etc + "/xray-tun.json"));
	ok(index(calls(sb), "cheburnet-xray disable") >= 0);
	ok(index(calls(sb), "delete network.cheburnet_xrule_tunnel") >= 0);
	cleanup(sb);
});

exit(summary());
