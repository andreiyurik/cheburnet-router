import { test, expect } from './fixtures.js';

const WAIT = { timeout: 15_000 };
const SERVERS = [
  { id: 'p1', name: 'Дом', protocol: 'awg', used: 5 }, { id: 'p2', name: 'Польша', protocol: 'vless', used: 0 },
  { id: 'p3', name: 'Германия', protocol: 'vless', used: 9 }];
const BOTH = { profiles: { active: 'p1', profiles: SERVERS } };
const modes = (page) => page.getByRole('group', { name: 'Способ подключения' });
const row = (page, name) => page.locator('[data-slot=profiles] li').filter({ hasText: name });
const openToggle = (page) => page.getByRole('checkbox', { name: /Не отключать интернет/ });

test('одна кнопка меняет AmneziaWG на VLESS: молчащий сервер пропущен, подключён живой', async ({ page, panel, router }) => {
  await panel.open({ ...BOTH, dead: ['p3'] }, 'server');
  await expect(modes(page).getByRole('button', { name: 'AmneziaWG' })).toHaveAttribute('aria-pressed', 'true');
  await modes(page).getByRole('button', { name: 'VLESS' }).click();
  await expect(page.getByText('Подключён «Польша» — трафик идёт через него.')).toBeVisible(WAIT);
  await expect(modes(page).getByRole('button', { name: 'VLESS' })).toHaveAttribute('aria-pressed', 'true');
  expect(await router.lastBg()).toEqual({ method: 'activate_profile', args: { id: 'p2' } });
  await modes(page).getByRole('button', { name: 'AmneziaWG' }).click();
  await expect(row(page, 'Дом')).toContainText('Подключён', WAIT);
});

test('первым пробуем тот, которым пользовались последним', async ({ page, panel, router }) => {
  await panel.open(BOTH, 'server');
  await modes(page).getByRole('button', { name: 'VLESS' }).click();
  await expect(page.getByText('Подключён «Германия»', { exact: false })).toBeVisible(WAIT);
  expect((await router.lastBg()).args.id).toBe('p3');
});

test('все серверы другого способа молчат: ничего не отключаем и говорим об этом', async ({ page, panel, router }) => {
  await panel.open({ ...BOTH, dead: ['p2', 'p3'] }, 'server');
  await modes(page).getByRole('button', { name: 'VLESS' }).click();
  await expect(page.getByText('Ни один сервер VLESS не отвечает. Остаёмся на прежнем.')).toBeVisible();
  expect(await router.calls()).not.toContain('activate_profile');
  await expect(row(page, 'Дом')).toContainText('Подключён');
});

test('кнопки нет, пока сохранён только один способ', async ({ page, panel }) => {
  await panel.open({}, 'server');
  await expect(page.locator('[data-slot=profiles]')).toBeVisible();
  await expect(modes(page)).toHaveCount(0);
});

test('без входа: после пароля переключение продолжается само', async ({ page, panel, request }) => {
  await panel.open(BOTH, 'server');
  await expect(modes(page)).toBeVisible();
  await request.post('/__set', { data: { adminLocked: true, sessionDead: true } });
  await modes(page).getByRole('button', { name: 'VLESS' }).click();
  await request.post('/__set', { data: { sessionDead: false } });
  await panel.login();
  await expect(page.getByText('Подключён «Германия»', { exact: false })).toBeVisible(WAIT);
});

test('интернет без VPN: выключено по умолчанию, включается, отказ возвращает галочку', async ({ page, panel, router }) => {
  await panel.open(BOTH, 'server');
  await expect(openToggle(page)).not.toBeChecked();
  await openToggle(page).check();
  await expect(page.getByText('интернет останется, но без защиты', { exact: false })).toBeVisible();
  await expect(openToggle(page)).toBeChecked();
  await router.set({ failoverFails: true });
  await openToggle(page).click();
  await expect(page.getByText('не удалось записать')).toBeVisible();
  await expect(openToggle(page)).toBeChecked();
});

test('сторож ушёл на запасной: видно, какого сервера ждём', async ({ page, panel }) => {
  await panel.open({ protocol: 'vless', profiles: { active: 'p2', home: 'p1', auto: true, profiles: SERVERS } }, 'server');
  await expect(row(page, 'Дом')).toContainText('вернусь, когда оживёт');
});

test('интернет временно без VPN: главная говорит прямо, защиту можно включить руками', async ({ page, panel }) => {
  await panel.open({ paused: true, pausedAuto: true });
  const hero = page.locator('[data-slot=hero]');
  await expect(hero).toContainText('VPN не отвечает');
  await expect(hero).toContainText('без защиты');
  await expect(hero.getByRole('button', { name: 'Включить защиту' })).toBeVisible();
});

test('автопауза: запрет интернета без VPN сразу возвращает защиту', async ({ page, panel }) => {
  await panel.open({ ...BOTH, paused: true, pausedAuto: true, profiles: { ...BOTH.profiles, open: true } }, 'server');
  await expect(openToggle(page)).toBeChecked();
  await openToggle(page).click();
  await expect(page.getByText('мимо туннеля ничего не уйдёт', { exact: false })).toBeVisible();
  await page.goto('/cheburnet/');
  await expect(page.locator('[data-slot=hero]')).not.toContainText('без защиты');
});

test('защиту выключил человек: «В поездке» не обещает, что всё идёт через VPN', async ({ page, panel }) => {
  await panel.open({ paused: true });
  await page.getByRole('button', { name: 'В поездке' }).click();
  await expect(page.getByText('защита выключена: трафик идёт мимо VPN', { exact: false })).toBeVisible();
  await expect(page.getByText('весь трафик идёт через VPN')).toHaveCount(0);
});

test('автосмена выключена: возврат на прежний сервер не обещан', async ({ page, panel }) => {
  await panel.open({ protocol: 'vless', profiles: { active: 'p2', home: 'p1', auto: false, profiles: SERVERS } }, 'server');
  await expect(page.locator('[data-slot=profiles]')).toBeVisible();
  await expect(page.getByText('вернусь, когда оживёт', { exact: false })).toHaveCount(0);
});

for (const width of [320, 390])
  test(`вёрстка ${width}px: ничего не вылезает`, async ({ page, panel }) => {
    await page.setViewportSize({ width, height: 800 });
    await panel.open(BOTH, 'server');
    await expect(modes(page)).toBeVisible();
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  });
