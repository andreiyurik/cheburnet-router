import { stdin, access, readlink, basename, writefile } from "fs";
import { sh, uci_batch } from "../../lib/proc.uc";
import { interface_link, online_via } from "../../lib/wan.uc";
import { cidr_overlap, suggest_lan } from "../../preflight/preflight.uc";
import { gather } from "./facts.uc";
import { WIFI_NET, USB_NET, build_join_plan, build_leave_plan, build_lan_plan, build_usb_plan, is_usb_modem, join_failure } from "./uplink.uc";

const ENGINE = getenv("ENGINE_DIR") ?? (sourcepath(0, true) + "/../..");
const ETC = getenv("ETC_CHEBURNET") ?? "/etc/cheburnet";
const SYS_NET = getenv("SYS_NET") ?? "/sys/class/net";
const REASON_FILE = getenv("REASON_FILE");
const JOIN_TRIES = 45;

function reason(code) {
	if (REASON_FILE) writefile(REASON_FILE, code + "\n");
}

function snapshot(action) {
	return trim(sh(sprintf("ucode -R %s/rollback/snapshot.uc %s >/dev/null 2>&1; echo $?", ENGINE, action))) == "0";
}

function refuse(errors) {
	die("uplink: " + join("; ", errors));
}

function write_plan(plan, configs) {
	for (let op in plan.teardown)
		uci_batch([ op ]);
	if (uci_batch(plan.setup) != 0) return false;
	for (let config in configs)
		if (uci_batch([], config) != 0) return false;
	return true;
}

function reload_network() {
	sh("/etc/init.d/network reload >/dev/null 2>&1");
	sh("/etc/init.d/firewall reload >/dev/null 2>&1");
}

function reapply_protection() {
	if (access(ETC + "/install.json"))
		sh(sprintf("ucode -R %s/install/reapply.uc >/dev/null 2>&1", ENGINE));
}

function wait_link(name) {
	for (let i = 0; i < JOIN_TRIES; i++) {
		sh("sleep 1");
		let link = interface_link(name);
		if (link?.cidr) return link;
	}
	return null;
}

function give_up(code, text) {
	reason(code);
	warn("uplink: " + text + " — возвращаю прежние настройки\n");
	if (!snapshot("restore"))
		warn("uplink: прежние настройки вернулись не полностью, см. logread\n");
	sh("ifup " + WIFI_NET + " >/dev/null 2>&1");
	reapply_protection();
	exit(1);
}

function join_wifi(net) {
	let facts = gather();
	if (!facts.wan_zone) refuse([ "не найдена зона wan в firewall" ]);
	let plan = build_join_plan(net, facts);
	if (!plan.ok) refuse(plan.errors);
	if (!snapshot("save")) refuse([ "не удалось сохранить копию настроек" ]);
	sh("ifdown " + WIFI_NET + " >/dev/null 2>&1");
	if (!write_plan(plan, [ "wireless", "network", "firewall" ]))
		give_up("config", "настройки не записались");
	print("uplink: подключаюсь к сети\n");
	reload_network();
	sh("ifup " + WIFI_NET + " >/dev/null 2>&1");
	let link = wait_link(WIFI_NET);
	if (!link)
		give_up(join_failure(sh("logread -e wpa_supplicant 2>/dev/null")), "подключиться не удалось");
	let lan = interface_link("lan");
	if (lan?.cidr && cidr_overlap(lan.cidr, link.cidr))
		give_up("lan_conflict:" + suggest_lan(link.cidr), "адреса чужой сети совпали с домашними");
	if (net.lan_ip != null)
		sh("/etc/init.d/dnsmasq restart >/dev/null 2>&1");
	snapshot("commit");
	reapply_protection();
	if (!online_via(link.device)) reason("no_internet");
	print("uplink: подключено\n");
}

function leave_wifi() {
	let facts = gather();
	if (!write_plan(build_leave_plan(facts), [ "wireless", "network", "firewall" ]))
		refuse([ "настройки не записались" ]);
	reload_network();
	reapply_protection();
	print("uplink: сеть забыта\n");
}

function move_lan(ip) {
	let plan = build_lan_plan(ip, gather());
	if (!plan.ok) refuse(plan.errors);
	sh("sleep 3");
	if (!write_plan(plan, [ "network" ]))
		refuse([ "адрес не записался" ]);
	sh("/etc/init.d/network restart >/dev/null 2>&1");
	wait_link("lan");
	sh("/etc/init.d/dnsmasq restart >/dev/null 2>&1");
	sh("/etc/init.d/firewall reload >/dev/null 2>&1");
	reapply_protection();
	print("uplink: адрес роутера сменён\n");
}

function plug_usb(device) {
	if (!match(device ?? "", /^[A-Za-z0-9_.-]{1,15}$/)) return;
	if (!is_usb_modem(basename(readlink(`${SYS_NET}/${device}/device/driver`) ?? ""))) return;
	let facts = gather();
	if (!facts.wan_zone) return;
	if (trim(sh("uci -q get network." + USB_NET + ".device")) != device) {
		if (!write_plan(build_usb_plan(device, facts), [ "network", "firewall" ])) exit(1);
		reload_network();
	}
	sh("ifup " + USB_NET + " >/dev/null 2>&1");
}

let action = ARGV[0];
if (action == "join") join_wifi(json(stdin.read("all")));
else if (action == "leave") leave_wifi();
else if (action == "lan") move_lan(ARGV[1]);
else if (action == "usb") plug_usb(ARGV[1]);
else die("uplink: join|leave|lan <адрес>|usb <устройство>");
