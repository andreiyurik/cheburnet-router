#!/usr/bin/env bash
set -u

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/package/cheburnet/files/cheburnet-setup.sh"
SHELL_CMD="${SETUP_SHELL:-bash --posix}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

mkdir -p "$WORK/bin"
cat > "$WORK/bin/uci" <<'STUB'
#!/bin/sh
[ -f "$WORK/radio" ] && echo "wireless.radio0=wifi-device"
exit 0
STUB
cat > "$WORK/bin/ucode" <<'STUB'
#!/bin/sh
step="$(basename "$(dirname "$2")")"
echo "$step" >> "$WORK/order"
cat > "$WORK/$step.json"
[ ! -f "$WORK/$step.fail" ]
STUB
chmod +x "$WORK/bin/uci" "$WORK/bin/ucode"
export WORK

run() {
    rm -f "$WORK"/*.json "$WORK/order"
    # shellcheck disable=SC2086
    printf '%b' "$1" | PATH="$WORK/bin:$PATH" $SHELL_CMD "$SCRIPT" > "$WORK/out" 2>&1
    RC=$?
}
check() {
    local name="$1"
    shift
    if "$@"; then printf '  ✓ %s\n' "$name"; else printf '  ✗ %s\n' "$name"; cat "$WORK/out"; FAIL=1; fi
}
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]], end="")' "$WORK/$1.json" "$2"; }
said() { grep -qF "$1" "$WORK/out"; }
silent() { ! grep -qF "$1" "$WORK/out"; }

touch "$WORK/radio"
run 'root pass "1"\nroot pass "1"\nМой дом\nwi\\\\fi $HOME\nwi\\\\fi $HOME\n'
check "успех" test "$RC" -eq 0
check "пароль роутера дошёл дословно" test "$(field rootpass root_password)" = 'root pass "1"'
check "имя Wi-Fi дошло" test "$(field wifi ssid)" = 'Мой дом'
check "пароль Wi-Fi дошёл дословно" test "$(field wifi key)" = 'wi\\fi $HOME'
check "Wi-Fi меняется последним" test "$(tr '\n' ' ' < "$WORK/order")" = 'rootpass wifi '
check "пароли не печатаются" silent 'root pass'

run '\n\n'
check "Enter ничего не меняет" test ! -f "$WORK/order"
check "и говорит об этом" said 'Ничего не изменилось'

run 'short\npassword123\npassword124\npassword123\npassword123\n\n'
check "короткий и несовпавший переспрашиваются" test "$(field rootpass root_password)" = password123

run '\nHome\n\npassword123\npassword123\n'
check "Wi-Fi без пароля не меняется, вопрос повторяется" test "$(field wifi key)" = password123

run 'password123\n'
check "оборванный ввод ничего не применяет" test "$RC" -ne 0 -a ! -f "$WORK/order"

touch "$WORK/rootpass.fail"
run 'password123\npassword123\nHome\npassword123\npassword123\n'
check "сбой пароля останавливает до Wi-Fi" test "$RC" -ne 0 -a ! -f "$WORK/wifi.json"
rm "$WORK/rootpass.fail"

rm "$WORK/radio"
run 'password123\npassword123\n'
check "без радио про Wi-Fi не спрашивает" test "$RC" -eq 0 -a ! -f "$WORK/wifi.json"

exit "$FAIL"
