import { test, expect } from './fixtures.js';

const input = (page) => page.getByLabel('Какой сайт пустить напрямую?');
const answer = (page) => page.locator('[data-slot=answer]');
const sites = (page) => page.locator('[data-slot=sites]');
const zone = (page, name) => page.getByRole('button', { name, exact: true });
const domains = async (router) => (await router.state()).domains;

const ZONE_INPUT = [['.kz', 'kz', '.kz'], ['kz', 'kz', '.kz'], ['*.KZ', 'kz', '.kz'], ['рф', 'xn--p1ai', '.рф'], ['.рф', 'xn--p1ai', '.рф']];
for (const [typed, stored, shown] of ZONE_INPUT) {
  test(`зона: ввод «${typed}» пускает напрямую ${shown}`, async ({ page, panel, router }) => {
    await panel.open({}, 'sites');
    await input(page).fill(typed);
    await expect(answer(page)).toContainText(`кончаются на ${shown}`);
    await page.getByRole('button', { name: `Пустить всю зону ${shown}` }).click();
    await expect(zone(page, shown)).toHaveAttribute('aria-pressed', 'true');
    await expect(input(page)).toHaveValue('');
    expect(await domains(router)).toEqual(['example.com', stored]);
  });
}

const SITE_INPUT = [
  ['https://www.shop.example/cart?id=1', 'shop.example', 'shop.example'],
  ['  Shop.Example. ', 'shop.example', 'shop.example'],
  ['магазин.рф', 'xn--80aairftm.xn--p1ai', 'магазин.рф'],
];
for (const [typed, stored, shown] of SITE_INPUT) {
  test(`сайт: ввод «${typed.trim()}» добавляет ${shown}`, async ({ page, panel, router }) => {
    await panel.open({}, 'sites');
    await input(page).fill(typed);
    await input(page).press('Enter');
    await expect(sites(page).getByRole('listitem').filter({ hasText: shown })).toHaveCount(1);
    expect(await domains(router)).toEqual(['example.com', stored]);
  });
}

for (const typed of ['!!!', '192.168.1.1', 'два слова', '-x.example']) {
  test(`негодный ввод «${typed}»: объяснение, кнопки нет, Enter ничего не отправляет`, async ({ page, panel, router }) => {
    await panel.open({}, 'sites');
    await input(page).fill(typed);
    await expect(answer(page)).toContainText('Не похоже на адрес');
    await expect(answer(page).getByRole('button')).toHaveCount(0);
    await input(page).press('Enter');
    expect(await router.calls()).not.toContain('set_domains');
  });
}

test('проверка сайта объясняет, почему он идёт напрямую', async ({ page, panel }) => {
  await panel.open({ domains: ['ru', 'example.com'] }, 'sites');
  await input(page).fill('shop.ru');
  await expect(answer(page)).toContainText('shop.ru идёт напрямую: включена вся зона .ru');
  await input(page).fill('mail.example.com');
  await expect(answer(page)).toContainText('mail.example.com идёт напрямую: в списке есть example.com');
  await input(page).fill('notexample.com');
  await expect(answer(page)).toContainText('идёт через VPN');
});

test('готовый список загружен: панель не обещает лишнего про чужие записи', async ({ page, panel }) => {
  await panel.open({ imported: 300 }, 'sites');
  await input(page).fill('other.example');
  await expect(answer(page)).toContainText('если его нет в готовом списке');
});

test('огромная зона: предупреждение до добавления', async ({ page, panel }) => {
  await panel.open({}, 'sites');
  await input(page).fill('.com');
  await expect(answer(page)).toContainText('Осторожно');
});

test('зона выключается и включается той же кнопкой, «Вернуть» отменяет', async ({ page, panel, router }) => {
  await panel.open({ domains: ['ru', 'example.com'] }, 'sites');
  await zone(page, '.ru').click();
  await expect(zone(page, '.ru')).toHaveAttribute('aria-pressed', 'false');
  expect(await domains(router)).toEqual(['example.com']);
  await zone(page, '.ru').click();
  await expect(zone(page, '.ru')).toHaveAttribute('aria-pressed', 'true');
  await page.getByRole('button', { name: 'Вернуть' }).click();
  await expect(zone(page, '.ru')).toHaveAttribute('aria-pressed', 'false');
  expect(await domains(router)).toEqual(['example.com']);
});

