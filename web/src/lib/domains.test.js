import { describe, it, expect } from 'vitest';
import cases from './domain-cases.json';
import {
  normalizeDomain, parseDomainText, displayDomain, matchDirect, isZone, isHugeZone, addressWord, siteFromInput,
} from './domains.js';

describe('normalizeDomain', () => {
  const good = [...cases.accepted, ...cases.browserOnly];
  it.each(good)('%s → %s', (raw, want) => expect(normalizeDomain(raw)).toBe(want));
  it.each(good)('%s показывается понятно', (raw, want, shown) => expect(displayDomain(want)).toBe(shown));
  it.each([
    ...cases.rejected, ...cases.blank, '192.168.1.1', '10', `${'a'.repeat(64)}.com`,
    `${'a.'.repeat(130)}com`, null, undefined,
  ])('%s отклоняется', (raw) => expect(normalizeDomain(raw)).toBe(''));

  it('повторная нормализация ничего не меняет', () => {
    for (const raw of ['.рф', 'https://пример.example/x', 'Example.COM'])
      expect(normalizeDomain(normalizeDomain(raw))).toBe(normalizeDomain(raw));
  });
});

describe('parseDomainText', () => {
  it('режет по строкам, запятым и пробелам, убирает повторы, называет негодное', () => {
    expect(parseDomainText('ru\n.ru, example.com  !!!\nhttps://example.com/x;рф')).toEqual({
      domains: ['ru', 'example.com', 'xn--p1ai'], invalid: ['!!!'],
    });
    expect(parseDomainText('  \n , ,\n')).toEqual({ domains: [], invalid: [] });
  });
});

describe('displayDomain', () => {
  it.each([
    ['ru', '.ru'], ['xn--p1ai', '.рф'], ['example.com', 'example.com'],
    ['xn--e1afmkfd.example', 'пример.example'], ['xn--mnchen-3ya.example', 'münchen.example'],
  ])('%s → %s', (domain, want) => expect(displayDomain(domain)).toBe(want));

  it.each(['xn--!.example', 'xn--99999999.example', 'xn--a.example'])('битый punycode %s показан как есть', (d) =>
    expect(displayDomain(d)).toBe(d));

  it('кодирование и показ взаимно обратны', () => {
    for (const name of ['магазин.example', 'қазақстан.example', 'bücher.example', '例え.example'])
      expect(displayDomain(normalizeDomain(name))).toBe(name);
  });
});

describe('matchDirect', () => {
  it('матчит как dnsmasq: по границе метки, самая точная запись побеждает', () => {
    const list = ['ru', 'example.com', 'mail.example.com'];
    expect(matchDirect('shop.ru', list)).toBe('ru');
    expect(matchDirect('example.com', list)).toBe('example.com');
    expect(matchDirect('a.mail.example.com', list)).toBe('mail.example.com');
    expect(matchDirect('notexample.com', list)).toBe('');
    expect(matchDirect('guru', list)).toBe('');
  });
});

it('случайный ввод: либо отказ, либо устойчивая форма, которую принимает движок', () => {
  const alphabet = ['a', 'z', '0', '9', '-', '.', '*', '_', ' ', '/', ':', '@', '%', '#', '?', 'ж', 'ß', 'é', '。', 'xn--', '\u200d', '例'];
  let seed = 20261222;
  const next = (n) => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n; };
  for (let k = 0; k < 5000; k++) {
    const raw = Array.from({ length: 1 + next(9) }, () => alphabet[next(alphabet.length)]).join('');
    const d = normalizeDomain(raw);
    if (!d) continue;
    expect(d, raw).toMatch(/^[a-z0-9.-]+$/);
    expect(normalizeDomain(d), raw).toBe(d);
    expect(normalizeDomain(displayDomain(d)), raw).toBe(d);
  }
});

it('зоны и склонение', () => {
  expect(isZone('ru')).toBe(true);
  expect(isZone('example.com')).toBe(false);
  expect(isHugeZone('com')).toBe(true);
  expect([1, 3, 5, 11, 21, 112].map(addressWord)).toEqual(['адрес', 'адреса', 'адресов', 'адресов', 'адрес', 'адресов']);
});

it('siteFromInput: адрес из строки браузера покрывает весь сайт, а не только www', () => {
  expect(siteFromInput('https://www.example.com/a')).toBe('example.com');
  expect(siteFromInput('www.ru')).toBe('www.ru');
  expect(siteFromInput('*.ru')).toBe('ru');
});
