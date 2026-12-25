#!/bin/sh
# bootstrap.sh — тонкий установщик cheburnet: kmod-amneziawg → пакет cheburnet → токен → URL.
#
# Запуск на роутере (OpenWrt 25.12+, apk-based), одной командой по SSH или `sh bootstrap.sh`.
# Намеренно тонкий: вся хрупкая логика — в движке на ucode (см. docs/kb/architecture/bootstrap.md),
# здесь только доставить два пакета и напечатать ссылку мастера. POSIX/busybox-ash, shellcheck-clean.
#
# Почему два источника пакетов, а не один feed:
#   - kmod-amneziawg — модуль ЯДРА, привязан к vermagic конкретной сборки ядра. Собирать его самим
#     под каждую OpenWrt-версию×target — неподъёмная матрица для соло-мейнтейнера. Его уже собирает
#     upstream awg-openwrt под каждый стоковый релиз; берём оттуда (их инсталлятор сам детектит
#     version/target/arch). Мы НЕ владеем этими данными — импортируем (принцип проекта).
#   - cheburnet — arch-независимый (ucode+shell+web, PKGARCH=all), поэтому один .apk на всех, лежит
#     в наших GitHub Releases. Ставится `apk add --allow-untrusted`: apk-tools 3 доверяет пакетам
#     ТОЛЬКО через подписанный индекс репозитория (APKINDEX), а не через подпись отдельного файла —
#     `apk add ./x.apk` всегда «untrusted», даже для официальных пакетов OpenWrt. Мы раздаём один
#     файл, а не репозиторий, поэтому аутентичность здесь = HTTPS с нашего GitHub Release (тот же
#     уровень доверия, что и kmod из awg-openwrt — он тоже unsigned). Настоящий подписанный feed —
#     возможная будущая фаза (свой APKINDEX на GitHub Pages), пока MVP.
#     Остальные зависимости (dnsmasq-full, https-dns-proxy, nftables, …) apk тянет из штатного
#     официального feed OpenWrt (его индекс подписан ключом openwrt — нативная проверка).
set -eu

# --- Источники (env-override для CI/QEMU; в проде — дефолты) --------------------------------------
# Наш репозиторий: bootstrap и pinned-копия awg-инсталлятора берутся из одного origin (raw GH).
SRC_BASE="${CHEBURNET_SRC_BASE:-https://raw.githubusercontent.com/andreiyurik/cheburnet-router/master}"
# cheburnet-пакет — с GitHub Releases (latest/download отдаёт ассет последнего релиза по
# стабильному URL).
RELEASE_BASE="${CHEBURNET_RELEASE_BASE:-https://github.com/andreiyurik/cheburnet-router/releases/latest/download}"
PKG_FILE="${CHEBURNET_PKG:-cheburnet.apk}"
# Инсталлятор kmod-amneziawg. По умолчанию — НАША vendored-копия (pinned, ревьюится в нашем репо),
# а не master awg-openwrt: воспроизводимость и один origin доверия. Обновление копии — vendor/README.md.
AWG_INSTALL_URL="${CHEBURNET_AWG_INSTALL_URL:-$SRC_BASE/vendor/amneziawg-install.sh}"
WGET_SHIM_URL="${CHEBURNET_WGET_SHIM_URL:-$SRC_BASE/bootstrap/wget-via-curl.sh}"

# env-override только для тестов (tests/bootstrap-test.sh) — в проде всегда дефолт.
ETC="${CHEBURNET_ETC:-/etc/cheburnet}"

log()  { echo "→ $*"; }
die()  { echo "✗ $*" >&2; exit 1; }

# retry N SECS CMD… — до N попыток с паузой SECS между ними. WHY: зеркала OpenWrt и GitHub
# изредка обрывают отдачу (в живом прогоне ловили `wget error 4` = EOF на packages.adb посреди
# apk update). Для consumer-установки «за пару шагов» один сетевой флап не должен валить всё.
# Без `local` (POSIX/busybox) — переменные с префиксом _r_, чтобы не затирать чужие.
retry() {
    _r_n="$1"; _r_s="$2"; shift 2
    _r_i=1
    while :; do
        "$@" && return 0
        [ "$_r_i" -ge "$_r_n" ] && return 1
        log "сеть подвела (попытка $_r_i/$_r_n) — повтор через ${_r_s}s…"
        sleep "$_r_s"
        _r_i=$((_r_i + 1))
    done
}

# fetch URL DEST — curl, запасной путь uclient-fetch. Пустой файл считаем провалом.
# ШРАМ (2026-11): uclient-fetch виснет на github.com (релизы, kmod), curl на том же mbedTLS проходит.
# Таймауты обязательны: без них загрузчик ВИСНЕТ на мёртвом соединении, и ретрай не срабатывает.
fetch() {
    curl -fsSL --connect-timeout 15 -m 300 -o "$2" "$1" 2>/dev/null \
        || uclient-fetch -T 15 -qO "$2" "$1" 2>/dev/null || return 1
    [ -s "$2" ] || return 1
}

