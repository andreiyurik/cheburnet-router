import { test, expect } from './fixtures.js';

test('фильтр: выбор применяется сразу и виден на главной', async ({ page, panel, router }) => {
  await panel.open({}, 'filter');
  await expect(page.getByRole('radio', { name: /AdGuard DNS/ })).toBeChecked();
  await page.getByRole('radio', { name: /AdGuard Family/ }).click();
  await expect(page.getByText('Фильтр переключён', { exact: false })).toBeVisible();
  await expect(page.getByRole('radio', { name: /AdGuard Family/ })).toBeChecked();
  expect((await router.state()).provider).toBe('adguard-family');
  await page.getByRole('link', { name: 'Назад' }).click();
  await expect(page.getByRole('link', { name: /^Фильтр/ })).toContainText('AdGuard Family');
});

test('фильтр: отказ возвращает прежний выбор', async ({ page, panel }) => {
  await panel.open({ fail: { set_dns_provider: 'провайдер не ответил' } }, 'filter');
  await page.getByRole('radio', { name: /AdGuard Family/ }).click();
  await expect(page.getByText('провайдер не ответил', { exact: false })).toBeVisible();
  await expect(page.getByRole('radio', { name: /AdGuard DNS/ })).toBeChecked();
});

test('фильтр без входа: отмена возвращает прежний выбор, пароль применяет новый', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'filter');
  await page.getByRole('radio', { name: /AdGuard Family/ }).click();
  await page.getByRole('dialog').getByRole('button', { name: 'Отмена' }).click();
  await expect(page.getByRole('radio', { name: /AdGuard DNS/ })).toBeChecked();
  await page.getByRole('radio', { name: /AdGuard Family/ }).click();
  await panel.login();
  await expect(page.getByRole('radio', { name: /AdGuard Family/ })).toBeChecked();
});

test('вход: неверный пароль считает попытки, поле доступно, верный пускает, выход закрывает', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'settings');
  await page.locator('[data-slot=login-gate]').getByRole('button', { name: 'Войти' }).click();
  await expect(page.getByRole('dialog').getByLabel('Пароль')).toBeFocused();
  await panel.login('wrong-pass');
  await expect(page.getByText('Пароль не подошёл (попытка 1)', { exact: false })).toBeVisible();
  await expect(page.getByRole('dialog').getByLabel('Пароль')).toBeEnabled();
  await panel.login();
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await page.getByRole('button', { name: 'Выйти' }).click();
  await expect(page.locator('[data-slot=login-gate]')).toBeVisible();
});

test('вход переживает перезагрузку страницы, Esc закрывает окно', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'settings');
  const enter = page.locator('[data-slot=login-gate]').getByRole('button', { name: 'Войти' });
  await enter.click();
  await page.keyboard.press('Escape');
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await enter.click();
  await panel.login();
  await expect(page.getByRole('button', { name: 'Выйти' })).toBeVisible();
  await page.reload();
  await expect(page.getByRole('button', { name: 'Выйти' })).toBeVisible();
});

test('помощь: проверка исправного роутера ничего не перезапускает', async ({ page, panel, router }) => {
  await panel.open({}, 'help');
  await page.getByRole('button', { name: 'Проверить роутер' }).click();
  await expect(page.getByText('Всё в порядке', { exact: false })).toBeVisible();
  expect((await router.state()).restarted).toEqual([]);
});

test('помощь: проверка сломанного роутера чинит сломанное', async ({ page, panel, router }) => {
  await panel.open({ dohUp: false }, 'help');
  await page.getByRole('button', { name: 'Проверить роутер' }).click();
  await expect(page.getByText('Починил', { exact: false })).toBeVisible({ timeout: 15_000 });
  expect((await router.state()).restarted).toEqual(['doh']);
});

for (const [label, service] of [['Туннель', 'vpn'], ['DNS', 'dns'], ['Шифрованный DNS', 'doh']]) {
  test(`помощь: ручной перезапуск — ${label}`, async ({ page, panel, router }) => {
    await panel.open({}, 'help');
    await page.getByText('Подробности', { exact: true }).click();
    await page.getByRole('group', { name: 'Перезапустить' }).getByRole('button', { name: label, exact: true }).click();
    await expect(page.getByText(`Перезапуск: ${label}`, { exact: false })).toBeVisible();
    expect((await router.state()).restarted).toEqual([service]);
  });
}

test('помощь: подробности показывают живые значения, а не «всё хорошо»', async ({ page, panel }) => {
  await panel.open({ vpnDown: true, dnsUp: false }, 'help');
  await page.getByText('Подробности', { exact: true }).click();
  const list = page.locator('[data-slot=status-list]');
  await expect(list).toContainText('нет ответа от сервера');
  await expect(list).toContainText('остановлен');
});

