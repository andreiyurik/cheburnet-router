import { describe, it, expect } from 'vitest';
import { usableBands, bestBand, bandAdvice, joinFailure, lanMove, signalWord } from './uplink.js';
import { uplinkView, heroView } from './panel.js';

const net = (g2, g5) => ({ ssid: 'x', bands: {
  ...(g2 && { '2g': { signal: g2, security: 'psk2' } }), ...(g5 && { '5g': { signal: g5, security: 'psk2' } }),
} });

describe('выбор частоты', () => {
  it('5 ГГц предпочтительнее, даже если 2,4 ГГц слышно громче', () => {
    expect(bestBand(net(-40, -70))).toBe('5g');
    expect(bandAdvice(net(-40, -70), '5g')).toBe('');
  });
  it('выбор 2,4 ГГц при хороших 5 ГГц сопровождается предупреждением', () => {
    expect(bandAdvice(net(-40, -60), '2g')).toContain('5 ГГц быстрее и стабильнее');
  });
  it('слишком слабые 5 ГГц не навязываются, причина названа', () => {
    expect(bestBand(net(-50, -85))).toBe('2g');
    expect(bandAdvice(net(-50, -85), '2g')).toContain('сигнал слабый');
    expect(bandAdvice(net(-50, -85), '5g')).toContain('обрываться');
  });
  it('только 2,4 ГГц: предупреждение есть, выбора нет', () => {
    expect(usableBands(net(-50))).toEqual(['2g']);
    expect(bandAdvice(net(-50), '2g')).toContain('только на 2,4 ГГц');
  });
  it('неподдерживаемая защита не предлагается', () => {
    expect(usableBands({ bands: { '5g': { signal: -40, security: null } } })).toEqual([]);
  });
  it('слова о сигнале', () => {
    expect([-50, -70, -80].map(signalWord)).toEqual(['сигнал сильный', 'сигнал средний', 'сигнал слабый']);
  });
});

describe('ответы человеку', () => {
  it('каждая причина отказа объяснена, конфликт адресов несёт новый адрес', () => {
    for (const code of ['wrong_key', 'not_found', 'no_address']) expect(joinFailure(code).ip).toBe('');
    expect(joinFailure('wrong_key').text).toContain('Пароль');
    expect(joinFailure('lan_conflict:192.168.77.1').ip).toBe('192.168.77.1');
    expect(joinFailure().text).toBeTruthy();
  });
  it('плитка называет канал', () => {
    expect(uplinkView({ active: 'cable', wifi: null }).value).toBe('Кабель');
    expect(uplinkView({ active: 'cable', wifi: { ssid: 'A' } }).hint).toContain('в запасе');
    expect(uplinkView({ active: 'usb' }).value).toBe('Телефон');
    expect(uplinkView({ active: 'wifi', wifi: { ssid: 'A', band: '5g' } })).toEqual({ value: 'A', hint: 'по Wi-Fi, 5 ГГц' });
    expect(uplinkView({ active: null }).value).toBe('Нет');
    expect(heroView('offline').title).toBe('Нет интернета');
  });
});

describe('lanMove', () => {
  it('страница и проверочная картинка на новом адресе, код только если он есть', () => {
    expect(lanMove('192.168.2.1', './assets/a.png', 'http://192.168.1.1/cheburnet/?token=x#internet', 'a b')).toEqual({
      page: 'http://192.168.2.1/cheburnet/?token=a%20b', probe: 'http://192.168.2.1/cheburnet/assets/a.png',
    });
    expect(lanMove('192.168.2.1', '/a.png', 'http://192.168.1.1/cheburnet/', '').page).toBe('http://192.168.2.1/cheburnet/');
  });
});
