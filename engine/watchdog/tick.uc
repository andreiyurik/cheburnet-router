// tick.uc — ОДИН тик сторожа (импурно, router-side): собрать инварианты → решить → починить.
//   ucode -R tick.uc --cron   # каждую минуту; полная проверка раз в 5 минут, между ними — только автосмена
// ЧТО должно быть истинно — engine/invariants; ЧЕМ чинить — те же шаги, что зовёт установка
// (watchdog.repair_cmd, под юнитами). Здесь только склейка и лог.

import { readfile, writefile, access, mkdir, unlink, open } from "fs";
import { sh, shellquote } from "../lib/proc.uc";
import { online_via } from "../lib/wan.uc";
import { evaluate } from "../invariants/invariants.uc";
import { decide, repair_cmd, restart_tunnel_cmd, SETTLE_S } from "./watchdog.uc";
import { decide_failover, failover_order, find, name_of, mark_active, FAILOVER_AFTER } from "../profiles/profiles.uc";
import { load as profiles_load, save as profiles_save, conf_path } from "../profiles/store.uc";

const STATE_DIR = getenv("STATE_DIR")     ?? "/tmp/cheburnet";
const ETC       = getenv("ETC_CHEBURNET") ?? "/etc/cheburnet";
const STATE_FILE = STATE_DIR + "/watchdog.json";
const REFRESH_FILE = STATE_DIR + "/subscription-checked";
const REFRESH_EVERY = 86400;
const REFRESH_WHEN_DEAD = 3600;
const FAILOVER_FILE = STATE_DIR + "/failover.json";
let ENGINE = getenv("ENGINE_DIR") ?? (sourcepath(0, true) + "/..");

// busy() — идёт длинная операция движка? Конвенция та же, что у ubus-слоя: pid-файл + done-маркер
// (переиспользованный pid — реальный случай, поэтому done-маркер гасит проверку).
function busy() {
	if (access(STATE_DIR + "/done")) return false;
	let pid = trim(readfile(STATE_DIR + "/pid") ?? "");
	if (length(pid) == 0) return false;
	return trim(sh(sprintf("kill -0 %s 2>/dev/null; echo $?", pid))) == "0";
}

function load_cfg() {
	let raw = readfile(ETC + "/install.json");
	return (raw && substr(trim(raw), 0, 1) == "{") ? json(raw) : {};
}

function log(line) {
	sh(sprintf("logger -t cheburnet-watchdog %s", shellquote(line)));
}

if (!access(STATE_DIR)) mkdir(STATE_DIR, 0o755);
let turn = open(STATE_DIR + "/tick.lock", "w");
if (!turn.lock("xn")) exit(0);

let full = ARGV[0] != "--cron" || int(time() / 60) % 5 == 0;
if (!full) {
	let st = profiles_load();
	if (!st.open && !(st.auto && length(st.profiles) >= 2) && load_cfg().paused_auto !== true) exit(0);
}

// Факты собираем тем же gather, что зовут диагностика и тесты. Не собрались (нет команд, битый
// вывод) — молча выходим: сторож не имеет права действовать по недостоверным фактам.
let facts_raw = trim(sh(sprintf("ucode -R %s/invariants/gather.uc 2>/dev/null", ENGINE)));
if (substr(facts_raw, 0, 1) != "{")
	exit(0);

let raw_state = readfile(STATE_FILE);
let state = (raw_state && substr(trim(raw_state), 0, 1) == "{") ? json(raw_state) : {};

// uptime — первое число /proc/uptime (секунды). Не прочиталось → null: гейт не выдумываем.
// UPTIME_S — override только для host-тестов (tests/test_tick.uc), как STATE_DIR/ENGINE_DIR.
let up_m = match(trim(getenv("UPTIME_S") ?? readfile("/proc/uptime") ?? ""), /^([0-9]+)/);
let uptime = up_m ? int(up_m[1]) : null;

let facts = json(facts_raw);
let is_busy = busy();
let d = full ? decide(evaluate(facts), state, is_busy, uptime) : { action: null, log: [], state };