test('сайт убирается, «Вернуть» возвращает', async ({ page, panel, router }) => {
  await panel.open({ domains: ['example.com', 'example.org'] }, 'sites');
  await page.getByRole('button', { name: 'Убрать example.com' }).click();
  await expect(sites(page).getByRole('listitem')).toHaveCount(1);
  expect(await domains(router)).toEqual(['example.org']);
  await page.getByRole('button', { name: 'Вернуть' }).click();
  await expect(sites(page).getByRole('listitem')).toHaveCount(2);
  expect((await domains(router)).sort()).toEqual(['example.com', 'example.org']);
});

test('убран последний сайт: понятное пустое состояние', async ({ page, panel }) => {
  await panel.open({}, 'sites');
  await page.getByRole('button', { name: 'Убрать example.com' }).click();
  await expect(page.getByText('Отдельных сайтов пока нет', { exact: false })).toBeVisible();
});

test('отказ роутера: список на экране не меняется, ввод не теряется', async ({ page, panel, router }) => {
  await panel.open({ fail: { set_domains: 'список не применился — прежний оставлен' } }, 'sites');
  await input(page).fill('example.org');
  await input(page).press('Enter');
  await expect(page.getByText('прежний оставлен', { exact: false })).toBeVisible();
  await expect(input(page)).toHaveValue('example.org');
  await expect(sites(page).getByRole('listitem')).toHaveCount(1);
  expect(await domains(router)).toEqual(['example.com']);
});

test('список изменили с другого устройства: чужая правка не затирается', async ({ page, panel, router }) => {
  await panel.open({}, 'sites');
  await expect(sites(page).getByRole('listitem')).toHaveCount(1);
  await router.set({ domains: ['example.com', 'phone.example'] });
  await input(page).fill('laptop.example');
  await input(page).press('Enter');
  await expect(sites(page).getByRole('listitem')).toHaveCount(3);
  expect(await domains(router)).toEqual(['example.com', 'phone.example', 'laptop.example']);
});

test('старые записи вида «.ru» на роутере читаются как зона и не двоятся', async ({ page, panel, router }) => {
  await panel.open({ domains: ['.ru', 'RU', 'Example.COM'] }, 'sites');
  await expect(zone(page, '.ru')).toHaveCount(1);
  await input(page).fill('kz');
  await input(page).press('Enter');
  await expect(zone(page, '.kz')).toBeVisible();
  expect(await domains(router)).toEqual(['ru', 'example.com', 'kz']);
});

test('без входа: списка не видно, есть одна понятная кнопка, после входа он появляется', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'sites');
  await expect(input(page)).toHaveCount(0);
  await expect(page.getByText('example.com')).toHaveCount(0);
  await page.locator('[data-slot=login-gate]').getByRole('button', { name: 'Войти' }).click();
  await panel.login();
  await expect(sites(page)).toContainText('example.com');
});

test('сессия протухла посреди правки: после входа добавление доводится до конца', async ({ page, panel, router }) => {
  await panel.open({ adminLocked: true }, 'sites');
  await page.locator('[data-slot=login-gate]').getByRole('button', { name: 'Войти' }).click();
  await panel.login();
  await input(page).fill('example.org');
  await router.set({ sessionDead: true });
  await input(page).press('Enter');
  await expect(page.getByRole('dialog')).toBeVisible();
  await router.set({ sessionDead: false });
  await panel.login();
  await expect(sites(page)).toContainText('example.org');
  expect(await domains(router)).toEqual(['example.com', 'example.org']);
});

