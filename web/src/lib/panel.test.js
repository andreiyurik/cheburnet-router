import { describe, it, expect } from 'vitest';
import { viewFromHash, heroView, repairPlan, repairRefusal, repairFailure, flagFor, plainName } from './panel.js';

describe('viewFromHash', () => {
  it('знает экраны, чужой якорь ведёт на главную', () => {
    expect(viewFromHash('#sites')).toBe('sites');
    expect(viewFromHash('')).toBe('home');
    expect(viewFromHash('#constructor')).toBe('home');
    expect(viewFromHash(undefined)).toBe('home');
  });
});

describe('heroView', () => {
  it('в поездке не обещает, что сайты из списка открываются', () => {
    expect(heroView('down', { mode: 'home' }).text).toMatch(/открываются/);
    expect(heroView('down', { mode: 'travel' }).text).toMatch(/интернета сейчас нет/);
  });
  it('legacy-туннель без рукопожатия не объявляется «всё работает»', () => {
    expect(heroView('up', { legacy: true }).title).not.toMatch(/работает/);
    expect(heroView('up').title).toBe('Всё работает');
  });
  it('ненастроенный роутер не объявляется рабочим', () => {
    expect(heroView('none').title).toBe('VPN не настроен');
  });
});

describe('repairPlan', () => {
  it('выключенную защиту и ненастроенный роутер не чинит, а объясняет', () => {
    expect(repairRefusal('paused')).toMatch(/Защита выключена/);
    expect(repairRefusal('none')).toMatch(/не настроен/);
    for (const kind of ['up', 'down', 'dns']) expect(repairRefusal(kind)).toBe('');
  });
  it('в поломке DNS не винит VPN-сервер', () => {
    expect(repairFailure('dns')).not.toMatch(/сервер|подписка/);
    expect(repairFailure('down')).toMatch(/сервер так и не ответил/);
  });
  it('трогает только сломанное', () => {
    const ok = { tunnel_health: 'up', dns_up: true, doh_up: true };
    expect(repairPlan(ok)).toEqual([]);
    expect(repairPlan({ ...ok, tunnel_health: 'down' }).map((x) => x.service)).toEqual(['vpn']);
    expect(repairPlan({ ...ok, dns_up: false, doh_up: false }).map((x) => x.service)).toEqual(['doh', 'dns']);
  });
});

describe('flagFor', () => {
  it.each(['Германия', 'германия 2', 'Germany', 'DE-1', 'my DE server', 'Франкфурт'])('%s → Германия', (n) =>
    expect(flagFor(n)).toEqual(flagFor('Германия')));
  it.each(['', null, 'Мой сервер', 'order', 'de-luxe', 'Vendetta'])('%s → без флага', (n) =>
    expect(flagFor(n)).toBeNull());
  it('Финляндия и Дания не путаются', () => {
    expect(flagFor('Финляндия')).not.toEqual(flagFor('Дания'));
    expect(flagFor('Дания')).toBeTruthy();
  });
});

describe('имя сервера с флагом-эмодзи', () => {
  it('флаг рисуем по эмодзи, из названия убираем', () => {
    expect(plainName('🇳🇱Нидерланды')).toBe('Нидерланды');
    expect(plainName('🇳🇱')).toBe('🇳🇱');
    expect(plainName(null)).toBe('');
    expect(flagFor('🇳🇱 Fast')).toEqual(flagFor('Нидерланды'));
    expect(flagFor('Fast')).toBeNull();
  });
});
