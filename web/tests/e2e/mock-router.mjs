// mock-router.mjs — герметичный стенд для e2e-смоука мастера (playwright).
//
// Раздаёт СОБРАННЫЙ бандл (package/cheburnet/files/web — то, что реально едет в пакет)
// и отвечает на POST /ubus как rpcd с движком: happy-path установки. Реальный
// HTTP/ACL-путь проверяет tests/qemu/webui.sh — здесь проверяем рендер и клики.
//
//   node tests/e2e/mock-router.mjs   # слушает :4317 (запускает playwright webServer)

import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { join, extname, resolve } from 'node:path';

// E2E_PORT — обход: в WSL mirrored-режиме Windows/Hyper-V иногда резервирует диапазон с 4317.
const PORT = Number(process.env.E2E_PORT ?? 4317);
const WEB_ROOT = resolve(import.meta.dirname, '../../../package/cheburnet/files/web');
const FIRST_TOKEN = 'TESTTOKEN';
let token = FIRST_TOKEN;

const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png' };

// Состояние «роутера»: до установки → в процессе → установлен.
let installed = false;
let installPolls = 0;
let installing = false; // install запущен, исход ещё не отдан (status.installing)
// Режим «health-check не прошёл»: движок откатился, done-маркер fail + reason=health.
// Включается POST /__fail-health — проверка адресной диагностики UI.
let failHealth = false;
// Режим «установлено, но туннель не работает» — проверка hero-баннера панели. Для AWG это
// молчащий сервер (handshake=null), для legacy Full-тира — не поднятый sing-box/TUN.
let vpnDown = false;
// Активный протокол: awg или legacy reality/hysteria2 (ADR 0010) — сценарии выставляют его через
// POST /__set (JSON с любым подмножеством полей ниже).
let protocol = 'awg';
// Исход фоновых операций панели (switch_to_awg / replace_* / activate_profile):
// 'ok' | 'fail' — сценарии проверяют и успех, и fail-safe-ветку («прежний туннель возвращён»).
let bgResult = 'ok';
// Машинная причина провала фоновой операции (движок пишет её в REASON_FILE): панель по ней говорит адресно.
let bgReason = '';
// Текущая фоновая операция панели (не установка мастером): { polls, method }.
let bg = null;
// adminLocked=true — admin-методы без сессии отбиваются кодом 6 (PERMISSION_DENIED), как
// настоящий rpcd ACL; session.login с ADMIN_PASS выдаёт сессию. Проверка модалки входа.
let adminLocked = false;
const ADMIN_PASS = 'panel-pass-1';
const GOOD_SESSION = 'cafecafecafecafecafecafecafecafe';
// Журнал вызовов методов — сценарии ассертят, что панель зовёт ПРАВИЛЬНЫЙ метод.
let calls = [];
let restarted = [];
// Аргументы последнего install — сценарий проверяет, что accept_risk реально доехал до движка
// (без него preflight в run.uc откажет второй раз, и «красная кнопка» была бы обманом).
let lastInstall = null;
// Аргументы последней фоновой операции панели — ассерт «нужное поле доехало до движка».
let lastBg = null;
// Железо роутера для preflight: 'ok' | 'weak' (провалены только soft — флеш/RAM, пропуск
// разрешён) | 'unsupported' (hard-провал arch — пропуск невозможен).
let hw = 'ok';
// Проверки, пропущенные при установке (status.forced) — плашка в панели.
let forced = [];
// Свой список сайтов напрямую — движок хранит его между вызовами, панель читает его после входа.
let userDomains = ['example.com'];
// Сохранённые AWG-серверы (engine/profiles). Мок держит минимум логики движка: активный не
// удаляется, активным сервер становится только после успешной фоновой операции.
const freshProfiles = () => ({ profiles: [{ id: 'p1', name: 'Германия' }, { id: 'p2', name: 'Нидерланды' }],
  active: 'p1', auto: false, next: 3, last_switch: null });