test('вход отменили: отложенное действие не выполняется позже само', async ({ page, panel, router }) => {
  await panel.open({ adminLocked: true });
  await page.getByRole('button', { name: 'В поездке' }).click();
  await page.getByRole('dialog').getByRole('button', { name: 'Отмена' }).click();
  await page.goto('/cheburnet/#sites');
  await page.locator('[data-slot=login-gate]').getByRole('button', { name: 'Войти' }).click();
  await panel.login();
  await expect(sites(page)).toBeVisible();
  expect((await router.state()).mode).toBe('home');
});

test('режим «В поездке»: список сохранён, но честно назван неактивным', async ({ page, panel }) => {
  await panel.open({ mode: 'travel' }, 'sites');
  await expect(page.getByText('список сохранён, но не действует', { exact: false })).toBeVisible();
  await input(page).fill('example.com');
  await expect(answer(page)).toContainText('заработает в режиме «Дома»');
});

test('правка списком: годное сохранено, негодное названо', async ({ page, panel, router }) => {
  await panel.open({}, 'sites');
  await page.getByText('Править списком').click();
  await page.getByLabel('Ваш список').fill('.ru\nhttps://example.org/x\nрф, example.org\n!!!');
  await page.getByRole('button', { name: 'Сохранить список' }).click();
  await expect(page.getByText('Не похожи на адреса и пропущены: !!!', { exact: false })).toBeVisible();
  expect(await domains(router)).toEqual(['ru', 'example.org', 'xn--p1ai']);
});

test('большой список: 500 записей добавляются и показываются', async ({ page, panel, router }) => {
  await panel.open({}, 'sites');
  await page.getByText('Править списком').click();
  await page.getByLabel('Ваш список').fill(Array.from({ length: 500 }, (_, i) => `site${i}.example`).join('\n'));
  await page.getByRole('button', { name: 'Сохранить список' }).click();
  await expect(sites(page).getByRole('listitem')).toHaveCount(500);
  expect(await domains(router)).toHaveLength(500);
});

test('готовый список: обновляется и сообщает размер', async ({ page, panel }) => {
  await panel.open({}, 'sites');
  await page.getByRole('button', { name: 'Обновить готовый список' }).click();
  await expect(page.getByText('Готовый список обновлён', { exact: false })).toBeVisible();
});

test('готовый список: сбой загрузки назван', async ({ page, panel }) => {
  await panel.open({ fail: { update_list: 'не удалось обновить список — кэш не тронут' } }, 'sites');
  await page.getByRole('button', { name: 'Обновить готовый список' }).click();
  await expect(page.getByText('кэш не тронут', { exact: false })).toBeVisible();
});

test('список не загрузился: ошибка и повтор, а не вечное ожидание', async ({ page, panel, router }) => {
  await panel.open({ fail: { get_domains: 'сбой чтения' } }, 'sites');
  await expect(page.getByText('сбой чтения', { exact: false })).toBeVisible();
  await router.set({ fail: {} });
  await page.getByRole('button', { name: 'Повторить' }).click();
  await expect(sites(page)).toContainText('example.com');
});

test('править списком: несохранённый текст не стирается, чужие добавления не теряются', async ({ page, panel, router }) => {
  await panel.open({ domains: ['ru', 'example.com', 'old.example'] }, 'sites');
  await page.getByText('Править списком').click();
  await page.getByLabel('Ваш список').fill('.ru\nexample.com\nmine.example');
  await zone(page, '.ru').click();
  await expect(zone(page, '.ru')).toHaveAttribute('aria-pressed', 'false');
  await expect(page.getByLabel('Ваш список')).toHaveValue('.ru\nexample.com\nmine.example');
  await router.set({ domains: ['example.com', 'old.example', 'phone.example'] });
  await page.getByRole('button', { name: 'Сохранить список' }).click();
  await expect(page.getByText('Список сохранён', { exact: false })).toBeVisible();
  expect(await domains(router)).toEqual(['example.com', 'mine.example', 'phone.example']);
  await expect(page.getByLabel('Ваш список')).toHaveValue('example.com\nmine.example\nphone.example');
});