curl_install() { apk update >/dev/null 2>&1 && apk add curl >/dev/null 2>&1; }

# awg_ok PKG — установлен ли пакет PKG (по факту в apk-базе, не по коду выхода инсталлятора).
awg_ok() { apk list --installed 2>/dev/null | grep -q "^$1-[0-9]"; }

WORK="$(mktemp -d)" || die "не создать временную папку"
# Чистим за собой в любом исходе. trap на EXIT — единственный путь очистки (set -e может прервать).
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# --- 0. Среда: нужен apk (OpenWrt 25.12+) ---------------------------------------------------
# Сообщение говорит, что ДЕЛАТЬ. Раньше оно отправляло к «установщику v1» — а его больше нет
# (прошлая версия удалена из репозитория), то есть совет вёл в тупик.
command -v apk >/dev/null 2>&1 \
    || die "нужен OpenWrt 25.12 или новее — в более старых нет пакетного менеджера apk. Обновите прошивку роутера (docs/00-flash-openwrt.md) и запустите установку снова."

# curl — единственное, что ставим до скачивания: без него не скачать с github.com (см. fetch).
# Берётся из штатного feed OpenWrt (downloads.openwrt.org), который отвечает и штатному apk.
if ! command -v curl >/dev/null 2>&1; then
    log "ставлю curl — им скачиваются файлы с GitHub"
    retry 3 3 curl_install \
        || die "не установить curl из репозитория OpenWrt. Частая причина: у самого РОУТЕРА нет интернета — проверьте, что кабель провайдера в порту WAN, или подключите роутер к Wi-Fi (docs/internet.md). Если интернет есть — см. docs/install-blocked.md"
fi

# --- 1. Скачать ВСЁ до установки чего-либо: fail-closed, без половинчатой установки ---------------
# Если хоть один артефакт недоступен (нет Release, нет сети, битое зеркало) — умираем ДО того,
# как на роутере что-то изменилось. Урок ревью: kmod-до-проверки-пакета оставлял полуустановку.
log "скачиваю установочные файлы"
retry 3 2 fetch "$AWG_INSTALL_URL" "$WORK/awg-install.sh" \
    || die "не скачать awg-инсталлятор ($AWG_INSTALL_URL). Частая причина: у самого РОУТЕРА нет интернета — проверьте, что кабель провайдера в порту WAN и интернет через роутер работает. Если интернет есть — сервер недоступен из вашей сети, см. docs/install-blocked.md"
mkdir -p "$WORK/bin"
retry 3 2 fetch "$WGET_SHIM_URL" "$WORK/bin/wget" \
    || die "не скачать вспомогательный файл установщика ($WGET_SHIM_URL). См. docs/install-blocked.md"
chmod +x "$WORK/bin/wget"
retry 3 2 fetch "$RELEASE_BASE/$PKG_FILE" "$WORK/cheburnet.apk" \
    || die "не скачать пакет ($RELEASE_BASE/$PKG_FILE). Частая причина: у самого РОУТЕРА нет интернета (кабель провайдера — в порт WAN). Если интернет есть — см. docs/install-blocked.md"

# --- 2. kmod-amneziawg + amneziawg-tools через awg-openwrt (packages-only) ------------------------
# -n: НЕ настраивать awg-интерфейс (его поднимет движок cheburnet из .conf юзера — иначе конфликт).
# -e: не спрашивать про русский языковой пакет. Итог: неинтерактивная установка только пакетов.
log "ставлю kmod-amneziawg (через awg-openwrt, подбор под ядро)"
# Их скрипт сам детектит version/target/arch и качает совпадающий по vermagic kmod с GitHub Release.
# ВАЖНО (поймано живым прогоном на GL-MT3000): upstream-скрипт ПОСЛЕ kmod+tools дополнительно
# ставит luci-proto-amneziawg (флага «без LuCI» у него нет) и делает exit 1, если этот ассет не
# скачался (нет под версию ИЛИ транзиентный сбой сети). Нам luci-proto НЕ нужен. Поэтому НЕ гейтим
# на коде выхода скрипта, а проверяем ФАКТ: стоят ли реально нужные нам kmod-amneziawg и
# amneziawg-tools. Так частичный успех upstream'а (наш случай) не рушит установку.
# Повторяем, пока нужные пакеты не встанут ПО ФАКТУ: upstream-скрипт и сам ставит из сети
# (его apk update/add тоже ловят флап), поэтому гейтим на факте, а не на коде выхода, и ретраим.
_awg_i=1
while :; do
    PATH="$WORK/bin:$PATH" sh "$WORK/awg-install.sh" -n -e || true
    awg_ok kmod-amneziawg && awg_ok amneziawg-tools && break
    [ "$_awg_i" -ge 3 ] \
        && die "AmneziaWG (kmod + tools) не установились — нет сборки kmod под вашу OpenWrt/ядро или сеть недоступна (см. лог awg-openwrt выше)"
    log "AmneziaWG ещё не встал (попытка $_awg_i/3) — повтор через 3s…"
    sleep 3
    _awg_i=$((_awg_i + 1))