let prof = freshProfiles();
let failoverFails = false; // отказ set_failover — галочка обязана вернуться
const WPA2 = 'psk2';
const NETWORKS = [
  { ssid: 'Соседи', bands: { '2g': { signal: -45, security: WPA2 }, '5g': { signal: -58, security: WPA2 } } },
  { ssid: 'Дача', bands: { '2g': { signal: -70, security: WPA2 } } },
  { ssid: 'Кафе', bands: { '5g': { signal: -62, security: 'none' } } },
  { ssid: 'Офис', bands: { '5g': { signal: -50, security: null } } },
];
const freshLive = () => ({
  ssid: 'TestWifi', mode: 'home', paused: false, dnsUp: true, dohUp: true, imported: 0, provider: 'adguard',
  repairs: true, fail: {}, offline: false, sessionDead: false, wireless: true, bgPolls: 2,
  uplink: { active: 'cable', can_wifi: true, wifi: null }, networks: NETWORKS, scanFails: false,
  lan: { ip: '192.168.1.1', wan: '10.0.0.5/24', conflict: false },
  subscription: ['🇳🇱 Амстердам', '🇵🇱 Варшава', 'Fast'], subscriptionError: '', subscribed: false, dead: [], pausedAuto: false, portal: false,
  vless: { ok: true, reason: null }, installReason: 'health',
});
let live = freshLive();
const profView = () => ({
  profiles: prof.profiles.map((p) => ({ protocol: 'awg', ...p, active: p.id === prof.active && (p.protocol ?? 'awg') === protocol })),
  active: prof.active, auto: prof.auto, open: prof.open === true, home: prof.home ?? null, max: 32, subscription: live.subscribed ? { host: 'sub.example.com' } : null, last_switch: prof.last_switch,
});

const NO_SESSION = '0'.repeat(32);
const ADMIN_METHODS = new Set([
  'pause_protection', 'resume_protection',
  'set_mode', 'update_list', 'service_restart', 'set_dns_provider',
  'replace_conf', 'switch_to_awg', 'factory_reset',
  // Диагностика — read, но admin: даже вычищенная, она раскрывает топологию и логи.
  'diagnostics',
  // install_token — тем более admin: токен и есть признак «это владелец» на пути установки.
  'install_token',
  // Свой список — admin в обе стороны (rpcd-acl.json: get_domains в read, set_domains в write):
  // он говорит о привычках дома, поэтому не отдаётся без сессии.
  'get_domains', 'set_domains',
  'check_profile', 'set_open_fallback', 'set_subscription', 'refresh_subscription', 'delete_subscription',
  'set_wifi', 'set_root_password',
  'set_lan_ip', 'uplink_scan', 'uplink_join', 'uplink_leave',
  'list_profiles', 'add_profile', 'rename_profile', 'update_profile_conf', 'delete_profile',
  'order_profiles', 'activate_profile', 'set_failover',
]);

const PROVIDERS = [
  { id: 'adguard', name: 'AdGuard DNS', description: 'блокирует рекламу и трекеры' },
  { id: 'adguard-family', name: 'AdGuard Family', description: 'реклама + сайты 18+' },
];

