const FAST = ['5g', '6g', '2g'];
const WEAK = -75;

export const signalWord = (dbm) => (dbm >= -60 ? 'сигнал сильный' : dbm >= WEAK ? 'сигнал средний' : 'сигнал слабый');

export const usableBands = (net) => FAST.filter((b) => net.bands[b]?.security);

export function bestBand(net) {
  const bands = usableBands(net);
  return bands.find((b) => net.bands[b].signal >= WEAK) ?? bands.at(-1);
}

export function bandAdvice(net, band) {
  if (band !== '2g') {
    return net.bands[band].signal < WEAK ? 'Сигнал на этой частоте слабый: связь может обрываться. Поставьте роутер ближе или выберите 2,4 ГГц.' : '';
  }
  const fast = net.bands['5g'] ?? net.bands['6g'];
  if (!fast) return 'Сеть видна только на 2,4 ГГц. 5 ГГц быстрее и стабильнее: если они у того роутера есть, поставьте наш ближе.';
  return fast.signal < WEAK
    ? '5 ГГц быстрее и стабильнее, но здесь их сигнал слабый. Поставьте роутер ближе, и можно будет выбрать 5 ГГц.'
    : '5 ГГц быстрее и стабильнее: на 2,4 ГГц мешают соседи. Выбирайте 2,4 ГГц, если 5 ГГц обрывается.';
}

export function joinFailure(reason = '') {
  const [code, ip] = reason.split(':');
  return {
    ip: code === 'lan_conflict' ? ip : '',
    text: {
      wrong_key: 'Пароль не подошёл. Проверьте большие и маленькие буквы.',
      not_found: 'Сеть не ответила. Поставьте роутер ближе или попробуйте другую частоту.',
      no_address: 'Сеть приняла пароль, но не выдала адрес. Перезагрузите тот роутер и попробуйте ещё раз.',
      lan_conflict: 'У той сети такие же адреса, как у вашей. Вашему роутеру нужен новый адрес.',
    }[code] ?? 'Подключиться не получилось. Попробуйте ещё раз.',
  };
}

export function whenReachable({ page, probe }, onGiveUp) {
  let left = 40;
  const timer = setInterval(() => {
    if (left-- <= 0) {
      clearInterval(timer);
      onGiveUp();
      return;
    }
    const image = new Image();
    image.onload = () => {
      clearInterval(timer);
      location.assign(page);
    };
    image.src = `${probe}?${left}`;
  }, 3000);
  return () => clearInterval(timer);
}

export function lanMove(ip, asset, here, token) {
  const base = `http://${ip}`;
  return {
    page: `${base}/cheburnet/${token ? `?token=${encodeURIComponent(token)}` : ''}`,
    probe: base + new URL(asset, here).pathname,
  };
}
