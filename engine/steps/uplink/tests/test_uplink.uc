import { test, eq, ok, deep_eq, summary } from "../../../lib/assert.uc";
import { security_of, merge_scans, validate_join, build_join_plan, build_leave_plan, build_lan_plan, build_usb_plan,
         is_usb_modem, join_failure } from "../uplink.uc";

const WPA2 = { enabled: true, wpa: [ 2 ], authentication: [ "psk" ] };
const RADIOS = [ { name: "radio0", band: "2g", disabled: false }, { name: "radio1", band: "5g", disabled: false } ];

function facts(extra) {
	return { radios: RADIOS, wan_zone: "cfg03dc81", lan_ipaddr: "192.168.1.1/24", ifaces: [
		{ name: "default_radio0", device: "radio0", mode: "ap", ssid: "Home" },
		{ name: "default_radio1", device: "radio1", mode: "ap", ssid: "Home" },
	], ...(extra ?? {}) };
}
function net(extra) {
	return { ssid: "Cafe", band: "5g", security: "psk2", key: "password1", ...(extra ?? {}) };
}
function has(ops, op) { return index(ops, op) >= 0; }
function near(ops, part) { return length(filter(ops, (o) => index(o, part) >= 0)) > 0; }

test("security_of: открытая, WPA2, WPA2/WPA3, WPA3", () => {
	eq(security_of({ enabled: false }), "none");
	eq(security_of(null), "none");
	eq(security_of(WPA2), "psk2");
	eq(security_of({ enabled: true, wpa: [ 1, 2 ], authentication: [ "psk" ] }), "psk2");
	eq(security_of({ enabled: true, wpa: [ 2, 3 ], authentication: [ "psk", "sae" ] }), "sae-mixed");
	eq(security_of({ enabled: true, wpa: [ 3 ], authentication: [ "sae" ] }), "sae");
});
test("security_of: корпоративная, WEP и чистая WPA1 не поддерживаются", () => {
	eq(security_of({ enabled: true, wpa: [ 2 ], authentication: [ "802.1x" ] }), null);
	eq(security_of({ enabled: true, wep: [ "open" ] }), null);
	eq(security_of({ enabled: true, wpa: [ 1 ], authentication: [ "psk" ] }), null);
});

test("merge_scans: одна сеть в двух диапазонах — одна запись, берётся сильнейшая точка", () => {
	let r = merge_scans([
		{ band: "2g", results: [ { ssid: "Cafe", signal: -40, encryption: WPA2 } ] },
		{ band: "5g", results: [ { ssid: "Cafe", signal: -80, encryption: WPA2 }, { ssid: "Cafe", signal: -60, encryption: WPA2 } ] },
	], []);
	eq(length(r), 1);
	eq(r[0].bands["2g"].signal, -40);
	eq(r[0].bands["5g"].signal, -60);
});
test("merge_scans: скрытые и свои сети убраны, сильные выше", () => {
	let r = merge_scans([ { band: "2g", results: [
		{ signal: -30, encryption: WPA2 }, { ssid: "", signal: -30 }, { ssid: "Home", signal: -20, encryption: WPA2 },
		{ ssid: "Far", signal: -85, encryption: WPA2 }, { ssid: "Near", signal: -50, encryption: WPA2 },
	] } ], [ "Home" ]);
	deep_eq(map(r, (n) => n.ssid), [ "Near", "Far" ]);
	deep_eq(merge_scans([ { band: "2g" } ], []), []);
});

test("merge_scans: радио слышит оба диапазона — частоту берём у точки, а не у радио", () => {
	let r = merge_scans([ { band: "5g", results: [ { ssid: "Cafe", band: 2, signal: -40, encryption: WPA2 } ] } ], []);
	deep_eq(keys(r[0].bands), [ "2g" ]);
});

test("validate_join: верная заявка проходит, открытой сети пароль не нужен", () => {
	deep_eq(validate_join(net(), RADIOS), []);
	deep_eq(validate_join({ ssid: "Cafe", band: "2g", security: "none" }, RADIOS), []);
});
test("validate_join: пароль, диапазон, адрес и перенос строки проверяются", () => {
	ok(length(validate_join(net({ key: "short" }), RADIOS)));
	ok(length(validate_join(net({ key: null }), RADIOS)));
	ok(length(validate_join(net({ band: "6g" }), RADIOS)));
	ok(length(validate_join(net({ security: "wep" }), RADIOS)));
	ok(length(validate_join(net({ lan_ip: "10.0.0.1" }), RADIOS)));
	ok(length(validate_join(net({ ssid: "x\nset system.x=y" }), RADIOS)));
	ok(length(validate_join(net({ key: "password\ncommit" }), RADIOS)));
});
test("validate_join: одно радио — отказ, иначе человек теряет панель", () => {
	let e = validate_join(net(), [ RADIOS[1] ]);
	ok(index(join(" ", e), "один радиомодуль") >= 0);
});

