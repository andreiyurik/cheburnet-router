export const VIEWS = ['home', 'sites', 'server', 'filter', 'settings', 'help'];

export function viewFromHash(hash) {
  const id = String(hash ?? '').replace(/^#/, '');
  return VIEWS.includes(id) ? id : 'home';
}

export const JOKES = [
  'Сижу, охраняю. Пока никто не звонил.',
  'DNS — телефонная книга интернета. Я её выучил!',
  'Разношу пакеты. Жаль, что не с апельсинами.',
  'Роутер любит, когда его не трогают. Я тоже!',
  'Kill-switch звучит грозно, а это калитка на замке.',
  'Уши большие, чтобы лучше ловить Wi-Fi.',
  'Поезд пришёл по расписанию. Туннель держится!',
];

export function heroView(kind, { mode = 'home', name = '', legacy = false } = {}) {
  const travel = mode === 'travel';
  const server = name ? `Сервер ${name}` : 'VPN-сервер';
  switch (kind) {
    case 'none':
      return { title: 'VPN не настроен', text: 'Интернет идёт напрямую, без защиты.', say: 'Дайте мне конфиг, и поедем.' };
    case 'paused':
      return { title: 'Защита выключена', text: 'Интернет идёт напрямую, мимо VPN. Настройки сохранены.', say: 'Отдыхаю. Позовёте — вернусь.' };
    case 'down':
      return {
        title: 'Нет связи с VPN',
        text: travel
          ? `${server} не отвечает. Мимо VPN ничего не уходит, поэтому интернета сейчас нет.`
          : `${server} не отвечает. Сайты из списка «напрямую» открываются, остальные ждут.`,
        say: 'Ой! Нажмите «Починить», я разберусь.',
      };
    case 'dns':
      return { title: 'Сайты не открываются', text: 'VPN на связи, но служба DNS на роутере остановилась.', say: 'Потерял телефонную книгу. Нажмите «Починить».' };
    case 'fixing':
      return { title: 'Чиню…', text: '', say: 'Ищу, где оборвалось…' };
    default:
      return {
        title: legacy ? 'Туннель поднят' : 'Всё работает',
        text: travel ? `Весь трафик идёт через VPN${name ? `: ${name}` : ''}` : name ? `Сервер: ${name}` : 'VPN на связи',
        say: '',
      };
  }
}

export const REPAIR_DONE = 'Починил: всё снова работает.';

export const repairRefusal = (kind) => ({
  none: 'VPN не настроен: чинить пока нечего.',
  paused: 'Защита выключена, интернет идёт мимо VPN. Включить её можно на главной.',
})[kind] ?? '';

export const repairFailure = (kind) => (kind === 'dns'
  ? 'Не помогло: VPN на связи, но служба DNS не запустилась. Перезагрузите роутер, а если не поможет, соберите отчёт в разделе «Помощь».'
  : 'Не помогло: сервер так и не ответил. Возможно, закончилась подписка или сеть не пропускает VPN.');

export function repairPlan(s) {
  const steps = [];
  if (s?.tunnel_health !== 'up') steps.push({ service: 'vpn', label: 'Перезапускаю туннель' });
  if (s?.doh_up === false) steps.push({ service: 'doh', label: 'Перезапускаю шифрованный DNS' });
  if (s?.dns_up === false) steps.push({ service: 'dns', label: 'Перезапускаю DNS' });
  return steps;
}

const H = (...bands) => ({ bands });
const V = (...bands) => ({ bands, vertical: true });
const X = (field, cross, inner) => ({ field, cross, inner });

const COUNTRIES = [
  ['DE', /герман|german|франкфурт|frankfurt|берлин|berlin/, H('#222', '#d8352a', '#f7c52d')],
  ['NL', /нидерланд|голланд|netherland|holland|амстердам|amsterdam/, H('#b8293a', '#fff', '#2a4b9b')],
  ['FI', /финлянд|finland|хельсинки|helsinki/, X('#fff', '#1f4e9c')],
  ['SE', /швеци|sweden|стокгольм|stockholm/, X('#1f6aa5', '#f7cb2d')],
  ['NO', /норвеги|norway|осло|oslo/, X('#c8313e', '#fff', '#1f3566')],
  ['DK', /дани[яию]|denmark|копенгаген|copenhagen/, X('#c8313e', '#fff')],
  ['FR', /франци|france|париж|paris/, V('#27408b', '#fff', '#dd3b41')],
  ['IT', /итали|italy|милан|milan/, V('#2a8a4f', '#fff', '#cd3440')],
  ['IE', /ирланд|ireland|дублин|dublin/, V('#2a9d62', '#fff', '#f28a3c')],
  ['BE', /бельги|belgium|брюссель|brussels/, V('#222', '#f7d23e', '#dd3b41')],
  ['RO', /румыни|romania|бухарест|bucharest/, V('#22408c', '#f7cb2d', '#cd2f3a')],
  ['PL', /польш|poland|варшав|warsaw/, H('#fff', '#d8304a')],
  ['AT', /австри[яию]|austria|вена|vienna/, H('#d8304a', '#fff', '#d8304a')],
  ['HU', /венгри|hungary|будапешт|budapest/, H('#cd3440', '#fff', '#3f7d55')],
  ['BG', /болгари|bulgaria|софия|sofia/, H('#fff', '#2a9d62', '#d8304a')],
  ['EE', /эстони|estonia|таллин|tallinn/, H('#2f7fd0', '#222', '#fff')],
  ['LT', /литв|lithuania|вильнюс|vilnius/, H('#f7c52d', '#2a7a4f', '#c0323a')],
  ['LU', /люксембург|luxembourg/, H('#e8404b', '#fff', '#3fa9dc')],
];

export function flagFor(name) {
  const text = String(name ?? '');
  const lower = text.toLowerCase();
  const tokens = text.split(/[^A-Za-z]+/);
  const hit = COUNTRIES.find(([code, re]) => re.test(lower) || tokens.includes(code));
  return hit ? hit[2] : null;
}
