// route.uc — ЧИСТЫЙ разбор вывода `ip route`. Нужен и оркестратору (определить WAN), и шагам
// (проверить выход в интернет мимо туннеля) — шаг не должен зависеть от оркестратора.

// pick_wan_fallback(route_text, tunnel_ifs) → { wan_if, wan_gw|null } или null. Разбор
// `ip route show default`, когда netifd не знает WAN — первый default-маршрут МИМО туннельных
// интерфейсов. ИНВАРИАНТ: выбор туннеля как «WAN» превратил бы kill-switch в правило, ключёванное
// на сам туннель — тихо мёртвый data-plane (шрам: «wan_if не вычислялся»).
function pick_wan_fallback(route_text, tunnel_ifs) {
	let skip = {};
	for (let i = 0; i < length(tunnel_ifs ?? []); i++) skip[tunnel_ifs[i]] = true;
	let defs = split(trim(route_text ?? ""), "\n");
	for (let i = 0; i < length(defs); i++) {
		let dev = match(defs[i], /dev ([^ ]+)/);
		if (!dev || skip[dev[1]])
			continue;
		let gw = match(defs[i], /via ([0-9.]+)/);
		return { wan_if: dev[1], wan_gw: gw ? gw[1] : null };
	}
	return null;
}

const UPLINK_KINDS = { cheburnet_usb: "usb", cheburnet_wifi: "wifi" };

function default_route(iface) {
	return filter(iface.route ?? [], (r) => r.target == "0.0.0.0" && r.mask == 0)[0];
}

function parse_link(iface) {
	let address = iface?.["ipv4-address"]?.[0], device = iface?.l3_device ?? iface?.device;
	if (!iface?.up || !device) return null;
	let hop = default_route(iface)?.nexthop;
	return {
		device,
		gateway: hop && hop != "0.0.0.0" ? hop : null,
		cidr: address ? sprintf("%s/%d", address.address, address.mask) : null,
	};
}

function uplink_kind(name, device) {
	return UPLINK_KINDS[name] ?? (match(device, /-sta[0-9]+$/) ? "wifi" : "cable");
}

function pick_uplink(dump, tunnel_ifs) {
	let best = null;
	for (let iface in dump?.interface ?? []) {
		let link = parse_link(iface);
		if (!link || !default_route(iface) || link.device in (tunnel_ifs ?? [])) continue;
		let metric = iface.metric ?? 0;
		if (!best || metric < best.metric || (metric == best.metric && iface.interface == "wan"))
			best = { ...link, metric, name: iface.interface, kind: uplink_kind(iface.interface, link.device) };
	}
	return best;
}

export { pick_wan_fallback, parse_link, pick_uplink };
