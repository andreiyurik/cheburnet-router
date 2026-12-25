// preflight.uc — гейткипер железа/версии/зависимостей: evaluate(facts, req) → отчёт (чистая логика,
// тесты: tests/). Факты собирает gather.uc (импурно, QEMU). Подробно: [[reliability]], [[hardware-requirements]].

// Требования по умолчанию.
// ИНВАРИАНТ: пороги калиброваны по MemTotal/свободному overlay, а не по паспорту железа — kernel
// резервирует память сверх MemTotal, и паспортный порог отказывал бы поддерживаемому железу
// (замер и разбор: [[hardware-requirements]]).
const REQUIREMENTS = {
	arch: [ "arm", "aarch64", "mips", "mipsel", "x86_64" ],
	min_openwrt: "25.12",   // apk-based ветка OpenWrt
	min_flash_mb: 16,       // пакеты + конфиги влезут
	min_ram_mb: 112,        // dnsmasq + awg не упадут под нагрузкой
	deps: [ "kmod-amneziawg", "https-dns-proxy", "dnsmasq" ],
};

// resolve_req(req) — REQUIREMENTS, перекрытые переданными значениями (известные ключи).
function resolve_req(req) {
	let r = {};
	for (let k in REQUIREMENTS)
		r[k] = REQUIREMENTS[k];
	if (req)
		for (let k in req)
			if (exists(REQUIREMENTS, k))
				r[k] = req[k];
	return r;
}

// default_requirements() — копия дефолтных требований (для gather/UI; источник правды списка
// зависимостей и порогов — здесь, чтобы не разъезжалось между модулями).
function default_requirements() {
	return resolve_req(null);
}

// cmp_version(a, b) → -1|0|1. Точечные числовые версии; SNAPSHOT новее любого релиза.
function cmp_version(a, b) {
	if (a == b) return 0;
	if (a == "SNAPSHOT") return 1;
	if (b == "SNAPSHOT") return -1;
	let pa = split(a, "."), pb = split(b, ".");
	let n = (length(pa) > length(pb)) ? length(pa) : length(pb);
	for (let i = 0; i < n; i++) {
		let x = int(pa[i] ?? "0"); // отсутствующий сегмент → 0 (25.12 vs 25.12.0)
		let y = int(pb[i] ?? "0");
		if (x > y) return 1;
		if (x < y) return -1;
	}
	return 0;
}

// ip4_to_int(ip) → целое или null, если не валидный IPv4-литерал.
function ip4_to_int(ip) {
	let p = split(ip, ".");
	if (length(p) != 4) return null;
	let n = 0;
	for (let i = 0; i < 4; i++) {
		if (!match(p[i], /^[0-9]+$/)) return null;
		let o = int(p[i]);
		if (o < 0 || o > 255) return null;
		n = n * 256 + o; // без bitwise: 64-бит ucode-int держит 2^32 точно
	}
	return n;
}

function parse_cidr(c) {
	let parts = split(c, "/");
	if (length(parts) != 2) return null;
	let ip = ip4_to_int(parts[0]);
	if (ip == null || !match(parts[1], /^[0-9]+$/)) return null;
	let pfx = int(parts[1]);
	if (pfx < 0 || pfx > 32) return null;
	return { ip: ip, pfx: pfx };
}

// cidr_overlap(a, b) → true, если две IPv4-подсети пересекаются. Сравниваем сетевые части
// по меньшему префиксу: если совпали — одна вложена в другую (или равны) → пересечение.
// Непарсимый вход → false: не выдаём ложный «конфликт» из-за неизвестного формата.
function cidr_overlap(a, b) {
	let A = parse_cidr(a), B = parse_cidr(b);
	if (!A || !B) return false;
	let p = (A.pfx < B.pfx) ? A.pfx : B.pfx;
	let div = 1;
	for (let i = 0; i < 32 - p; i++) div = div * 2; // 2^(host-битов)
	return int(A.ip / div) == int(B.ip / div);       // int(x/div) = обнуление младших битов
}

function valid_lan_ip(ip) {
	let m = match(ip ?? "", /^192\.168\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m) return false;
	let x = int(m[1]), y = int(m[2]);
	return x >= 0 && x <= 255 && y >= 1 && y <= 254;
}

const LAN_CANDIDATES = [ 2, 3, 4, 8, 9, 10, 11 ];

function suggest_lan(wan_cidr, lan_cidr) {
	for (let octet in LAN_CANDIDATES) {
		let net = sprintf("192.168.%d.0/24", octet);
		if (!cidr_overlap(net, wan_cidr) && !cidr_overlap(net, lan_cidr))
			return sprintf("192.168.%d.1", octet);
	}
	return null;
}

function lan_move_error(ip, lan_cidr, wan_cidr) {
	if (!valid_lan_ip(ip))
		return "адрес должен быть вида 192.168.X.Y, например 192.168.2.1";
	let lan = split(lan_cidr ?? "", "/");
	if (ip == lan[0])
		return "у роутера уже этот адрес";
	if (cidr_overlap(sprintf("%s/%s", ip, lan[1] ?? "24"), wan_cidr))
		return sprintf("этот адрес занят сетью, откуда приходит интернет (%s), выберите другой", wan_cidr);
	return null;
}

// check(id, ok, detail, fix, severity) — один результат; fix только при провале. severity: "hard"
// (дефолт: arch/версия/пакеты — apk просто не найдёт файлы, пропуск обещал бы невозможное) |
// "soft" (флеш/RAM впритык — установка может пройти; пропускается осознанно, accept_risk).
function check(id, ok, detail, fix, severity) {
	return { id: id, ok: ok, detail: detail, fix: ok ? null : fix,
	         severity: severity ?? "hard" };
}

