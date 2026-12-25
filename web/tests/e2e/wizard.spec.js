// wizard.spec.js — e2e-смоук: полный проход мастера в реальном браузере.
//
// Гоняет СОБРАННЫЙ бандл против мок-роутера (mock-router.mjs): рендер, клики,
// переходы экранов, валидация — то, чего не видят ни vitest (нет DOM-потока),
// ни T3b (нет браузера). Happy-path: preflight → setup → confirm →
// installing → панель управления.

import { test, expect, VLESS_LINK } from './fixtures.js';

const AWG_CONF = `[Interface]
PrivateKey = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
Address = 10.8.0.2/32
[Peer]
PublicKey = bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
Endpoint = vpn.example.com:51820
AllowedIPs = 0.0.0.0/0`;

test('мастер: полный проход от проверки до панели управления', async ({ page }) => {
  // Токен в ссылке — как её печатает bootstrap.
  await page.goto('/cheburnet/?token=TESTTOKEN');

  // Шаг 1: проверка роутера. Индикатор шагов и результат preflight.
  await expect(page.getByText('Шаг 1 из 4')).toBeVisible();
  await expect(page.getByText('все 6 проверок пройдены')).toBeVisible();
  await page.getByRole('button', { name: 'Продолжить' }).click();

  // Шаг 2: настройка. Дефолты: direct-список .ru и .by; токен из ссылки — поле свёрнуто
  // в подтверждение (лишний технический вопрос человеку не задаём), «Изменить» раскрывает.
  await expect(page.getByText('Шаг 2 из 4')).toBeVisible();
  await expect(page.getByLabel('Сайты напрямую')).toHaveValue('.ru\n.by');
  await expect(page.getByText('Код установки получен из ссылки')).toBeVisible();
  await page.getByRole('button', { name: 'Изменить' }).click();
  await expect(page.getByLabel('Код установки')).toHaveValue('TESTTOKEN');

  await page.getByLabel('VPN-конфиг').fill(AWG_CONF);

  // Валидация: короткий пароль → понятная ошибка, установка не уходит.
  await page.getByLabel('Пароль администратора (root)').fill('short');
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('Пароль роутера — минимум 8 символов.')).toBeVisible();

  await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
  await page.getByLabel('Повторите пароль').fill('secret-pass-1');
  await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
  await page.getByRole('button', { name: 'Далее' }).click();

  // Шаг 3: подтверждение. Сводка без секретов: endpoint туннеля и число доменов.
  await expect(page.getByText('Шаг 3 из 4')).toBeVisible();
  await expect(page.getByText('vpn.example.com:51820')).toBeVisible();
  await expect(page.getByText('TestWifi (пароль задан)')).toBeVisible();
  await expect(page.getByText('.ru, .by', { exact: true })).toBeVisible();
  // Предупреждение об обрыве связи во время установки — «родитель» не должен пугаться и
  // вынимать кабель (реальный инцидент живого прогона). Ставим ожидание заранее.
  await expect(page.getByText('интернет и Wi-Fi', { exact: false })).toBeVisible();
  await expect(page.getByText('Не выключайте роутер и не вынимайте кабель', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: 'Установить' }).click();

  // Шаг 4: установка → успех (маскот) → панель управления.
  await expect(page.getByText('Шаг 4 из 4')).toBeVisible();
  // Та же успокаивающая подсказка видна и во время самой установки (пока идёт прогресс).
  await expect(page.getByText('Не выключайте роутер и не закрывайте страницу', { exact: false })).toBeVisible();
  await expect(page.getByText('Готово! Роутер настроен')).toBeVisible({ timeout: 15_000 });
  // Экран успеха не убегает сам: благодарность + контакт, в панель — кнопкой.
  await page.getByRole('button', { name: 'Открыть панель управления' }).click();
  await expect(page.getByRole('heading', { name: 'Состояние' })).toBeVisible({ timeout: 10_000 });
  // Режим показан сегментом с подсвеченным ТЕКУЩИМ состоянием: кнопка-переключатель раньше
  // называла то, куда переключит, и спорила со строкой сводки рядом.
  await expect(page.getByRole('button', { name: 'Дома' })).toHaveAttribute('aria-pressed', 'true');
});

