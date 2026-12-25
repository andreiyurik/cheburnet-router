import { test, expect } from './fixtures.js';

const FIX = 'Починить';
const OPEN = 'Включить интернет без VPN';
const RESUME = 'Включить защиту';

const MATRIX = [
  { name: 'всё исправно, дома', state: {}, title: 'Всё работает', buttons: [] },
  { name: 'всё исправно, в поездке', state: { mode: 'travel' }, title: 'Всё работает', text: 'Весь трафик идёт через VPN', buttons: [] },
  { name: 'сервер молчит, дома', state: { vpnDown: true }, title: 'Нет связи с VPN', text: 'Сайты из списка «напрямую» открываются', buttons: [FIX, OPEN] },
  { name: 'сервер молчит, в поездке', state: { vpnDown: true, mode: 'travel' }, title: 'Нет связи с VPN', text: 'интернета сейчас нет', buttons: [FIX, OPEN] },
  { name: 'dnsmasq остановился', state: { dnsUp: false }, title: 'Сайты не открываются', buttons: [FIX] },
  { name: 'шифрованный DNS остановился', state: { dohUp: false }, title: 'Сайты не открываются', buttons: [FIX] },
  { name: 'мертвы и туннель, и DNS', state: { vpnDown: true, dnsUp: false }, title: 'Нет связи с VPN', buttons: [FIX, OPEN] },
  { name: 'защита выключена', state: { paused: true }, title: 'Защита выключена', buttons: [RESUME] },
  { name: 'защита выключена при мёртвом туннеле', state: { paused: true, vpnDown: true }, title: 'Защита выключена', buttons: [RESUME] },
  { name: 'legacy Reality', state: { protocol: 'reality' }, title: 'Туннель поднят', buttons: [] },
  { name: 'legacy Hysteria2 лежит', state: { protocol: 'hysteria2', vpnDown: true }, title: 'Нет связи с VPN', buttons: [FIX, OPEN] },
];

for (const { name, state, title, text, buttons } of MATRIX) {
  test(`главная: ${name}`, async ({ page, panel }) => {
    await panel.open(state);
    const hero = page.locator('[data-slot=hero]');
    await expect(hero.getByRole('heading')).toHaveText(title);
    if (text) await expect(hero).toContainText(text);
    for (const b of [FIX, OPEN, RESUME])
      await expect(page.getByRole('button', { name: b })).toHaveCount(buttons.includes(b) ? 1 : 0);
  });
}

test('пустой список: дома подсказка на плитке, в поездке это норма, тревоги нет нигде', async ({ page, panel, router }) => {
  await panel.open({ domains: [] });
  const tile = page.getByRole('link', { name: /Напрямую/ });
  await expect(tile).toContainText('Пусто');
  await expect(page.getByRole('alert')).toHaveCount(0);
  await router.set({ mode: 'travel', domains: ['example.com'] });
  await page.reload();
  await expect(tile).toContainText('Выключено');
  await expect(page.getByRole('alert')).toHaveCount(0);
});

test('«Починить» перезапускает туннель и сообщает об успехе', async ({ page, panel, router }) => {
  await panel.open({ vpnDown: true });
  await page.getByRole('button', { name: FIX }).click();
  await expect(page.getByText('Починил', { exact: false })).toBeVisible({ timeout: 15_000 });
  await expect(page.locator('[data-slot=hero]').getByRole('heading')).toHaveText('Всё работает');
  expect((await router.state()).restarted).toEqual(['vpn']);
});

test('«Починить» не трогает исправный туннель, когда упал DNS', async ({ page, panel, router }) => {
  await panel.open({ dnsUp: false, dohUp: false });
  await page.getByRole('button', { name: FIX }).click();
  await expect(page.getByText('Починил', { exact: false })).toBeVisible({ timeout: 15_000 });
  expect((await router.state()).restarted).toEqual(['doh', 'dns']);
});

test('«Починить» не помогло: честный ответ и путь к другому серверу', async ({ page, panel }) => {
  await page.clock.install();
  await panel.open({ vpnDown: true, repairs: false });
  await page.getByRole('button', { name: FIX }).click();
  await expect(page.locator('[data-slot=hero]').getByRole('heading')).toHaveText('Чиню…');
  await expect(async () => {
    await page.clock.runFor(5_000);
    await expect(page.getByText('Не помогло', { exact: false })).toBeVisible({ timeout: 100 });
  }).toPass({ timeout: 20_000, intervals: [50] });
  await page.getByRole('link', { name: 'Выбрать другой сервер' }).click();
  await expect(page.getByRole('heading', { name: 'Сервер', exact: true })).toBeVisible();
});

test('«Починить» без входа: после пароля ремонт начинается сам', async ({ page, panel, router }) => {
  await panel.open({ vpnDown: true, adminLocked: true });
  await page.getByRole('button', { name: FIX }).click();
  await panel.login();
  await expect(page.getByText('Починил', { exact: false })).toBeVisible({ timeout: 15_000 });
  expect((await router.state()).restarted).toEqual(['vpn']);
});

test('ошибка перезапуска названа, кнопка снова доступна', async ({ page, panel }) => {
  await panel.open({ vpnDown: true, fail: { service_restart: 'операция уже выполняется' } });
  await page.getByRole('button', { name: FIX }).click();
  await expect(page.getByText('операция уже выполняется', { exact: false })).toBeVisible();
  await expect(page.getByRole('button', { name: FIX })).toBeEnabled();
});