for (let i = 0; i < length(d.log); i++)
	log(d.log[i]);

if (d.action) {
	// Перечитываем install.json ПЕРЕД починкой: между сбором фактов и этим местом человек мог нажать
	// «Выключить защиту» (install/pause.uc) — вернуть ему маршрут в мёртвый туннель значило бы
	// отменить его решение и снова оставить дом без интернета.
	let cfg = load_cfg();
	let cmd = (cfg.paused === true) ? null : repair_cmd(d.action, cfg, ENGINE);
	if (cmd) {
		let rc = int(trim(sh(cmd + " >/dev/null 2>&1; echo $?")));
		// Успех не логируем: следующий тик либо промолчит (починилось), либо посчитает попытку.
		if (rc != 0)
			log(sprintf("починка (%s) вернула код %d", d.action, rc));
	}
}

writefile(STATE_FILE, sprintf("%J\n", d.state));

// --- автосмена сервера (engine/profiles) — только если инварианты сами ничего не чинили в этом тике ---

function switch_protocol(id) {
	let before = profiles_load();
	let reply = sh(sprintf("printf '%%s' %s | ucode -R %s/ubus/rpcd-cheburnet call activate_profile",
		shellquote(sprintf("%J", { id })), ENGINE));
	if (!match(reply, /"status": *"started"/)) return null;
	for (let i = 0; i < 200 && !access(STATE_DIR + "/done"); i++) sh("sleep 3");
	if (trim(readfile(STATE_DIR + "/done") ?? "") != "0") return false;
	let state = profiles_load();
	state.active = before.active;
	state.home = before.home;
	profiles_save(mark_active(state, id, time(), true));
	return true;
}

function run_locked(state, cmd) {
	if (busy()) return null;
	writefile(STATE_DIR + "/pid", trim(sh("echo $PPID")) + "\n");
	unlink(STATE_DIR + "/done");
	unlink(STATE_DIR + "/reason");
	writefile(STATE_DIR + "/state", state + "\n");
	writefile(STATE_DIR + "/operation", state + "\n");
	let rc = trim(sh(sprintf("%s >> %s/install.log 2>&1; echo $?", cmd, STATE_DIR)));
	writefile(STATE_DIR + "/done", rc + "\n");
	return rc == "0";
}

function switch_profile(id) {
	return run_locked("replacing-vpn", sprintf("ucode -R %s/install/replace_vpn.uc --profile %s --auto < %s", ENGINE, id, conf_path(id)));
}

function refresh_due(cfg) {
	if (is_busy || cfg.paused === true || (uptime != null && uptime < SETTLE_S) || !access(ETC + "/subscription"))
		return false;
	let last = int(trim(readfile(REFRESH_FILE) ?? "0")), age = time() - last;
	return age < 0 || age >= (facts.tunnel_alive === true ? REFRESH_EVERY : REFRESH_WHEN_DEAD);
}

if (full && !d.action && refresh_due(load_cfg())) {
	writefile(REFRESH_FILE, time() + "\n");
	if (run_locked("subscription", sprintf("ucode -R %s/profiles/refresh.uc", ENGINE)) === false)
		log("подписка не обновилась — серверы прежние");
}

function switch_to(st, id) {
	return find(st, id).protocol == facts.protocol ? switch_profile(id) : switch_protocol(id);
}

const CHECK_DEAD = 3;
function check(id) {
	return int(trim(sh(sprintf("ucode -R %s/profiles/check.uc %s >/dev/null 2>&1; echo $?", ENGINE, id))));
}

function resume_protection() {
	sh(sprintf("ucode -R %s/install/pause.uc --resume >/dev/null 2>&1", ENGINE));
}

