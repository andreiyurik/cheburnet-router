const LABEL = /^(?!-)[a-z0-9-]{1,63}(?<!-)$/;
const HUGE_ZONES = new Set(['com', 'net', 'org', 'io', 'app', 'dev', 'info', 'online', 'site', 'xyz']);

export function normalizeDomain(raw) {
  const host = String(raw ?? '')
    .trim()
    .replace(/^[a-z][a-z0-9+.-]*:\/\//i, '')
    .replace(/[/?#].*$/, '')
    .replace(/^[^@]*@/, '')
    .replace(/:\d*$/, '')
    .replace(/^(\*?\.)+/, '')
    .replace(/\.+$/, '');
  if (!host || /[\s:[\]%\\]/.test(host)) return '';
  let ascii;
  try {
    ascii = new URL(`http://${host}.x`).hostname.slice(0, -2);
  } catch {
    return '';
  }
  const labels = ascii.split('.');
  if (ascii.length > 253 || !labels.every((l) => LABEL.test(l))) return '';
  return /^\d+$/.test(labels.at(-1)) ? '' : ascii;
}

export function parseDomainText(text) {
  const domains = [];
  const invalid = [];
  for (const raw of String(text ?? '').split(/[\s,;]+/).filter(Boolean)) {
    const d = normalizeDomain(raw);
    if (!d) invalid.push(raw);
    else if (!domains.includes(d)) domains.push(d);
  }
  return { domains, invalid };
}

export const isZone = (domain) => !domain.includes('.');
export const isHugeZone = (domain) => HUGE_ZONES.has(domain);

function decodeLabel(label) {
  if (!label.startsWith('xn--')) return label;
  const input = label.slice(4);
  const split = input.lastIndexOf('-');
  const out = split > 0 ? [...input.slice(0, split)] : [];
  let n = 128;
  let i = 0;
  let bias = 72;
  for (let pos = split > 0 ? split + 1 : 0; pos < input.length;) {
    const start = i;
    for (let weight = 1, k = 36; ; k += 36) {
      const code = input.charCodeAt(pos++);
      const digit = code >= 97 && code <= 122 ? code - 97 : code >= 48 && code <= 57 ? code - 22 : NaN;
      if (Number.isNaN(digit)) return label;
      i += digit * weight;
      const threshold = Math.min(26, Math.max(1, k - bias));
      if (digit < threshold) break;
      weight *= 36 - threshold;
    }
    const size = out.length + 1;
    let delta = Math.floor((i - start) / (start === 0 ? 700 : 2));
    delta += Math.floor(delta / size);
    let k = 0;
    for (; delta > 455; k += 36) delta = Math.floor(delta / 35);
    bias = k + Math.floor((36 * delta) / (delta + 38));
    n += Math.floor(i / size);
    if (n > 0x10ffff) return label;
    i %= size;
    out.splice(i++, 0, String.fromCodePoint(n));
  }
  return out.join('');
}

export function displayDomain(domain) {
  const text = domain.split('.').map(decodeLabel).join('.');
  const readable = normalizeDomain(text) === domain ? text : domain;
  return isZone(domain) ? `.${readable}` : readable;
}

export function matchDirect(domain, list) {
  return list
    .filter((d) => domain === d || domain.endsWith(`.${d}`))
    .sort((a, b) => b.length - a.length)[0] ?? '';
}

export function addressWord(n) {
  const form = new Intl.PluralRules('ru').select(n);
  return { one: 'адрес', few: 'адреса' }[form] ?? 'адресов';
}

export function siteFromInput(raw) {
  const d = normalizeDomain(raw);
  return /^www\.[^.]+\./.test(d) ? d.slice(4) : d;
}
