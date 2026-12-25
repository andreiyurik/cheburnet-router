import { test, expect } from './fixtures.js';

const URL = 'https://sub.example.com/new/TOKEN';
const WAIT = { timeout: 15_000 };
const box = (page) => page.locator('[data-slot=subscription]');
const show = (page) => box(page).getByRole('button', { name: 'Показать серверы' });
const field = (page) => page.getByLabel('Ссылка VLESS или подписка');

async function setup(page, query = '?token=TESTTOKEN') {
  await page.goto(`/cheburnet/${query}`);
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await page.getByRole('radio', { name: /VLESS/ }).check();
}

async function fillRest(page) {
  await page.getByLabel('Пароль администратора (root)').fill('router-pass');
  await page.getByLabel('Повторите пароль').fill('router-pass');
  await page.getByLabel('Имя сети (SSID)').fill('Home');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
}

test('мастер: подписка → список серверов → выбранный уходит в установку, «Назад» помнит выбор', async ({ page, request }) => {
  await setup(page);
  await field(page).fill(` ${URL}\n`);
  await show(page).click();
  await expect(box(page)).toContainText('Серверов в подписке: 3');
  await expect(box(page)).toContainText('Ещё 1 роутер не умеет');
  await expect(page.getByRole('radio', { name: 'Амстердам' })).toBeChecked();
  await expect(box(page).locator('[data-slot=flag]')).toHaveCount(2);
  await page.getByRole('radio', { name: 'Варшава' }).check();
  await fillRest(page);
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('Варшава')).toBeVisible();
  await expect(page.getByText('TOKEN')).toHaveCount(0);
  await page.getByRole('button', { name: 'Назад' }).click();
  await expect(box(page)).toContainText('Выбран сервер «Варшава»');
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();
  await expect.poll(async () => (await request.get('/__last-install')).json()).toMatchObject({ vless_link: URL, server: '🇵🇱 Варшава', protocol: 'vless' });
});

test('мастер: без выбора сервера дальше нельзя, другая ссылка сбрасывает список', async ({ page }) => {
  await setup(page);
  await field(page).fill(URL);
  await fillRest(page);
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('Нажмите «Показать серверы»', { exact: false })).toBeVisible();
  await show(page).click();
  await expect(page.getByRole('radio', { name: 'Амстердам' })).toBeChecked();
  await field(page).fill(`${URL}2`);
  await expect(show(page)).toBeVisible();
  await expect(page.getByRole('radio', { name: 'Амстердам' })).toHaveCount(0);
});

test('мастер: отказ VPN-сервиса показан его словами, повтор возможен; без кода просим код', async ({ page, router }) => {
  await router.set({ subscriptionError: 'VPN-сервис ответил: «Срок истёк»' });
  await setup(page, '');
  await field(page).fill(URL);
  await show(page).click();
  await expect(box(page)).toContainText('Сначала введите код установки');
  await page.getByLabel('Код установки').fill('TESTTOKEN');
  await show(page).click();
  await expect(box(page)).toContainText('Срок истёк');
  await router.set({ subscriptionError: '' });
  await show(page).click();
  await expect(box(page)).toContainText('Серверов в подписке: 3');
});

test('панель: подписка добавляется без названия, обновляется и удаляется', async ({ page, panel, router }) => {
  page.on('dialog', (d) => d.accept());
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await expect(page.getByLabel('Название')).toBeVisible();
  await page.getByLabel('Конфиг, ссылка или подписка').fill(URL);
  await expect(page.getByLabel('Название')).toHaveCount(0);
  await page.getByRole('button', { name: 'Добавить подписку' }).click();
  await expect(page.getByText('Скачиваю список серверов', { exact: false })).toBeVisible();
  await expect(page.locator('[data-slot=profiles] li')).toHaveCount(5, WAIT);
  await expect(box(page)).toContainText('Подписка sub.example.com');
  expect(await router.lastBg()).toEqual({ method: 'set_subscription', args: { url: URL } });
  await box(page).getByRole('button', { name: 'Обновить сейчас' }).click();
  await expect(page.locator('[data-slot=action-note]')).toContainText('Список серверов обновлён', WAIT);
  expect((await router.lastBg()).method).toBe('refresh_subscription');
  await box(page).getByRole('button', { name: 'Удалить подписку' }).click();
  await expect(page.locator('[data-slot=profiles] li')).toHaveCount(2);
  await expect(box(page)).toHaveCount(0);
});

test('панель: подписка не загрузилась — причина видна, серверы прежние', async ({ page, panel }) => {
  await panel.open({ bgResult: 'fail', bgReason: 'subscription:сервер подписки не ответил' }, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Конфиг, ссылка или подписка').fill(URL);
  await page.getByRole('button', { name: 'Добавить подписку' }).click();
  await expect(page.locator('[data-slot=action-note]')).toContainText('сервер подписки не ответил. Серверы остались прежними', { ...WAIT, ignoreCase: true });
  await expect(page.locator('[data-slot=profiles] li')).toHaveCount(2);
});

test('панель без входа: после пароля подписка добавляется сама', async ({ page, panel }) => {
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Конфиг, ссылка или подписка').fill(URL);
  await page.request.post('/__set', { data: { adminLocked: true, sessionDead: true } });
  await page.getByRole('button', { name: 'Добавить подписку' }).click();
  await page.request.post('/__set', { data: { sessionDead: false } });
  await panel.login();
  await expect(page.locator('[data-slot=profiles] li')).toHaveCount(5, WAIT);
});

test('мастер: другая подписка не наследует выбранный сервер', async ({ page }) => {
  await setup(page);
  await field(page).fill(URL);
  await show(page).click();
  await page.getByRole('radio', { name: 'Варшава' }).check();
  await field(page).fill('');
  await field(page).fill('https://sub.example.com/new/OTHER');
  await expect(show(page)).toBeVisible();
  await expect(box(page)).not.toContainText('Варшава');
});
