/* Subling — Search everything: one box for actions, settings, words, cards, videos, bookmarks and
 * pages. The toolbar menu shows it full size; on Subling's pages it is a dialog (Ctrl/⌘ K, or
 * Search in the sidebar, ui/nav.js). Nothing leaves the browser: it reads Subling's own storage.
 * Needs ui/icons.js, ui/settings-schema.js and ui/settings-ui.js.
 *
 * SL.Palette.open({ full, query, actions, go, openSetting, onLang })
 *   actions      more actions for this page: [{ icon, label, hint?, find?, run }]
 *   go(path)     opens one of Subling's pages ('cards/cards.html#study')
 *   openSetting  opens a settings row: ({ group, section, item })
 *   onLang(S)    the learning language changed
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const api = SL.api;
  const doc = g.document;
  const esc = (s) => SL.esc(s);
  const fold = (s) => String(s || '').normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  const isMac = /mac/i.test((navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || '');
  const STATUS = ['New', 'Learning', 'Known', 'Ignored'];
  const PER = { Actions: 5, Settings: 5, Words: 5, Cards: 4, Videos: 4, Bookmarks: 4, Pages: 8 };

  let open_ = null; // { back, items, at, close }

  /** How well `text` (folded) answers the query: 4 the same, 3 starts with it, 2 a word starts with it, 1 has it, 0 no. */
  function score(text, q) {
    const i = text.indexOf(q);
    if (i < 0) return 0;
    if (text === q) return 4;
    if (!i) return 3;
    return /[\s·,.:;(“"'’\-/]/.test(text[i - 1]) ? 2 : 1;
  }
  /** The best score of several texts, or of all the query's words spread over them. */
  function match(texts, q) {
    const t = texts.filter(Boolean).map(fold);
    const best = Math.max(0, ...t.map((x) => score(x, q)));
    if (best) return best;
    const words = q.split(/\s+/);
    return words.length > 1 && words.every((w) => t.some((x) => x.includes(w))) ? 1 : 0;
  }

  async function data() {
    const S = await SL.getSettings();
    const lang = SL.normLang(S.targetLang);
    const got = await api.storage.local.get(['w:' + lang, 'deck', 'bookmarks', 'recent']);
    const deck = Object.values(got.deck || {}).filter((c) => c && c.id && !c.deleted);
    const marks = Object.values(got.bookmarks || {})
      .filter((b) => b && b.id && !b.deleted)
      .sort((a, b) => (b.ts || 0) - (a.ts || 0));
    const videos = (Array.isArray(got.recent) ? got.recent : []).filter((r) => r && r.used && r.url);
    const meaning = new Map();
    for (const c of deck) if (c.word && SL.normLang(c.lang) === lang && c.wordTranslation) meaning.set(SL.normWord(c.word, lang), c.wordTranslation);
    const sum = (await SL.send('cards.summary', {}).catch(() => null)) || {};
    const due = (sum[lang] && sum[lang].due) || 0;
    return { S, lang, words: got['w:' + lang] || {}, deck, marks, videos, meaning, due };
  }

  const PAGES = [
    ['home', 'Home', 'home/home.html', 'progress streak goal practice'],
    ['cards', 'Cards', 'cards/cards.html', 'study review flashcards anki'],
    ['words', 'Words', 'library/library.html#words', 'vocabulary known learning list'],
    ['bookmark', 'Bookmarks', 'library/library.html#bookmarks', 'saved lines'],
    ['clock', 'History', 'library/library.html#history', 'looked up lookups'],
    ['reader', 'Reader', 'reader/reader.html', 'read text article'],
    ['gear', 'Settings', 'options/options.html', 'options preferences'],
    ['help', 'Guide', 'options/options.html#welcome', 'help get started how'],
  ];

  function actions(D, o) {
    const { S } = D;
    const name = SL.LangSheet ? SL.LangSheet.shortName(D.lang) : SL.langName(D.lang);
    const set = (patch) => () => SL.setSettings(patch);
    const tr = S.hideSecondary || S.translationMode === 'hide' ? 'hide' : S.translationMode === 'blur' ? 'blur' : 'show';
    const TR = { show: ['Show the translation', 'Shown'], blur: ['Blur the translation', 'Blurred'], hide: ['Hide the translation', 'Hidden'] };
    const gl = ['unknown', 'all'].includes(S.wordGlosses) ? S.wordGlosses : 'none';
    const GL = { none: ['No translations under words', 'off'], unknown: ['Translations under new words', 'under new words'], all: ['Translations under all words', 'under all words'] };
    const dark = doc.documentElement.dataset.theme === 'dark' || (doc.documentElement.dataset.theme !== 'light' && matchMedia('(prefers-color-scheme: dark)').matches);
    const out = (o.actions || []).slice();
    if (D.due) out.push({ icon: 'cards', label: `Study ${D.due.toLocaleString()} card${D.due === 1 ? '' : 's'}`, hint: `Due now in ${name}`, find: 'review anki flashcards practice', run: () => o.go('cards/cards.html#study') });
    for (const k of ['blur', 'show', 'hide'])
      if (k !== tr) out.push({ icon: 'translate', label: TR[k][0], hint: TR[tr][1] + ' now', find: 'subtitles second line', run: set({ translationMode: k, hideSecondary: false }) });
    for (const k of ['unknown', 'all', 'none']) if (k !== gl) out.push({ icon: 'words', label: GL[k][0], hint: `Now: ${GL[gl][1]}`, find: 'word translations meanings glosses', run: set({ wordGlosses: k }), later: true });
    out.push({ icon: 'search', label: `Find ${name} videos`, hint: 'YouTube videos with subtitles', find: 'watch youtube new', run: () => api.tabs.create({ url: SL.findVideosUrl(D.lang) }).then(o.left, o.left) });
    if (SL.LangSheet) out.push({ icon: 'globe', label: 'Change language', hint: `Learning ${name}`, find: 'learn speak native target', run: () => SL.LangSheet.open({ full: !!o.full, showNative: true, showLevel: true, onChange: o.onLang }) });
    out.push({ icon: dark ? 'sun' : 'moon', label: dark ? 'Use the light look' : 'Use the dark look', hint: 'Subling’s pages and menu', find: 'theme appearance mode night', run: set({ theme: dark ? 'light' : 'dark' }) });
    for (const [v, n, what] of SL.PLAY_MODES || []) if (v !== (S.playMode || 'default')) out.push({ icon: 'play', label: `Play mode: ${n}`, hint: what, run: set({ playMode: v }), later: true });
    out.push({ icon: 'power', label: S.enabled ? 'Turn Subling off' : 'Turn Subling on', hint: S.enabled ? 'Everywhere, until you turn it on' : '', find: 'disable enable stop', run: set({ enabled: !S.enabled }), later: true });
    return out;
  }

  /** Everything that answers q, in groups, the best group first. */
  function find(D, o, q0) {
    const q = fold(q0).trim();
    const groups = [];
    const add = (title, list) => {
      const l = list
        .filter((x) => x.s > 0)
        .sort((a, b) => b.s - a.s)
        .slice(0, PER[title]);
      if (l.length) groups.push({ title, list: l, top: l[0].s, n: groups.length });
    };
    const acts = actions(D, o);
    const pages = PAGES.map(([icon, label, path, words]) => ({ icon, label, find: words, run: () => o.go(path) }));
    if (!q) {
      return [
        { title: 'Actions', list: acts.filter((a) => !a.later).slice(0, 5) },
        { title: 'Pages', list: pages },
      ];
    }
    // An action found by its label beats one found by its hint or other words.
    const rate = (x) => ({ ...x, s: match([x.label], q) || (match([x.hint, x.find], q) ? 0.5 : 0) });
    add('Actions', acts.map(rate));
    add(
      'Settings',
      SL.SettingsUI.find(q).map((f) => {
        const label = f.item ? f.item.label : f.group.title;
        const where = f.item ? [f.group.title, f.section && f.section.title].filter((x, i, a) => x && a.indexOf(x) === i).join(' › ') : f.group.sub || '';
        return { icon: f.group.icon, label, hint: where, s: match([label], q) || 0.6, run: () => o.openSetting(f) };
      })
    );
    const words = [];
    for (const w in D.words) {
      const s = score(fold(w), q);
      if (s) words.push({ w, s });
      if (words.length > 4000) break;
    }
    words.sort((a, b) => b.s - a.s || a.w.length - b.w.length);
    const seen = new Set(words.slice(0, 20).map((x) => x.w));
    for (const [w, m] of D.meaning) if (!seen.has(w) && D.words[w] && score(fold(m), q)) words.push({ w, s: score(fold(m), q) });
    add(
      'Words',
      words.map(({ w, s }) => ({
        icon: 'words',
        label: w,
        lang: D.lang,
        hint: [STATUS[D.words[w]] || 'New', D.meaning.get(w)].filter(Boolean).join(' · '),
        s,
        run: () => o.go(`library/library.html#words/${encodeURIComponent(D.lang)}/${encodeURIComponent(w)}`),
      }))
    );
    add(
      'Cards',
      D.deck.map((c) => ({
        icon: 'cards',
        label: c.sentence || c.word,
        lang: c.lang,
        hint: [c.word !== c.sentence && c.word, c.sentenceTranslation || c.wordTranslation].filter(Boolean).join(' · '),
        s: match([c.word, c.sentence, c.reading, c.wordTranslation, c.sentenceTranslation], q),
        run: () => o.go('cards/cards.html#card=' + encodeURIComponent(c.id)),
      }))
    );
    add(
      'Videos',
      D.videos.map((v) => ({
        icon: 'video',
        label: v.title,
        lang: v.lang,
        hint: [v.site, v.duration && `${SL.fmtTime(v.time || 0)} of ${SL.fmtTime(v.duration)}`].filter(Boolean).join(' · '),
        s: match([v.title, v.site], q),
        run: () => SL.send('recent.open', { key: v.key }).then(o.left),
      }))
    );
    add(
      'Bookmarks',
      D.marks.map((b) => ({
        icon: 'bookmark',
        label: b.text || b.title,
        lang: b.lang,
        hint: [b.translation, b.title].filter(Boolean).join(' · '),
        s: match([b.text, b.translation, b.title], q),
        run: () => SL.send('bookmarks.open', { id: b.id }).then(o.left),
      }))
    );
    add('Pages', pages.map(rate));
    return groups.sort((a, b) => Math.floor(b.top) - Math.floor(a.top) || a.n - b.n);
  }

  const here = (path) => {
    g.location.href = '../' + path;
  };
  /** The settings page at one row: options.js finds it by its key. */
  const SECTION = { video: 'video', play: 'video', translate: 'lookup', lookup: 'lookup', anki: 'anki', web: 'reading', keys: 'shortcuts', look: 'video', sync: 'sync', backup: 'backup' };
  const settingHere = ({ group, item }) => here(`options/options.html#${item && item.key ? 'set=' + encodeURIComponent(item.key) + '/' : ''}${SECTION[group.id] || ''}`);

  function close() {
    if (!open_) return;
    const st = open_;
    open_ = null;
    st.back.remove();
    for (const el of st.inerted) el.inert = false;
    if (st.focus && st.focus.isConnected) st.focus.focus({ preventScroll: true });
  }

  async function open(opts = {}) {
    if (open_) return open_.input.focus();
    const o = Object.assign({ go: here, openSetting: settingHere, left: () => {}, onLang: (S) => g.dispatchEvent(new CustomEvent('sl:langchange', { detail: S })) }, opts);
    const back = doc.createElement('div');
    back.className = 'pal-back' + (o.full ? ' full' : '');
    back.innerHTML = `<div class="pal" role="dialog" aria-modal="true" aria-label="Search everything">
  <div class="pal-top">${SL.ico('search')}<input type="text" role="combobox" aria-expanded="true" aria-controls="palList" aria-autocomplete="list" aria-label="Search everything" placeholder="Search settings, words, cards, videos" autocomplete="off" spellcheck="false"><button class="pal-x" type="button" aria-label="Close"><kbd>Esc</kbd></button></div>
  <div class="pal-list" id="palList" role="listbox" aria-label="Results"></div>
</div>`;
    const focus = doc.activeElement;
    const inerted = [...doc.body.children].filter((el) => !el.inert && el.tagName !== 'SCRIPT');
    for (const el of inerted) el.inert = true;
    doc.body.appendChild(back);
    const input = back.querySelector('input');
    const list = back.querySelector('.pal-list');
    const st = (open_ = { back, input, inerted, focus, items: [], at: 0 });
    input.value = o.query || '';
    input.focus();
    const D = await data();
    if (open_ !== st) return;

    const mark = (i, scroll) => {
      const rows = list.querySelectorAll('.pal-i');
      if (!rows.length) return input.removeAttribute('aria-activedescendant');
      st.at = (i + rows.length) % rows.length;
      rows.forEach((r, k) => {
        r.classList.toggle('on', k === st.at);
        r.setAttribute('aria-selected', String(k === st.at));
      });
      input.setAttribute('aria-activedescendant', 'pal-' + st.at);
      if (scroll) {
        // The first row brings its group's title along.
        if (!st.at) list.scrollTop = 0;
        else rows[st.at].scrollIntoView({ block: 'nearest' });
      }
    };
    const render = () => {
      const groups = find(D, o, input.value);
      st.items = groups.flatMap((x) => x.list);
      let i = 0;
      list.innerHTML = groups.length
        ? groups
            .map(
              (x) =>
                `<div role="group" aria-label="${esc(x.title)}"><div class="pal-h" aria-hidden="true">${esc(x.title)}</div>${x.list
                  .map((r) => `<div class="pal-i" role="option" id="pal-${i}" data-i="${i++}">${SL.ico(r.icon)}<span class="pal-l"><span class="pal-t" dir="auto"${r.lang ? ` lang="${esc(r.lang)}"` : ''}>${esc(r.label)}</span>${r.hint ? `<span class="pal-s" dir="auto">${esc(r.hint)}</span>` : ''}</span><kbd aria-hidden="true">↵</kbd></div>`)
                  .join('')}</div>`
            )
            .join('')
        : `<div class="pal-none"><b>Nothing found</b><span>Try a setting, a word you saved, or a video’s name.</span></div>`;
      list.scrollTop = 0;
      mark(0);
    };
    const run = (i) => {
      const it = st.items[i];
      if (!it) return;
      close();
      Promise.resolve(it.run()).catch((e) => console.warn('Subling search:', e && e.message));
    };
    input.addEventListener('input', render);
    list.addEventListener('mousemove', (e) => {
      const r = e.target.closest('.pal-i');
      if (r && +r.dataset.i !== st.at) mark(+r.dataset.i);
    });
    list.addEventListener('mousedown', (e) => e.preventDefault()); // the box keeps the focus
    list.addEventListener('click', (e) => {
      const r = e.target.closest('.pal-i');
      if (r) run(+r.dataset.i);
    });
    back.querySelector('.pal-x').onclick = close;
    back.addEventListener('mousedown', (e) => e.target === back && close());
    back.addEventListener('keydown', (e) => {
      e.stopPropagation(); // the page's own keys stay quiet
      if (e.isComposing) return; // typing Chinese or Japanese: Enter picks the characters
      if (e.key === 'Escape' || ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k')) {
        e.preventDefault();
        close();
      } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        mark(st.at + (e.key === 'ArrowDown' ? 1 : -1), true);
      } else if (e.key === 'Enter' && e.target === input) {
        e.preventDefault();
        run(st.at);
      }
    });
    render();
  }

  SL.Palette = { open, close, isOpen: () => !!open_, find, data, keyHint: isMac ? '⌘K' : 'Ctrl K' };
  doc.addEventListener('keydown', (e) => {
    if (!(e.metaKey || e.ctrlKey) || e.altKey || e.shiftKey || e.key.toLowerCase() !== 'k' || e.defaultPrevented) return;
    if ((g.__slShim && !g.__slShim.mac) || (SL.LangSheet && SL.LangSheet.isOpen())) return;
    e.preventDefault();
    open(SL.Palette.defaults ? SL.Palette.defaults() : {});
  });
})(globalThis);
