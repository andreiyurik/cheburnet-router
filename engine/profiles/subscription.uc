import { parse_link } from "../steps/xray/xray.uc";
import { normalize, find, add, MAX_NAME } from "./profiles.uc";

const URL_LIMIT = 2048;
const BAD_URL = "нужна ссылка на подписку целиком: она начинается с https://";
const PLACEHOLDER_HOST = /^(0\.0\.0\.0|127\.[0-9.]+|localhost|::1?)$/;

function valid_url(url) {
	return type(url) == "string" && length(url) <= URL_LIMIT && !match(url, /[[:space:][:cntrl:]]/)
		&& match(url, /^https:\/\/[A-Za-z0-9.-]+(:[0-9]{1,5})?([\/?][^[:space:][:cntrl:]'"`<>]*)?$/) != null;
}

function url_host(url) {
	return match(url, /^https:\/\/([A-Za-z0-9.-]+)/)?.[1];
}

function encode(text) {
	let out = "";
	for (let i = 0; i < length(text); i++) {
		let c = substr(text, i, 1);
		out += match(c, /^[A-Za-z0-9._~-]$/) ? c : sprintf("%%%02X", ord(c));
	}
	return out;
}

function transport_params(stream) {
	let kind = stream.network ?? "tcp";
	if (kind == "tcp" || kind == "raw")
		return { type: "tcp", headerType: (stream.rawSettings ?? stream.tcpSettings)?.header?.type };
	if (kind == "ws")
		return { type: "ws", path: stream.wsSettings?.path, host: stream.wsSettings?.host ?? stream.wsSettings?.headers?.Host };
	if (kind == "httpupgrade")
		return { type: "httpupgrade", path: stream.httpupgradeSettings?.path, host: stream.httpupgradeSettings?.host };
	if (kind == "grpc")
		return { type: "grpc", serviceName: stream.grpcSettings?.serviceName, mode: stream.grpcSettings?.multiMode ? "multi" : null };
	if (kind != "xhttp" && kind != "splithttp") return { type: kind };
	let settings = stream.xhttpSettings ?? stream.splithttpSettings ?? {}, extra = settings.extra;
	if (!extra) {
		extra = {};
		for (let key, value in settings)
			if (!(key in [ "path", "host", "mode" ])) extra[key] = value;
	}
	return { type: "xhttp", path: settings.path, host: settings.host, mode: settings.mode,
		extra: length(extra) ? sprintf("%J", extra) : null };
}

function security_params(stream) {
	if (stream.security == "reality") {
		let s = stream.realitySettings ?? {};
		return { security: "reality", sni: s.serverName, pbk: s.publicKey ?? s.password, sid: s.shortId,
			spx: s.spiderX, fp: s.fingerprint, pqv: s.mldsa65Verify };
	}
	if (stream.security != "tls") return {};
	let s = stream.tlsSettings ?? {};
	return { security: "tls", sni: s.serverName, fp: s.fingerprint,
		alpn: type(s.alpn) == "array" ? join(",", s.alpn) : s.alpn };
}

function outbound_link(outbound) {
	let peer = outbound.settings?.vnext?.[0] ?? outbound.settings ?? {}, user = peer.users?.[0] ?? peer;
	let stream = outbound.streamSettings ?? {};
	let params = { encryption: user.encryption, flow: user.flow, ...transport_params(stream), ...security_params(stream),
		fm: type(stream.finalmask) == "object" ? sprintf("%J", stream.finalmask) : null };
	let query = [];
	for (let key, value in params)
		if (type(value) == "string" && length(value)) push(query, key + "=" + encode(value));
	let host = peer.address ?? "";
	return sprintf("vless://%s@%s:%d?%s", encode(user.id ?? ""), index(host, ":") >= 0 ? `[${host}]` : host,
		int(peer.port ?? 0), join("&", query));
}

function parse_json(text) {
	try { return json(text); } catch (e) { return null; }
}

function json_entries(text) {
	let root = parse_json(text), singles = [], groups = [];
	if (!root) return [];
	for (let config in type(root) == "array" ? root : [ root ]) {
		if (type(config) != "object") continue;
		let outbounds = filter(type(config.outbounds) == "array" ? config.outbounds : [], (o) => o?.protocol == "vless");
		for (let i, outbound in outbounds)
			push(length(outbounds) > 1 ? groups : singles, {
				name: length(outbounds) > 1 ? sprintf("%s %d", config.remarks ?? "Сервер", i + 1) : config.remarks,
				link: outbound_link(outbound),
			});
	}
	return length(singles) ? singles : groups;
}

function decode_list(text) {
	let packed = replace(replace(replace(text, /[[:space:]]/g, ""), "-", "+"), "_", "/");
	if (!match(packed, /^[A-Za-z0-9+\/]+=*$/)) return null;
	packed = replace(packed, "=", "");
	while (length(packed) % 4) packed += "=";
	return b64dec(packed);
}

function text_entries(text) {
	let source = index(text, "://") >= 0 ? text : decode_list(text);
	return map(filter(map(split(source ?? "", /[\r\n]+/), (line) => trim(line)), (line) => index(line, "://") > 0),
		(link) => ({ link }));
}

function cut_name(text) {
	let name = trim(replace(text ?? "", /[[:cntrl:]]/g, " "));
	if (length(name) <= MAX_NAME) return name;
	let end = MAX_NAME;
	while (end > 0 && (ord(name, end) & 0xC0) == 0x80) end--;
	return trim(substr(name, 0, end));
}

function unique_name(name, taken) {
	let result = name;
	for (let n = 2; lc(result) in taken; n++) {
		let suffix = sprintf(" %d", n), base = name;
		while (length(base) + length(suffix) > MAX_NAME) base = cut_name(substr(base, 0, length(base) - 4));
		result = base + suffix;
	}
	return result;
}

function parse_subscription(text) {
	let source = trim(replace(text ?? "", /^\xEF\xBB\xBF/, ""));
	let entries = match(source, /^[\[{]/) ? json_entries(source) : text_entries(source);
	let servers = [], taken = [], skipped = 0, notice = null;
	for (let entry in entries) {
		let link = parse_link(entry.link);
		let name = cut_name(entry.name ?? link.name);
		if (link.ok && match(link.host, PLACEHOLDER_HOST)) { notice ??= name; continue; }
		if (!link.ok) { skipped++; continue; }
		name = unique_name(length(name) ? name : link.host, taken);
		push(taken, lc(name));
		push(servers, { name, link: entry.link });
	}
	if (length(servers)) return { ok: true, servers, skipped };
	if (notice) return { ok: false, error: sprintf("VPN-сервис ответил: «%s»", notice) };
	return { ok: false, error: skipped ? "в подписке нет серверов VLESS, которые умеет этот роутер"
		: "по ссылке пришёл не список серверов — проверьте, что она скопирована целиком" };
}

function merge(st, servers, read_conf, url) {
	let next = normalize(st), writes = [], drops = [], change = null, left = 0;
	let known = next.subscription, same = known?.host == url_host(url);
	let removed = same ? known.removed : [];
	next.subscription = { host: url_host(url), removed };
	let names = map(servers, (s) => s.name);
	for (let p in next.profiles)
		if (p.sub && !(p.sub in names) && p.id != next.active) push(drops, p.id);
	next.profiles = filter(next.profiles, (p) => !(p.id in drops));
	for (let server in servers) {
		if (server.name in removed) continue;
		let mine = filter(next.profiles, (p) => p.sub == server.name)[0]
			?? filter(next.profiles, (p) => !p.sub && p.protocol == "vless" && trim(read_conf(p.id) ?? "") == server.link)[0];
		if (mine) {
			mine.sub = server.name;
			if (trim(read_conf(mine.id) ?? "") == server.link) continue;
			if (mine.id == next.active) change = { id: mine.id, link: server.link };
			else push(writes, { id: mine.id, link: server.link });
			continue;
		}
		let name = unique_name(server.name, map(next.profiles, (p) => lc(p.name)));
		let added = add(next, name, "vless");
		if (!added.ok) { left++; continue; }
		next = added.state;
		find(next, added.id).sub = server.name;
		push(writes, { id: added.id, link: server.link });
	}
	return { state: next, writes, drops, change, left };
}

function forget(st) {
	let next = normalize(st);
	let drops = map(filter(next.profiles, (p) => p.sub && p.id != next.active), (p) => p.id);
	next.profiles = filter(next.profiles, (p) => !(p.id in drops));
	for (let p in next.profiles) delete p.sub;
	next.subscription = null;
	return { state: next, drops };
}

export { BAD_URL, valid_url, url_host, outbound_link, parse_subscription, merge, forget };
