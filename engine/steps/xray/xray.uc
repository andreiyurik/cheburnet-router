const CONFIG_NAME = "xray.json";
const TUN_CONFIG_NAME = "xray-tun.json";
const SERVICE = "cheburnet-xray";
const SOCKS_PORT = 10808;
const CHECK_PORT = 10818;
const SERVER_MARK = 2;
const TUNNEL_TABLE = 52;
const LINK_LIMIT = 8192;

const TUN = { device: "xtun0", address: "198.18.0.1", mtu: 8500 };
const NET_IFACE = "xtun0";
const ROUTES = { cheburnet_xroute_lo: "0.0.0.0/1", cheburnet_xroute_hi: "128.0.0.0/1" };
const RULE_LOCAL = "cheburnet_xrule_local";
const RULE_TUNNEL = "cheburnet_xrule_tunnel";
const RULE_PRIORITY = { local: 20000, tunnel: 20001 };

const SERVER_DNS = [ "https://1.1.1.1/dns-query", "https://9.9.9.9/dns-query" ];
const FINGERPRINTS = [ "chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random", "randomized" ];
const SECURE = [ "tls", "reality" ];
const UUID = /^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$/;

const NOT_A_LINK = "это не ссылка vless:// — скопируйте её из приложения или личного кабинета целиком";
const SUBSCRIPTION = "это подписка — добавьте её в панели: «Сервер» → «Добавить сервер»";
const OTHER_PROTOCOL = "это ссылка другого протокола, а нужна vless://";
const NO_ENCRYPTION = "в ссылке нет шифрования (security=tls или reality) — через интернет такой сервер не подключить";

function unescape(text) {
	return replace(text ?? "", /%([0-9A-Fa-f]{2})/g, (_, code) => chr(hex(code)));
}

function has_control(text) {
	return match(text, /[[:cntrl:]]/) != null;
}

function parse_params(query) {
	let params = {};
	for (let pair in split(query ?? "", "&")) {
		let eq = index(pair, "=");
		if (eq > 0) params[substr(pair, 0, eq)] = unescape(substr(pair, eq + 1));
	}
	return params;
}

function is_ipv4(host) {
	let m = match(host, /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	return m != null && length(filter(slice(m, 1), (octet) => int(octet) > 255)) == 0;
}

function is_ipv6(host) {
	return index(host, ":") >= 0 && match(host, /^[0-9A-Fa-f:]+$/) != null;
}

function is_name(host) {
	return length(host) <= 253 && !match(host, /^[0-9.]+$/)
		&& match(host, /^[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9])?(\.[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9])?)+$/) != null;
}

function list_of(text) {
	return filter(map(split(text ?? "", ","), (item) => trim(item)), (item) => length(item) > 0);
}

function build_transport(params) {
	let kind = params.type ?? "tcp", path = params.path ?? "/", host = params.host ?? params.sni ?? "";
	if (kind == "tcp" || kind == "raw") {
		if ((params.headerType ?? "none") != "none") return null;
		return { network: "raw" };
	}
	if (kind == "ws") return { network: "ws", wsSettings: { path, host } };
	if (kind == "httpupgrade") return { network: "httpupgrade", httpupgradeSettings: { path, host } };
	if (kind == "grpc")
		return { network: "grpc", grpcSettings: { serviceName: params.serviceName ?? "", multiMode: params.mode == "multi" } };
	if (kind != "xhttp" && kind != "splithttp") return null;
	let settings = { path, host, mode: params.mode ?? "auto" };
	if (params.extra) {
		try { settings.extra = json(params.extra); } catch (e) { return null; }
		if (type(settings.extra) != "object") return null;
	}
	return { network: "xhttp", xhttpSettings: settings };
}

function build_security(params, host) {
	if (!(params.security in SECURE)) return {};
	let common = {
		serverName: params.sni ?? params.peer ?? params.host ?? host,
		fingerprint: params.fp in FINGERPRINTS || match(params.fp ?? "", /^hello(chrome|firefox|safari|ios|edge|android|360|qq)_[a-z0-9_]+$/) ? params.fp : "chrome",
	};
	if (params.security == "tls") {
		let alpn = list_of(params.alpn);
		return { security: "tls", tlsSettings: length(alpn) ? { ...common, alpn } : common };
	}
	let settings = { ...common, password: params.pbk, shortId: params.sid ?? "", spiderX: params.spx ?? "" };
	if (params.pqv) settings.mldsa65Verify = params.pqv;
	return { security: "reality", realitySettings: settings };
}

function fail(error) {
	return { ok: false, error };
}

