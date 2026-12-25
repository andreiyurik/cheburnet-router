// test_tick.uc — host-тест тика сторожа: автосмена AWG-сервера (engine/profiles) в sandbox.
//   ucode -R engine/watchdog/tests/test_tick.uc
// Факты и replace_vpn.uc — заглушки (ENGINE_DIR), ping/logger — стабы в PATH; решение — настоящее.

import { test, eq, ok, deep_eq, summary } from "../../lib/assert.uc";
import { sh } from "../../lib/proc.uc";
import { writefile, readfile, mkdir, access, unlink } from "fs";

const TICK = sourcepath(0, true) + "/../tick.uc";
const SB = trim(sh("mktemp -d"));
if (substr(SB, 0, 1) != "/") die("mktemp -d не дал sandbox");
const STATE = SB + "/state", ETC = SB + "/etc", BIN = SB + "/bin", ENG = SB + "/engine";

// PID живого процесса (сам тест): $PPID дочернего sh — это ucode.
const LIVE_PID = trim(sh("echo $PPID"));

function shq(s) { return "'" + replace(s ?? "", "'", "'\\''") + "'"; }

// setup(o) — sandbox: o.alive (туннель), o.wan (ping), o.replace_rc, o.auto, o.paused.
function setup(o) {
	sh(sprintf("rm -rf %s/*.log %s/syslog", SB, SB));
	sh(sprintf("rm -rf %s %s %s %s; mkdir -p %s %s %s %s/invariants %s/install %s/ubus %s/profiles %s/profiles",
		STATE, ETC, BIN, ENG, STATE, ETC, BIN, ENG, ENG, ENG, ENG, ETC));
	writefile(ENG + "/ubus/rpcd-cheburnet", sprintf("import { stdin, writefile } from \"fs\";\nwritefile(%s, join(\" \", ARGV) + \"|\" + stdin.read(\"all\"));\nwritefile(%s, \"%d\\n\");\nprint('{ \"status\": \"started\" }');\n",
		shq(SB + "/rpc.log"), shq(STATE + "/done"), o.replace_rc ?? 0));
	writefile(ENG + "/invariants/gather.uc", sprintf("print(%s);\n", shq(sprintf("%J",
		{ installed: false, protocol: o.protocol ?? "awg", tunnel_alive: o.alive === true, wan_if: "eth0" }))));
	writefile(ENG + "/install/replace_vpn.uc", sprintf(
		"import { writefile, readfile } from \"fs\";\n" +
		"writefile(%s, (readfile(%s) ?? \"\") + join(\" \", ARGV) + \"\\n\");\nexit(%d);\n",
		shq(SB + "/replace.log"), shq(SB + "/replace.log"), o.replace_rc ?? 0));
	// o.grab — пока сторож пингует, панель запускает свою операцию (берёт замок pid без done).
	writefile(BIN + "/ping", sprintf("#!/bin/sh\necho ping >> %s\n%sexit %d\n", shq(SB + "/ping.log"),
		o.grab ? sprintf("echo %s > %s/pid; rm -f %s/done\n", LIVE_PID, STATE, STATE) : "", o.wan === false ? 1 : 0));
	writefile(BIN + "/logger", sprintf("#!/bin/sh\nshift 2\necho \"$*\" >> %s\n", shq(SB + "/syslog")));
	sh(sprintf("chmod +x %s/ping %s/logger", BIN, BIN));
	writefile(ETC + "/install.json", sprintf("%J", { protocol: o.protocol ?? "awg", paused: o.paused === true,
		paused_auto: o.paused_auto === true, routing_opts: { mode: o.mode ?? "home" } }));
	writefile(ENG + "/profiles/check.uc", sprintf("import { writefile, readfile } from 'fs';\nwritefile('%s/check.log', (readfile('%s/check.log') ?? '') + ARGV[0] + ' ');\nexit(%J[ARGV[0]] ?? 2);\n", SB, SB, o.checks ?? {}));
	writefile(ENG + "/install/pause.uc", sprintf("import { writefile } from 'fs'; writefile('%s/pause.log', ARGV[0]);", SB));
	writefile(BIN + "/uci", sprintf("#!/bin/sh\necho %s\n", o.host ?? "192.0.2.1"));
	writefile(BIN + "/awg", "#!/bin/sh\nprintf 'KEY\\t192.0.2.1:5182\\n'\n");
	writefile(BIN + "/resolveip", sprintf("#!/bin/sh\necho %s\n", o.address ?? "192.0.2.1"));
	for (let name in [ "ifup", "ifdown" ]) writefile(BIN + "/" + name, sprintf("#!/bin/sh\necho %s $1 >> %s/net.log\n", name, SB));
	sh(sprintf("chmod +x %s/*", BIN));
	writefile(ETC + "/profiles.json", sprintf("%J", { profiles: [ { id: "p1", name: "Германия" },
		{ id: "p2", name: "Нидерланды", protocol: o.other ?? "awg" } ],
		active: "p1", auto: o.auto ?? true, open: o.open === true, home: o.home, next_id: 3 }));
	writefile(ETC + "/profiles/p2.conf", "[Interface]\n");
}