function follow_address(cfg) {
	if (facts.protocol != "awg" || facts.tunnel_alive === true) return;
	let host = trim(sh("uci -q get network.awg0_peer.endpoint_host"));
	if (!length(host) || match(host, /^[0-9.]+$/) || index(host, ":") >= 0) return;
	let found = filter(split(sh(sprintf("resolveip -4 -t 5 %s 2>/dev/null", shellquote(host))), "\n"), (ip) => match(ip, /^[0-9.]+$/));
	let used = match(sh("awg show awg0 endpoints 2>/dev/null"), /[[:space:]]([0-9.]+):[0-9]+/)?.[1];
	if (!length(found) || used in found) return;
	log("у сервера сменился адрес — переподключаюсь");
	sh(restart_tunnel_cmd(cfg));
}

const HOME_STEADY = 3;
function return_home(st, steady) {
	if (!st.home || !full) return steady ?? 0;
	if (check(st.home) != 0) return 0;
	if ((steady ?? 0) + 1 < HOME_STEADY) return (steady ?? 0) + 1;
	let ok = switch_to(st, st.home);
	if (ok) log(sprintf("«%s» снова отвечает — вернулся на него", name_of(st, st.home)));
	return ok == null ? steady : 0;
}

function leave_open_mode(st, cfg) {
	if (!st.open || cfg.routing_opts?.mode == "travel") {
		resume_protection();
		log("интернет без VPN больше не разрешён — защита включена");
		return;
	}
	if (facts.tunnel_alive === true) {
		resume_protection();
		log("VPN снова отвечает — защита включена");
		return;
	}
	if (!full || !st.auto) return;
	let order = failover_order(st);
	for (let id in st.home ? [ st.home, ...filter(order, (o) => o != st.home) ] : order) {
		if (check(id) != 0) continue;
		resume_protection();
		if (switch_to(st, id)) log(sprintf("подключён «%s» — защита включена", name_of(st, id)));
		return;
	}
}

function fail_over(st, cfg, prev) {
	let may_switch = st.auto, open_allowed = st.open && cfg.routing_opts?.mode != "travel";
	let alive = facts.tunnel_alive === true;
	let wan = (!alive && (may_switch || open_allowed) && (prev.dead ?? 0) + 1 >= FAILOVER_AFTER) ? online_via(facts.wan_if) : null;
	let ctx = { st, eligible: may_switch, open: open_allowed, tunnel_alive: alive, wan_online: wan };
	for (let f = decide_failover(ctx, prev);; f = decide_failover(ctx, f.state)) {
		for (let line in f.log) log(line);
		if (!f.action) return f.state;
		if (f.action.open) {
			if (busy() || load_cfg().paused === true) return prev;
			sh(sprintf("ucode -R %s/install/pause.uc --auto >/dev/null 2>&1", ENGINE));
			return {};
		}
		let to = name_of(st, f.action.profile);
		if (check(f.action.profile) == CHECK_DEAD) {
			log(sprintf("«%s» тоже не отвечает", to));
			continue;
		}
		let ok = switch_to(st, f.action.profile);
		if (ok == null) return prev;
		if (ok) {
			log(sprintf("сервер «%s» недоступен — подключён «%s»", name_of(st, st.active) ?? "прежний", to));
			return {};
		}
		log(sprintf("«%s» тоже не ответил — прежний сервер возвращён", to));
		return f.state;
	}
}

let cfg = load_cfg(), profiles = profiles_load();
let settled = uptime == null || uptime >= SETTLE_S;
if (!d.action && !is_busy && !busy() && settled && facts.protocol in [ "awg", "vless" ]) {
	let saved = readfile(FAILOVER_FILE), prev = (saved && substr(trim(saved), 0, 1) == "{") ? json(saved) : {};
	let next = {};
	if (cfg.paused !== true) {
		follow_address(cfg);
		next = fail_over(profiles, cfg, prev);
		if (facts.tunnel_alive === true && profiles.auto) next.home_steady = return_home(profiles, prev.home_steady);
	} else if (cfg.paused_auto === true) {
		follow_address(cfg);
		leave_open_mode(profiles, cfg);
	}
	writefile(FAILOVER_FILE, sprintf("%J\n", next));
}
exit(0);