function parse_link(text) {
	let source = trim(text ?? "");
	if (!length(source)) return fail("вставьте ссылку vless://");
	if (length(source) > LINK_LIMIT) return fail("ссылка слишком длинная");
	if (match(source, /^https?:\/\//i)) return fail(SUBSCRIPTION);
	if (!match(source, /^vless:\/\//i)) return fail(match(source, /^[a-z0-9]+:\/\//i) ? OTHER_PROTOCOL : NOT_A_LINK);
	if (match(source, /[[:space:]]vless:\/\//i)) return fail("вставлено несколько ссылок — оставьте одну");

	let m = match(source, /^[A-Za-z]+:\/\/([^@\/?#]+)@(\[[0-9A-Fa-f:]+\]|[^:@\/?#]+):([0-9]{1,5})\/?(\?([^#]*))?(#(.*))?$/);
	if (!m) return fail("ссылка обрезана или повреждена — скопируйте её целиком");

	let id = unescape(m[1]), host = replace(replace(m[2], "[", ""), "]", ""), port = int(m[3]), params = parse_params(m[5]);
	if (!match(id, UUID)) return fail("в ссылке неверный идентификатор пользователя (UUID) — скопируйте её целиком");
	if (!is_ipv4(host) && !is_ipv6(host) && !is_name(host)) return fail("в ссылке неверный адрес сервера");
	if (port < 1 || port > 65535) return fail("в ссылке неверный порт сервера");
	for (let key, value in params)
		if (has_control(value)) return fail("в ссылке недопустимые символы — скопируйте её заново");
	if (!(params.security in SECURE) && (params.encryption ?? "none") in [ "none", "" ]) return fail(NO_ENCRYPTION);
	if (params.security == "reality" && !params.pbk) return fail("в ссылке нет ключа Reality (pbk) — скопируйте её целиком");

	let transport = build_transport(params);
	if (!transport) return fail(sprintf("транспорт «%s» из ссылки не поддерживается", params.type ?? params.headerType));

	let mask = null;
	if (params.fm) {
		try { mask = json(params.fm); } catch (e) { mask = null; }
		if (type(mask) != "object") return fail("в ссылке повреждены настройки маскировки (fm) — скопируйте её целиком");
	}

	let user = { id, encryption: params.encryption || "none" };
	if (params.flow) user.flow = params.flow;
	return {
		ok: true,
		name: trim(replace(unescape(m[7]), /[[:cntrl:]]/g, " ")),
		host, port,
		outbound: {
			tag: "proxy",
			protocol: "vless",
			settings: { vnext: [ { address: host, port, users: [ user ] } ] },
			streamSettings: { ...transport, ...build_security(params, host), ...(mask ? { finalmask: mask } : {}) },
		},
	};
}

function build_config(link) {
	let named = is_name(link.host), sockopt = { mark: SERVER_MARK };
	let config = {
		log: { loglevel: "warning", access: "none" },
		inbounds: [ { tag: "tunnel", listen: "127.0.0.1", port: SOCKS_PORT, protocol: "socks",
			settings: { auth: "noauth", udp: true } } ],
		outbounds: [ { ...link.outbound, streamSettings: { ...link.outbound.streamSettings,
			sockopt: named ? { ...sockopt, domainStrategy: "UseIPv4" } : sockopt } } ],
	};
	if (!named) return config;
	config.dns = { tag: "server-dns", queryStrategy: "UseIPv4", servers: SERVER_DNS };
	push(config.outbounds, { tag: "direct", protocol: "freedom", streamSettings: { sockopt } });
	config.routing = { rules: [ { type: "field", inboundTag: [ "server-dns" ], outboundTag: "direct" } ] };
	return config;
}

function build_check_config(link, mark) {
	let config = build_config(link);
	config.inbounds[0].port = CHECK_PORT;
	for (let outbound in config.outbounds) outbound.streamSettings.sockopt = { ...outbound.streamSettings.sockopt, mark };
	return config;
}

function build_tun_config() {
	return {
		tunnel: { name: TUN.device, mtu: TUN.mtu, ipv4: TUN.address },
		socks5: { address: "127.0.0.1", port: SOCKS_PORT, udp: "udp" },
		misc: { "log-level": "warn" },
	};
}

function owned_sections() {
	return [ NET_IFACE, ...keys(ROUTES), RULE_LOCAL, RULE_TUNNEL ];
}

function route_sections() {
	return slice(owned_sections(), 1);
}

function section_ops(name, kind, values) {
	let ops = [ sprintf("set network.%s=%s", name, kind) ];
	for (let key, value in values) push(ops, sprintf("set network.%s.%s='%s'", name, key, value));
	return ops;
}

function build_iface_ops() {
	return section_ops(NET_IFACE, "interface", { proto: "none", device: TUN.device });
}

function build_arm_ops() {
	let ops = build_iface_ops();
	for (let name, target in ROUTES)
		push(ops, ...section_ops(name, "route", { interface: NET_IFACE, target, table: TUNNEL_TABLE }));
	push(ops, ...section_ops(RULE_LOCAL, "rule",
		{ lookup: "main", suppress_prefixlength: 0, priority: RULE_PRIORITY.local }));
	push(ops, ...section_ops(RULE_TUNNEL, "rule",
		{ mark: SERVER_MARK, invert: 1, lookup: TUNNEL_TABLE, priority: RULE_PRIORITY.tunnel }));
	return ops;
}

function delete_ops(sections) {
	return map(sections, (name) => "delete network." + name);
}

export { SERVICE, SOCKS_PORT, CHECK_PORT, build_check_config, TUNNEL_TABLE, CONFIG_NAME, TUN_CONFIG_NAME, NET_IFACE, TUN, parse_link, build_config,
         build_tun_config, owned_sections, route_sections, build_iface_ops, build_arm_ops, delete_ops };
