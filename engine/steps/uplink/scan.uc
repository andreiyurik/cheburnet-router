import { sh, shellquote } from "../../lib/proc.uc";
import { gather } from "./facts.uc";
import { merge_scans } from "./uplink.uc";

let facts = gather();
let own = map(filter(facts.ifaces, (i) => i.mode == "ap" && !i.disabled), (i) => i.ssid);
let scans = map(facts.radios, (radio) => {
	let raw = trim(sh(sprintf("ubus -t 40 call iwinfo scan %s 2>/dev/null", shellquote(sprintf("%J", { device: radio.name })))));
	return { band: radio.band, results: substr(raw, 0, 1) == "{" ? json(raw).results : null };
});
if (!length(filter(scans, (s) => s.results != null))) die("uplink: ни одно радио не ответило на поиск");
print(sprintf("%J\n", { networks: merge_scans(scans, own) }));
