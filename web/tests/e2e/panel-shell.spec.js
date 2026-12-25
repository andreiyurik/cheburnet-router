import { test, expect } from './fixtures.js';

const VIEWS = {
  '': 'Состояние', sites: 'Сайты напрямую', server: 'Сервер', filter: 'Фильтр', settings: 'Настройки', help: 'Помощь',
};

test('плитки ведут на экраны, «Назад» браузера и страницы возвращает на главную', async ({ page, panel }) => {
  await panel.open();
  for (const [tile, title] of [[/^Сервер/, 'Сервер'], [/^Напрямую/, 'Сайты напрямую'], [/^Фильтр/, 'Фильтр']]) {
    await page.getByRole('link', { name: tile }).click();
    await expect(page.getByRole('heading', { name: title, exact: true })).toBeVisible();
    await page.goBack();
    await expect(page.locator('[data-slot=hero]')).toBeVisible();
    await page.getByRole('link', { name: tile }).click();
    await page.getByRole('link', { name: 'Назад' }).click();
    await expect(page.locator('[data-slot=hero]')).toBeVisible();
  }
});

test('нижнее меню отмечает текущий раздел, экран переживает перезагрузку', async ({ page, panel }) => {
  await panel.open();
  const nav = page.getByRole('navigation', { name: 'Разделы' });
  await expect(nav.getByRole('link', { name: 'Главная' })).toHaveAttribute('aria-current', 'page');
  await nav.getByRole('link', { name: 'Помощь' }).click();
  await expect(nav.getByRole('link', { name: 'Помощь' })).toHaveAttribute('aria-current', 'page');
  await page.reload();
  await expect(page.getByRole('heading', { name: 'Помощь', exact: true })).toBeVisible();
});

test('неизвестный адрес экрана открывает главную', async ({ page, panel }) => {
  await panel.open({}, 'nope');
  await expect(page.locator('[data-slot=hero]')).toBeVisible();
});

const LAYOUT_STATES = { 'работает': {}, 'VPN упал': { vpnDown: true }, 'без защиты': { paused: true, forced: ['ram'] } };
const LONG = ['ru', 'xn--p1ai', 'very-long-name-of-the-site-without-any-spaces.example.com'];
test('вёрстка 320px с широким системным шрифтом: ни один экран не шире телефона', async ({ page, panel }) => {
  await page.setViewportSize({ width: 320, height: 780 });
  await panel.open({ domains: LONG });
  await page.addStyleTag({ content: '* { letter-spacing: 2px !important }' });
  for (const [view, title] of Object.entries(VIEWS)) {
    await page.evaluate((v) => { location.hash = v; }, view);
    await expect(page.getByRole('heading', { name: title, exact: true })).toBeAttached();
    await expect(page.getByText('Загружаю')).toHaveCount(0);
    expect.soft(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth), view || 'home').toBe(0);
  }
});

for (const theme of ['light', 'dark']) {
  for (const width of [320, 390, 1100]) {
    for (const [name, state] of Object.entries(LAYOUT_STATES)) {
      test(`вёрстка ${theme} ${width}px, ${name}: ничего не вылезает, цели нажатия не мельче 40px`, async ({ page, panel }) => {
        await page.setViewportSize({ width, height: 780 });
        await page.emulateMedia({ colorScheme: theme, reducedMotion: 'reduce' });
        await panel.open({ domains: LONG, ...state });
        for (const [view, title] of Object.entries(VIEWS)) {
          await page.evaluate((v) => { location.hash = v; }, view);
          await expect(page.getByRole('heading', { name: title, exact: true })).toBeAttached();
          await expect(page.getByRole('heading', { level: 2 })).toHaveCount(1);
          if (view === 'server') await expect(page.locator('[data-slot=profiles]')).toBeVisible();
          if (view === 'settings') await expect(page.getByText('Пароль роутера', { exact: true })).toBeVisible();
          await expect(page.getByText('Загружаю')).toHaveCount(0);
          const report = await page.evaluate(() => {
            const small = [...document.querySelectorAll('[data-slot=panel] button, [data-slot=panel] a[data-slot=button], nav a')]
              .map((el) => [el.textContent.trim() || el.ariaLabel, el.getBoundingClientRect()])
              .filter(([, r]) => r.width > 0 && (r.height < 40 || r.width < 40)).map(([n]) => n);
            const wide = [...document.querySelectorAll('[data-slot=panel] *')]
              .filter((el) => !el.closest('svg') && !el.closest('.sr-only') && el.getBoundingClientRect().right > innerWidth + 1)
              .map((el) => el.outerHTML.slice(0, 80));
            return { small, wide, overflow: document.documentElement.scrollWidth - innerWidth };
          });
          expect.soft(report, view || 'home').toEqual({ small: [], wide: [], overflow: 0 });
        }
      });
    }
  }
}

test('с клавиатуры: Tab доходит до переключателя режима, Enter переключает', async ({ page, panel, router }) => {
  await panel.open();
  const travel = page.getByRole('button', { name: 'В поездке' });
  for (let i = 0; i < 12 && !(await travel.evaluate((el) => el === document.activeElement)); i++) await page.keyboard.press('Tab');
  await expect(travel).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(travel).toHaveAttribute('aria-pressed', 'true');
  expect((await router.state()).mode).toBe('travel');
});

test('отключённая анимация: поезд и машинка стоят', async ({ page, panel }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await panel.open();
  const running = await page.evaluate(() => document.getAnimations().filter((a) => a.playState === 'running').length);
  expect(running).toBe(0);
});

test('панель не ходит в интернет', async ({ page, panel, baseURL }) => {
  const outside = [];
  page.on('request', (r) => { if (!r.url().startsWith(baseURL) && !/^(data|blob):/.test(r.url())) outside.push(r.url()); });
  for (const view of Object.keys(VIEWS)) await panel.open({}, view);
  expect(outside).toEqual([]);
});

test('имя сервера с разметкой показывается текстом', async ({ page, panel }) => {
  await panel.open({ profiles: { profiles: [{ id: 'p1', name: '<img src=x onerror=alert(1)>' }] } }, 'server');
  await expect(page.locator('[data-slot=profiles]')).toContainText('<img src=x');
  await expect(page.locator('[data-slot=profiles] img')).toHaveCount(0);
});

test('роутер перезагрузился: вкладка со старым входом открывает панель, а не мастер', async ({ page, panel, router }) => {
  await panel.open({ sessionDead: true, adminLocked: true });
  await page.evaluate(() => sessionStorage.setItem('cheburnet_session', 'deadbeef'.repeat(4)));
  await page.reload();
  await expect(page.locator('[data-slot=panel]')).toBeVisible();
  await expect(page.getByText('Access denied', { exact: false })).toHaveCount(0);
  await page.goto('/cheburnet/#settings');
  await expect(page.locator('[data-slot=login-gate]')).toBeVisible();
  await expect(page.getByText('Вход выполнен')).toHaveCount(0);
  await router.set({ sessionDead: false });
});

test('роутер перезагрузился при открытой панели: панель сама просит войти заново', async ({ page, panel, router }) => {
  await panel.open({ adminLocked: true });
  await page.goto('/cheburnet/#settings');
  await page.locator('[data-slot=login-gate]').getByRole('button').click();
  await panel.login();
  await expect(page.getByText('Вход выполнен')).toBeVisible();
  await router.set({ sessionDead: true });
  await expect(page.locator('[data-slot=login-gate]')).toBeVisible({ timeout: 20000 });
  await expect(page.getByText('Нет связи с роутером', { exact: false })).toHaveCount(0);
});
