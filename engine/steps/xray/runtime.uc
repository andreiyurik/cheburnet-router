import { access, chmod, readfile, writefile, rename, unlink } from "fs";
import { sh, shellquote, uci_batch } from "../../lib/proc.uc";
import { SERVICE, SOCKS_PORT, CONFIG_NAME, TUN_CONFIG_NAME, NET_IFACE, TUN, build_config, build_tun_config,
         owned_sections, route_sections, build_iface_ops, build_arm_ops, delete_ops } from "./xray.uc";

const ETC = getenv("ETC_CHEBURNET") ?? "/etc/cheburnet";
const STATE_DIR = getenv("STATE_DIR") ?? "/tmp/cheburnet";
const INITD = getenv("INITD_DIR") ?? "/etc/init.d";
const CONFIG = ETC + "/" + CONFIG_NAME;
const TUN_CONFIG = ETC + "/" + TUN_CONFIG_NAME;
const BACKUP = CONFIG + ".prev";
const PROBE_CACHE = STATE_DIR + "/xray-probe.json";
const PROBE_FRESH_S = 20;
const PROBE_URLS = split(getenv("PROBE_URLS") ?? "https://cp.cloudflare.com/generate_204 https://www.gstatic.com/generate_204", " ");

function succeeds(cmd) {
	return trim(sh(cmd + " >/dev/null 2>&1; echo $?")) == "0";
}

function component_ready() {
	return succeeds("command -v xray") && succeeds("command -v hev-socks5-tunnel");
}

function write_secret(path, text) {
	let tmp = path + ".tmp";
	unlink(tmp);
	if (writefile(tmp, "") == null || !chmod(tmp, 0o600) || writefile(tmp, text) !== length(text)) {
		unlink(tmp);
		return false;
	}
	return rename(tmp, path) === true;
}

function write_config(link) {
	let candidate = CONFIG + ".new.json";
	if (!write_secret(candidate, sprintf("%J\n", build_config(link)))) return "не удалось записать настройки VLESS";
	let check = sh(sprintf("xray run -test -config %s 2>&1; echo rc=$?", shellquote(candidate)));
	if (!match(check, /rc=0[[:space:]]*$/)) {
		unlink(candidate);
		return "Xray не принял настройки из ссылки: " + trim(replace(check, /rc=[0-9]+[[:space:]]*$/, ""));
	}
	if (!write_secret(TUN_CONFIG, sprintf("%J\n", build_tun_config())) || rename(candidate, CONFIG) !== true)
		return "не удалось записать настройки VLESS";
	return null;
}

function service(action) {
	return succeeds(sprintf("%s/%s %s", INITD, SERVICE, action));
}

function link_up() {
	return succeeds(sprintf("ip link show dev %s 2>/dev/null | grep -qE '[<,]UP[,>]'", TUN.device));
}

function processes_up() {
	return succeeds("pgrep xray") && succeeds("pgrep hev-socks5-tunnel");
}

function wait_link(seconds) {
	for (let i = 0; i < seconds; i++) {
		if (processes_up() && link_up()) return true;
		sh("sleep 1");
	}
	return false;
}

function restart_service() {
	unlink(PROBE_CACHE);
	service("enable");
	service("restart");
	return wait_link(10);
}

function remove_sections(sections) {
	for (let op in delete_ops(sections)) sh("uci -q " + op);
}

function apply_network(armed) {
	remove_sections(owned_sections());
	let rc = uci_batch(armed ? build_arm_ops() : build_iface_ops(), "network");
	if (rc == 0) sh("/etc/init.d/network reload >/dev/null 2>&1");
	return rc == 0;
}

function disarm() {
	remove_sections(route_sections());
	sh("uci commit network");
	sh("/etc/init.d/network reload >/dev/null 2>&1");
}

function teardown() {
	service("stop");
	service("disable");
	sh(sprintf("ifdown %s >/dev/null 2>&1", NET_IFACE));
	remove_sections(owned_sections());
	sh("uci commit network");
	sh("/etc/init.d/network reload >/dev/null 2>&1");
	for (let path in [ CONFIG, TUN_CONFIG, PROBE_CACHE ]) unlink(path);
}

function save_backup() {
	let text = readfile(CONFIG);
	return text == null || write_secret(BACKUP, text);
}

function restore_backup() {
	if (!access(BACKUP)) return false;
	write_secret(TUN_CONFIG, sprintf("%J\n", build_tun_config()));
	rename(BACKUP, CONFIG);
	return restart_service();
}

function drop_backup() {
	unlink(BACKUP);
}

function configured() {
	return access(CONFIG) === true;
}

function fetch_through(port) {
	for (let url in PROBE_URLS)
		if (succeeds(sprintf("curl -s -f -m 6 -o /dev/null -x socks5h://127.0.0.1:%d %s", port, shellquote(url))))
			return true;
	return false;
}

function probe() {
	let reason = !processes_up() ? "process" : !link_up() ? "route" : !fetch_through(SOCKS_PORT) ? "fetch" : null;
	return { ok: reason == null, reason };
}

function probe_and_remember() {
	let result = probe();
	writefile(PROBE_CACHE, sprintf("%J\n", { ...result, at: time() }));
	return result;
}

function remembered_probe() {
	let saved;
	try { saved = json(readfile(PROBE_CACHE) ?? ""); } catch (e) { saved = null; }
	if (type(saved?.at) != "int") return null;
	return { ok: saved.ok === true, fresh: time() - saved.at < PROBE_FRESH_S };
}

export { CONFIG, component_ready, write_config, restart_service, apply_network, disarm, teardown, save_backup,
         restore_backup, drop_backup, configured, processes_up, link_up, fetch_through, probe, probe_and_remember, remembered_probe };
