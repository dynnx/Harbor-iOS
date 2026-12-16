/* Subling — the "I want to learn" sheet, shared by the popup, settings, library and reader.
 * The learning language changes only here (owner 2026-12-07: "not easily changed"): a round flag
 * opens the sheet; leaving a language that has saved words asks first.
 *
 * SL.LangSheet.open({ full, showNative, showLevel, onGraph, onChange(settings) })
 *   showLevel: "My level" for the language being learned; onGraph adds "See the graph…" to it
 * SL.LangSheet.counts()            -> { lang: { known, learning, ignored, total } }
 * SL.LangSheet.shortName(code)     -> "Chinese" for zh-CN, "Spanish" …
 * SL.LangSheet.POPULAR
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const api = SL.api;

  const POPULAR = ['es', 'fr', 'de', 'it', 'pt', 'ja', 'ko', 'zh-CN', 'yue', 'ru', 'ar', 'hi', 'tr', 'nl', 'sv', 'pl', 'vi', 'th', 'id', 'en'];
  const SHORT = { 'zh-CN': 'Chinese', 'zh-TW': 'Chinese (Trad.)', ht: 'Haitian', fil: 'Filipino' };
  const shortName = (code) => SHORT[code] || SL.langName(code).replace(/\s*\(.*\)$/, '');
  const fold = (s) => String(s || '').normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  const STAR = '<span class="ls-star" title="You have words in this language"><svg viewBox="0 0 24 24"><path d="M12 2.8l2.8 5.7 6.3.9-4.55 4.43 1.07 6.27L12 17.15l-5.62 2.95 1.07-6.27L2.9 9.4l6.3-.9z"/></svg></span>';
  const X = '<svg viewBox="0 0 24 24"><path d="M18 6 6 18M6 6l12 12"/></svg>';
  const SEARCH = '<svg viewBox="0 0 24 24"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/></svg>';

  /** Saved words per language: { lang: { known, learning, ignored, total } }. */
  async function counts() {
    let keys = null;
    try {
      keys = api.storage.local.getKeys ? await api.storage.local.getKeys() : null;
    } catch {}
    const got = keys ? await api.storage.local.get(keys.filter((k) => k.startsWith('w:'))) : await api.storage.local.get(null);
    const out = {};
    for (const [k, v] of Object.entries(got)) {
      if (!k.startsWith('w:') || !v || typeof v !== 'object') continue;
      const c = { known: 0, learning: 0, ignored: 0, total: 0 };
      for (const s of Object.values(v)) {
        c.total++;
        if (s === 2) c.known++;
        else if (s === 1) c.learning++;
        else if (s === 3) c.ignored++;
      }
      if (c.total) out[k.slice(2)] = c;
    }
    return out;
  }

  const nativeOptions = () =>
    SL.LANGS.slice()
      .sort((a, b) => a.name.localeCompare(b.name))
      .map((l) => `<option value="${SL.esc(l.code)}">${SL.esc(l.name)}${l.native !== l.name ? ' — ' + SL.esc(l.native) : ''}</option>`)
      .join('');

  let state = null; // { back, S, wc, opts, lastFocus }

  function close() {
    if (!state) return;
    const st = state;
    state = null;
    st.back.remove();
    document.removeEventListener('keydown', st.onKey, true);
    for (const el of st.inerted) {
      el.inert = false;
      el.removeAttribute('aria-hidden');
    }
    if (st.lastFocus && st.lastFocus.focus) st.lastFocus.focus();
  }

  async function open(opts = {}) {
    close();
    const S = await SL.getSettings();
    const wc = await counts();
    const back = document.createElement('div');
    back.className = 'ls-back' + (opts.full ? ' full' : '');
    back.innerHTML = `<div class="ls-sheet" role="dialog" aria-modal="true" aria-labelledby="lsTitle">
  <div class="ls-head"><h2 id="lsTitle">I want to learn</h2><button class="ls-x" data-ls="close" aria-label="Close">${X}</button></div>
  <div class="ls-body">
    <label class="ls-search">${SEARCH}<input type="search" placeholder="Search languages" autocomplete="off" spellcheck="false" aria-label="Search languages"></label>
    <div class="ls-grid" role="listbox" aria-label="Popular languages"></div>
    <div class="ls-sec">All languages</div>
    <div class="ls-list" role="listbox" aria-label="All languages"></div>
  </div>
  ${
    opts.showNative || opts.showLevel
      ? `<div class="ls-foot">${
          opts.showLevel
            ? `<label class="ls-fr" title="The most common words of the language count as known: only the rest get underlines and translations. Nothing is marked; words you set keep their status."><span class="lbl">My level</span><select id="lsLevel"></select></label>`
            : ''
        }${opts.showNative ? `<label class="ls-fr"><span class="lbl">I speak</span><span class="nflag"></span><select id="lsNative" aria-label="I speak">${nativeOptions()}</select></label>` : ''}</div>`
      : ''
  }
</div>`;
    const inerted = [...document.body.children].filter((el) => !el.inert && el.tagName !== 'SCRIPT');
    for (const el of inerted) {
      el.inert = true;
      el.setAttribute('aria-hidden', 'true');
    }
    document.body.appendChild(back);
    const q = (sel) => back.querySelector(sel);
    state = { back, S, wc, opts, lastFocus: document.activeElement, inerted, onKey: null };

    const render = () => {
      const S = state.S;
      const cur = SL.normLang(S.targetLang);
      const has = (c) => !!state.wc[c];
      const query = fold(q('.ls-search input').value.trim());
      const mine = [cur]
        .concat(Object.keys(state.wc))
        .filter((c, i, a) => c && a.indexOf(c) === i && !POPULAR.includes(c) && SL.LANGS.some((l) => l.code === c));
      q('.ls-grid').hidden = !!query;
      q('.ls-grid').innerHTML = mine
        .concat(POPULAR)
        .map((c) => {
          const info = SL.langInfo(c);
          return `<button class="ls-lang${c === cur ? ' on' : ''}" role="option" aria-selected="${c === cur}" data-code="${SL.esc(c)}" title="${SL.esc(info.name)}${
            info.native !== info.name ? ' — ' + SL.esc(info.native) : ''
          }${has(c) ? ` · ${state.wc[c].total.toLocaleString()} words` : ''}">${SL.flagHTML(c)}${has(c) ? STAR : ''}<span class="nm">${SL.esc(shortName(c))}</span></button>`;
        })
        .join('');
      const all = SL.LANGS.slice()
        .sort((a, b) => a.name.localeCompare(b.name))
        .filter((l) => !query || fold(l.name).includes(query) || fold(l.native).includes(query) || l.code.toLowerCase() === query);
      q('.ls-sec').textContent = query ? (all.length ? `${all.length} language${all.length === 1 ? '' : 's'}` : 'No matches') : 'All languages';
      q('.ls-list').hidden = !all.length;
      q('.ls-list').innerHTML = all
        .map(
          (l) =>
            `<button class="ls-li${l.code === cur ? ' on' : ''}" role="option" aria-selected="${l.code === cur}" data-code="${SL.esc(l.code)}">${SL.flagHTML(l.code)}<span class="nm">${SL.esc(l.name)}${
              l.native !== l.name ? `<span>${SL.esc(l.native)}</span>` : ''
            }</span>${has(l.code) ? `<span class="cnt">${state.wc[l.code].total.toLocaleString()}</span>${STAR}` : ''}${l.code === cur ? '<span class="check" aria-hidden="true">✓</span>' : ''}</button>`
        )
        .join('');
      const lev = q('#lsLevel');
      if (lev) {
        // The language's most common words count as known (SL.levelWords); nothing is marked.
        const L = SL.WORD_LEVELS;
        lev.innerHTML = L.map((n, i) => `<option value="${i}">${i ? `${i} · the ${n.toLocaleString()} most common words` : 'Off · every word is new'}</option>`).join('') + (opts.onGraph ? '<option value="graph">See the graph…</option>' : '');
        lev.value = String(Math.max(0, Math.min(L.length - 1, Math.round(+(S.knownLevel || {})[cur]) || 0)));
        lev.setAttribute('aria-label', `My level in ${shortName(cur)}`);
      }
      const sel = q('#lsNative');
      if (sel) {
        sel.value = S.nativeLang;
        q('.ls-foot .nflag').innerHTML = SL.flagHTML(S.nativeLang);
      }
    };
    state.render = render;
    render();

    async function apply(code) {
      const S = state.S;
      const patch = { targetLang: code };
      // Learning the language you speak makes no sense: swap the two.
      if (SL.normLang(code) === SL.normLang(S.nativeLang)) patch.nativeLang = S.targetLang;
      const next = await SL.setSettings(patch);
      const cb = state.opts.onChange;
      close();
      if (cb) cb(next);
    }

    function confirmSwitch(code) {
      const S = state.S;
      const from = SL.normLang(S.targetLang);
      const c = state.wc[from];
      const box = document.createElement('div');
      box.className = 'ls-confirm';
      box.setAttribute('role', 'alertdialog');
      box.setAttribute('aria-labelledby', 'lsConfTitle');
      const swap = SL.normLang(code) === SL.normLang(S.nativeLang);
      box.innerHTML = `<div class="pair">${SL.flagHTML(from)}<span class="arrow" aria-hidden="true">→</span>${SL.flagHTML(code)}</div>
  <h3 id="lsConfTitle">Switch to ${SL.esc(shortName(code))}?</h3>
  <p>Your ${c.total.toLocaleString()} ${SL.esc(shortName(from))} word${c.total === 1 ? '' : 's'} stay saved. Come back to ${SL.esc(shortName(from))} any time from the flag.${
    swap ? ` You speak ${SL.esc(shortName(code))}, so translations will go to ${SL.esc(shortName(from))}.` : ''
  }</p>
  <div class="btns"><button class="btn" data-ls="cancel">Cancel</button><button class="btn primary" data-ls="ok">Switch</button></div>`;
      q('.ls-sheet').appendChild(box);
      box.querySelector('[data-ls="ok"]').focus();
      box.addEventListener('click', (e) => {
        const b = e.target.closest('[data-ls]');
        if (!b) return;
        e.stopPropagation();
        if (b.dataset.ls === 'ok') apply(code);
        else {
          box.remove();
          const on = q(`[data-code="${CSS.escape(code)}"]`);
          if (on) on.focus();
        }
      });
    }

    function pick(code) {
      const cur = SL.normLang(state.S.targetLang);
      if (SL.normLang(code) === cur) return close();
      if (state.wc[cur] && state.wc[cur].total) return confirmSwitch(code);
      apply(code);
    }

    back.addEventListener('mousedown', (e) => {
      if (e.target === back && !opts.full) close();
    });
    back.addEventListener('click', (e) => {
      const b = e.target.closest('[data-code],[data-ls="close"]');
      if (!b || q('.ls-confirm')) return;
      if (b.dataset.ls === 'close') close();
      else pick(b.dataset.code);
    });
    const input = q('.ls-search input');
    input.addEventListener('input', render);
    input.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && input.value.trim()) {
        const first = q('.ls-list .ls-li');
        if (first) pick(first.dataset.code);
      }
    });
    const lev = q('#lsLevel');
    if (lev)
      lev.addEventListener('change', async () => {
        if (lev.value === 'graph') return render(), opts.onGraph();
        const map = Object.assign({}, state.S.knownLevel || {});
        const cur = SL.normLang(state.S.targetLang);
        if (+lev.value) map[cur] = +lev.value;
        else delete map[cur];
        const next = await SL.setSettings({ knownLevel: map });
        if (!state) return;
        state.S = next;
        if (state.opts.onChange) state.opts.onChange(next);
      });
    const sel = q('#lsNative');
    if (sel)
      sel.addEventListener('change', async () => {
        const S = state.S;
        const patch = { nativeLang: sel.value };
        if (SL.normLang(sel.value) === SL.normLang(S.targetLang)) patch.targetLang = S.nativeLang;
        state.S = await SL.setSettings(patch);
        render();
        if (state.opts.onChange) state.opts.onChange(state.S);
      });
    state.onKey = (e) => {
      if (e.key !== 'Escape' || !state) return;
      e.preventDefault();
      e.stopPropagation();
      const conf = q('.ls-confirm');
      if (conf) conf.remove();
      else if (input.value && document.activeElement === input) {
        input.value = '';
        render();
      } else close();
    };
    document.addEventListener('keydown', state.onKey, true);
    q('.ls-body').scrollTop = 0;
    setTimeout(() => {
      const on = q('.ls-grid .ls-lang.on');
      (on || input).focus();
    });
  }

  SL.LangSheet = { open, close, counts, shortName, POPULAR, isOpen: () => !!state };
})(typeof globalThis !== 'undefined' ? globalThis : self);