// Телефон перешёл на новый Wi-Fi, вкладка перезагрузилась посреди установки: мастер обязан
// продолжить показывать прогресс, а не начинать с проверки роутера.
test('мастер: перезагрузка страницы во время установки подхватывает прогресс', async ({ page }) => {
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
  await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
  await page.getByLabel('Повторите пароль').fill('secret-pass-1');
  await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();
  await expect(page.getByText('Шаг 4 из 4')).toBeVisible();

  await page.reload();
  await expect(page.getByText('Шаг 4 из 4')).toBeVisible();
  await expect(page.getByText('Готово! Роутер настроен')).toBeVisible({ timeout: 15_000 });
});

async function fillRest(page) {
  await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
  await page.getByLabel('Повторите пароль').fill('secret-pass-1');
  await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
}

test('мастер: AmneziaWG выбран сразу, уходит только его конфиг', async ({ page, request }) => {
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await expect(page.getByRole('radio', { name: /^AmneziaWG/ })).toBeChecked();
  await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
  await fillRest(page);
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();
  await expect(page.getByText('Готово! Роутер настроен')).toBeVisible({ timeout: 15_000 });
  const args = await (await request.get('/__last-install')).json();
  expect(args.protocol).toBe('awg');
  expect(args.awg_conf).toContain('[Interface]');
  expect(args).not.toHaveProperty('vless_link');
});

test('мастер: VLESS — ссылка вместо файла, «Назад» помнит выбор', async ({ page, request }) => {
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await page.getByRole('radio', { name: /VLESS/ }).check();
  await expect(page.getByRole('button', { name: 'Загрузить файл .conf' })).toHaveCount(0);
  await fillRest(page);
  await page.getByLabel('Ссылка VLESS или подписка').fill('trojan://p@h.example:443');
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('Нужна ссылка одного сервера', { exact: false }).first()).toBeVisible();
  await page.getByLabel('Ссылка VLESS или подписка').fill(VLESS_LINK);
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('VLESS → vpn.example.com:443')).toBeVisible();
  await expect(page.getByText('11111111-2222')).toHaveCount(0);
  await page.getByRole('button', { name: /Назад/ }).click();
  await expect(page.getByRole('radio', { name: /VLESS/ })).toBeChecked();
  await expect(page.getByLabel('Ссылка VLESS или подписка')).toHaveValue(VLESS_LINK);
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();
  await expect(page.getByText('Загрузка компонента VLESS', { exact: false })).toBeVisible();
  await expect(page.getByText('Готово! Роутер настроен')).toBeVisible({ timeout: 15_000 });
  const args = await (await request.get('/__last-install')).json();
  expect([args.protocol, args.vless_link]).toEqual(['vless', VLESS_LINK]);
  expect(args).not.toHaveProperty('awg_conf');
});

test('мастер: слабому роутеру VLESS недоступен, причина рядом', async ({ page, request }) => {
  await request.post('/__set', { data: { vless: { ok: false, reason: 'space' } } });
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await expect(page.getByRole('radio', { name: /VLESS/ })).toBeDisabled();
  await expect(page.getByText('на роутере мало места', { exact: false })).toBeVisible();
  await expect(page.getByRole('radio', { name: /^AmneziaWG/ })).toBeChecked();
});

for (const [reason, text] of [['component:download', 'Не удалось скачать компонент для VLESS'], ['step:xray', 'Ссылка VLESS не принята'],
  ['health:tunnel:fetch', 'VPN-сервер не ответил']]) {
  test(`мастер: VLESS не установился (${reason}) — адресная причина`, async ({ page, request }) => {
    await request.post('/__fail-health');
    await request.post('/__set', { data: { installReason: reason } });
    await page.goto('/cheburnet/?token=TESTTOKEN');
    await page.getByRole('button', { name: 'Продолжить' }).click();
    await page.getByRole('radio', { name: /VLESS/ }).check();
    await page.getByLabel('Ссылка VLESS или подписка').fill(VLESS_LINK);
    await fillRest(page);
    await page.getByRole('button', { name: 'Далее' }).click();
    await page.getByRole('button', { name: 'Установить' }).click();
    await expect(page.getByText(text, { exact: false })).toBeVisible({ timeout: 15_000 });
    await expect(page.getByText('.conf')).toHaveCount(0);
  });
}

