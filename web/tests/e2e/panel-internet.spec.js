import { test, expect, serveNewAddress } from './fixtures.js';

const WAIT = { timeout: 15_000 };
const pick = async (page, name) => {
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await page.getByRole('button', { name }).click(WAIT);
};
const connect = (page) => page.getByRole('button', { name: 'Подключить', exact: true });
const key = (page) => page.getByLabel('Пароль этой сети');

test('плитка ведёт на экран, подключение по 5 ГГц проходит, сеть остаётся в запасе', async ({ page, panel, router }) => {
  await panel.open();
  const tile = page.getByRole('link', { name: /^Интернет/ });
  await expect(tile).toContainText('Кабель');
  await tile.click();
  await pick(page, /Соседи/);
  await expect(page.getByRole('radio', { name: /5 ГГц/ })).toBeChecked();
  await expect(page.locator('[data-slot=band-advice]')).toHaveCount(0);
  await expect(connect(page)).toBeDisabled();
  await key(page).fill('password1');
  await connect(page).click();
  await expect(page.getByText('Готово: роутер подключён к «Соседи».')).toBeVisible(WAIT);
  await expect(page.getByText('в запасе', { exact: false })).toBeVisible();
  expect(await router.lastBg()).toEqual({ method: 'uplink_join', args: { ssid: 'Соседи', band: '5g', security: 'psk2', key: 'password1' } });
});

test('2,4 ГГц: предупреждение, что 5 ГГц лучше, но выбор остаётся за человеком', async ({ page, panel, router }) => {
  await panel.open({}, 'internet');
  await pick(page, /Соседи/);
  await page.getByRole('radio', { name: /2,4 ГГц/ }).check();
  await expect(page.locator('[data-slot=band-advice]')).toContainText('5 ГГц быстрее и стабильнее');
  await key(page).fill('password1');
  await connect(page).click();
  await expect(page.getByText('Готово', { exact: false })).toBeVisible(WAIT);
  expect((await router.lastBg()).args.band).toBe('2g');
});

test('сеть только на 2,4 ГГц: предупреждение без выбора частоты', async ({ page, panel }) => {
  await panel.open({}, 'internet');
  await pick(page, /Дача/);
  await expect(page.getByRole('radio')).toHaveCount(0);
  await expect(page.locator('[data-slot=band-advice]')).toContainText('только на 2,4 ГГц');
});

test('сеть без пароля подключается сразу, неподдерживаемую выбрать нельзя', async ({ page, panel, router }) => {
  await panel.open({}, 'internet');
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await expect(page.getByRole('button', { name: /Офис/ })).toBeDisabled(WAIT);
  await page.getByRole('button', { name: /Кафе/ }).click();
  await expect(key(page)).toHaveCount(0);
  await connect(page).click();
  await expect(page.getByText('Готово', { exact: false })).toBeVisible(WAIT);
  expect((await router.lastBg()).args).not.toHaveProperty('key');
});

test('неверный пароль: причина названа, введённое не пропало', async ({ page, panel }) => {
  await panel.open({ bgResult: 'fail', bgReason: 'wrong_key' }, 'internet');
  await pick(page, /Соседи/);
  await key(page).fill('password1');
  await connect(page).click();
  await expect(page.getByText('Пароль не подошёл', { exact: false })).toBeVisible(WAIT);
  await expect(key(page)).toHaveValue('password1');
  await expect(connect(page)).toBeEnabled();
});

test('совпали адреса: новый адрес показан заранее, повтор уходит с ним', async ({ page, panel, router }) => {
  await panel.open({ bgResult: 'fail', bgReason: 'lan_conflict:192.168.77.1' }, 'internet');
  await pick(page, /Соседи/);
  await key(page).fill('password1');
  await connect(page).click();
  await expect(page.getByText('Новый адрес: 192.168.77.1', { exact: false })).toBeVisible(WAIT);
  await router.set({ bgResult: 'ok', bgReason: '' });
  await serveNewAddress(page, '192.168.77.1');
  await router.set({ bgPolls: 50 });
  await page.getByRole('button', { name: 'Сменить адрес и подключить' }).click();
  await expect(page.getByRole('link', { name: 'http://192.168.77.1/cheburnet/' })).toBeVisible();
  expect((await router.lastBg()).args.lan_ip).toBe('192.168.77.1');
  await page.waitForURL('http://192.168.77.1/cheburnet/', WAIT);
});

test('подключились, а интернета нет: подсказка про страницу входа', async ({ page, panel }) => {
  await panel.open({ bgReason: 'no_internet' }, 'internet');
  await pick(page, /Кафе/);
  await connect(page).click();
  await expect(page.getByText('просит войти через свою страницу', { exact: false })).toBeVisible(WAIT);
});

