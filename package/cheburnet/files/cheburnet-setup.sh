#!/bin/sh
STEPS="${CHEBURNET_STEPS:-/usr/share/cheburnet/engine/steps}"
MIN=8

say() { printf '%s\n' "$*"; }
json_text() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

ask_secret() {
	while :; do
		printf '%s: ' "$1"
		# shellcheck disable=SC3045
		IFS= read -rs secret || exit 1
		say ''
		[ -n "$secret" ] || return 0
		if [ "${#secret}" -lt "$MIN" ]; then
			say "Нужно не меньше $MIN символов."
			continue
		fi
		printf 'Ещё раз: '
		# shellcheck disable=SC3045
		IFS= read -rs again || exit 1
		say ''
		[ "$secret" = "$again" ] && return 0
		say 'Не совпало, введите заново.'
	done
}

say 'Пароль роутера и Wi-Fi. Enter без текста оставляет как есть.'
ask_secret 'Новый пароль роутера'
root_password="$secret"

ssid=''
wifi_key=''
if uci -q show wireless 2>/dev/null | grep -q '=wifi-device'; then
	printf 'Новое имя Wi-Fi: '
	IFS= read -r ssid || exit 1
	while [ -n "$ssid" ] && [ -z "$wifi_key" ]; do
		ask_secret 'Пароль Wi-Fi'
		wifi_key="$secret"
		[ -n "$wifi_key" ] || say 'Без пароля Wi-Fi не сменить.'
	done
fi

trap '' HUP
if [ -n "$root_password" ]; then
	printf '{"root_password":"%s"}' "$(json_text "$root_password")" | ucode -R "$STEPS/rootpass/apply.uc" >/dev/null \
		|| { say 'Пароль роутера не сменился, Wi-Fi не трогаю.'; exit 1; }
	say 'Пароль роутера сменён.'
fi
if [ -n "$ssid" ]; then
	say "Меняю Wi-Fi. Если вы подключены по нему, связь прервётся: подключитесь к сети «$ssid» с новым паролем."
	printf '{"ssid":"%s","key":"%s"}' "$(json_text "$ssid")" "$(json_text "$wifi_key")" | ucode -R "$STEPS/wifi/apply.uc" >/dev/null \
		|| { say 'Wi-Fi не сменился.'; exit 1; }
	say 'Wi-Fi сменён.'
fi
[ -n "$root_password$ssid" ] || say 'Ничего не изменилось.'
