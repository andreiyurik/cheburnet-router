import { test, expect, serveNewAddress } from './fixtures.js';

const block = (page) => page.locator('[data-slot=lan-address]');
const change = (page) => block(page).getByRole('button', { name: 'Сменить адрес' });
const other = (page) => block(page).getByRole('button', { name: 'Выбрать другой адрес' });
const address = (page) => block(page).getByLabel('Новый адрес');

test('панель: нынешний адрес виден, предложенный применяется, страница переезжает сама', async ({ page, panel, router }) => {
  await serveNewAddress(page, '192.168.2.1');
  await panel.open({}, 'internet');
  await expect(block(page)).toContainText('Сейчас 192.168.1.1');
  await expect(address(page)).toHaveCount(0);
  await other(page).click();
  await expect(address(page)).toHaveValue('192.168.2.1');
  await change(page).click();
  await expect(block(page)).toContainText('Роутер переезжает на 192.168.2.1');
  await expect(block(page).getByRole('link')).toHaveAttribute('href', 'http://192.168.2.1/cheburnet/');
  expect(await router.lastBg()).toEqual({ method: 'set_lan_ip', args: { ip: '192.168.2.1' } });
  await page.waitForURL('http://192.168.2.1/cheburnet/', { timeout: 15_000 });
});

test('панель: свой адрес, отказ роутера показан у поля и ввод не пропал', async ({ page, panel, router }) => {
  await panel.open({}, 'internet');
  await other(page).click();
  await address(page).fill('10.0.0.1');
  await change(page).click();
  await expect(block(page)).toContainText('вида 192.168.X.Y');
  await expect(address(page)).toHaveValue('10.0.0.1');
  await address(page).fill(' 192.168.77.1 ');
  await change(page).click();
  await expect(block(page)).toContainText('переезжает на 192.168.77.1');
  expect((await router.lastBg()).args.ip).toBe('192.168.77.1');
});

test('панель без входа: после пароля адрес меняется без повторного нажатия', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'internet');
  await other(page).click();
  await change(page).click();
  await panel.login();
  await expect(block(page)).toContainText('переезжает на 192.168.2.1');
});

test('панель: связь пропала при переезде — подсказка и ссылка остаются на экране', async ({ page, panel, router }) => {
  await page.clock.install();
  await panel.open({}, 'internet');
  await other(page).click();
  await change(page).click();
  await expect(block(page)).toContainText('Страница откроется сама');
  await router.set({ offline: true });
  await page.clock.runFor(130_000);
  await expect(block(page)).toContainText('Сама страница не открылась');
  await expect(block(page).getByRole('link', { name: 'http://192.168.2.1/cheburnet/' })).toBeVisible();
});

test('мастер: адреса совпали — смена предложена сразу, код из ссылки едет на новый адрес', async ({ page, router }) => {
  await router.set({ lan: { ip: '192.168.1.1', wan: '192.168.1.50/24', conflict: true } });
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await expect(block(page)).toContainText('Адреса совпали');
  await expect(address(page)).toHaveValue('192.168.2.1');
  await change(page).click();
  await expect(block(page).getByRole('link')).toHaveAttribute('href', 'http://192.168.2.1/cheburnet/?token=TESTTOKEN');
  expect(await router.lastBg()).toEqual({ method: 'apply_lan_ip', args: { ip: '192.168.2.1', token: 'TESTTOKEN' } });
});

test('мастер: без кода кнопка закрыта, неверный код отбит', async ({ page }) => {
  await page.goto('/cheburnet/');
  await other(page).click();
  await expect(change(page)).toBeDisabled();
  await block(page).getByLabel('Код установки').fill('WRONG');
  await change(page).click();
  await expect(block(page)).toContainText('неверный install-токен');
});

test('мастер: кабель вставили позже — «Перепроверить» находит совпадение адресов', async ({ page, router }) => {
  await router.set({ uplink: { active: null, can_wifi: true, wifi: null } });
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await expect(block(page)).toContainText('Сейчас 192.168.1.1');
  await router.set({ uplink: { active: 'cable', can_wifi: true, wifi: null }, lan: { ip: '192.168.1.1', wan: '192.168.1.50/24', conflict: true } });
  await page.getByRole('button', { name: 'Перепроверить' }).click();
  await expect(block(page)).toContainText('Адреса совпали');
  await expect(change(page)).toBeEnabled();
});
