import { stdin, readfile, writefile } from "fs";
import { run_stdin } from "../lib/proc.uc";
import { current_uplink } from "../lib/wan.uc";
import { conf_protocol } from "../install/install.uc";
import { load_subscription } from "./download.uc";
import { save_subscription, subscription_url } from "./store.uc";

const ENGINE = getenv("ENGINE_DIR") ?? (sourcepath(0, true) + "/..");
const ETC = getenv("ETC_CHEBURNET") ?? "/etc/cheburnet";
const REASON_FILE = getenv("REASON_FILE");

function give_up(text) {
	if (REASON_FILE) writefile(REASON_FILE, "subscription:" + text + "\n");
	warn("подписка: " + text + "\n");
	exit(1);
}

let url = ARGV[0] == "--set" ? trim(stdin.read("all") ?? "") : subscription_url();
if (!url) give_up("подписка не сохранена");

let answer = load_subscription(url);
if (!answer.ok) {
	let uplink = current_uplink();
	if (uplink) {
		let direct = load_subscription(url, uplink.device);
		if (direct.ok) answer = direct;
	}
}
if (!answer.ok) give_up(answer.error);

let change = save_subscription(url, answer.servers).change;
printf("подписка: серверов %d, пропущено %d\n", length(answer.servers), answer.skipped);

let cfg = json(readfile(ETC + "/install.json") ?? "{}");
if (change && cfg.protocol == "vless" && cfg.paused !== true)
	if (run_stdin(sprintf("ucode -R %s/install/replace_vpn.uc --profile %s", ENGINE, change.id), change.link) != 0)
		warn("подписка: новые настройки подключённого сервера не ответили, оставлены прежние\n");
