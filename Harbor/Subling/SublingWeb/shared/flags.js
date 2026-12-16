/* Subling — a country flag for each language, for the language pickers.
 * SL.flagFor(lang) -> { emoji, cc }   (cc '' and emoji '' when no single country fits)
 * SL.flagsWork()   -> false where flag emoji don't render (Windows shows two letters instead)
 * SL.flagHTML(lang, cls) -> '<span class="flag …">' drawn here, else the emoji, or a two-letter code badge.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  // Language -> the country most learners picture for it.
  const CC = {
    af: 'ZA', sq: 'AL', am: 'ET', ar: 'SA', hy: 'AM', as: 'IN', az: 'AZ', be: 'BY', bn: 'BD', bs: 'BA',
    bg: 'BG', ceb: 'PH', 'zh-CN': 'CN', 'zh-TW': 'TW', yue: 'HK', hr: 'HR', cs: 'CZ', da: 'DK',
    nl: 'NL', en: 'US', et: 'EE', fil: 'PH', tl: 'PH', fi: 'FI', fr: 'FR', ka: 'GE', de: 'DE',
    el: 'GR', gu: 'IN', ht: 'HT', ha: 'NG', he: 'IL', hi: 'IN', hu: 'HU', is: 'IS', ig: 'NG',
    id: 'ID', ga: 'IE', it: 'IT', ja: 'JP', jv: 'ID', kn: 'IN', kk: 'KZ', km: 'KH', rw: 'RW',
    ko: 'KR', ky: 'KG', lo: 'LA', lv: 'LV', lt: 'LT', lb: 'LU', mk: 'MK', mg: 'MG', ms: 'MY',
    ml: 'IN', mt: 'MT', mi: 'NZ', mr: 'IN', mn: 'MN', my: 'MM', ne: 'NP', no: 'NO', ny: 'MW',
    or: 'IN', ps: 'AF', fa: 'IR', pl: 'PL', pt: 'BR', pa: 'IN', ro: 'RO', ru: 'RU', sm: 'WS',
    sr: 'RS', st: 'LS', sn: 'ZW', sd: 'PK', si: 'LK', sk: 'SK', sl: 'SI', so: 'SO', es: 'ES',
    su: 'ID', sw: 'KE', sv: 'SE', tg: 'TJ', ta: 'IN', tt: 'RU', te: 'IN', th: 'TH', ti: 'ER',
    tr: 'TR', tk: 'TM', uk: 'UA', ur: 'PK', ug: 'CN', uz: 'UZ', vi: 'VN', xh: 'ZA', yo: 'NG', zu: 'ZA',
    // No single country (Basque, Catalan, Esperanto, Latin, Welsh, Yiddish…): a code badge instead.
  };

  function emojiFor(cc) {
    if (!/^[A-Z]{2}$/.test(cc)) return '';
    return String.fromCodePoint(...[...cc].map((c) => 0x1f1e6 + c.charCodeAt(0) - 65));
  }

  function norm(lang) {
    return SL.normLang ? SL.normLang(lang) : String(lang || '');
  }

  function flagFor(lang) {
    const l = norm(lang);
    const cc = CC[l] || CC[l.split('-')[0]] || '';
    return { emoji: emojiFor(cc), cc };
  }

  let works = null;
  function flagsWork() {
    if (works != null) return works;
    const nav = g.navigator || {};
    const plat = (nav.userAgentData && nav.userAgentData.platform) || nav.platform || '';
    works = !/^win/i.test(plat) && !/Windows/.test(nav.userAgent || '');
    return works;
  }

  // ------------------------------------------------------------ drawn flags
  // Simplified for a small circle (30×30, cut round by .flag), and the same on every system. A flag
  // that isn't here falls back to the system's emoji, or to a code badge.
  const R = (x, y, w, h, f) => `<path fill="${f}" d="M${x} ${y}h${w}v${h}h-${w}z"/>`;
  const C = (x, y, r, f) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${f}"/>`;
  const rows = (...c) => c.map((f, i) => R(0, (30 / c.length) * i, 30, 30 / c.length + 0.1, f)).join('');
  const cols = (...c) => c.map((f, i) => R((30 / c.length) * i, 0, 30 / c.length + 0.1, 30, f)).join('');
  const star = (x, y, r, f, turn = 0) => {
    const pt = [];
    for (let i = 0; i < 10; i++) {
      const a = ((i * 36 - 90 + turn) * Math.PI) / 180;
      const q = i % 2 ? r * 0.382 : r;
      pt.push((x + q * Math.cos(a)).toFixed(1) + ' ' + (y + q * Math.sin(a)).toFixed(1));
    }
    return `<path fill="${f}" d="M${pt.join('L')}z"/>`;
  };
  const cross = (bg, a, b) => R(0, 0, 30, 30, bg) + R(9, 0, 6, 30, a) + R(0, 12, 30, 6, a) + (b ? R(10.5, 0, 3, 30, b) + R(0, 13.5, 30, 3, b) : '');
  const moon = (x, y, r, f, bg, dx = 2.2) => C(x, y, r, f) + C(x + dx, y, r * 0.8, bg);
  const DRAW = {
    ES: () => R(0, 0, 30, 30, '#c60b1e') + R(0, 8, 30, 14, '#ffc400') + `<path fill="#c60b1e" d="M8 12h5v4a2.5 2.5 0 0 1-5 0z"/>`,
    FR: () => cols('#0055a4', '#fff', '#ef4135'),
    DE: () => rows('#1a1a1a', '#dd0000', '#ffce00'),
    IT: () => cols('#009246', '#fff', '#ce2b37'),
    BR: () => R(0, 0, 30, 30, '#009b3a') + '<path fill="#fedf00" d="M15 4.5 27 15 15 25.5 3 15z"/>' + C(15, 15, 5.2, '#002776') + '<path stroke="#fff" stroke-width="1.1" fill="none" d="M10.2 13.8c3.4-.6 6.8 .3 9.6 2.6"/>',
    JP: () => R(0, 0, 30, 30, '#fff') + C(15, 15, 7, '#bc002d'),
    KR: () =>
      R(0, 0, 30, 30, '#fff') +
      '<g transform="rotate(33.7 15 15)"><path fill="#cd2e3a" d="M9 15a6 6 0 0 1 12 0z"/><path fill="#0047a0" d="M9 15a6 6 0 0 0 12 0z"/><circle cx="12" cy="15" r="3" fill="#cd2e3a"/><circle cx="18" cy="15" r="3" fill="#0047a0"/></g>' +
      '<path stroke="#1a1a1a" stroke-width="1.3" d="m5.3 10.2 2.7-4M7 11.3l2.7-4M20.3 22.7l2.7-4M22 23.8l2.7-4M20.3 7.3l2.7 4M22 6.2l2.7 4M5.3 19.8l2.7 4M7 18.7l2.7 4"/>',
    CN: () => R(0, 0, 30, 30, '#de2910') + star(11, 14, 6, '#ffde00') + star(19.5, 7.5, 1.9, '#ffde00', 20) + star(22.5, 11.5, 1.9, '#ffde00', 45) + star(22.5, 16.5, 1.9, '#ffde00') + star(19.5, 20.5, 1.9, '#ffde00', 20),
    HK: () => R(0, 0, 30, 30, '#de2910') + [0, 72, 144, 216, 288].map((a) => `<ellipse cx="15" cy="9.8" rx="2.6" ry="4.6" fill="#fff" transform="rotate(${a} 15 15)"/>`).join(''),
    TW: () => R(0, 0, 30, 30, '#fe0000') + R(0, 0, 16, 15, '#000095') + C(9, 8.5, 4, '#fff'),
    RU: () => rows('#fff', '#0039a6', '#d52b1e'),
    SA: () => R(0, 0, 30, 30, '#006c35') + '<path stroke="#fff" stroke-width="1.7" stroke-linecap="round" fill="none" d="M7.5 11.5c1.5 1.8 3-1.8 4.5 0s3-1.8 4.5 0 3-1.8 4.5 0M8 19h14M19.5 17.5v3"/>',
    IN: () => rows('#ff9933', '#fff', '#138808') + '<circle cx="15" cy="15" r="3.3" fill="none" stroke="#000080" stroke-width="1"/>' + C(15, 15, 0.9, '#000080'),
    TR: () => R(0, 0, 30, 30, '#e30a17') + moon(12.5, 15, 6, '#fff', '#e30a17', 1.7) + star(20.3, 15, 2.7, '#fff', -18),
    NL: () => rows('#ae1c28', '#fff', '#21468b'),
    SE: () => cross('#006aa7', '#fecc02'),
    PL: () => rows('#fff', '#dc143c'),
    VN: () => R(0, 0, 30, 30, '#da251d') + star(15, 15.5, 8, '#ff0'),
    TH: () => R(0, 0, 30, 30, '#a51931') + R(0, 5, 30, 20, '#f4f5f8') + R(0, 10, 30, 10, '#2d2a4a'),
    ID: () => rows('#ff0000', '#fff'),
    US: () =>
      R(0, 0, 30, 30, '#fff') + [0, 2, 4, 6].map((i) => R(0, i * 4.29, 30, 4.29, '#b22234')).join('') + R(0, 0, 16, 17.1, '#3c3b6e') + [[5, 6], [11, 6], [8, 9.5], [5, 13], [11, 13]].map(([x, y]) => star(x, y, 1.7, '#fff')).join(''),
    UA: () => rows('#0057b7', '#ffd700'),
    GR: () => rows('#0d5eaf', '#fff', '#0d5eaf', '#fff', '#0d5eaf', '#fff', '#0d5eaf') + R(0, 0, 15, 17.2, '#0d5eaf') + R(6, 0, 3, 17.2, '#fff') + R(0, 7, 15, 3, '#fff'),
    CZ: () => rows('#fff', '#d7141a') + '<path fill="#11457e" d="M0 0l15 15L0 30z"/>',
    DK: () => cross('#c8102e', '#fff'),
    FI: () => cross('#fff', '#003580'),
    NO: () => cross('#ba0c2f', '#fff', '#00205b'),
    IS: () => cross('#02529c', '#fff', '#dc1e35'),
    HU: () => rows('#ce2939', '#fff', '#477050'),
    RO: () => cols('#002b7f', '#fcd116', '#ce1126'),
    BG: () => rows('#fff', '#00966e', '#d62612'),
    IE: () => cols('#169b62', '#fff', '#ff883e'),
    LT: () => rows('#fdb913', '#006a44', '#c1272d'),
    LV: () => R(0, 0, 30, 30, '#9e3039') + R(0, 12, 30, 6, '#fff'),
    EE: () => rows('#0072ce', '#1a1a1a', '#fff'),
    LU: () => rows('#ed2939', '#fff', '#00a1de'),
    AM: () => rows('#d90012', '#0033a0', '#f2a800'),
    NG: () => cols('#008751', '#fff', '#008751'),
    GE: () => R(0, 0, 30, 30, '#fff') + R(12.5, 0, 5, 30, '#ff0000') + R(0, 12.5, 30, 5, '#ff0000'),
    IL: () => R(0, 0, 30, 30, '#fff') + R(0, 4, 30, 3.5, '#0038b8') + R(0, 22.5, 30, 3.5, '#0038b8') + '<path fill="none" stroke="#0038b8" stroke-width="1.2" d="m15 10 4.3 7.5h-8.6zM15 20l4.3-7.5h-8.6z"/>',
    BD: () => R(0, 0, 30, 30, '#006a4e') + C(14, 15, 6.5, '#f42a41'),
    PK: () => R(0, 0, 30, 30, '#01411c') + R(0, 0, 8, 30, '#fff') + moon(18, 15.5, 5.5, '#fff', '#01411c', 1.8) + star(21.5, 12, 2, '#fff', 20),
    PH: () => rows('#0038a8', '#ce1126') + '<path fill="#fff" d="M0 0l17 15L0 30z"/>' + C(6.5, 15, 2.6, '#fcd116'),
  };
  const drawn = {};
  /** The flag of a country as an <svg>, or '' when it isn't drawn here. */
  function draw(cc) {
    if (!(cc in drawn)) drawn[cc] = DRAW[cc] ? `<svg class="fs" viewBox="0 0 30 30" width="100%" height="100%" style="display:block">${DRAW[cc]()}</svg>` : '';
    return drawn[cc];
  }

  /** Short code for the badge: "ES", "ZH", "TW" for Traditional Chinese, "YUE" for Cantonese. */
  function badgeText(lang) {
    const l = norm(lang);
    if (l === 'zh-TW') return 'TW';
    if (l === 'zh-CN') return 'ZH';
    return l.split('-')[0].toUpperCase().slice(0, 3);
  }

  function flagHTML(lang, cls) {
    const f = flagFor(lang);
    const c = 'flag' + (cls ? ' ' + cls : '');
    const esc = SL.esc || ((s) => String(s).replace(/[&<>"']/g, ''));
    const svg = draw(f.cc);
    if (svg) return `<span class="${esc(c)}" aria-hidden="true">${svg}</span>`;
    if (f.emoji && flagsWork()) return `<span class="${esc(c)}" aria-hidden="true"><span class="fe">${f.emoji}</span></span>`;
    const t = badgeText(lang);
    return `<span class="${esc(c)} code${t.length > 2 ? ' c3' : ''}" aria-hidden="true">${esc(t)}</span>`;
  }

  SL.flagFor = flagFor;
  SL.flagsWork = flagsWork;
  SL.flagHTML = flagHTML;
})(typeof globalThis !== 'undefined' ? globalThis : self);