function ubusReply(method, args, session) {
  calls.push(method);
  if (live.fail[method]) return [0, { error: live.fail[method] }];
  // ACL как у настоящего rpcd: admin-методы без сессии → статус 6 (PERMISSION_DENIED).
  if (adminLocked && ADMIN_METHODS.has(method) && (live.sessionDead || session !== GOOD_SESSION))
    return [6, null];
  switch (method) {
    case 'status':
      return [0, {
        installed,
        installing,
        uplink: live.uplink,
        wireless_present: live.wireless,
        paused: live.paused, paused_auto: live.paused && live.pausedAuto === true,
        dns_providers: PROVIDERS,
        dns_provider: live.provider,
        dns_provider_desc: PROVIDERS.find((p) => p.id === live.provider),
        protocol,
        forced,
        ...((installed || vpnDown) && {
          installed: true,
          mode: live.mode, direct_domains: live.mode === 'travel' ? 0 : userDomains.length + live.imported,
          direct_list_loaded: live.imported > 0, imported_domains: live.imported,
          // Здоровье туннеля движок отдаёт ОДНИМ полем для любого протокола (у legacy Full-тира
          // рукопожатия нет — панель не должна судить о нём по AWG).
          tunnel_health: vpnDown ? 'down' : 'up',
          // У legacy Full-тира рукопожатия НЕТ — поле обязано быть null, как на живом роутере.
          awg_handshake_age: protocol === 'awg' ? (vpnDown ? null : 12) : null,
          dns_up: live.dnsUp, doh_up: live.dohUp, ssid: live.ssid,
        }),
      }];
    // Фоновые операции панели: старт → done за 2 поллинга, исход по bgResult.
    case 'setup_scan':
    case 'setup_join':
      if (args.token !== token) return [0, { error: 'неверный install-токен' }];
      bg = { polls: 0, method, args };
      lastBg = { method, args };
      return [0, { status: 'started', pid: 555 }];
    case 'set_root_password':
      return [0, { status: 'ok' }];
    case 'set_wifi':
    case 'uplink_scan':
    case 'uplink_join':
    case 'uplink_leave':
    case 'switch_to_awg':
    case 'replace_conf':
      bg = { polls: 0, method, args };
      lastBg = { method, args };
      return [0, { status: 'started', pid: 111 }];
    // Диагностика: движок отдаёт УЖЕ вычищенный текст и список вырезанного. Мок возвращает текст
    // с маской внутри — так e2e проверяет, что панель показывает содержимое человеку до отправки
    // и честно называет, что убрано (обещание «мы вычистили» иначе непроверяемо).
    case 'diagnostics':
      return [0, {
        status: 'ok',
        text: '════ cheburnet — диагностика ════\nPrivateKey = <удалено>\nEndpoint = 203.0.113.10:51820\n',
        removed: ['ключи туннеля', 'пароль Wi-Fi'],
      }];
    // Сброс — такая же фоновая операция, как замена/переключение: панель ждёт завершения через
    // общий канал install_progress, а не говорит «запущен» и умывает руки.
    case 'factory_reset':
      if (args.confirm !== 'RESET') return [0, { error: 'confirm должен быть ровно "RESET"' }];
      bg = { polls: 0, method, args };
      lastBg = { method, args };
      return [0, { status: 'started', pid: 222 }];
    // Свежий токен после сброса: движок выпускает его в reset.uc, панель ведёт им в мастер.
    case 'install_token':
      return [0, { status: 'ok', token: (token ??= 'NEWTOKEN') }];
    // Свой список сайтов напрямую. Движок отбраковывает строки, не похожие на домен, и возвращает
    // их отдельно — панель обязана назвать пропущенное, а не молча сохранить остаток.
    case 'get_domains':
      return [0, { user_domains: userDomains }];
    case 'set_domains': {
      const given = args.domains ?? [];
      const rejected = given.filter((d) => !/^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9-]+)*$/i.test(d));
      userDomains = given.filter((d) => !rejected.includes(d));
      return [0, { user_domains: given.length, direct_domains: userDomains.length + live.imported, rejected }];
    }
    case 'set_mode':
      live.mode = args.mode;
      if (args.mode === 'travel' && live.pausedAuto) live.paused = live.pausedAuto = false;
      return [0, { status: 'ok', mode: args.mode, paused: live.paused }];
    case 'pause_protection':
      live.paused = true;
      return [0, { status: 'ok', paused: true }];
    case 'resume_protection':
      live.paused = false;
      return [0, { status: 'ok', paused: false }];
    case 'set_dns_provider':
      live.provider = args.provider;
      return [0, { status: 'ok' }];
    case 'update_list':
      live.imported = 7;
      return [0, { status: 'ok', direct_domains: userDomains.length + 7 }];
    case 'service_restart':
      restarted.push(args.service);
      if (live.repairs) {
        if (args.service === 'vpn') vpnDown = false;
        if (args.service === 'dns') live.dnsUp = true;
        if (args.service === 'doh') live.dohUp = true;
      }
      return [0, { status: 'restarted', service: args.service }];
    case 'rename_profile':
      prof.profiles.find((p) => p.id === args.id).name = args.name;
      return [0, profView()];
    case 'update_profile_conf':
      if (args.id !== prof.active) return [0, profView()];
      bg = { polls: 0, method, args };
      lastBg = { method, args };
      return [0, { status: 'started', pid: 334 }];
    case 'list_profiles':
      return [0, profView()];
    case 'add_profile':
      if (prof.profiles.some((p) => p.name === args.name)) return [0, { error: `сервер «${args.name}» уже есть` }];
      prof.profiles.push({ id: `p${prof.next++}`, name: args.name, protocol: args.conf.startsWith('vless://') ? 'vless' : 'awg' });
      return [0, profView()];
    case 'delete_profile':
      if (args.id === prof.active) return [0, { error: 'этот сервер сейчас подключён — сначала переключитесь на другой' }];
      prof.profiles = prof.profiles.filter((p) => p.id !== args.id);
      return [0, profView()];
    case 'order_profiles':
      prof.profiles = args.ids.map((id) => prof.profiles.find((p) => p.id === id));
      return [0, profView()];
    case 'check_profile':
      return [0, { alive: !(live.dead ?? []).includes(args.id) }];
    case 'set_open_fallback':
      if (failoverFails) return [0, { error: 'не удалось записать' }];
      prof.open = args.enabled;
      if (!args.enabled && live.pausedAuto) live.paused = live.pausedAuto = false;
      return [0, profView()];
    case 'set_failover':
      if (failoverFails) return [0, { error: 'не удалось сохранить' }];
      prof.auto = args.enabled;
      return [0, profView()];
    case 'activate_profile':
      bg = { polls: 0, method, args };
      lastBg = { method, args };
      return [0, { status: 'started', pid: 333 }];
    case 'check_lan_conflict':
      return [0, { conflict: live.lan.conflict, lan_ip: live.lan.ip, lan_cidr: `${live.lan.ip}/24`, wan_cidr: live.lan.wan, suggest_ip: '192.168.2.1' }];
    case 'setup_subscription':
      if (args.token !== token) return [0, { error: 'неверный install-токен' }];
      if (live.subscriptionError) return [0, { error: live.subscriptionError }];
      return [0, { servers: live.subscription, skipped: 1 }];
    case 'set_subscription':
    case 'refresh_subscription':
      bg = { polls: 0, method, args };
      lastBg = { method, args };
      return [0, { status: 'started', pid: 335 }];
    case 'delete_subscription':
      live.subscribed = false;
      prof.profiles = prof.profiles.filter((p) => !p.sub);
      return [0, profView()];
    case 'apply_lan_ip':
      if (args.token !== token) return [0, { error: 'неверный install-токен' }];
    case 'set_lan_ip':
      if (!/^192\.168\.\d+\.\d+$/.test(args.ip)) return [0, { error: 'адрес должен быть вида 192.168.X.Y, например 192.168.2.1' }];
      live.lan = { ...live.lan, ip: args.ip, conflict: false };
      lastBg = { method, args };
      return [0, { status: 'applied', new_ip: args.ip }];
    case 'preflight':
      // Слабое железо: провалены ТОЛЬКО soft-проверки (флеш/RAM) → движок отдаёт overridable,
      // мастер предлагает установку на свой страх и риск.
      if (hw === 'weak')
        return [0, {
          passed: false, total: 6, failed: 2, hard_failed: 0, soft_failed: 2, overridable: true,
          checks: [
            { id: 'arch', ok: true, severity: 'hard', detail: 'arch = mips' },
            { id: 'flash', ok: false, severity: 'soft', detail: 'свободный флеш ≈ 12 МБ', fix: 'нужно ≥ 16 МБ свободно' },
            { id: 'ram', ok: false, severity: 'soft', detail: 'RAM ≈ 60 МБ', fix: 'нужно ≥ 112 МБ' },
          ],
        }];
      // Неподдерживаемая платформа: hard-провал — пакетов под неё нет, пропуск невозможен.
      if (hw === 'unsupported')
        return [0, {
          passed: false, total: 6, failed: 2, hard_failed: 1, soft_failed: 1, overridable: false,
          checks: [
            { id: 'arch', ok: false, severity: 'hard', detail: 'arch = ppc', fix: 'нужна одна из поддерживаемых' },
            { id: 'ram', ok: false, severity: 'soft', detail: 'RAM ≈ 60 МБ', fix: 'нужно ≥ 112 МБ' },
          ],
        }];
      if (live.lan.conflict)
        return [0, {
          passed: false, total: 6, failed: 1, hard_failed: 1, soft_failed: 0, overridable: false,
          checks: [{ id: 'lan_wan', ok: false, severity: 'hard', detail: `LAN 192.168.1.1/24 / WAN ${live.lan.wan}`, fix: 'смените адрес роутера' }],
        }];
      if (!live.uplink.active || live.portal)
        return [0, {
          passed: false, total: 6, failed: 1, hard_failed: 1, soft_failed: 0, overridable: false,
          checks: [{ id: 'deps', ok: false, severity: 'hard', detail: 'зависимости не скачать', fix: 'у роутера нет интернета' }],
        }];
      return [0, {
        vless: live.vless,
        passed: true, total: 6, failed: 0, hard_failed: 0, soft_failed: 0, overridable: false,
        checks: [
          { id: 'arch', ok: true, severity: 'hard', detail: 'arch = aarch64' },
          { id: 'ram', ok: true, severity: 'soft', detail: 'RAM ≈ 485 МБ' },
          { id: 'deps', ok: true, severity: 'hard', detail: 'зависимости устанавливаются' },
        ],
      }];
    case 'install':
      if (args.token !== token) return [0, { error: 'неверный install-токен' }];
      installPolls = 0;
      installing = true;
      lastInstall = args;
      // Движок пишет пропущенные проверки в install.json → панель их показывает.
      if (args.accept_risk === true) forced = ['flash', 'ram'];
      return [0, { started: true }];
    case 'install_progress':
      // Канал общий с фоновыми операциями панели — они в приоритете, если запущены.
      if (bg) {
        bg.polls += 1;
        if (bg.polls < live.bgPolls) return [0, { done: false, step: bg.method, log: `${bg.method}…` }];
        const op = bg; bg = null;
        if (op.method.endsWith('_scan'))
          return [0, live.scanFails ? { done: true, result: 'fail', log: '' } : { done: true, result: 'ok', log: JSON.stringify({ networks: live.networks }) }];
        if (bgResult === 'ok') {
          // Сброс возвращает роутер в ненастроенное состояние — как на живой системе.
          if (op.method === 'factory_reset') installed = false;
          if (op.method === 'set_wifi') live.ssid = op.args.ssid;
          // switch_to_<id> → активным становится <id>.
          const sw = op.method.match(/^switch_to_(.+)$/);
          if (sw) protocol = sw[1];
          if (op.method === 'activate_profile') {
            prof.active = op.args.id;
            protocol = prof.profiles.find((p) => p.id === op.args.id).protocol ?? 'awg';
          }
          if (op.method.endsWith('_subscription')) {
            live.subscribed = true;
            for (const name of live.subscription)
              if (!prof.profiles.some((p) => p.name === name)) prof.profiles.push({ id: `p${prof.next++}`, name, protocol: 'vless', sub: name });
          }
          if (op.method.endsWith('_join'))
            live.uplink = { ...live.uplink, active: live.uplink.active ?? 'wifi', wifi: { ssid: op.args.ssid, band: op.args.band } };
          if (op.method === 'uplink_leave') live.uplink = { ...live.uplink, wifi: null };
          if (bgReason) return [0, { done: true, result: 'ok', reason: bgReason, step: 'готово', log: '' }];
          return [0, { done: true, result: 'ok', step: 'готово', log: `${op.method}: ok` }];
        }
        return [0, { done: true, result: 'fail', reason: bgReason, step: op.method,
                     log: `${op.method}: откат — прежнее состояние возвращено` }];
      }
      installPolls += 1;
      if (installPolls < 2) return [0, { done: false, step: 'vpn', log: 'шаг vpn…' }];
      // Ещё один незавершённый тик на шаге health-check — самый долгий (поднятие туннеля).
      // Даёт UI показать усиленный текст предупреждения про обрыв связи именно здесь.
      if (installPolls < 3 && !failHealth)
        return [0, { done: false, step: 'health-check', log: 'проверка связи через туннель…' }];
      installing = false;
      if (failHealth)
        return [0, { done: true, result: 'fail', reason: live.installReason, step: 'health-check',
                     log: 'install: откат — health-check не пройден\ninstall: откат выполнен' }];
      installed = true;
      token = null;
      return [0, { done: true, result: 'ok', step: 'готово', log: 'установка завершена' }];
    default:
      return [0, {}];
  }
}

