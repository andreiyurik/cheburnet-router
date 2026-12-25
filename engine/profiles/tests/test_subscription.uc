import { test, eq, ok, deep_eq, summary } from "../../lib/assert.uc";
import { parse_link } from "../../steps/xray/xray.uc";
import { normalize, add, remove, mark_active, public_view, MAX_PROFILES } from "../profiles.uc";
import { valid_url, url_host, parse_subscription, merge, forget } from "../subscription.uc";

const ID = "11111111-2222-3333-4444-555555555555";
const URL = "https://sub.example.com/new/TOKEN";
const link = (n) => `vless://${ID}@192.0.2.${n}:443?security=reality&pbk=KEY&sni=a.example.com`;

function config(name, stream, peers) {
	return { remarks: name, outbounds: [
		...map(peers ?? [ 1 ], (n) => ({ protocol: "vless", tag: "proxy", mux: { enabled: true }, settings: { vnext: [ {
			address: `192.0.2.${n}`, port: 443, users: [ { id: ID, encryption: "none", flow: "" } ] } ] }, streamSettings: stream })),
		{ protocol: "freedom" }, { protocol: "blackhole" },
	] };
}
const REALITY = { network: "tcp", tcpSettings: {}, security: "reality", realitySettings: {
	serverName: "a.example.com", publicKey: "PUB+/=", shortId: "ab", fingerprint: "hellofirefox_120" } };
const names = (r) => map(r.servers, (s) => s.name);
const stream_of = (server) => parse_link(server.link).outbound.streamSettings;

test("url: только https без пробелов и кавычек", () => {
	for (let good in [ URL, "https://a.example:8443/x?token=1&b=%20", "https://a.example" ]) ok(valid_url(good), good);
	for (let bad in [ "http://a.example/x", "https://", "https://a.example/x y", "https://a.example/\"x", "https://a/\nb", "-o x", "file:///etc/shadow", null ])
		ok(!valid_url(bad), sprintf("%J", bad));
	eq(url_host(URL), "sub.example.com");
});

test("JSON конфигураций Xray: имя, адрес и все настройки соединения доезжают", () => {
	let mask = { tcp: [ { type: "fragment", settings: { packets: "tlshello", length: "10-20", delay: "0" } } ] };
	let r = parse_subscription(sprintf("%J", [
		config("🇳🇱 Авто", REALITY, [ 1, 2, 3 ]), config("🇳🇱Нидерланды", { ...REALITY, finalmask: mask }, [ 2 ]), config("Польша", REALITY, [ 3 ]) ]));
	deep_eq(names(r), [ "🇳🇱Нидерланды", "Польша" ], "группа из тех же серверов не нужна: запасные перебирает сторож");
	let s = stream_of(r.servers[0]);
	eq(s.realitySettings.password, "PUB+/=");
	eq(s.realitySettings.shortId, "ab");
	eq(s.realitySettings.fingerprint, "hellofirefox_120");
	deep_eq(s.finalmask, mask);
	eq(parse_link(r.servers[0].link).host, "192.0.2.2");
	ok(!stream_of(r.servers[1]).finalmask);
});

test("JSON: одна конфигурация объектом, только группа, краткая запись сервера, IPv6", () => {
	eq(names(parse_subscription(sprintf("%J", config("Один", REALITY))))[0], "Один");
	deep_eq(names(parse_subscription(sprintf("%J", [ config("Авто", REALITY, [ 1, 2 ]) ]))), [ "Авто 1", "Авто 2" ]);
	let flat = { remarks: "Краткая", outbounds: [ { protocol: "vless", settings: { address: "2001:db8::1", port: 8443, id: ID, encryption: "none", flow: "xtls-rprx-vision" }, streamSettings: REALITY } ] };
	let parsed = parse_link(parse_subscription(sprintf("%J", flat)).servers[0].link);
	eq(parsed.host, "2001:db8::1");
	eq(parsed.outbound.settings.vnext[0].users[0].flow, "xtls-rprx-vision");
});

test("JSON: транспорты переносятся без потерь", () => {
	let tls = { security: "tls", tlsSettings: { serverName: "t.example.com", alpn: [ "h2", "http/1.1" ] } };
	let of = (stream) => stream_of(parse_subscription(sprintf("%J", config("S", { ...tls, ...stream }))).servers[0]);
	deep_eq(of({ network: "ws", wsSettings: { path: "/a?b=1&c", headers: { Host: "h.example.com" } } }).wsSettings, { path: "/a?b=1&c", host: "h.example.com" });
	deep_eq(of({ network: "grpc", grpcSettings: { serviceName: "svc", multiMode: true } }).grpcSettings, { serviceName: "svc", multiMode: true });
	deep_eq(of({ network: "xhttp", xhttpSettings: { path: "/x", host: "h", mode: "packet-up", xPaddingBytes: "1-2" } }).xhttpSettings,
		{ path: "/x", host: "h", mode: "packet-up", extra: { xPaddingBytes: "1-2" } });
	deep_eq(of({ network: "httpupgrade", httpupgradeSettings: { path: "/u", host: "h" } }).httpupgradeSettings, { path: "/u", host: "h" });
	deep_eq(of({ network: "ws", wsSettings: { path: "/" } }).tlsSettings.alpn, [ "h2", "http/1.1" ]);
});