test('интернет без VPN: отказ в подтверждении ничего не меняет, согласие снимает защиту, возврат включает', async ({ page, panel, router }) => {
  await panel.open({ vpnDown: true });
  page.once('dialog', (d) => d.dismiss());
  await page.getByRole('button', { name: OPEN }).click();
  expect((await router.state()).paused).toBe(false);

  page.once('dialog', (d) => { expect(d.message()).toContain('мимо VPN'); d.accept(); });
  await page.getByRole('button', { name: OPEN }).click();
  await expect(page.getByRole('heading', { name: 'Защита выключена' })).toBeVisible();
  expect((await router.state()).paused).toBe(true);

  await page.getByRole('button', { name: RESUME }).click();
  await expect(page.getByRole('heading', { name: 'Защита выключена' })).toHaveCount(0);
  expect((await router.state()).paused).toBe(false);
});

test('режим: переключение туда и обратно, повторное нажатие не дёргает роутер', async ({ page, panel, router }) => {
  await panel.open();
  const home = page.getByRole('button', { name: 'Дома' });
  const travel = page.getByRole('button', { name: 'В поездке' });
  await expect(home).toHaveAttribute('aria-pressed', 'true');
  await home.click();
  expect(await router.calls()).not.toContain('set_mode');
  await travel.click();
  await expect(travel).toHaveAttribute('aria-pressed', 'true');
  await home.click();
  await expect(home).toHaveAttribute('aria-pressed', 'true');
  expect((await router.state()).mode).toBe('home');
});

test('режим: отказ роутера показан, выбор остаётся прежним', async ({ page, panel }) => {
  await panel.open({ fail: { set_mode: 'WAN не найден' } });
  await page.getByRole('button', { name: 'В поездке' }).click();
  await expect(page.getByText('WAN не найден', { exact: false })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Дома' })).toHaveAttribute('aria-pressed', 'true');
});

test('режим без входа: переключается сразу после пароля', async ({ page, panel, router }) => {
  await panel.open({ adminLocked: true });
  await page.getByRole('button', { name: 'В поездке' }).click();
  await panel.login();
  await expect(page.getByRole('button', { name: 'В поездке' })).toHaveAttribute('aria-pressed', 'true');
  expect((await router.state()).mode).toBe('travel');
});

test('роутер пропал: панель говорит об этом, не выдаёт старый ответ за свежий и оживает сама', async ({ page, panel, router }) => {
  await page.clock.install();
  await panel.open();
  await router.set({ offline: true });
  await page.clock.runFor(16_000);
  await expect(page.getByText('Нет связи с роутером', { exact: false })).toBeVisible();
  await expect(page.getByText('Всё работает')).toHaveCount(0);
  await router.set({ offline: false });
  await page.clock.runFor(16_000);
  await expect(page.getByText('Всё работает')).toBeVisible();
});

test('слабое железо: оговорка видна на главной', async ({ page, panel }) => {
  await panel.open({ forced: ['flash', 'ram'] });
  await expect(page.getByText('мало свободного места, мало оперативной памяти', { exact: false })).toBeVisible();
});

test('Чебурашка меняет реплику по нажатию, при поломке не шутит', async ({ page, panel, router }) => {
  await panel.open();
  const say = page.locator('[data-slot=say]');
  const first = await say.textContent();
  await page.getByRole('button', { name: 'Чебурашка' }).click();
  await expect(say).not.toHaveText(first);
  await router.set({ vpnDown: true });
  await page.reload();
  await expect(say).toContainText('Починить');
});

for (const vpnDown of [false, true]) {
  test(`защита выключена, туннель ${vpnDown ? 'лежит' : 'жив'}: проверка не хвалит и не перезапускает`, async ({ page, panel, router }) => {
    await panel.open({ paused: true, vpnDown }, 'help');
    await page.getByRole('button', { name: 'Проверить роутер' }).click();
    await expect(page.getByText('Защита выключена', { exact: false })).toBeVisible();
    await expect(page.getByText('Всё в порядке', { exact: false })).toHaveCount(0);
    expect((await router.state()).restarted).toEqual([]);
  });
}

test('починили, и снова упало: старое «Починил» исчезает', async ({ page, panel, router }) => {
  await page.clock.install();
  await panel.open({ dohUp: false });
  await page.getByRole('button', { name: FIX }).click();
  await page.clock.runFor(5_000);
  await expect(page.getByText('Починил', { exact: false })).toBeVisible();
  await router.set({ vpnDown: true });
  await page.clock.runFor(16_000);
  await expect(page.getByRole('heading', { name: 'Нет связи с VPN' })).toBeVisible();
  await expect(page.getByText('Починил', { exact: false })).toHaveCount(0);
});

test('настройка снята: главная не говорит «Всё работает» и ведёт в мастер', async ({ page, panel, router }) => {
  await page.clock.install();
  await panel.open();
  await router.set({ installed: false });
  await page.clock.runFor(16_000);
  await expect(page.getByRole('heading', { name: 'VPN не настроен' })).toBeVisible();
  await expect(page.getByText('Всё работает')).toHaveCount(0);
  await page.getByRole('button', { name: 'Настроить', exact: true }).click();
  await expect(page.getByText('Шаг 1 из 4')).toBeVisible();
});
