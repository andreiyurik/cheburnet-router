import { test as base, expect } from '@playwright/test';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { join } from 'node:path';

export { expect };

export const AWG_CONF = `[Interface]
PrivateKey = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
Address = 10.8.0.2/32
[Peer]
PublicKey = bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
Endpoint = vpn.example.com:51820
AllowedIPs = 0.0.0.0/0`;

export const VLESS_LINK = 'vless://11111111-2222-3333-4444-555555555555@vpn.example.com:443?type=tcp&security=reality&pbk=KEY&sni=www.example.com#Test';

export const ADMIN_PASS = 'panel-pass-1';

export const test = base.extend({
  mockUrl: [async ({}, use) => {
    const mock = spawn(process.execPath, [join(import.meta.dirname, 'mock-router.mjs')], {
      env: { ...process.env, E2E_PORT: '0' }, stdio: ['ignore', 'pipe', 'inherit'],
    });
    const [line] = await once(mock.stdout, 'data');
    await use(String(line).match(/http:\/\/[\d.:]+/)[0]);
    mock.kill();
  }, { scope: 'worker' }],
  baseURL: async ({ mockUrl }, use) => use(mockUrl),

  router: [async ({ request }, use) => {
    await request.post('/__reset');
    await use({
      set: (state) => request.post('/__set', { data: state }),
      state: async () => (await request.get('/__state')).json(),
      calls: async () => (await request.get('/__calls')).json(),
      lastBg: async () => (await request.get('/__last-bg')).json(),
    });
  }, { auto: true }],

  panel: async ({ page, router }, use) => {
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    await use({
      open: async (state = {}, view = '') => {
        if (!state.adminLocked)
          await page.addInitScript(() => sessionStorage.setItem('cheburnet_session', 'cafecafecafecafecafecafecafecafe'));
        await router.set({ installed: true, ...state });
        await page.goto(`/cheburnet/${view && `#${view}`}`);
        await expect(page.locator('[data-slot=panel]')).toBeVisible();
      },
      login: async (password = ADMIN_PASS) => {
        const modal = page.getByRole('dialog');
        await expect(modal.getByRole('heading', { name: 'Вход в управление' })).toBeVisible();
        await modal.getByLabel('Пароль').fill(password);
        await modal.getByRole('button', { name: 'Войти' }).click();
      },
    });
    expect(errors, 'ошибки JavaScript на странице').toEqual([]);
  },
});

export const serveNewAddress = (page, ip) => page.route(`http://${ip}/**`, (route) =>
  route.request().url().includes('.png')
    ? route.fulfill({ contentType: 'image/png', body: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64') })
    : route.fulfill({ contentType: 'text/html', body: '<h1>Новый адрес</h1>' }));