test('забыть сеть', async ({ page, panel, router }) => {
  await panel.open({ uplink: { active: 'wifi', can_wifi: true, wifi: { ssid: 'Дача', band: '2g' } } }, 'internet');
  await expect(page.getByText('На 5 ГГц быстрее', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: 'Забыть «Дача»' }).click();
  await expect(page.getByText('Сеть забыта', { exact: false })).toBeVisible(WAIT);
  expect((await router.state()).uplink.wifi).toBeNull();
});

test('без входа: после пароля поиск начинается сам', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'internet');
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await panel.login();
  await expect(page.getByRole('button', { name: /Соседи/ })).toBeVisible(WAIT);
});

test('отказ роутера показан, кнопка снова доступна; пустой список объяснён', async ({ page, panel, router }) => {
  await panel.open({ fail: { uplink_scan: 'операция уже выполняется' } }, 'internet');
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await expect(page.getByText('операция уже выполняется')).toBeVisible();
  await router.set({ fail: {}, scanFails: true });
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await expect(page.getByText('не смог найти сети', { exact: false })).toBeVisible(WAIT);
  await router.set({ scanFails: false, networks: [] });
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await expect(page.getByText('Сетей не видно', { exact: false })).toBeVisible(WAIT);
});

test('связь пропала во время подключения: короткий обрыв переживаем', async ({ page, panel, router }) => {
  await panel.open({}, 'internet');
  await pick(page, /Кафе/);
  await page.clock.install();
  await connect(page).click();
  await expect.poll(async () => (await router.calls()).includes('uplink_join')).toBe(true);
  await router.set({ offline: true });
  await page.clock.runFor(10_000);
  await router.set({ offline: false });
  await expect(async () => {
    await page.clock.runFor(2_000);
    await expect(page.getByText('Готово', { exact: false })).toBeVisible({ timeout: 100 });
  }).toPass(WAIT);
});

test('один радиомодуль: честный отказ, телефон по USB остаётся вариантом', async ({ page, panel }) => {
  await panel.open({ uplink: { active: 'cable', can_wifi: false, wifi: null } }, 'internet');
  await expect(page.getByText('один радиомодуль', { exact: false })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Найти сети' })).toHaveCount(0);
  await expect(page.getByRole('heading', { name: 'От телефона' })).toBeVisible();
});

test('нет ни одного канала: виноват не VPN, кнопка ведёт к подключению', async ({ page, panel }) => {
  await panel.open({ vpnDown: true, uplink: { active: null, can_wifi: true, wifi: null } });
  await expect(page.getByRole('heading', { name: 'Нет интернета' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Починить' })).toHaveCount(0);
  await page.locator('[data-slot=hero]').getByRole('link', { name: 'Подключить интернет' }).click();
  await expect(page.getByRole('button', { name: 'Найти сети' })).toBeVisible();
});

test('мастер без интернета: подключение по Wi-Fi с кодом установки, проверка повторяется сама', async ({ page, router }) => {
  await router.set({ uplink: { active: null, can_wifi: true, wifi: null } });
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await expect(page.getByText('Пока установить нельзя')).toBeVisible();
  await pick(page, /Соседи/);
  await key(page).fill('password1');
  await connect(page).click();
  await expect(page.getByRole('button', { name: 'Продолжить' })).toBeVisible(WAIT);
  expect(await router.lastBg()).toMatchObject({ method: 'setup_join', args: { token: 'TESTTOKEN' } });
});

test('мастер без верного кода: роутер не подпускает', async ({ page, router }) => {
  await router.set({ uplink: { active: null, can_wifi: true, wifi: null } });
  await page.goto('/cheburnet/');
  await page.getByRole('button', { name: 'Найти сети' }).click();
  await expect(page.getByText('неверный install-токен')).toBeVisible();
});

test('мастер: Wi-Fi со страницей входа — подсказка и выбор сети остаются, после входа проверка проходит', async ({ page, router }) => {
  await router.set({ uplink: { active: null, can_wifi: true, wifi: null }, portal: true, bgReason: 'no_internet' });
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await pick(page, /Кафе/);
  await connect(page).click();
  const hint = page.getByText('просит войти через свою страницу', { exact: false });
  await expect(hint).toBeVisible(WAIT);
  await expect(page.getByText('Пока установить нельзя')).toBeVisible();
  await expect(hint).toBeVisible();
  await expect(page.getByRole('button', { name: 'Найти сети' })).toBeEnabled();
  await router.set({ portal: false });
  await page.getByRole('button', { name: 'Перепроверить' }).click();
  await expect(page.getByText('Роутер подходит')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Найти сети' })).toHaveCount(0);
});
