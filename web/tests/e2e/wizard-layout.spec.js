import { test, expect, AWG_CONF } from './fixtures.js';

const layout = (page) => page.evaluate(() => {
  const spills = (el) => {
    const box = el.closest('[data-slot=item], [data-slot=card], [data-slot=alert]');
    const right = box ? box.getBoundingClientRect().right : innerWidth;
    return el.getBoundingClientRect().right > Math.min(right, innerWidth) + 1;
  };
  const seen = [...document.querySelectorAll('button, a, input, select, textarea, p, h1, h2, h3')]
    .filter((el) => !el.closest('.sr-only') && el.getBoundingClientRect().width > 0);
  return {
    spills: seen.filter(spills).map((el) => el.textContent.trim().slice(0, 40) || el.tagName),
    small: [...document.querySelectorAll('button[data-slot=button], a[data-slot=button]')]
      .filter((el) => el.getBoundingClientRect().height > 0 && el.getBoundingClientRect().height < 40)
      .map((el) => el.textContent.trim()),
    overflow: document.documentElement.scrollWidth - innerWidth,
  };
});
const CLEAN = { spills: [], small: [], overflow: 0 };

for (const colorScheme of ['light', 'dark']) {
  for (const width of [320, 390, 1100]) {
    test(`вёрстка мастера ${colorScheme} ${width}px: ни один экран не вылезает за карточку`, async ({ page }) => {
      await page.setViewportSize({ width, height: 780 });
      await page.emulateMedia({ colorScheme, reducedMotion: 'reduce' });
      await page.goto('/cheburnet/?token=TESTTOKEN');
      await expect(page.getByText('все 6 проверок пройдены')).toBeVisible();
      expect.soft(await layout(page), 'проверка').toEqual(CLEAN);

      await page.getByRole('button', { name: 'Продолжить' }).click();
      await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
      await page.getByRole('button', { name: 'Далее' }).click();
      expect.soft(await layout(page), 'настройка с ошибкой').toEqual(CLEAN);
      await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
      await page.getByLabel('Повторите пароль').fill('secret-pass-1');
      await page.getByLabel('Имя сети (SSID)').fill('W'.repeat(32));
      await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
      await page.getByText('все сайты .ru', { exact: false }).click();
      await page.getByLabel('Сайты напрямую').fill(`.org\n${'long-name-'.repeat(5)}x.example.com`);
      expect.soft(await layout(page), 'настройка').toEqual(CLEAN);

      await page.getByRole('button', { name: 'Далее' }).click();
      await expect(page.getByText('Шаг 3 из 4')).toBeVisible();
      expect.soft(await layout(page), 'подтверждение').toEqual(CLEAN);

      await page.getByRole('button', { name: 'Установить' }).click();
      await expect(page.getByText('Шаг 4 из 4')).toBeVisible();
      expect.soft(await layout(page), 'установка').toEqual(CLEAN);
      await expect(page.getByText('Готово! Роутер настроен')).toBeVisible({ timeout: 15_000 });
      expect.soft(await layout(page), 'успех').toEqual(CLEAN);
    });
  }
}
