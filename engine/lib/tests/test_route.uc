import { test, eq, deep_eq, summary } from "../assert.uc";
import { parse_link, pick_uplink } from "../route.uc";

function iface(name, device, metric, extra) {
	return { interface: name, up: true, l3_device: device, metric,
		"ipv4-address": [ { address: "10.0.0.5", mask: 24 } ],
		route: [ { target: "0.0.0.0", mask: 0, nexthop: "10.0.0.1" } ], ...(extra ?? {}) };
}
function pick(list) { return pick_uplink({ interface: list }, [ "awg0" ]); }

test("pick_uplink: кабель важнее телефона, телефон важнее Wi-Fi", () => {
	let wifi = iface("cheburnet_wifi", "phy1-sta0", 30), usb = iface("cheburnet_usb", "usb0", 20), wan = iface("wan", "eth0", 0);
	eq(pick([ wifi, usb, wan ]).kind, "cable");
	eq(pick([ wifi, usb ]).kind, "usb");
	eq(pick([ wifi ]).kind, "wifi");
});
test("pick_uplink: опущенный канал, канал без маршрута и туннель не считаются", () => {
	let wifi = iface("cheburnet_wifi", "phy1-sta0", 30);
	eq(pick([ iface("wan", "eth0", 0, { up: false }), wifi ]).name, "cheburnet_wifi");
	eq(pick([ iface("lan", "br-lan", 0, { route: [] }), wifi ]).name, "cheburnet_wifi");
	eq(pick([ iface("awg0", "awg0", 0), wifi ]).name, "cheburnet_wifi");
	eq(pick([]), null);
	eq(pick_uplink(null, []), null);
});
test("pick_uplink: при равной метрике побеждает wan; приёмник, настроенный вручную, тоже Wi-Fi", () => {
	eq(pick([ iface("other", "eth5", 0), iface("wan", "eth0", 0) ]).name, "wan");
	eq(pick([ iface("wwan", "phy0-sta0", 0) ]).kind, "wifi");
});
test("parse_link: адрес, шлюз и p2p без шлюза", () => {
	deep_eq(parse_link(iface("wan", "eth0", 0)), { device: "eth0", gateway: "10.0.0.1", cidr: "10.0.0.5/24" });
	eq(parse_link(iface("wan", "pppoe-wan", 0, { route: [ { target: "0.0.0.0", mask: 0, nexthop: "0.0.0.0" } ] })).gateway, null);
	eq(parse_link({ up: true }), null);
	eq(parse_link(null), null);
});

exit(summary());
