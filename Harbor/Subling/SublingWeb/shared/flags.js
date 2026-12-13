/* Subling — a country flag for each language, for the language pickers.
 * SL.flagFor(lang) -> { emoji, cc }   (cc '' and emoji '' when no single country fits)
 * SL.flagsWork()   -> false where flag emoji don't render (Windows shows two letters instead)
 * SL.flagHTML(lang, cls) -> '<span class="flag …">' with the emoji, or a two-letter code badge.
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
    if (f.emoji && flagsWork()) return `<span class="${esc(c)}" aria-hidden="true"><span class="fe">${f.emoji}</span></span>`;
    const t = badgeText(lang);
    return `<span class="${esc(c)} code${t.length > 2 ? ' c3' : ''}" aria-hidden="true">${esc(t)}</span>`;
  }

  SL.flagFor = flagFor;
  SL.flagsWork = flagsWork;
  SL.flagHTML = flagHTML;
})(typeof globalThis !== 'undefined' ? globalThis : self);