const server = createServer(async (req, res) => {
  // Сброс состояния между тестами (spec зовёт в beforeEach) — иначе installed=true
  // от первого прохода утекает во второй и мастер открывает сразу панель.
  if (req.method === 'POST' && req.url === '/__reset') {
    installed = false;
    token = FIRST_TOKEN;
    installPolls = 0;
    installing = false;
    failHealth = false;
    vpnDown = false;
    protocol = 'awg';
    bgResult = 'ok';
    bgReason = '';
    bg = null;
    adminLocked = false;
    calls = [];
    restarted = [];
    live = freshLive();
    lastInstall = null;
    lastBg = null;
    hw = 'ok';
    forced = [];
    userDomains = ['example.com'];
    prof = freshProfiles();
    failoverFails = false;
    res.end('ok');
    return;
  }
  // Установить произвольное подмножество состояния (сценарии панели).
  if (req.method === 'POST' && req.url === '/__set') {
    let body = '';
    for await (const chunk of req) body += chunk;
    const st = JSON.parse(body);
    for (const k of Object.keys(live)) if (k in st) live[k] = st[k];
    if ('domains' in st) userDomains = st.domains;
    if ('vpnDown' in st) vpnDown = st.vpnDown;
    if ('profiles' in st) prof = { ...prof, ...st.profiles };
    if ('installed' in st) installed = st.installed;
    if ('protocol' in st) protocol = st.protocol;
    if ('bgResult' in st) bgResult = st.bgResult;
    if ('bgReason' in st) bgReason = st.bgReason;
    if ('adminLocked' in st) adminLocked = st.adminLocked;
    if ('hw' in st) hw = st.hw;
    if ('forced' in st) forced = st.forced;
    if ('failoverFails' in st) failoverFails = st.failoverFails;
    res.end('ok');
    return;
  }
  // Журнал вызванных методов — ассерты «панель позвала правильный метод».
  if (req.method === 'GET' && req.url === '/__calls') {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(calls));
    return;
  }
  // Аргументы последнего install — ассерт «accept_risk доехал до движка».
  if (req.method === 'GET' && req.url === '/__last-bg') {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(lastBg));
    return;
  }
  if (req.method === 'GET' && req.url === '/__last-install') {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(lastInstall));
    return;
  }
  if (req.method === 'POST' && req.url === '/__fail-health') {
    failHealth = true;
    res.end('ok');
    return;
  }
  if (req.method === 'POST' && req.url === '/__vpn-down') {
    vpnDown = true;
    res.end('ok');
    return;
  }
  if (req.method === 'GET' && req.url === '/__state') {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ ...live, domains: userDomains, restarted, vpnDown, protocol, profiles: prof }));
    return;
  }
  if (req.method === 'POST' && req.url === '/ubus' && live.offline) {
    req.socket.destroy();
    return;
  }
  if (req.method === 'POST' && req.url === '/ubus') {
    let body = '';
    for await (const chunk of req) body += chunk;
    const rpc = JSON.parse(body);
    const [session, object, method, args] = rpc.params;
    if (live.sessionDead && session !== NO_SESSION) {
      res.setHeader('Content-Type', 'application/json');
      res.end(JSON.stringify({ jsonrpc: '2.0', id: rpc.id, error: { code: -32002, message: 'Access denied' } }));
      return;
    }
    let result;
    if (object === 'cheburnet') {
      result = ubusReply(method, args ?? {}, session);
    } else if (object === 'session' && method === 'login') {
      // Как настоящий rpcd: верный пароль → сессия, неверный → отказ доступа.
      result = (args?.password === ADMIN_PASS)
        ? [0, { ubus_rpc_session: GOOD_SESSION }]
        : [6, null];
    } else {
      result = [0, {}];
    }
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ jsonrpc: '2.0', id: rpc.id, result }));
    return;
  }

  // Статика: /cheburnet/ → index.html, /cheburnet/assets/* → файлы бандла.
  let path = req.url.split('?')[0];
  if (path === '/cheburnet' || path === '/cheburnet/') path = '/cheburnet/index.html';
  try {
    const data = await readFile(join(WEB_ROOT, path.replace('/cheburnet/', '')));
    res.setHeader('Content-Type', MIME[extname(path)] ?? 'application/octet-stream');
    res.end(data);
  } catch {
    res.statusCode = 404;
    res.end('not found');
  }
});
server.listen(PORT, () => console.log(`mock-router на http://127.0.0.1:${server.address().port}/cheburnet/`));