test("join: приём на 5 ГГц, раздача на нём приостановлена, на 2,4 ГГц не тронута", () => {
	let p = build_join_plan(net(), facts());
	eq(p.radio, "radio1");
	ok(has(p.setup, "set wireless.cheburnet_uplink.mode='sta'"));
	ok(has(p.setup, "set wireless.default_radio1.disabled='1'"));
	ok(has(p.setup, "set wireless.default_radio1.cheburnet_parked='1'"));
	ok(!near(p.setup, "default_radio0"));
	ok(has(p.setup, "add_list firewall.cfg03dc81.network='cheburnet_wifi'"));
	ok(has(p.teardown, "del_list firewall.cfg03dc81.network='cheburnet_wifi'"), "повтор не плодит дубликаты");
	ok(has(p.setup, "set network.cheburnet_wifi.metric='30'"));
	ok(!near(p.setup, "network.lan"), "адрес дома без просьбы не меняется");
});
test("join: кавычка в имени и пароле экранируется", () => {
	let p = build_join_plan(net({ ssid: "Bob's", key: "pass'word" }), facts());
	ok(has(p.setup, "set wireless.cheburnet_uplink.ssid='Bob'\\''s'"));
	ok(has(p.setup, "set wireless.cheburnet_uplink.key='pass'\\''word'"));
});
test("join: переход с 5 на 2,4 ГГц возвращает раздачу на 5 ГГц", () => {
	let p = build_join_plan(net({ band: "2g" }), facts({ ifaces: [
		{ name: "default_radio0", device: "radio0", mode: "ap" },
		{ name: "default_radio1", device: "radio1", mode: "ap", disabled: true, parked: true },
		{ name: "cheburnet_uplink", device: "radio1", mode: "sta" },
	] }));
	ok(has(p.setup, "set wireless.default_radio1.disabled='0'"));
	ok(has(p.setup, "delete wireless.default_radio1.cheburnet_parked"));
	ok(has(p.setup, "set wireless.default_radio0.cheburnet_parked='1'"));
	ok(!near(p.setup, "cheburnet_uplink.disabled"));
});
test("join: выключенное радио включается, но его заводская открытая точка — никогда", () => {
	let p = build_join_plan(net(), facts({ radios: [ RADIOS[0], { name: "radio1", band: "5g", disabled: true } ] }));
	ok(has(p.setup, "set wireless.radio1.disabled='0'"));
	ok(has(p.setup, "set wireless.default_radio1.disabled='1'"));
	ok(!near(p.setup, "default_radio1.cheburnet_parked"), "после отключения точка не включится сама");
});
test("join: чужой приёмник выключается, уже выключенное не трогаем", () => {
	let p = build_join_plan(net(), facts({ ifaces: [
		{ name: "wwan", device: "radio0", mode: "sta" }, { name: "guest", device: "radio1", mode: "ap", disabled: true },
	] }));
	ok(has(p.setup, "set wireless.wwan.disabled='1'"));
	ok(!near(p.setup, "wireless.guest"));
});
test("join: перенос домашней сети сохраняет маску в обеих формах записи", () => {
	ok(has(build_join_plan(net({ lan_ip: "192.168.77.1" }), facts()).setup, "set network.lan.ipaddr='192.168.77.1/24'"));
	ok(has(build_join_plan(net({ lan_ip: "192.168.77.1" }), facts({ lan_ipaddr: "192.168.1.1" })).setup, "set network.lan.ipaddr='192.168.77.1'"));
});
test("lan: меняется только адрес, маска сохраняется, мусор не порождает команд", () => {
	deep_eq(build_lan_plan("192.168.2.1", facts()).setup, [ "set network.lan.ipaddr='192.168.2.1/24'" ]);
	deep_eq(build_lan_plan("192.168.2.1", facts({ lan_ipaddr: "192.168.1.1" })).setup, [ "set network.lan.ipaddr='192.168.2.1'" ]);
	deep_eq(build_lan_plan("192.168.2.1", facts({ lan_ipaddr: [ "192.168.1.1/24", "10.5.0.1/24" ] })).setup, [
		"delete network.lan.ipaddr", "add_list network.lan.ipaddr='192.168.2.1/24'", "add_list network.lan.ipaddr='10.5.0.1/24'",
	], "дополнительные адреса остаются");
	for (let ip in [ "10.0.0.1", "192.168.2.1'", "", null ]) {
		let p = build_lan_plan(ip, facts());
		eq(p.ok, false);
		ok(!p.setup);
	}
});
test("join: ошибочная заявка не порождает команд", () => {
	let p = build_join_plan(net({ key: "x" }), facts());
	eq(p.ok, false);
	ok(!p.setup);
});

test("leave: сеть забыта вместе с паролем, приостановленная раздача вернулась", () => {
	let p = build_leave_plan(facts({ ifaces: [ { name: "default_radio1", device: "radio1", mode: "ap", disabled: true, parked: true } ] }));
	ok(has(p.teardown, "delete wireless.cheburnet_uplink"));
	ok(has(p.teardown, "delete network.cheburnet_wifi"));
	deep_eq(p.setup, [ "set wireless.default_radio1.disabled='0'", "delete wireless.default_radio1.cheburnet_parked" ]);
});

test("usb: телефон важнее Wi-Fi, но уступает кабелю", () => {
	let p = build_usb_plan("usb0", facts());
	ok(has(p.setup, "set network.cheburnet_usb.device='usb0'"));
	ok(has(p.setup, "set network.cheburnet_usb.metric='20'"));
	ok(is_usb_modem("rndis_host") && is_usb_modem("ipheth"));
	ok(!is_usb_modem("r8152") && !is_usb_modem(null));
});

test("join_failure: причины по журналу последней попытки", () => {
	let start = "Set new config for phy 1\n";
	eq(join_failure(start + "CTRL-EVENT-SSID-TEMP-DISABLED reason=WRONG_KEY"), "wrong_key");
	eq(join_failure(start + "CTRL-EVENT-CONNECTED"), "no_address");
	eq(join_failure(start + "CTRL-EVENT-NETWORK-NOT-FOUND"), "not_found");
	eq(join_failure("reason=WRONG_KEY\n" + start + "CTRL-EVENT-CONNECTED"), "no_address");
	eq(join_failure(start + "CTRL-EVENT-CONNECTED\nCTRL-EVENT-DISCONNECTED\n"), "not_found");
	eq(join_failure(null), "not_found");
});

exit(summary());
