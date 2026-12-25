import { test, expect, AWG_CONF, VLESS_LINK } from './fixtures.js';

const list = (page) => page.locator('[data-slot=profiles]');
const row = (page, name) => list(page).getByRole('listitem').filter({ hasText: name });

test('подключить другой: статус, флаг и плитка на главной обновляются', async ({ page, panel, router }) => {
  await panel.open({}, 'server');
  await expect(row(page, 'Германия').getByText('Подключён', { exact: true })).toBeVisible();
  await expect(row(page, 'Германия').getByRole('button', { name: 'Удалить' })).toHaveCount(0);
  await row(page, 'Нидерланды').getByRole('button', { name: 'Подключить' }).click();
  await expect(page.getByText('Подключён «Нидерланды» — трафик идёт через него.')).toBeVisible({ timeout: 15_000 });
  await expect(row(page, 'Нидерланды').getByText('Подключён', { exact: true })).toBeVisible();
  await page.getByRole('link', { name: 'Назад' }).click();
  await expect(page.getByRole('link', { name: /^Сервер/ })).toContainText('Нидерланды');
  expect((await router.state()).profiles.active).toBe('p2');
});

test('сервер не ответил: прежний возвращён, и это сказано прямо', async ({ page, panel }) => {
  await panel.open({ bgResult: 'fail' }, 'server');
  await row(page, 'Нидерланды').getByRole('button', { name: 'Подключить' }).click();
  await expect(page.getByText('Сервер «Нидерланды» не ответил — прежний подключён обратно', { exact: false })).toBeVisible({ timeout: 15_000 });
  await expect(row(page, 'Германия').getByText('Подключён', { exact: true })).toBeVisible();
});

test('сервер подключён, но молчит: список не говорит «Подключён»', async ({ page, panel }) => {
  await panel.open({ vpnDown: true }, 'server');
  await expect(row(page, 'Германия')).toContainText('Не отвечает');
  await expect(row(page, 'Германия').getByText('Подключён', { exact: true })).toHaveCount(0);
});

test('добавить, поднять приоритет, включить автосмену', async ({ page, panel }) => {
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Название').fill('Финляндия');
  await page.getByLabel('Конфиг, ссылка или подписка').fill(AWG_CONF);
  await page.getByRole('button', { name: 'Сохранить сервер' }).click();
  await expect(page.getByText('Сервер «Финляндия» сохранён.')).toBeVisible();
  const items = list(page).getByRole('listitem');
  await expect(items).toHaveCount(3);
  await items.nth(2).getByRole('button', { name: 'Выше по приоритету' }).click();
  await expect(items.nth(1)).toContainText('Финляндия');
  const auto = page.getByRole('checkbox', { name: /Переключаться самому/ });
  await auto.check();
  await expect(page.getByText('Автосмена включена.')).toBeVisible();
  await expect(auto).toBeChecked();
});

test('добавление не того файла отбивается до отправки на роутер', async ({ page, panel, router }) => {
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Название').fill('Тест');
  await page.getByLabel('Конфиг, ссылка или подписка').fill('PrivateKey = x');
  await page.getByRole('button', { name: 'Сохранить сервер' }).click();
  await expect(page.getByText('не конфиг AmneziaWG', { exact: false }).first()).toBeVisible();
  expect(await router.calls()).not.toContain('add_profile');
});

test('повтор названия: отказ движка показан, форма не закрыта', async ({ page, panel }) => {
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Название').fill('Германия');
  await page.getByLabel('Конфиг, ссылка или подписка').fill(AWG_CONF);
  await page.getByRole('button', { name: 'Сохранить сервер' }).click();
  await expect(page.getByText('уже есть', { exact: false })).toBeVisible();
  await expect(page.getByLabel('Название')).toHaveValue('Германия');
});

test('переименование и удаление с подтверждением', async ({ page, panel, router }) => {
  await panel.open({}, 'server');
  await row(page, 'Нидерланды').getByRole('button', { name: 'Изменить' }).click();
  await page.getByLabel('Название').fill('Швеция');
  await page.getByRole('button', { name: 'Сохранить', exact: true }).click();
  await expect(row(page, 'Швеция')).toBeVisible();
  page.once('dialog', (d) => d.dismiss());
  await row(page, 'Швеция').getByRole('button', { name: 'Удалить' }).click();
  expect((await router.state()).profiles.profiles).toHaveLength(2);
  page.once('dialog', (d) => d.accept());
  await row(page, 'Швеция').getByRole('button', { name: 'Удалить' }).click();
  await expect(list(page).getByRole('listitem')).toHaveCount(1);
});

test('автосмена: отказ сохранить возвращает переключатель', async ({ page, panel }) => {
  await panel.open({ failoverFails: true }, 'server');
  const auto = page.getByRole('checkbox', { name: /Переключаться самому/ });
  await auto.click();
  await expect(page.getByText('не удалось сохранить')).toBeVisible();
  await expect(auto).not.toBeChecked();
});

