import { access, chmod, open, unlink, writefile } from "fs";
import { sh, shellquote } from "../lib/proc.uc";
import { detect_wan } from "../lib/wan.uc";
import { parse_awg_conf, build_check_conf } from "../steps/vpn/vpn.uc";
import { parse_link, build_check_config, CHECK_PORT } from "../steps/xray/xray.uc";
import { fetch_through } from "../steps/xray/runtime.uc";
import { find } from "./profiles.uc";
import { load, read_conf } from "./store.uc";

const STATE_DIR = getenv("STATE_DIR") ?? "/tmp/cheburnet";
const DEVICE = "cbcheck0";
const CODE = { alive: 0, unknown: 2, dead: 3 };
const WAIT_S = 8;
const CHECK_MARK = 99, CHECK_TABLE = 99, CHECK_PRIORITY = 9000;
const CHECK_RULE = `fwmark ${CHECK_MARK} lookup ${CHECK_TABLE} pref ${CHECK_PRIORITY}`;

function run_ok(cmd) {
	return trim(sh(cmd + " >/dev/null 2>&1; echo $?")) == "0";
}

function secret_file(name, text) {
	let path = STATE_DIR + "/" + name;
	unlink(path);
	writefile(path, "");
	chmod(path, 0o600);
	writefile(path, text);
	return path;
}

function close_bypass() {
	sh(`ip rule del ${CHECK_RULE} 2>/dev/null; ip route flush table ${CHECK_TABLE} 2>/dev/null`);
}

function open_bypass() {
	let wan = detect_wan();
	if (!wan) return false;
	close_bypass();
	let via = wan.wan_gw ? "via " + shellquote(wan.wan_gw) : "";
	return run_ok(`ip route add default ${via} dev ${shellquote(wan.wan_if)} table ${CHECK_TABLE}`)
		&& run_ok(`ip rule add ${CHECK_RULE}`);
}

function check_awg(conf) {
	let path = secret_file("check.conf", build_check_conf(parse_awg_conf(conf), CHECK_MARK));
	sh(`ip link del ${DEVICE} 2>/dev/null`);
	let ready = run_ok(`ip link add ${DEVICE} type amneziawg`)
		&& run_ok(`awg setconf ${DEVICE} ${shellquote(path)}`) && run_ok(`ip link set ${DEVICE} up`);
	unlink(path);
	let verdict = ready ? "dead" : "unknown";
	for (let i = 0; ready && i < WAIT_S && verdict != "alive"; i++) {
		sh("sleep 1");
		if (match(sh(`awg show ${DEVICE} latest-handshakes 2>/dev/null`), /[[:space:]][1-9][0-9]*/)) verdict = "alive";
	}
	sh(`ip link del ${DEVICE} 2>/dev/null`);
	return verdict;
}

function check_vless(conf) {
	let link = parse_link(conf);
	if (!link.ok || !run_ok("command -v xray")) return "unknown";
	let path = secret_file("check.json", sprintf("%J\n", build_check_config(link, CHECK_MARK)));
	let pid = trim(sh(`xray run -config ${shellquote(path)} >/dev/null 2>&1 & echo $!`));
	sh("sleep 2");
	let started = run_ok(`kill -0 ${pid}`), alive = started && fetch_through(CHECK_PORT);
	sh(`kill ${pid} 2>/dev/null`);
	unlink(path);
	return alive ? "alive" : started ? "dead" : "unknown";
}

let profile = find(load(), ARGV[0]), conf = profile ? read_conf(profile.id) : null;
if (!conf) exit(CODE.unknown);
if (!access(STATE_DIR)) sh("mkdir -p " + shellquote(STATE_DIR));
let guard = open(STATE_DIR + "/check.lock", "w");
guard.lock("x");
let verdict = !open_bypass() ? "unknown" : profile.protocol == "vless" ? check_vless(conf) : check_awg(conf);
close_bypass();
print(verdict, "\n");
exit(CODE[verdict]);