done

# --- 3. Пакет cheburnet: локальная установка .apk -------------------------------------------------
log "ставлю пакет cheburnet"

# apk update — чтобы штатный feed знал про зависимости (dnsmasq-full, https-dns-proxy, …).
# retry: индекс тянется с downloads.openwrt.org, который изредка обрывает отдачу одного packages.adb.
retry 4 3 apk update || die "apk update не прошёл — недоступно зеркало OpenWrt (см. docs/install-blocked.md)"
# --allow-untrusted: устанавливаем ЛОКАЛЬНЫЙ файл, а apk-tools 3 доверяет только подписанному индексу
# репозитория, не отдельному .apk (см. шапку). Аутентичность файла держит HTTPS с нашего Release.
# Зависимости (dnsmasq-full, https-dns-proxy, …) apk берёт из штатного подписанного feed OpenWrt;
# kmod-amneziawg уже стоит (шаг 2). retry: apk add тоже качает зависимости с того же зеркала.
retry 3 3 apk add --allow-untrusted "$WORK/cheburnet.apk" || die "apk add cheburnet не прошёл (зависимости?)"

USB_BUS="${USB_BUS:-/sys/bus/usb/devices}"
free_kb() { df -Pk "${ROOT_DIR:-/overlay}" 2>/dev/null | awk 'NR==2{print $4}'; }
if [ -d "$USB_BUS/usb1" ]; then
    log "есть USB-порт: ставлю драйверы для телефона в режиме модема"
    apk add kmod-usb-net-rndis kmod-usb-net-cdc-ether kmod-usb-net-cdc-ncm >/dev/null 2>&1 \
        || log "драйверы Android не встали: интернет от телефона по USB работать не будет, остальное работает"
    if [ "$(free_kb || echo 0)" -ge 20480 ] 2>/dev/null; then
        if apk add kmod-usb-net-ipheth usbmuxd >/dev/null 2>&1; then
            /etc/init.d/usbmuxd enable >/dev/null 2>&1 || true
            /etc/init.d/usbmuxd start >/dev/null 2>&1 || true
        else
            log "драйверы iPhone не встали: iPhone по USB работать не будет, остальное работает"
        fi
    else
        log "мало места для драйверов iPhone: Android по USB работает, iPhone нет"
    fi
fi

# --- 4. Куда идти дальше. LAN-IP определяем динамически — не хардкодим подсеть (урок v1) ----------
LAN_IP="$(uci -q get network.lan.ipaddr || echo 192.168.1.1)"
# Нормализация: ipaddr бывает списком и/или в CIDR-форме ('192.168.1.1/24 …') — берём
# первый адрес и режем маску, иначе ссылка мастера получится битой.
# shellcheck disable=SC2086 # word-splitting намеренный: первый элемент списка
set -- $LAN_IP; LAN_IP="${1%%/*}"

# Обновление поверх настроенного роутера: токен НЕ выпускаем — он открыл бы мастер установки
# (переустановку и смену пароля root) любому в LAN. Прерванная установка (install.pending) —
# не «настроен»: её откатит движок, и мастер понадобится снова.
if [ -f "$ETC/install.json" ] && [ ! -f "$ETC/install.pending" ]; then
    echo
    log "готово: cheburnet обновлён, настройки сохранены. Панель управления:"
    echo "    http://$LAN_IP/cheburnet/"
    exit 0
fi

# --- 5. Install-токен: доказывает «я владелец роутера (есть SSH)» для первичной установки ---------
# Мастер требует токен в методе install (engine/ubus); движок удаляет его по завершении установки.
mkdir -p "$ETC"
umask 077
# Переиспользуем токен, если он уже создан (postinst пакета засевает его при установке через
# LuCI/apk — см. package/cheburnet/Makefile). Иначе создаём: тогда ссылка мастера из bootstrap и
# из системного лога совпадают, а не расходятся двумя разными токенами.
# || true обязателен: отсутствие файла — норма, а провал подстановки под set -e убивал запуск.
TOKEN="$(cat "$ETC/install-token" 2>/dev/null || true)"
if [ -z "$TOKEN" ]; then
    TOKEN="$(cat /proc/sys/kernel/random/uuid 2>/dev/null \
        || tr -dc 'a-f0-9' < /dev/urandom | head -c 32)"
    printf '%s\n' "$TOKEN" > "$ETC/install-token"
fi

echo
log "готово. Откройте веб-мастер в браузере:"
echo "    http://$LAN_IP/cheburnet/?token=$TOKEN"
log "если ссылка с токеном не открывается — откройте http://$LAN_IP/cheburnet/ и введите токен вручную:"
echo "    $TOKEN"