test('без входа: серверы скрыты, после пароля появляются', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'server');
  await expect(list(page)).toHaveCount(0);
  await page.locator('[data-slot=login-gate]').getByRole('button', { name: 'Войти' }).click();
  await panel.login();
  await expect(row(page, 'Германия')).toBeVisible();
});

for (const [result, text] of [['ok', 'Новый сервер применён'], ['fail', 'прежний возвращён автоматически']]) {
  test(`замена конфига вручную: ${result}`, async ({ page, panel, router }) => {
    await panel.open({ bgResult: result }, 'server');
    await page.locator('#tunnel-group > summary').click();
    await page.getByLabel('VPN-конфиг (AmneziaWG, файл .conf)').fill(AWG_CONF);
    await page.getByRole('button', { name: 'Заменить конфиг' }).click();
    await expect(page.getByText(text, { exact: false })).toBeVisible({ timeout: 15_000 });
    const bg = await router.lastBg();
    expect(bg.method).toBe('replace_conf');
    expect(bg.args.conf).toContain('[Interface]');
  });
}

test('связь потеряна во время замены: панель не висит, кнопки оживают', async ({ page, panel, router }) => {
  await page.clock.install();
  await panel.open({ bgPolls: 1000 }, 'server');
  await page.locator('#tunnel-group > summary').click();
  await page.getByLabel('VPN-конфиг (AmneziaWG, файл .conf)').fill(AWG_CONF);
  await page.getByRole('button', { name: 'Заменить конфиг' }).click();
  await expect(page.getByText('Применяю новый конфиг', { exact: false })).toBeVisible();
  await router.set({ offline: true });
  await expect(async () => {
    await page.clock.runFor(2_000);
    await expect(page.getByText('потеряла связь с роутером', { exact: false })).toBeVisible({ timeout: 100 });
  }).toPass({ timeout: 15_000 });
});

