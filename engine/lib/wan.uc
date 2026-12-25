import { sh, shellquote } from "./proc.uc";
import { pick_wan_fallback, pick_uplink, parse_link } from "./route.uc";
import { parse_wan_route } from "../preflight/parse.uc";
import { tunnel_ifs } from "../install/install.uc";

function parse(text) {
	return substr(trim(text), 0, 1) == "{" ? json(text) : null;
}

function interface_link(name) {
	return parse_link(parse(sh(sprintf("ubus call network.interface.%s status 2>/dev/null", name))));
}

function current_uplink() {
	return pick_uplink(parse(sh("ubus call network.interface dump 2>/dev/null")), tunnel_ifs());
}

function detect_wan() {
	let dump = parse(sh("ubus call network.interface dump 2>/dev/null"));
	if (!dump) {
		let wan = parse_wan_route(sh("ubus call network.interface.wan status 2>/dev/null"));
		if (wan) return wan;
	}
	let up = pick_uplink(dump, tunnel_ifs());
	return up ? { wan_if: up.device, wan_gw: up.gateway }
		: pick_wan_fallback(sh("ip -4 route show default 2>/dev/null"), tunnel_ifs());
}

function online_via(device) {
	if (!device) return false;
	let from = shellquote(device);
	return trim(sh(sprintf("ping -c 1 -W 3 -I %s 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 3 -I %s 8.8.8.8 >/dev/null 2>&1; echo $?", from, from))) == "0";
}

function wait_wan_default(tries) {
	let n = tries ?? 10;
	for (let i = 0; i <= n; i++) {
		if (pick_wan_fallback(sh("ip -4 route show default 2>/dev/null"), tunnel_ifs()) != null)
			return true;
		if (i == 0)
			sh("ifup wan >/dev/null 2>&1");
		sh("sleep 1");
	}
	return false;
}

export { interface_link, current_uplink, detect_wan, online_via, wait_wan_default };
