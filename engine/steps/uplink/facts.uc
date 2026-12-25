import { cursor } from "uci";
import { PARKED } from "./uplink.uc";

function gather() {
	let uci = cursor(getenv("UCI_CONFIG_DIR"));
	let facts = { radios: [], ifaces: [], wan_zone: null, lan_ipaddr: uci.get("network", "lan", "ipaddr") };
	uci.foreach("wireless", "wifi-device", (s) => push(facts.radios, { name: s[".name"], band: s.band ?? "2g", disabled: s.disabled == "1" }));
	uci.foreach("wireless", "wifi-iface", (s) => push(facts.ifaces, {
		name: s[".name"], device: s.device, mode: s.mode ?? "ap", ssid: s.ssid,
		disabled: s.disabled == "1", parked: s[PARKED] == "1",
	}));
	uci.foreach("firewall", "zone", (s) => { if (s.name == "wan") facts.wan_zone ??= s[".name"]; });
	return facts;
}

export { gather };