for (const [protocol, name] of [['reality', 'VLESS+Reality'], ['hysteria2', 'Hysteria2']]) {
  test(`legacy ${name}: назван своим именем, путь только на AmneziaWG`, async ({ page, panel }) => {
    await panel.open({ protocol });
    await expect(page.locator('[data-slot=hero]')).toContainText('Туннель поднят');
    await page.getByRole('link', { name: /Перейти на AmneziaWG/ }).click();
    await expect(page.getByRole('heading', { name: `${name} больше не поддерживается` })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Заменить конфиг' })).toHaveCount(0);
    await expect(page.getByRole('radio')).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Переключиться на AmneziaWG' })).toBeVisible();
  });
}

for (const [result, text] of [['ok', 'Переключено на AmneziaWG'], ['fail', 'прежний туннель (VLESS+Reality) возвращён автоматически']]) {
  test(`legacy Reality → AmneziaWG: ${result}`, async ({ page, panel, router }) => {
    await panel.open({ protocol: 'reality', bgResult: result }, 'server');
    await page.getByLabel('VPN-конфиг (AmneziaWG, файл .conf)').fill(AWG_CONF);
    await page.getByRole('button', { name: 'Переключиться на AmneziaWG' }).click();
    await expect(page.getByText(text, { exact: false })).toBeVisible({ timeout: 15_000 });
    expect((await router.lastBg()).method).toBe('switch_to_awg');
    await expect(page.getByRole('heading', { name: 'VLESS+Reality больше не поддерживается' })).toHaveCount(result === 'ok' ? 0 : 1);
  });
}

const MIXED = { profiles: { active: 'p1', profiles: [
  { id: 'p1', name: 'Германия', protocol: 'awg' }, { id: 'p2', name: 'Нидерланды', protocol: 'vless' }] } };

test('в списке видно, каким протоколом работает каждый сервер', async ({ page, panel }) => {
  await panel.open(MIXED, 'server');
  await expect(row(page, 'Германия')).toContainText('AmneziaWG');
  await expect(row(page, 'Нидерланды')).toContainText('VLESS');
});

test('VLESS: ссылка добавляется в то же поле, что и .conf', async ({ page, panel, router }) => {
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Название').fill('Финляндия');
  await page.getByLabel('Конфиг, ссылка или подписка').fill('trojan://p@h.example:443');
  await page.getByRole('button', { name: 'Сохранить сервер' }).click();
  await expect(page.getByText('Нужна ссылка одного сервера', { exact: false }).first()).toBeVisible();
  expect(await router.calls()).not.toContain('add_profile');
  await page.getByLabel('Конфиг, ссылка или подписка').fill(VLESS_LINK);
  await expect(page.getByText('похоже на конфиг VLESS', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: 'Сохранить сервер' }).click();
  await expect(row(page, 'Финляндия')).toContainText('VLESS');
});

test('AmneziaWG → VLESS: предупреждает о времени, после смены подключён другой протокол', async ({ page, panel, router }) => {
  await panel.open({ ...MIXED, bgPolls: 3 }, 'server');
  await row(page, 'Нидерланды').getByRole('button', { name: 'Подключить' }).click();
  await expect(row(page, 'Нидерланды')).toContainText('Меняю протокол');
  await expect(page.getByText('Подключён «Нидерланды» — трафик идёт через него.')).toBeVisible({ timeout: 15_000 });
  await expect(row(page, 'Нидерланды')).toContainText('Подключён');
  expect((await router.state()).protocol).toBe('vless');
});

for (const [reason, text] of [['component:space', 'на роутере мало места'], ['component:ram', 'мало оперативной памяти'],
  ['component:download', 'Не удалось скачать компонент'], ['health:tunnel:fetch', 'не ответил — прежний подключён обратно']]) {
  test(`AmneziaWG → VLESS не удалось (${reason}): причина названа, прежний работает`, async ({ page, panel }) => {
    await panel.open({ ...MIXED, bgResult: 'fail', bgReason: reason }, 'server');
    await row(page, 'Нидерланды').getByRole('button', { name: 'Подключить' }).click();
    await expect(page.getByText(text, { exact: false })).toBeVisible({ timeout: 15_000 });
    await expect(row(page, 'Германия')).toContainText('Подключён');
  });
}

test('роутер на VLESS: замена ссылки без кнопки файла, главная зелёная', async ({ page, panel, router }) => {
  await panel.open({ protocol: 'vless', profiles: { ...MIXED.profiles, active: 'p2' } });
  await expect(page.locator('[data-slot=hero]')).toContainText('Всё работает');
  await page.getByRole('link', { name: /^Сервер/ }).click();
  await page.locator('#tunnel-group > summary').click();
  await expect(page.getByRole('button', { name: 'Загрузить .conf' })).toHaveCount(0);
  await page.getByLabel('Ссылка VLESS').fill('https://sub.example.com/x');
  await expect(page.getByText('Это подписка', { exact: false }).first()).toBeVisible();
  await page.getByLabel('Ссылка VLESS').fill(VLESS_LINK);
  await page.getByRole('button', { name: 'Заменить конфиг' }).click();
  await expect(page.getByText('Новый сервер применён (VLESS)', { exact: false })).toBeVisible({ timeout: 15_000 });
  expect((await router.lastBg()).args.conf).toBe(VLESS_LINK);
});

test('ушли с экрана во время переключения: итог показан, главная обновлена', async ({ page, panel }) => {
  await panel.open({ bgPolls: 3 }, 'server');
  await row(page, 'Нидерланды').getByRole('button', { name: 'Подключить' }).click();
  await expect(row(page, 'Нидерланды')).toContainText('Проверяю');
  await page.getByRole('link', { name: 'Назад' }).click();
  await expect(page.getByRole('link', { name: /^Сервер/ })).toContainText('Нидерланды', { timeout: 15_000 });
  await page.getByRole('link', { name: /^Сервер/ }).click();
  await expect(page.getByText('Подключён «Нидерланды» — трафик идёт через него.')).toBeVisible();
});

test('недописанная форма сервера переживает уход с экрана', async ({ page, panel }) => {
  await panel.open({}, 'server');
  await page.getByRole('button', { name: 'Добавить сервер' }).click();
  await page.getByLabel('Название').fill('Черновик');
  await page.getByRole('link', { name: 'Назад' }).click();
  await page.getByRole('link', { name: /^Сервер/ }).click();
  await expect(page.getByLabel('Название')).toHaveValue('Черновик');
});

test('роутер сам сменил сервер: главная узнаёт об этом без перезагрузки', async ({ page, panel, router }) => {
  await page.clock.install();
  await panel.open();
  await expect(page.getByRole('link', { name: /^Сервер/ })).toContainText('Германия');
  const { profiles } = await router.state();
  await router.set({ profiles: { ...profiles, active: 'p2' } });
  await page.clock.runFor(16_000);
  await expect(page.getByRole('link', { name: /^Сервер/ })).toContainText('Нидерланды');
});

test('сессия истекла при правке: после входа сохраняются и название, и конфиг', async ({ page, panel, router }) => {
  await panel.open({}, 'server');
  await row(page, 'Нидерланды').getByRole('button', { name: 'Изменить' }).click();
  await page.getByLabel('Название').fill('Голландия');
  await page.getByLabel(/^Новый конфиг/).fill(AWG_CONF);
  await router.set({ adminLocked: true, sessionDead: true });
  await page.getByRole('button', { name: 'Сохранить' }).click();
  await expect(page.getByRole('dialog')).toBeVisible();
  await router.set({ sessionDead: false });
  await panel.login();
  await expect(row(page, 'Голландия')).toBeVisible();
  await expect.poll(async () => (await router.calls()).filter((c) => c === 'update_profile_conf').length).toBe(1);
  await expect(page.getByRole('button', { name: 'Сохранить' })).toHaveCount(0);
});
