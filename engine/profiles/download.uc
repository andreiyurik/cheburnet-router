import { readfile, unlink } from "fs";
import { sh, shellquote } from "../lib/proc.uc";
import { BAD_URL, valid_url, parse_subscription } from "./subscription.uc";

const LIMIT_BYTES = 2097152;

function download_error(code) {
	if (code in [ "401", "403", "404", "410" ])
		return sprintf("VPN-сервис не признал эту подписку (ответ %s) — возьмите свежую ссылку", code);
	if (match(code, /^[45]/)) return sprintf("сервер подписки отвечает ошибкой %s — попробуйте позже", code);
	return "сервер подписки не ответил — проверьте интернет и ссылку";
}

function load_subscription(url, device) {
	if (!valid_url(url)) return { ok: false, error: BAD_URL };
	let file = trim(sh("mktemp /tmp/cheburnet-sub.XXXXXX"));
	if (!length(file)) return { ok: false, error: "на роутере нет места для загрузки подписки" };
	let code = trim(sh(sprintf(
		"curl -fsSL -g --proto =https --proto-redir =https --connect-timeout 8 -m 20 --max-filesize %d -A cheburnet %s -o %s -w '%%{http_code}' %s 2>/dev/null; [ $? = 0 ] && echo ' ok'",
		LIMIT_BYTES, device ? "--interface " + shellquote(device) : "", file, shellquote(url))));
	let text = readfile(file);
	unlink(file);
	return match(code, / ok$/) ? parse_subscription(text) : { ok: false, error: download_error(code) };
}

export { load_subscription };