function tick() {
	sh(sprintf("PATH=%s:$PATH STATE_DIR=%s ETC_CHEBURNET=%s ENGINE_DIR=%s UPTIME_S=9999 ucode -R %s",
		BIN, STATE, ETC, ENG, TICK));
}
function ticks(n) { for (let i = 0; i < n; i++) tick(); }
function syslog() { return readfile(SB + "/syslog") ?? ""; }

test("туннель мёртв 3 тика, WAN жив → replace_vpn.uc --profile p2 --auto; итог в журнале", () => {
	setup({});
	ticks(2);
	ok(!access(SB + "/replace.log"), "две неудачи — ещё не повод");
	ok(!access(SB + "/ping.log"), "пока решение не зависит от WAN, его не пингуем");
	tick();
	eq(trim(readfile(SB + "/replace.log") ?? ""), "--profile p2 --auto");
	ok(index(syslog(), "сервер «Германия» недоступен — подключён «Нидерланды»") >= 0, syslog());
	eq(trim(readfile(STATE + "/done") ?? ""), "0", "под замком pid/done — панель видит операцию");
	deep_eq(json(readfile(STATE + "/failover.json")), {}, "нашёлся рабочий — счёт заново");
});

test("нет домашнего интернета → серверы не перебираются", () => {
	setup({ wan: false });
	ticks(4);
	ok(!access(SB + "/replace.log"), "дело не в сервере");
	ok(index(syslog(), "нет домашнего интернета") >= 0);
});

test("новый сервер не ответил → журнал говорит, что прежний возвращён", () => {
	setup({ replace_rc: 1 });
	ticks(3);
	ok(index(syslog(), "«Нидерланды» тоже не ответил") >= 0, syslog());
});

test("панель взяла замок, пока сторож пинговал → сторож не запускает вторую замену поверх", () => {
	setup({ grab: true });
	ticks(3);
	ok(!access(SB + "/replace.log"), "две замены разом перетёрли бы снимок друг друга");
	eq(json(readfile(STATE + "/failover.json")).dead, 2, "кандидат не потрачен — следующий тик попробует снова");
});

test("автосмена выключена / не AWG / аварийный режим / туннель жив → ничего", () => {
	for (let o in [ { auto: false }, { protocol: "reality" }, { paused: true }, { alive: true } ]) {
		setup(o);
		ticks(4);
		ok(!access(SB + "/replace.log"), sprintf("%J", o));
	}
});

test("следующий сервер другого протокола → смена туннеля целиком, отметка «сама»", () => {
	setup({ other: "vless" });
	ticks(3);
	eq(readfile(SB + "/rpc.log"), "call activate_profile|{ \"id\": \"p2\" }");
	ok(!access(SB + "/replace.log"));
	let st = json(readfile(ETC + "/profiles.json"));
	eq(st.active, "p2");
	eq(st.last_switch.auto, true);
	eq(st.last_switch.from, "Германия");
});

test("другой протокол не поднялся → прежний сервер остаётся активным", () => {
	setup({ other: "vless", replace_rc: 1 });
	ticks(3);
	eq(json(readfile(ETC + "/profiles.json")).active, "p1");
	ok(index(syslog(), "«Нидерланды» тоже не ответил") >= 0, syslog());
});

test("активен VLESS: автосмена работает так же", () => {
	setup({ protocol: "vless", other: "vless" });
	ticks(3);
	eq(trim(readfile(SB + "/replace.log") ?? ""), "--profile p2 --auto");
});

function with_subscription(o) {
	setup(o);
	writefile(ETC + "/subscription", "https://sub.example.com/x\n");
	writefile(ENG + "/profiles/refresh.uc", sprintf("import { writefile, readfile } from \"fs\";\nwritefile(%s, (readfile(%s) ?? \"\") + \"r\");\nexit(%d);\n",
		shq(SB + "/refresh.log"), shq(SB + "/refresh.log"), o.refresh_rc ?? 0));
}
function checked(age) { writefile(STATE + "/subscription-checked", (time() - age) + "\n"); }
function refreshed() { return length(readfile(SB + "/refresh.log") ?? ""); }

test("подписка: обновляется раз в сутки, при мёртвом туннеле — раз в час", () => {
	with_subscription({ alive: true });
	tick(); eq(refreshed(), 1);
	tick(); eq(refreshed(), 1);
	checked(80000); tick(); eq(refreshed(), 1);
	checked(86401); tick(); eq(refreshed(), 2);
	eq(trim(readfile(STATE + "/done")), "0");
	with_subscription({ alive: false, auto: false });
	checked(3000); tick(); eq(refreshed(), 0);
	checked(3700); tick(); eq(refreshed(), 1);
});