test('отчёт: содержимое и вырезанное видны до скачивания, файл скачивается', async ({ page, panel }) => {
  await panel.open({}, 'help');
  await expect(page.getByRole('link', { name: '@andrei_yurik' }).first()).toBeVisible();
  await expect(page.getByRole('button', { name: 'Скачать файл' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Собрать отчёт' }).click();
  await expect(page.getByText('Вырезано: ключи туннеля; пароль Wi-Fi', { exact: false })).toBeVisible();
  await expect(page.locator('[data-slot=log]', { hasText: 'cheburnet — диагностика' })).toBeVisible();
  const download = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Скачать файл' }).click();
  expect((await download).suggestedFilename()).toBe('cheburnet-диагностика.txt');
});

test('отчёт без входа: логи закрыты, после пароля собираются сами', async ({ page, panel }) => {
  await panel.open({ adminLocked: true }, 'help');
  await page.getByRole('button', { name: 'Собрать отчёт' }).click();
  await expect(page.locator('[data-slot=log]')).toHaveCount(0);
  await panel.login();
  await expect(page.locator('[data-slot=log]')).toBeVisible();
});

test('сброс: честный текст, защитное слово, ожидание конца и путь назад', async ({ page, panel, router }) => {
  await panel.open({}, 'settings');
  await page.locator('#danger-group > summary').click();
  await page.getByRole('button', { name: 'Сбросить настройку cheburnet…' }).click();
  await expect(page.getByText('apk del cheburnet', { exact: false })).toBeVisible();
  await expect(page.getByText('Wi-Fi, пароль роутера', { exact: false })).toBeVisible();
  const confirm = page.getByRole('button', { name: 'Подтвердить сброс' });
  await expect(confirm).toBeDisabled();
  await page.getByLabel('Введите слово RESET для подтверждения').fill('сброс');
  await expect(confirm).toBeDisabled();
  await page.getByLabel('Введите слово RESET для подтверждения').fill('reset');
  await confirm.click();
  await expect(page.getByText('конфигурация cheburnet снята', { exact: false })).toBeVisible({ timeout: 15_000 });
  expect(await page.getByRole('link', { name: 'открыть мастер настройки' }).getAttribute('href')).toContain('token=');
  const calls = await router.calls();
  expect(calls).toContain('factory_reset');
  expect(calls).toContain('install_token');
});

test('сброс: отмена ничего не отправляет', async ({ page, panel, router }) => {
  await panel.open({}, 'settings');
  await page.locator('#danger-group > summary').click();
  await page.getByRole('button', { name: 'Сбросить настройку cheburnet…' }).click();
  await page.getByRole('button', { name: 'Отмена' }).click();
  await expect(page.getByRole('button', { name: 'Подтвердить сброс' })).toHaveCount(0);
  expect(await router.calls()).not.toContain('factory_reset');
});

test('сброс не завершился: панель говорит об ошибке', async ({ page, panel }) => {
  await panel.open({ bgResult: 'fail' }, 'settings');
  await page.locator('#danger-group > summary').click();
  await page.getByRole('button', { name: 'Сбросить настройку cheburnet…' }).click();
  await page.getByLabel('Введите слово RESET для подтверждения').fill('RESET');
  await page.getByRole('button', { name: 'Подтвердить сброс' }).click();
  await expect(page.getByText('Сброс завершился с ошибкой', { exact: false })).toBeVisible({ timeout: 15_000 });
});

for (const adminLocked of [false, true]) {
  test(`«Настроить заново» ведёт в мастер с токеном (${adminLocked ? 'после входа' : 'сразу'})`, async ({ page, panel, router }) => {
    await panel.open({ adminLocked }, 'settings');
    await page.getByRole('button', { name: 'Настроить заново' }).click();
    if (adminLocked) await panel.login();
    await expect(page.getByText('Шаг 1 из 4')).toBeVisible();
    await page.getByRole('button', { name: 'Продолжить' }).click();
    await expect(page.getByText('Код установки получен из ссылки')).toBeVisible();
    expect(await router.calls()).toContain('install_token');
  });
}

test('роутер без Wi-Fi: строки Wi-Fi нет', async ({ page, panel }) => {
  await panel.open({ wireless: false }, 'settings');
  await expect(page.getByText('TestWifi')).toHaveCount(0);
});

test('фильтр с клавиатуры: стрелка выбирает, фокус не теряется', async ({ page, panel, router }) => {
  await panel.open({}, 'filter');
  await page.getByRole('radio', { name: /AdGuard DNS/ }).focus();
  await page.keyboard.press('ArrowDown');
  await expect(page.getByText('Фильтр переключён', { exact: false })).toBeVisible();
  await expect(page.getByRole('radio', { name: /AdGuard Family/ })).toBeFocused();
  expect((await router.state()).provider).toBe('adguard-family');
});