test('мастер: health-check не прошёл → адресная диагностика «VPN-сервер не ответил»', async ({ page, request }) => {
  // Мок переключается в режим «движок откатился по health» — UI должен сказать про VPN-сервер
  // и подписку, а не безликое «установка не удалась» (главная находка UX-ревью).
  await request.post('/__fail-health');
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
  await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
  await page.getByLabel('Повторите пароль').fill('secret-pass-1');
  await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();

  await expect(page.getByText('VPN-сервер не ответил — туннель не поднялся.')).toBeVisible({ timeout: 15_000 });
  await expect(page.getByText('подписка у VPN-провайдера закончилась', { exact: false })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Загрузить другой конфиг' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Скачать журнал' })).toBeVisible();
});

test('мастер: неверный токен установки → доменная ошибка движка на экране', async ({ page }) => {
  await page.goto('/cheburnet/?token=WRONG-TOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
  await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
  await page.getByLabel('Повторите пароль').fill('secret-pass-1');
  await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();

  // Движок отверг токен → мастер показывает ошибку, не «зависает» на прогрессе.
  await expect(page.getByText('неверный install-токен')).toBeVisible({ timeout: 10_000 });
});

test('мастер: сайты напрямую понимают естественный ввод, негодное названо сразу', async ({ page, router }) => {
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await page.getByRole('button', { name: 'Продолжить' }).click();
  await expect(page.getByText('все сайты .ru', { exact: false })).toBeVisible();
  await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
  await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
  await page.getByLabel('Повторите пароль').fill('secret-pass-1');
  await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
  await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
  await page.getByText('все сайты .ru', { exact: false }).click();
  const domains = page.getByLabel('Сайты напрямую');
  await domains.fill('.kz\n!!!');
  await page.getByText('все сайты .kz', { exact: false }).click();
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('Не похоже на адрес сайта: !!!', { exact: false })).toBeVisible();
  await expect(domains).toBeVisible();

  await domains.fill('.kz\nрф\nhttps://example.com/x');
  await page.getByRole('button', { name: 'Далее' }).click();
  await expect(page.getByText('.kz, .рф, example.com')).toBeVisible();
  await page.getByRole('button', { name: 'Назад — поправить' }).click();
  await expect(domains).toHaveValue('.kz\n.рф\nexample.com');
  await page.getByRole('button', { name: 'Далее' }).click();
  await page.getByRole('button', { name: 'Установить' }).click();
  await expect.poll(async () => (await (await page.request.get('/__last-install')).json())?.domains)
    .toEqual(['kz', 'xn--p1ai', 'example.com']);
});

test('повторная настройка в той же вкладке: берётся новый код, а не использованный', async ({ page, router }) => {
  const install = async () => {
    await page.getByRole('button', { name: 'Продолжить' }).click();
    await page.getByLabel('VPN-конфиг').fill(AWG_CONF);
    await page.getByLabel('Пароль администратора (root)').fill('secret-pass-1');
    await page.getByLabel('Повторите пароль').fill('secret-pass-1');
    await page.getByLabel('Имя сети (SSID)').fill('TestWifi');
    await page.getByLabel('Пароль Wi-Fi').fill('wifi-pass-1');
    await page.getByRole('button', { name: 'Далее' }).click();
    await page.getByRole('button', { name: 'Установить' }).click();
    await page.getByRole('button', { name: 'Открыть панель управления' }).click({ timeout: 15_000 });
  };
  await page.goto('/cheburnet/?token=TESTTOKEN');
  await install();
  await page.getByRole('link', { name: 'Настройки' }).click();
  await page.getByRole('button', { name: 'Настроить заново' }).click();
  await install();
  await expect(page.getByRole('heading', { name: 'Всё работает' })).toBeVisible();
  expect((await router.calls()).filter((c) => c === 'install')).toHaveLength(2);
});