test("подписка: не на паузе, не поверх чужой операции, неудача — в журнал", () => {
	with_subscription({ alive: true, paused: true });
	tick(); eq(refreshed(), 0);
	with_subscription({ alive: true });
	writefile(STATE + "/pid", LIVE_PID + "\n");
	tick(); eq(refreshed(), 0);
	with_subscription({ alive: true, refresh_rc: 1 });
	tick();
	ok(index(syslog(), "подписка не обновилась") >= 0, syslog());
	setup({ alive: true });
	tick(); eq(refreshed(), 0, "подписки нет — ничего не качаем");
});

function seen(name) { return trim(readfile(SB + "/" + name) ?? ""); }

test("запасной не отвечает на проверку → туннель не дёргаем", () => {
	setup({ checks: { p2: 3 } });
	ticks(3);
	eq(seen("check.log"), "p2");
	ok(!access(SB + "/replace.log"), "мёртвый сервер отсеян без переключения");
	ok(index(syslog(), "«Нидерланды» тоже не отвечает") >= 0, syslog());
	ok(!access(SB + "/pause.log"), "без разрешения интернет мимо VPN не пускаем");
});

test("интернет без VPN: все молчат и это разрешено; в поездке — никогда", () => {
	setup({ checks: { p2: 3 }, open: true });
	ticks(3);
	eq(seen("pause.log"), "--auto");
	setup({ auto: false, open: true });
	ticks(3);
	eq(seen("pause.log"), "--auto", "и с одним сервером, без автосмены");
	setup({ auto: false, open: true, mode: "travel" });
	ticks(4);
	ok(!access(SB + "/pause.log"));
	setup({ auto: false, open: true, wan: false });
	ticks(4);
	ok(!access(SB + "/pause.log"), "нет самого интернета — открывать нечего");
});

test("защита возвращается сама, но только если снял её сторож", () => {
	setup({ paused: true, paused_auto: true, open: true, alive: true });
	tick();
	eq(seen("pause.log"), "--resume");
	setup({ paused: true, alive: true });
	tick();
	ok(!access(SB + "/pause.log"), "человек выключил — человек и включит");
	setup({ paused: true, paused_auto: true, open: true, checks: { p2: 0 } });
	tick();
	eq(seen("pause.log"), "--resume");
	eq(seen("replace.log"), "--profile p2 --auto", "ожил запасной — подключаем его");
	setup({ paused: true, paused_auto: true, open: true, checks: { p2: 3 } });
	tick();
	ok(!access(SB + "/pause.log"));
});

test("разрешение на интернет без VPN отозвано или включена поездка → защита возвращается", () => {
	for (let o in [ { open: false }, { open: true, mode: "travel" } ]) {
		setup({ paused: true, paused_auto: true, auto: false, ...o });
		tick();
		eq(seen("pause.log"), "--resume", sprintf("%J", o));
	}
	setup({ paused: true, paused_auto: true, auto: false, open: true });
	tick();
	ok(!access(SB + "/pause.log"));
});

test("возврат на прежний сервер: только после трёх удачных проверок подряд", () => {
	setup({ alive: true, home: "p2", checks: { p2: 0 } });
	ticks(2);
	ok(!access(SB + "/replace.log"), "мигающему серверу не верим");
	tick();
	eq(seen("replace.log"), "--profile p2 --auto");
	ok(index(syslog(), "«Нидерланды» снова отвечает") >= 0, syslog());
	setup({ alive: true, home: "p2", checks: { p2: 3 } });
	ticks(4);
	ok(!access(SB + "/replace.log"));
	setup({ alive: true, checks: { p2: 0 } });
	ticks(4);
	eq(seen("check.log"), "", "возвращаться некуда — никого не проверяем");
});

test("у сервера сменился адрес → переподключение; прежний адрес, живой туннель и голый IP — нет", () => {
	setup({ host: "home.example.com", address: "198.51.100.7", auto: false });
	tick();
	eq(seen("net.log"), "ifdown awg0\nifup awg0");
	for (let o in [ { host: "home.example.com" }, { host: "192.0.2.9", address: "198.51.100.7" },
	                { host: "home.example.com", address: "198.51.100.7", alive: true }, { host: "home.example.com", address: "''" } ]) {
		setup({ auto: false, ...o });
		tick();
		eq(seen("net.log"), "", sprintf("%J", o));
	}
});

test("второй тик не идёт поверх первого", () => {
	setup({ alive: true, home: "p2", checks: { p2: 0 } });
	writefile(ENG + "/profiles/check.uc", sprintf("import { writefile, readfile } from 'fs'; writefile('%s/check.log', (readfile('%s/check.log') ?? '') + 'x'); sleep(1500);", SB, SB));
	sh(sprintf("PATH=%s:$PATH STATE_DIR=%s ETC_CHEBURNET=%s ENGINE_DIR=%s UPTIME_S=9999 ucode -R %s >/dev/null 2>&1 & sleep 1", BIN, STATE, ETC, ENG, TICK));
	tick();
	eq(seen("check.log"), "x");
	sh("sleep 1");
});

let rc = summary();
sh(sprintf("rm -rf %s", SB));
exit(rc);