// evaluate(facts, req) → { passed, checks, hard_failed, soft_failed, overridable }. passed=false →
// движок систему не трогает; overridable = все провалы soft → владелец вправе поставить как есть.
// facts: { arch, openwrt_version, flash_free_mb, ram_total_mb, deps_installable: {pkg: bool}, uplink, lan_cidr, wan_cidr }
function evaluate(facts, req) {
	let r = resolve_req(req);
	let checks = [];

	// arch
	push(checks, check("arch", index(r.arch, facts.arch) >= 0,
		sprintf("arch = %s", facts.arch ?? "?"),
		sprintf("нужна одна из поддерживаемых: %s", join(", ", r.arch))));

	// версия OpenWrt
	let ver = facts.openwrt_version ?? "";
	push(checks, check("openwrt", ver != "" && cmp_version(ver, r.min_openwrt) >= 0,
		sprintf("OpenWrt %s", ver != "" ? ver : "?"),
		sprintf("нужна версия ≥ %s (apk-based)", r.min_openwrt)));

	// флеш (soft: не хватило — apk честно упадёт, установка откатится)
	let flash = facts.flash_free_mb ?? -1;
	push(checks, check("flash", flash >= r.min_flash_mb,
		sprintf("свободный флеш ≈ %d МБ", flash),
		sprintf("нужно ≥ %d МБ свободно", r.min_flash_mb), "soft"));

	// RAM (soft: мало памяти = риск OOM под нагрузкой, а не невозможность установки)
	let ram = facts.ram_total_mb ?? -1;
	push(checks, check("ram", ram >= r.min_ram_mb,
		sprintf("RAM ≈ %d МБ", ram),
		sprintf("нужно ≥ %d МБ", r.min_ram_mb), "soft"));

	// зависимости устанавливаются — ГЛАВНЫЙ чек: иначе install упрётся на середине
	let di = facts.deps_installable ?? {};
	let missing = [];
	for (let i = 0; i < length(r.deps); i++) {
		let d = r.deps[i];
		if (di[d] !== true)
			push(missing, d);
	}
	push(checks, check("deps", length(missing) == 0,
		length(missing) == 0 ? sprintf("все зависимости ставятся (%d)", length(r.deps))
		                      : sprintf("не ставятся: %s", join(", ", missing)),
		facts.uplink === false
			? "у роутера нет интернета — вставьте кабель в порт WAN или подключитесь к Wi-Fi и повторите проверку"
			: "пакеты не скачиваются — проверьте, что интернет на роутере работает; если работает, их нет для этой версии OpenWrt"));

	// конфликт LAN/WAN — только если обе подсети известны (иначе нечего сравнивать)
	if (facts.lan_cidr && facts.wan_cidr) {
		let clash = cidr_overlap(facts.lan_cidr, facts.wan_cidr);
		push(checks, check("lan_wan", !clash,
			sprintf("LAN %s / WAN %s", facts.lan_cidr, facts.wan_cidr),
			"адреса роутера совпали с сетью, откуда приходит интернет — смените адрес роутера"));
	}

	let failed = 0, hard_failed = 0, soft_failed = 0;
	for (let i = 0; i < length(checks); i++) {
		if (checks[i].ok) continue;
		failed++;
		if (checks[i].severity == "soft") soft_failed++; else hard_failed++;
	}

	return {
		passed: failed == 0, failed: failed, total: length(checks),
		hard_failed: hard_failed, soft_failed: soft_failed,
		overridable: (hard_failed == 0 && soft_failed > 0),
		checks: checks,
		vless: facts.vless ?? null,
	};
}

// soft_failed_ids(report) → id провалившихся soft-проверок (["flash","ram"]). Нужны и UI
// (объяснить каждый пропуск адресно), и install.json (запомнить, ЧТО именно пропущено).
function soft_failed_ids(report) {
	let out = [];
	for (let i = 0; i < length(report.checks); i++) {
		let c = report.checks[i];
		if (!c.ok && c.severity == "soft")
			push(out, c.id);
	}
	return out;
}

// render_report(report, allow_soft) — человекочитаемые строки для CLI/лога. allow_soft=true —
// режим «владелец согласился на риск»: soft-провалы помечаем «!» (пропущено) вместо «✗», и итог
// говорит, что установка идёт С ПРОПУСКОМ — это остаётся в install.log как след решения.
function render_report(report, allow_soft) {
	let out = [];
	for (let i = 0; i < length(report.checks); i++) {
		let c = report.checks[i];
		let soft_skipped = !c.ok && c.severity == "soft" && allow_soft;
		let mark = c.ok ? "✓" : (soft_skipped ? "!" : "✗");
		let line = sprintf("%s %-8s %s", mark, c.id, c.detail);
		if (!c.ok && c.fix)
			line += sprintf("  → %s%s", c.fix, soft_skipped ? " (проверка пропущена)" : "");
		push(out, line);
	}
	if (report.passed)
		push(out, sprintf("preflight OK — железо подходит (%d проверок)", report.total));
	else if (allow_soft && report.hard_failed == 0)
		push(out, sprintf("preflight ПРОПУЩЕН — %d проверок железа не пройдено, установка на свой риск: стабильность не гарантируется",
			report.soft_failed));
	else
		push(out, sprintf("preflight ОТКАЗ — провалено %d из %d", report.failed, report.total));
	return out;
}

export { default_requirements, cmp_version, cidr_overlap, suggest_lan, valid_lan_ip, lan_move_error, evaluate, soft_failed_ids, render_report };