test("ссылки списком и в base64, чужие протоколы посчитаны", () => {
	let list = link(1) + "#%D0%9F%D0%BE%D0%BB%D1%8C%D1%88%D0%B0\r\n\nss://abc@192.0.2.9:1#x\ntrojan://p@192.0.2.9:1\n" + link(2) + "\n";
	let packed = b64enc(list), url_safe = replace(replace(replace(packed, "+", "-"), "/", "_"), "=", "");
	for (let text in [ list, packed, url_safe, substr(packed, 0, 76) + "\n" + substr(packed, 76) + "\n", "\xEF\xBB\xBF" + list ]) {
		let r = parse_subscription(text);
		deep_eq(names(r), [ "Польша", "192.0.2.2" ]);
		eq(r.skipped, 2);
	}
});

test("не список серверов: причина словами", () => {
	for (let text in [ "", "<html>login</html>", "{}", "[]", "[1,null]", "{битый", "просто текст", null ])
		ok(index(parse_subscription(text).error, "не список серверов") >= 0, sprintf("%J", text));
	ok(index(parse_subscription("ss://abc@192.0.2.9:1").error, "нет серверов VLESS") >= 0);
	let notice = `vless://${ID}@0.0.0.0:1?security=tls#%D0%98%D1%81%D1%82%D0%B5%D0%BA%D0%BB%D0%B0`;
	eq(parse_subscription(notice).error, "VPN-сервис ответил: «Истекла»");
	deep_eq(names(parse_subscription(notice + "\n" + link(1))), [ "192.0.2.1" ]);
});

test("имена: одинаковые различимы, длинные обрезаны по букву", () => {
	let long = "";
	for (let i = 0; i < 50; i++) long += "ы";
	let r = parse_subscription(sprintf("%J", [ config("NL", REALITY), config("nl", REALITY, [ 2 ]), config(long, REALITY, [ 3 ]), config(long, REALITY, [ 4 ]) ]));
	deep_eq(slice(names(r), 0, 2), [ "NL", "nl 2" ]);
	for (let name in names(r)) ok(length(name) <= 64);
	eq(length(names(r)[2]), 64);
	ok(names(r)[2] != names(r)[3]);
	eq(length(replace(replace(names(r)[3], "ы", ""), " 2", "")), 0, "буква не разрезана пополам");
});

function store(confs) { return (id) => confs[id]; }
const servers = (...list) => map(list, (n) => ({ name: `S${n}`, link: link(n) }));

test("слияние: новые добавлены, изменённые переписаны, пропавшие убраны, свои не тронуты", () => {
	let st = add(normalize(null), "Свой", "awg").state;
	let first = merge(st, servers(1, 2), store({}), URL);
	deep_eq(map(first.state.profiles, (p) => p.name), [ "Свой", "S1", "S2" ]);
	deep_eq(map(first.writes, (w) => w.id), [ "p2", "p3" ]);
	eq(first.state.subscription.host, "sub.example.com");
	let confs = { p2: link(1) + "\n", p3: link(2) + "\n" };
	let same = merge(first.state, servers(1, 2), store(confs), URL);
	deep_eq([ same.writes, same.drops, same.change ], [ [], [], null ]);
	eq(sprintf("%J", same.state), sprintf("%J", first.state), "без изменений флеш не пишется");
	let next = merge(first.state, [ { name: "S2", link: link(9) }, ...servers(3) ], store(confs), URL);
	deep_eq(next.drops, [ "p2" ]);
	deep_eq(next.writes, [ { id: "p3", link: link(9) }, { id: "p4", link: link(3) } ]);
	deep_eq(map(next.state.profiles, (p) => p.name), [ "Свой", "S2", "S3" ]);
});

test("слияние: подключённый сервер не пропадает и не переписывается без проверки", () => {
	let first = merge(normalize(null), servers(1, 2), store({}), URL).state;
	let st = mark_active(first, "p1", 1, false), confs = { p1: link(1), p2: link(2) };
	eq(length(merge(st, servers(2), store(confs), URL).state.profiles), 2);
	let r = merge(st, [ { name: "S1", link: link(7) }, ...servers(2) ], store(confs), URL);
	deep_eq(r.change, { id: "p1", link: link(7) });
	deep_eq(r.writes, []);
});

test("слияние: удалённый человеком сервер не возвращается, пока подписка та же", () => {
	let first = merge(normalize(null), servers(1, 2), store({}), URL).state;
	let st = remove(first, "p2").state;
	deep_eq(map(merge(st, servers(1, 2), store({ p1: link(1) }), URL).state.profiles, (p) => p.name), [ "S1" ]);
	deep_eq(map(merge(st, servers(1, 2), store({ p1: link(1) }), "https://other.example/x").state.profiles, (p) => p.name), [ "S1", "S2" ]);
});

test("слияние: вставленный раньше вручную сервер узнаётся, лишнее сверх предела не ломает список", () => {
	let st = add(normalize(null), "Мой", "vless").state;
	let r = merge(st, servers(1), store({ p1: link(1) + "\n" }), URL);
	deep_eq(map(r.state.profiles, (p) => [ p.name, p.sub ]), [ [ "Мой", "S1" ] ]);
	let many = [];
	for (let n = 1; n <= MAX_PROFILES + 5; n++) push(many, { name: `S${n}`, link: link(n) });
	let big = merge(normalize(null), many, store({}), URL);
	eq(length(big.state.profiles), MAX_PROFILES);
	eq(big.left, 5);
});

test("удаление подписки: остаётся подключённый, наружу адрес подписки не выходит", () => {
	let st = mark_active(merge(normalize(null), servers(1, 2), store({}), URL).state, "p2", 1, false);
	let shown = sprintf("%J", public_view(st, "vless"));
	ok(index(shown, "TOKEN") < 0 && index(shown, "vless://") < 0);
	let r = forget(st);
	deep_eq(r.drops, [ "p1" ]);
	eq(r.state.subscription, null);
	eq(r.state.profiles[0].sub, null);
});

exit(summary());
