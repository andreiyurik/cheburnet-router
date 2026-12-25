import { validate_wifi, quote } from "../wifi/wifi.uc";
import { valid_lan_ip } from "../../preflight/preflight.uc";

const WIFI_SECTION = "cheburnet_uplink";
const WIFI_NET = "cheburnet_wifi";
const USB_NET = "cheburnet_usb";
const PARKED = "cheburnet_parked";
const METRICS = { usb: 20, wifi: 30 };
const BANDS = [ "2g", "5g", "6g" ];
const SECURITIES = [ "none", "psk2", "sae-mixed", "sae" ];
const USB_DRIVERS = [ "ipheth", "rndis_host", "cdc_ncm", "cdc_ether" ];

function bands() { return [ ...BANDS ]; }
function securities() { return [ ...SECURITIES ]; }

function is_usb_modem(driver) {
	return index(USB_DRIVERS, driver ?? "") >= 0;
}

function security_of(encryption) {
	if (!encryption?.enabled) return "none";
	let auth = encryption.authentication ?? [];
	if (length(encryption.wep) || index(auth, "802.1x") >= 0) return null;
	let sae = index(auth, "sae") >= 0, psk = index(auth, "psk") >= 0;
	if (sae) return psk ? "sae-mixed" : "sae";
	return psk && index(encryption.wpa ?? [], 2) >= 0 ? "psk2" : null;
}

function merge_scans(scans, own_ssids) {
	let found = {};
	for (let scan in scans)
		for (let cell in scan.results ?? []) {
			if (type(cell.ssid) != "string" || !length(cell.ssid) || cell.ssid in own_ssids) continue;
			let band = cell.band ? cell.band + "g" : scan.band;
			let security = security_of(cell.encryption), signal = cell.signal ?? -100;
			let net = found[cell.ssid] ??= { ssid: cell.ssid, bands: {} };
			let known = net.bands[band];
			if (!known || known.signal < signal)
				net.bands[band] = { signal, security };
		}
	let strongest = (net) => max(...map(values(net.bands), (b) => b.signal));
	return sort(values(found), (a, b) => strongest(b) - strongest(a));
}

function validate_join(net, radios) {
	let errors = [];
	if (index(BANDS, net.band) < 0 || index(SECURITIES, net.security) < 0)
		push(errors, "выберите сеть из списка заново");
	else {
		let creds = validate_wifi(net.ssid, net.security == "none" ? "no-password" : net.key);
		push(errors, ...creds.errors);
	}
	if (net.lan_ip != null && !valid_lan_ip(net.lan_ip))
		push(errors, "адрес роутера должен быть вида 192.168.X.Y");
	if (length(radios) < 2)
		push(errors, "у роутера один радиомодуль: он не может и принимать чужой Wi-Fi, и раздавать свой");
	else if (!length(filter(radios, (r) => r.band == net.band)))
		push(errors, "у роутера нет радиомодуля для этой сети");
	return errors;
}

function zone_ops(zone, network) {
	return {
		teardown: [ sprintf("del_list firewall.%s.network=%s", zone, quote(network)) ],
		setup: [ sprintf("add_list firewall.%s.network=%s", zone, quote(network)) ],
	};
}

function unpark_ops(ifaces) {
	let ops = [];
	for (let iface in ifaces)
		if (iface.parked)
			push(ops, sprintf("set wireless.%s.disabled='0'", iface.name),
				sprintf("delete wireless.%s.%s", iface.name, PARKED));
	return ops;
}

function drop_ops(zone) {
	return [ "delete wireless." + WIFI_SECTION, "delete network." + WIFI_NET, ...zone_ops(zone, WIFI_NET).teardown ];
}

function with_mask(address, current) {
	let mask = match(current ?? "", /\/[0-9]+/);
	return address + (mask ? mask[0] : "");
}

