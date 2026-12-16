/* Subling — words the recognizer gets wrong, corrected once and remembered (settings.madeFixes).
 * { lang: { 'twitch:<channel>' | '*': { heard: right } } }: small on purpose, all the settings
 * together have 8 KB where the browser syncs them.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const esc = (s) => SL.esc(s);

  const MAX_TEXT = 40; // characters of one correction
  const MAX_EACH = 40; // corrections for one channel
  const MAX_ALL = 2600; // bytes altogether
  const HAN = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]/u;

  const tidy = (s) => String(s == null ? '' : s).normalize('NFC').replace(/[\u0000-\u001f\u200b-\u200f\u2028-\u202e\ufeff]/g, '').replace(/’/g, "'").replace(/\s+/g, ' ').trim();
  /** What was heard, as it is kept: without capitals, and without the marks around it. */
  const keyOf = (s) => tidy(s).toLowerCase().replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, '');
  const okKey = (k) => k === '*' || /^(twitch|kick|youtube):[\w-]{1,60}$/.test(k);
  const bytes = (o) => new TextEncoder().encode(JSON.stringify(o)).length;

  /** Only what we wrote ourselves, at its size: settings also come from backups and sync. */
  function clean(all) {
    const out = {};
    if (!all || typeof all !== 'object' || Array.isArray(all)) return out;
    for (const lang of Object.keys(all)) {
      if (!/^[a-z]{2,3}(-[A-Za-z]{2,4})?$/.test(lang) || !all[lang] || typeof all[lang] !== 'object') continue;
      for (const key of Object.keys(all[lang])) {
        const m = all[lang][key];
        if (!okKey(key) || !m || typeof m !== 'object') continue;
        const list = [];
        for (const h of Object.keys(m)) {
          const heard = keyOf(h);
          const right = typeof m[h] === 'string' ? tidy(m[h]) : '';
          if (heard && right && heard.length <= MAX_TEXT && right.length <= MAX_TEXT && heard !== '__proto__') list.push([heard, right]);
        }
        if (list.length) (out[lang] = out[lang] || {})[key] = Object.fromEntries(list.slice(-MAX_EACH));
      }
    }
    return out;
  }
  /** Too much for the settings: the oldest of the longest list go first. */
  function fit(all) {
    while (bytes(all) > MAX_ALL) {
      let big = null;
      for (const l of Object.keys(all)) for (const k of Object.keys(all[l])) if (!big || Object.keys(all[l][k]).length > Object.keys(all[big[0]][big[1]]).length) big = [l, k];
      if (!big) break;
      const m = all[big[0]][big[1]];
      delete m[Object.keys(m)[0]];
      if (!Object.keys(m).length) delete all[big[0]][big[1]];
      if (!Object.keys(all[big[0]]).length) delete all[big[0]];
    }
    return all;
  }

  // What the recognizer always hears wrong in some games, where the word it writes makes no sense.
  const GAMES = [[/rocket league|valorant|counter-strike|fortnite|call of duty|apex legends|overwatch|pubg/i, { fr: { botte: 'bot', bottes: 'bots' } }]];
  function known(lang) {
    let game = '';
    try {
      game = ((SL.Stream && SL.Stream.info()) || {}).game || '';
    } catch {}
    const g = game && GAMES.find(([re]) => re.test(game));
    return (g && g[1][lang]) || null;
  }

  let from = null; // the settings object the cache was made from
  let all = {};
  const cache = new Map(); // lang|key → { re, map } | null
  function rules(lang, key) {
    const now = SL.S && SL.S.madeFixes;
    if (now !== from) {
      from = now;
      all = clean(now);
      cache.clear();
    }
    const built = known(lang);
    const id = `${lang}|${key}|${built ? 1 : 0}`;
    if (cache.has(id)) return cache.get(id);
    const of = all[lang] || {};
    const map = new Map(Object.entries(built || {}));
    for (const [h, r] of Object.entries(of['*'] || {})) map.set(h, r);
    if (key !== '*') for (const [h, r] of Object.entries(of[key] || {})) map.set(h, r); // the channel's own first
    let r = null;
    if (map.size) {
      const part = (h) => {
        const p = h.replace(/[.*+?^${}()|[\]\\/-]/g, '\\$&').replace(/'/g, "['’]").replace(/ /g, '\\s+');
        return HAN.test(h) ? p : `(?<![\\p{L}\\p{M}\\p{N}])${p}(?![\\p{L}\\p{M}\\p{N}])`;
      };
      try {
        // The longest first, all in one pass: a correction is never corrected again.
        r = { map, re: new RegExp([...map.keys()].sort((a, b) => b.length - a.length).map(part).join('|'), 'giu') };
      } catch {}
    }
    cache.set(id, r);
    return r;
  }

  /** `right` with the capitals of what it replaces: “Beaux” → “Bots”, at the start of a line. */
  function cased(was, right) {
    if (right !== right.toLowerCase()) return right; // written with its own (a name)
    const l = was.replace(/[^\p{L}]/gu, '');
    if (l.length > 1 && l === l.toUpperCase() && l !== l.toLowerCase()) return right.toUpperCase();
    const a = was[0];
    return a !== a.toLowerCase() ? right[0].toUpperCase() + right.slice(1) : right;
  }

  /** One Chinese character on its own is corrected only where it is a word by itself. */
  function alone(text, at, len, lang) {
    try {
      for (const s of new Intl.Segmenter(lang, { granularity: 'word' }).segment(text)) if (s.index <= at && at < s.index + s.segment.length) return s.index === at && s.segment.length === len;
    } catch {}
    return true;
  }

  /** Words → the stretches that differ: [{ heard, right }], each with a neighbour when it needs one. */
  function changes(before, after, lang) {
    const toks = (s) => SL.tokenize(tidy(s), lang).filter((t) => t.w).map((t) => t.t);
    const A = toks(before);
    const B = toks(after);
    const same = (a, b) => a.toLowerCase() === b.toLowerCase();
    const L = Array.from({ length: A.length + 1 }, () => new Array(B.length + 1).fill(0));
    for (let i = A.length - 1; i >= 0; i--) for (let j = B.length - 1; j >= 0; j--) L[i][j] = same(A[i], B[j]) ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1]);
    const join = (list) => list.join(HAN.test(list.join('')) ? '' : ' ').replace(/' /g, "'");
    const out = [];
    let i = 0;
    let j = 0;
    while (i < A.length || j < B.length) {
      if (i < A.length && j < B.length && same(A[i], B[j])) {
        i++;
        j++;
        continue;
      }
      const a = i;
      const b = j;
      while ((i < A.length || j < B.length) && !(i < A.length && j < B.length && same(A[i], B[j]))) {
        if (j >= B.length || (i < A.length && L[i + 1][j] >= L[i][j + 1])) i++;
        else j++;
      }
      out.push({ a, i, b, j });
    }
    const real = (w) => {
      const k = w.toLowerCase();
      const W = SL.Words;
      return k.length <= (HAN.test(k) ? 1 : 3) || !!(SL.madeCommon && SL.madeCommon(k, lang)) || !!(W && SL.sameLang(W.lang, lang) && ((W.fam && W.fam.has(k)) || (W.levelSet && W.levelSet.has(k))));
    };
    return out
      .map(({ a, i, b, j }) => {
        // Nothing to find again, or an everyday word that is often right: with the words beside it.
        const thin = () => i === a || j === b || (i - a === 1 && real(A[a]));
        for (let side = 0; side < 4 && thin(); side++) {
          if (side % 2 === 0 ? a > 0 && b > 0 : i < A.length && j < B.length) side % 2 === 0 ? (a--, b--) : (i++, j++);
        }
        if (thin()) return { heard: '', right: '', words: 0 };
        return { heard: keyOf(join(A.slice(a, i))), right: join(B.slice(b, j)), words: i - a };
      })
      .filter((x) => x.heard && x.right && x.words <= 5 && x.heard.length <= MAX_TEXT && x.right.length <= MAX_TEXT && x.heard !== keyOf(x.right));
  }

  // ---------- the small box where a line is corrected ----------
  const CSS = `
.sl-fix{position:absolute;left:50%;bottom:calc(var(--bottom,9%) + 5.2em);transform:translateX(-50%);z-index:5;width:min(520px,calc(100% - 24px));box-sizing:border-box;padding:12px;border-radius:12px;background:#1c1c1e;border:1px solid rgba(255,255,255,.1);box-shadow:0 12px 32px rgba(0,0,0,.4);color:#f2f2f7;font:13px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;text-align:left;pointer-events:auto}
.sl-fix label{display:block;margin-bottom:6px;color:#aeaeb2}
.sl-fix input{width:100%;box-sizing:border-box;height:36px;padding:0 10px;border-radius:8px;border:1px solid rgba(255,255,255,.14);background:#2c2c2e;color:#fff;font:500 16px/1 inherit;font-family:inherit;outline:none}
.sl-fix input:focus{border-color:var(--sl-accent,#0a84ff)}
.sl-fix .fxw{margin:8px 2px 0;min-height:18px;color:#aeaeb2;font-size:12.5px}
.sl-fix .fxw b{color:#f2f2f7;font-weight:600}
.sl-fix .fxb{display:flex;align-items:center;gap:6px;margin-top:10px}
.sl-fix .fxb .sp{flex:1}
.sl-fix .fxs{display:inline-flex;padding:2px;border-radius:8px;background:rgba(255,255,255,.08)}
.sl-fix .fxs button{height:26px;padding:0 10px;border-radius:6px;font-size:12px;font-weight:500;color:#aeaeb2}
.sl-fix .fxs button[aria-pressed=true]{background:rgba(255,255,255,.2);color:#fff}
.sl-fix .fb{height:30px;padding:0 12px;border-radius:7px;background:#2c2c2e;color:#f2f2f7;font-weight:500}
.sl-fix .fb:hover{background:#3a3a3c}
.sl-fix .fb.pri{background:var(--sl-accent,#0a84ff);color:#fff}`;
  let box = null;
  function close() {
    if (!box) return;
    const b = box;
    box = null;
    b.el.remove();
    b.offKey();
  }
  /**
   * Correct a line made from the sound: the whole line to type over, with `word` picked when given.
   * What changed is put right in this line, remembered, and told to the recognizer.
   */
  function ask(word, cue) {
    const p = SL.player;
    if (!p || !p.stage || !cue) return false;
    close();
    const lang = SL.normLang(p.lang());
    const key = SL.Stream.key();
    const inf = SL.Stream.info();
    const who = (inf && inf.name) || 'this channel';
    const before = tidy(cue.text);
    let scope = key;
    const el = document.createElement('div');
    el.className = 'sl-fix';
    el.setAttribute('role', 'dialog');
    el.setAttribute('aria-label', 'Correct this line');
    el.innerHTML = `<style>${CSS}</style><label for="sl-fix-in">What was really said?</label><input id="sl-fix-in" lang="${esc(lang)}" spellcheck="false" autocomplete="off" maxlength="300">
<p class="fxw" aria-live="polite"></p>
<div class="fxb">${key === '*' ? '' : `<span class="fxs" role="group" aria-label="Remember it"><button data-fx="here" aria-pressed="true">For ${esc(String(who).slice(0, 24))}</button><button data-fx="all" aria-pressed="false">Everywhere</button></span>`}<span class="sp"></span><button class="fb" data-fx="no">Cancel</button><button class="fb pri" data-fx="ok">Correct</button></div>`;
    const inp = el.querySelector('input');
    const tell = el.querySelector('.fxw');
    inp.value = before;
    const show = () => {
      const c = tidy(inp.value) === before ? [] : changes(before, inp.value, lang).slice(0, 3);
      tell.innerHTML = c.length ? 'From now on: ' + c.map((x) => `“${esc(x.heard)}” → <b>${esc(x.right)}</b>`).join(', ') : tidy(inp.value) === before ? 'Change the word that is wrong.' : 'Only this line will change.';
    };
    show();
    const ok = () => {
      const after = tidy(inp.value);
      close();
      if (!after || after === before) return;
      const c = changes(before, after, lang).slice(0, 3);
      if (SL.Made.correct) SL.Made.correct(cue, after);
      if (!c.length) return;
      addAll(c, lang, scope).then(
        () => SL.toast(c.length === 1 ? `“${c[0].heard}” will be “${c[0].right}” from now on` : 'Corrections saved', 'ok'),
        (e) => SL.toast(String((e && e.message) || e), 'error')
      );
    };
    el.addEventListener('input', show);
    el.addEventListener('mousedown', (e) => e.stopPropagation());
    el.addEventListener('dblclick', (e) => e.stopPropagation());
    el.addEventListener('click', (e) => {
      e.stopPropagation();
      const b = e.target.closest('[data-fx]');
      if (!b) return;
      e.preventDefault();
      const a = b.dataset.fx;
      if (a === 'ok') return ok();
      if (a === 'no') return close();
      scope = a === 'all' ? '*' : key;
      el.querySelectorAll('.fxs button').forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
      inp.focus({ preventScroll: true });
    });
    el.addEventListener('keydown', (e) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'Enter' && e.target === inp) {
        e.preventDefault();
        ok();
      } else if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        close();
      }
    });
    const away = (e) => !SL.evPath(e).includes(el) && close();
    document.addEventListener('pointerdown', away, true);
    box = { el, cue, offKey: () => document.removeEventListener('pointerdown', away, true) };
    p.stage.appendChild(el);
    try {
      inp.focus({ preventScroll: true });
      const at = word ? before.toLowerCase().indexOf(tidy(word).toLowerCase()) : -1;
      if (at >= 0) inp.setSelectionRange(at, at + tidy(word).length);
      else inp.setSelectionRange(before.length, before.length);
    } catch {}
    return true;
  }

  async function addAll(list, lang, key) {
    const l = SL.normLang(lang);
    const k = okKey(key) ? key : '*';
    const next = clean((await SL.getSettings()).madeFixes);
    const m = ((next[l] = next[l] || {})[k] = next[l][k] || {});
    for (const { heard, right } of list) {
      const h = keyOf(heard);
      const r = tidy(right);
      if (!h || !r || h.length > MAX_TEXT || r.length > MAX_TEXT || h === '__proto__') continue;
      delete m[h]; // the newest last
      m[h] = r;
    }
    await save(clean(next));
  }
  async function save(next) {
    await SL.setSettings({ madeFixes: fit(next) });
  }

  SL.Fixes = {
    clean,
    changes,
    ask,
    close,
    /** The line being corrected, so it isn't changed meanwhile. */
    cue: () => (box ? box.cue : null),
    /** Recognized text with the channel's corrections, then everyone's. */
    apply(text, lang, key) {
      const l = SL.normLang(lang);
      const r = text ? rules(l, key || '*') : null;
      if (!r) return text;
      return text.replace(r.re, (m, at) => {
        const right = r.map.get(keyOf(m));
        if (!right || (m.length === 1 && HAN.test(m) && !alone(text, at, 1, l))) return m;
        return cased(m, right);
      });
    },
    /** The right words of this channel and of everyone, for the recognizer. */
    rights(lang, key) {
      const r = rules(SL.normLang(lang), key || '*');
      return r ? [...new Set(r.map.values())].reverse() : [];
    },
    /** Remember `right` for `heard` on this channel ('*': everywhere). */
    add: (heard, right, lang, key) => addAll([{ heard, right }], lang, key),
    async remove(heard, lang, key) {
      const l = SL.normLang(lang);
      const next = clean((await SL.getSettings()).madeFixes);
      if (!next[l] || !next[l][key]) return;
      delete next[l][key][keyOf(heard)];
      await save(clean(next));
    },
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
