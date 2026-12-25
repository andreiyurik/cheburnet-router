import { test, expect } from './fixtures.js';

const KEY = ' new wifi "key" ';
const section = (page, name) => page.locator('details', { has: page.locator('summary', { hasText: name }) });
async function openWifi(page) {
  const box = section(page, 'Имя и пароль Wi-Fi');
  await box.locator('summary').click();
  return box;
}
async function openPassword(page) {
  const box = section(page, 'Пароль роутера');
  await box.locator('summary').click();
  return box;
}
async function fillPassword(box, first, second = first) {
  await box.getByLabel('Новый пароль').fill(first);
  await box.getByLabel('Ещё раз').fill(second);
  await box.getByRole('button', { name: 'Сменить пароль' }).click();
}

test('Wi-Fi: предупреждение видно до смены, имя подставлено, пароль уходит как введён', async ({ page, panel, router }) => {
  await panel.open({}, 'settings');
  const box = await openWifi(page);
  await expect(box.getByLabel('Имя сети')).toHaveValue('TestWifi');
  await expect(box.getByText('Все устройства отключатся', { exact: false })).toBeVisible();
  await box.getByLabel('Имя сети').fill(' Дом ');
  await box.getByLabel('Пароль Wi-Fi').fill(KEY);
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await expect(box.locator('[data-slot=action-note]')).toContainText('«Дом»');
  await expect(box.locator('[data-slot=action-note]')).toContainText('Wi-Fi сменён');
  await expect(box.getByLabel('Пароль Wi-Fi')).toHaveValue('');
  expect(await router.lastBg()).toEqual({ method: 'set_wifi', args: { ssid: 'Дом', key: KEY } });
  await expect(box.locator('summary')).toContainText('Дом');
});

test('Wi-Fi: короткий пароль и пустое имя не уходят на роутер', async ({ page, panel, router }) => {
  await panel.open({}, 'settings');
  const box = await openWifi(page);
  await box.getByLabel('Пароль Wi-Fi').fill('short');
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await expect(box.getByText('от 8 до 63 символов', { exact: false })).toBeVisible();
  await box.getByLabel('Имя сети').fill('  ');
  await box.getByLabel('Пароль Wi-Fi').fill('password123');
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await expect(box.getByText('от 1 до 32 символов', { exact: false })).toBeVisible();
  expect(await router.calls()).not.toContain('set_wifi');
});

test('Wi-Fi: отказ роутера и сбой шага называются, введённое не пропадает', async ({ page, panel, router }) => {
  await panel.open({ fail: { set_wifi: 'операция уже выполняется' } }, 'settings');
  const box = await openWifi(page);
  await box.getByLabel('Пароль Wi-Fi').fill('password123');
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await expect(box.getByText('операция уже выполняется')).toBeVisible();
  await router.set({ fail: {}, bgResult: 'fail' });
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await expect(box.getByText('Wi-Fi не сменился', { exact: false })).toBeVisible();
  await expect(box.getByLabel('Пароль Wi-Fi')).toHaveValue('password123');
});

test('Wi-Fi: связь пропала вместе со старой сетью, инструкция остаётся на экране', async ({ page, panel, router }) => {
  await panel.open({ bgPolls: 99 }, 'settings');
  const box = await openWifi(page);
  await box.getByLabel('Имя сети').fill('Дом');
  await box.getByLabel('Пароль Wi-Fi').fill('password123');
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await expect(box.locator('[data-slot=action-note]')).toContainText('Подключитесь к сети «Дом»');
  await page.route('**/ubus', (route) => route.abort());
  await expect(page.getByText('Нет связи с роутером', { exact: false })).toBeVisible({ timeout: 20000 });
  await expect(box.locator('[data-slot=action-note]')).toContainText('Подключитесь к сети «Дом»');
  await page.unroute('**/ubus');
  await router.set({ bgPolls: 1 });
  await expect(box.locator('[data-slot=action-note]')).toContainText('Wi-Fi сменён');
});

test('без входа: после пароля смена Wi-Fi продолжается сама', async ({ page, panel, router }) => {
  await panel.open({ adminLocked: true }, 'settings');
  const box = await openWifi(page);
  await box.getByLabel('Пароль Wi-Fi').fill('password123');
  await box.getByRole('button', { name: 'Сменить Wi-Fi' }).click();
  await panel.login();
  await expect(box.locator('[data-slot=action-note]')).toContainText('Wi-Fi сменён');
  expect((await router.lastBg()).method).toBe('set_wifi');
});

test('роутер без Wi-Fi: меняется только пароль роутера', async ({ page, panel }) => {
  await panel.open({ wireless: false }, 'settings');
  await expect(section(page, 'Пароль роутера')).toBeVisible();
  await expect(section(page, 'Имя и пароль Wi-Fi')).toHaveCount(0);
});

test('пароль роутера: опечатка и короткий пароль остановлены, верный сохранён и стёрт с экрана', async ({ page, panel, router }) => {
  await panel.open({}, 'settings');
  const box = await openPassword(page);
  await fillPassword(box, 'short');
  await expect(box.getByText('минимум 8 символов', { exact: false })).toBeVisible();
  await fillPassword(box, 'password123', 'password124');
  await expect(box.getByText('не совпадают', { exact: false })).toBeVisible();
  expect(await router.calls()).not.toContain('set_root_password');
  await fillPassword(box, 'password123');
  await expect(box.locator('[data-slot=action-note]')).toContainText('Пароль сменён');
  await expect(box.getByLabel('Новый пароль')).toHaveValue('');
  expect((await router.calls()).filter((c) => c === 'set_root_password')).toHaveLength(1);
});

test('пароль роутера: отказ показан, без входа просит прежний пароль', async ({ page, panel, router }) => {
  await panel.open({ adminLocked: true, fail: { set_root_password: 'роутер не принял пароль, прежний действует' } }, 'settings');
  const box = await openPassword(page);
  await fillPassword(box, 'password123');
  await expect(box.getByText('прежний действует')).toBeVisible();
  await router.set({ fail: {} });
  await box.getByRole('button', { name: 'Сменить пароль' }).click();
  await panel.login();
  await expect(box.locator('[data-slot=action-note]')).toContainText('Пароль сменён');
});