function lan_ops(ip, current) {
	if (type(current) != "array")
		return [ sprintf("set network.lan.ipaddr='%s'", with_mask(ip, current)) ];
	let addresses = [ with_mask(ip, current[0]), ...slice(current, 1) ];
	return [ "delete network.lan.ipaddr", ...map(addresses, (a) => sprintf("add_list network.lan.ipaddr='%s'", a)) ];
}

function build_join_plan(net, facts) {
	let errors = validate_join(net, facts.radios);
	if (length(errors)) return { ok: false, errors };
	let picked = filter(facts.radios, (r) => r.band == net.band)[0], radio = picked.name;
	let wifi = "wireless." + WIFI_SECTION, wan = "network." + WIFI_NET;
	let setup = [
		...unpark_ops(facts.ifaces),
		sprintf("set wireless.%s.disabled='0'", radio),
		sprintf("set %s=wifi-iface", wifi),
		sprintf("set %s.device='%s'", wifi, radio),
		sprintf("set %s.mode='sta'", wifi),
		sprintf("set %s.network='%s'", wifi, WIFI_NET),
		sprintf("set %s.ssid=%s", wifi, quote(net.ssid)),
		sprintf("set %s.encryption='%s'", wifi, net.security),
		...(net.security == "none" ? [] : [ sprintf("set %s.key=%s", wifi, quote(net.key)) ]),
	];
	for (let iface in facts.ifaces) {
		if (iface.name == WIFI_SECTION) continue;
		let active = !iface.disabled || iface.parked;
		if (iface.mode == "sta" && active)
			push(setup, sprintf("set wireless.%s.disabled='1'", iface.name));
		else if (iface.device == radio && active) {
			push(setup, sprintf("set wireless.%s.disabled='1'", iface.name));
			if (!picked.disabled)
				push(setup, sprintf("set wireless.%s.%s='1'", iface.name, PARKED));
		}
	}
	push(setup,
		sprintf("set %s=interface", wan),
		sprintf("set %s.proto='dhcp'", wan),
		sprintf("set %s.metric='%d'", wan, METRICS.wifi),
		...zone_ops(facts.wan_zone, WIFI_NET).setup);
	if (net.lan_ip != null)
		push(setup, ...lan_ops(net.lan_ip, facts.lan_ipaddr));
	return { ok: true, errors, radio, teardown: drop_ops(facts.wan_zone), setup };
}

function build_lan_plan(ip, facts) {
	if (!valid_lan_ip(ip)) return { ok: false, errors: [ "адрес роутера должен быть вида 192.168.X.Y" ] };
	return { ok: true, errors: [], teardown: [], setup: lan_ops(ip, facts.lan_ipaddr) };
}

function build_leave_plan(facts) {
	return { ok: true, errors: [], teardown: drop_ops(facts.wan_zone), setup: unpark_ops(facts.ifaces) };
}

function build_usb_plan(device, facts) {
	let wan = "network." + USB_NET, zone = zone_ops(facts.wan_zone, USB_NET);
	return { ok: true, errors: [], teardown: zone.teardown, setup: [
		sprintf("set %s=interface", wan),
		sprintf("set %s.proto='dhcp'", wan),
		sprintf("set %s.device=%s", wan, quote(device)),
		sprintf("set %s.metric='%d'", wan, METRICS.usb),
		...zone.setup,
	] };
}

function join_failure(log) {
	let start = rindex(log ?? "", "Set new config for phy");
	let recent = start >= 0 ? substr(log, start) : (log ?? "");
	let joined = rindex(recent, "CTRL-EVENT-CONNECTED");
	let after = joined >= 0 ? substr(recent, joined) : recent;
	if (index(after, "WRONG_KEY") >= 0) return "wrong_key";
	return joined >= 0 && index(after, "CTRL-EVENT-DISCONNECTED") < 0 ? "no_address" : "not_found";
}

export { WIFI_SECTION, WIFI_NET, USB_NET, PARKED, bands, securities, is_usb_modem, security_of, merge_scans,
         validate_join, build_join_plan, build_leave_plan, build_lan_plan, build_usb_plan, join_failure };
