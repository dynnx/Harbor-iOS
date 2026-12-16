/* Subling — library: bookmarks (saved subtitle lines grouped by video), saved words by status, lookup history. */
(async function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const $ = (id) => document.getElementById(id);
  const $$ = (sel) => [...document.querySelectorAll(sel)];
  let S = await SL.getSettings();
  const TABS = ['bookmarks', 'words', 'history'];
  let hist = []; // looked-up words, newest first
  const TX = { on: false, list: [], id: '', doc: null, lines: [], seq: 0 }; // the text of streams (History → Streams)
  let all = []; // bookmarks without tombstones, newest first

  const SITES = { youtube: 'YouTube', netflix: 'Netflix', disney: 'Disney+', prime: 'Prime Video', hulu: 'Hulu', max: 'Max', crunchyroll: 'Crunchyroll', generic: '' };
  function siteName(b) {
    if (b.site && SITES[b.site]) return SITES[b.site];
    try {
      return new URL(b.url).hostname.replace(/^www\./, '');
    } catch {
      return b.site || '';
    }
  }

  /** Toast at the bottom; with an action ({ label, run }) it stays a little longer and shows a button. */
  function toast(text, action) {
    const t = $('toast');
    t.textContent = text;
    if (action) {
      const b = document.createElement('button');
      b.textContent = action.label;
      b.onclick = () => {
        t.classList.remove('show');
        action.run();
      };
      t.append(b);
    }
    t.classList.toggle('act', !!action);
    t.classList.add('show');
    clearTimeout(toast.t);
    toast.t = setTimeout(() => t.classList.remove('show'), action ? 6000 : 2400);
  }

  async function load() {
    let list;
    try {
      list = await SL.send('bookmarks.list', {});
    } catch {
      // Background without the bookmarks handler (older build): read the store directly.
      const raw = (await api.storage.local.get('bookmarks')).bookmarks || {};
      list = Object.values(raw)
        .filter((b) => b && !b.deleted)
        .sort((a, b) => (b.ts || 0) - (a.ts || 0));
    }
    all = Array.isArray(list) ? list.filter((b) => b && !b.deleted && b.id) : [];
    nVideos = groups(all).length;
    renderLangs();
    render();
  }

  function renderLangs() {
    const sel = $('lang');
    const cur = sel.value;
    const langs = [...new Set(all.map((b) => SL.normLang(b.lang)).filter(Boolean))].sort((a, b) => SL.langName(a).localeCompare(SL.langName(b)));
    sel.innerHTML =
      '<option value="">All languages</option>' +
      langs.map((l) => `<option value="${SL.esc(l)}">${SL.esc(SL.langName(l))} (${all.filter((b) => SL.normLang(b.lang) === l).length})</option>`).join('');
    sel.value = langs.includes(cur) ? cur : '';
    sel.hidden = langs.length < 2 && !cur;
  }

  const fold = (s) => String(s || '').toLocaleLowerCase();
  function filtered() {
    const q = fold($('q').value.trim());
    const lang = $('lang').value;
    return all.filter(
      (b) => (!lang || SL.normLang(b.lang) === lang) && (!q || fold(b.text).includes(q) || fold(b.translation).includes(q) || fold(b.title).includes(q))
    );
  }

  function hl(text) {
    const s = String(text || '');
    const q = $('q').value.trim();
    if (!q) return SL.esc(s);
    const low = s.toLocaleLowerCase();
    const ql = q.toLocaleLowerCase();
    let out = '';
    let i = 0;
    for (;;) {
      const j = low.indexOf(ql, i);
      if (j < 0 || ql.length === 0 || low.length !== s.length) break;
      out += SL.esc(s.slice(i, j)) + '<mark>' + SL.esc(s.slice(j, j + q.length)) + '</mark>';
      i = j + q.length;
    }
    return out + SL.esc(s.slice(i));
  }

  /** The header's buttons and counts belong to the page shown; a list with nothing in it has none. */
  function heads() {
    const has = { words: true, bookmarks: all.length > 0, history: hist.length > 0 && !TX.on };
    const tab = TABS.find((x) => !$('t-' + x).hidden);
    for (const el of $$('[data-for]')) el.hidden = el.dataset.for !== tab || !has[tab];
    $('hBar').hidden = !hist.length || TX.on;
  }
  /** A flag only where the language isn't the one being learned. */
  const otherFlag = (l) => (l && l !== SL.normLang(S.targetLang) ? SL.flagHTML(l) : '');

  function groups(list) {
    const map = new Map();
    for (const b of list) {
      const k = b.key || SL.videoKey(b.url);
      if (!map.has(k)) map.set(k, []);
      map.get(k).push(b);
    }
    // Videos: most recently bookmarked first. Lines: in the order they play.
    const latest = (items) => items.reduce((m, x) => Math.max(m, x.ts || 0), 0);
    return [...map.values()]
      .map((items) => [latest(items), items.sort((a, b) => (a.time || 0) - (b.time || 0))])
      .sort((a, b) => b[0] - a[0])
      .map(([, items]) => items);
  }

  const ICON = (id) => `<svg class="icon"><use href="#i-${id}"/></svg>`;

  // Thousands of lines are drawn a few hundred at a time ("Show more"), like the words.
  let nVideos = 0;
  let bmLimit = 300;
  function render() {
    const list = filtered();
    const videos = groups(list);
    let room = bmLimit;
    const shown = [];
    for (const items of videos) {
      if (room <= 0) break;
      shown.push([items, items.slice(0, room)]);
      room -= items.length;
    }
    $('summary').textContent = all.length
      ? `${all.length.toLocaleString()} line${all.length === 1 ? '' : 's'} from ${nVideos.toLocaleString()} video${nVideos === 1 ? '' : 's'}`
      : '';
    $('empty').hidden = all.length > 0;
    $('nomatch').hidden = !all.length || list.length > 0;
    $('bmBar').hidden = !all.length;
    heads();
    $('tnBookmarks').textContent = all.length ? all.length.toLocaleString() : '';
    $('csv').disabled = !list.length;
    $('list').innerHTML = shown
      .map(([items, lines]) => {
        const first = items[0];
        const thumb = items.find((b) => typeof b.thumb === 'string' && /^data:image\/(jpeg|png|webp);base64,/.test(b.thumb));
        const title = first.title || siteName(first) || first.url;
        const lang = SL.normLang(first.lang);
        let href = '';
        try {
          const u = new URL(first.url);
          if (u.protocol === 'https:' || u.protocol === 'http:') href = u.href;
        } catch {}
        return `<section class="card vid">
  <div class="vh">
    ${thumb ? `<img class="thumb" src="${SL.esc(thumb.thumb)}" alt="">` : `<div class="thumb none">${ICON('video')}</div>`}
    <div class="vt">
      ${href ? `<a href="${SL.esc(href)}" target="_blank" rel="noopener" dir="auto" title="${SL.esc(title)}">${SL.esc(title)}</a>` : `<a dir="auto" title="${SL.esc(title)}">${SL.esc(title)}</a>`}
      <div class="meta">${otherFlag(lang) ? otherFlag(lang) + `<span>${SL.esc(SL.langName(lang))}</span><span>·</span>` : ''}<span>${SL.esc(siteName(first))}</span><span>·</span><span class="cnt num">${items.length} ${items.length === 1 ? 'line' : 'lines'}</span></div>
    </div>
  </div>
  <div class="lines">${lines
    .map(
      (b) => `<div class="line" data-id="${SL.esc(b.id)}">
    <button class="time num" data-act="open" title="Open the video here">${SL.esc(SL.fmtTime(b.time || 0))}</button>
    <div class="tx"><div class="s" lang="${SL.esc(lang)}" dir="auto" data-act="study" title="Look up the words of this line">${hl(b.text)}</div>${b.translation ? `<div class="t" dir="auto">${hl(b.translation)}</div>` : ''}</div>
    <div class="acts">
      <button class="ib" data-act="open" title="Open" aria-label="Open">${ICON('play')}</button>
      <button class="ib" data-act="study" title="Look up the words" aria-label="Look up the words">${ICON('words')}</button>
      <button class="ib" data-act="anki" title="Add as a card" aria-label="Add as a card">${ICON('plus')}</button>
      <button class="ib" data-act="copy" title="Copy" aria-label="Copy">${ICON('copy')}</button>
      <button class="ib del" data-act="del" title="Delete" aria-label="Delete">${ICON('trash')}</button>
    </div>
  </div>`
    )
    .join('')}</div>
</section>`;
      })
      .join('');
    $('bmMore').innerHTML =
      list.length > bmLimit ? `Showing ${bmLimit.toLocaleString()} of ${list.length.toLocaleString()} lines <button class="btn sm" id="bmMoreBtn">Show more</button>` : '';
    const mb = $('bmMoreBtn');
    if (mb)
      mb.onclick = () => {
        bmLimit += 600;
        render();
      };
  }

  async function act(name, b, btn) {
    if (name === 'study') {
      // The line on the Study page: every word opens the lookup card.
      if (String(getSelection() || '').length > 1) return; // selecting text to copy it
      const h = new URLSearchParams({ s: b.text || '', t: b.translation || '', l: SL.normLang(b.lang || ''), title: b.title || '', url: b.url || '', time: String(b.time || 0) });
      api.tabs.create({ url: api.runtime.getURL('study/study.html#' + h.toString()) });
      return;
    }
    if (name === 'open') {
      try {
        await SL.send('bookmarks.open', { id: b.id });
      } catch {
        // Older background: open the page at the time ourselves.
        let url = b.url;
        try {
          const u = new URL(b.url);
          if (/youtube\.com$|youtu\.be$/.test(u.hostname)) u.searchParams.set('t', Math.floor(b.time || 0) + 's');
          url = u.href;
        } catch {}
        api.tabs.create({ url });
      }
      return;
    }
    if (name === 'copy') {
      const text = [b.text, b.translation].filter(Boolean).join('\n');
      try {
        await navigator.clipboard.writeText(text);
        toast('Copied');
      } catch {
        toast('Could not copy');
      }
      return;
    }
    if (name === 'anki') {
      btn.disabled = true;
      try {
        const lang = SL.normLang(b.lang || S.targetLang);
        const r = await SL.send('anki.add', {
          note: { sentence: b.text || '', sentenceTranslation: b.translation || '', lang, url: b.url, title: b.title || '', time: b.time, end: b.end, image: b.thumb || undefined, deck: SL.deckFor(S, lang) },
        });
        toast(SL.cardSavedText(r, SL.deckFor(S, lang)).text);
      } catch (e) {
        toast(e.message);
      }
      btn.disabled = false;
      return;
    }
    if (name === 'del') {
      try {
        await SL.send('bookmarks.remove', { id: b.id });
        all = all.filter((x) => x.id !== b.id);
        renderLangs();
        render();
        toast('Bookmark deleted', {
          label: 'Undo',
          run: () => {
            const { id, ts, key, deleted, ...rest } = b;
            SL.send('bookmarks.add', { bookmark: rest }).then(load, (e) => toast(e.message));
          },
        });
      } catch (e) {
        toast(e.message);
      }
    }
  }

  $('list').addEventListener('click', (e) => {
    const btn = e.target.closest('[data-act]');
    if (!btn) return;
    const id = btn.closest('.line').dataset.id;
    const b = all.find((x) => x.id === id);
    if (b) act(btn.dataset.act, b, btn);
  });
  // Search as you type, a moment after the last key: a long list isn't drawn again for every letter.
  const soon = (fn, ms = 120) => {
    let t = 0;
    return () => {
      clearTimeout(t);
      t = setTimeout(fn, ms);
    };
  };
  const bmAgain = () => {
    bmLimit = 300;
    render();
  };
  $('q').oninput = soon(bmAgain);
  $('lang').onchange = bmAgain;

  $('csv').onclick = () => {
    const cell = (v) => '"' + String(v == null ? '' : v).replace(/"/g, '""').replace(/\r?\n/g, ' ') + '"';
    const rows = groups(filtered())
      .flat()
      .map((b) => [b.title, b.url, SL.fmtTime(b.time || 0), (b.time || 0).toFixed(1), b.text, b.translation, SL.normLang(b.lang), siteName(b), b.ts ? new Date(b.ts).toISOString() : ''].map(cell).join(','));
    const csv = '﻿' + ['video,url,time,seconds,sentence,translation,language,site,saved'].concat(rows).join('\r\n');
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv' }));
    a.download = `subling-bookmarks-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 2000);
  };

  function renderKey() {
    $('bkKey').textContent = String(S.keyBookmark || 'b').toUpperCase();
  }
  renderKey();
  SL.onSettings((s) => {
    S = s;
    renderKey();
    try {
      drawLevel(); // the level changed in another tab or the popup
    } catch {} // (before the Words page is set up)
  });

  // Live: another tab bookmarks a line, or sync brings some in.
  let t = 0;
  api.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local' || !changes.bookmarks) return;
    clearTimeout(t);
    t = setTimeout(load, 150);
  });

  // ================================================================ saved words
  // storage.local['w:<lang>'] = { word: status } (1 learning, 2 known, 3 ignored; New = not stored),
  // storage.local['wt:<lang>'] = { word: ts } — when each word last changed.
  const ST = [
    [0, 'New', 's-new'],
    [1, 'Learning', 's-learning'],
    [2, 'Known', 's-known'],
    [3, 'Ignored', 's-ignored'],
  ];
  const STN = { 0: 'New', 1: 'Learning', 2: 'Known', 3: 'Ignored' };
  const W = { lang: SL.normLang(S.targetLang), words: SL.wordMap(), times: SL.wordMap(), seen: SL.wordMap(), filter: 'all', sort: 'recent', limit: 300, langs: [], sel: new Set() };

  async function wordLangs() {
    const c = await SL.LangSheet.counts();
    const cur = SL.normLang(S.targetLang);
    return { counts: c, list: [cur].concat(Object.keys(c).filter((l) => l !== cur).sort((a, b) => c[b].total - c[a].total)) };
  }

  async function loadWords() {
    const { counts, list } = await wordLangs();
    if (W.lang && !list.includes(W.lang)) list.push(W.lang);
    W.langs = list;
    $('wLang').innerHTML = list.map((l) => `<option value="${SL.esc(l)}">${SL.esc(SL.langName(l))}${counts[l] ? ` (${counts[l].total.toLocaleString()})` : ''}</option>`).join('');
    $('wLang').value = W.lang;
    $('wLangFlag').innerHTML = SL.flagHTML(W.lang);
    $('wLangName').textContent = SL.langName(W.lang);
    const total = Object.values(counts).reduce((n, c) => n + c.total, 0);
    $('tnWords').textContent = total ? total.toLocaleString() : '';
    const got = await api.storage.local.get(['w:' + W.lang, 'wt:' + W.lang, 'seen:' + W.lang, 'history']);
    W.looked = new Set((Array.isArray(got.history) ? got.history : []).filter((h) => h && h.word && SL.normLang(h.lang) === W.lang).map((h) => SL.normWord(h.word, W.lang)));
    // The line each word was last looked up in, shown next to it.
    W.ctx = new Map();
    for (const h of Array.isArray(got.history) ? got.history : []) {
      if (!h || !h.word || !h.sentence || SL.normLang(h.lang) !== W.lang) continue;
      const k = SL.normWord(h.word, W.lang);
      if (!W.ctx.has(k)) W.ctx.set(k, [h.sentence, h.word]);
    }
    // Without a prototype: "constructor" or "toString" is a word like any other here.
    W.words = SL.wordMap(got['w:' + W.lang]);
    W.times = SL.wordMap(got['wt:' + W.lang]);
    W.seen = SL.wordMap(got['seen:' + W.lang]);
    W.sel.clear();
    renderWords();
    renderLevel();
    loadFamilies(W.lang);
  }

  // Word families (Settings → Forms of a word share its status): To learn next leaves out the
  // forms of words you know (comemos, once comer is known).
  const famCache = new Map();
  function loadFamilies(lang) {
    W.fam = null;
    if (S.wordFamilies === false) return;
    if (!famCache.has(lang)) {
      famCache.set(
        lang,
        SL.send('words.families', { lang }).then(
          (r) => {
            const m = new Map();
            for (const line of String((r && r.pairs) || '').split('\n')) {
              const t = line.indexOf('\t');
              if (t > 0) m.set(line.slice(0, t), line.slice(t + 1));
            }
            return m.size ? m : null;
          },
          () => (famCache.delete(lang), null)
        )
      );
    }
    famCache.get(lang).then((m) => {
      if (!m || W.lang !== lang) return;
      W.fam = m;
      if (W.filter === 'seen') renderWords();
    });
  }

  // "To learn next": words met at least twice in your videos (bg seen.add), not known or ignored yet,
  // most often first.
  function seenList(q) {
    const out = [];
    const inh = W.fam ? SL.familyResolver(W.words, W.fam, W.times) : null;
    for (const [k, e] of Object.entries(W.seen)) {
      if (!Array.isArray(e) || (e[0] | 0) < 2) continue;
      const r = !W.words[k] && inh ? inh(k) : null;
      const st = W.words[k] || (r ? r.status : 0);
      if (st === 2 || st === 3) continue;
      if (q && !fold(k).includes(q) && !fold(e[1] || '').includes(q)) continue;
      out.push([k, st]);
    }
    return out.sort((a, b) => W.seen[b[0]][0] - W.seen[a[0]][0] || a[0].localeCompare(b[0], W.lang));
  }

  /** An example line with its word in bold (escaped). */
  function exMark(line, word) {
    const s = String(line || '');
    if (!word) return SL.esc(s);
    // The whole word ("la", not the "la" in "palabra"); languages without spaces fall back to any match.
    let i = -1;
    try {
      const m = new RegExp(`(^|[^\\p{L}\\p{M}])(${String(word).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')})(?=$|[^\\p{L}\\p{M}])`, 'iu').exec(s);
      if (m) i = m.index + m[1].length;
    } catch {}
    if (i < 0) i = s.toLocaleLowerCase().indexOf(String(word).toLocaleLowerCase());
    if (i < 0) return SL.esc(s);
    return SL.esc(s.slice(0, i)) + '<b>' + SL.esc(s.slice(i, i + word.length)) + '</b>' + SL.esc(s.slice(i + word.length));
  }

  // Cards from words to learn next: the line met, translated, through the same path as the
  // one-key card on a video (bg anki.add: Subling's cards, and Anki when it is used).
  async function makeCards(keys, btn) {
    const lang = W.lang;
    const tl = S.nativeLang || 'en';
    const list = keys.slice(0, 50);
    const label = btn.textContent;
    btn.disabled = true;
    let made = 0;
    const tr = (text) => SL.send('translate', { text, sl: lang, tl }).then((r) => (r && r.text) || '', () => '');
    for (const k of list) {
      btn.textContent = `Making cards… ${made + 1} of ${list.length}`;
      const e = W.seen[k] || [];
      const word = e[1] || k;
      const sentence = e[2] || '';
      const [wordTranslation, sentenceTranslation] = await Promise.all([tr(word), sentence ? tr(sentence) : Promise.resolve('')]);
      try {
        await SL.send('anki.add', { note: { word, sentence: sentence || word, wordTranslation, sentenceTranslation, lang, deck: SL.deckFor ? SL.deckFor(S, lang) : S.ankiDeck, title: 'To learn next' } });
        made++;
      } catch {}
    }
    if (made && S.markLearningOnAdd !== false) {
      const fresh = list.filter((k) => !(W.words[k] > 0));
      if (fresh.length) {
        await SL.send('words.set', { lang, words: fresh, status: 1 }).catch(() => {});
        fresh.forEach((k) => ((W.words[k] = 1), (W.times[k] = Date.now())));
        levelSoon();
      }
    }
    btn.disabled = false;
    btn.textContent = label;
    W.sel.clear();
    renderWords();
    toast(made ? `${made} card${made === 1 ? '' : 's'} made. Study them in Cards.` : 'No cards made');
  }

  const LIKELY_MIN = 15;
  function likelyKnown(seen = seenList('')) {
    const looked = W.looked || new Set();
    return seen.filter(([k, st]) => st === 0 && W.seen[k][0] >= LIKELY_MIN && !looked.has(k)).map(([k]) => k);
  }
  $('wSugSel').onclick = () => {
    for (const k of likelyKnown()) W.sel.add(k);
    renderWords();
  };

  // One collator per language: localeCompare with a locale builds one for every comparison.
  const collators = new Map();
  function collator(lang) {
    if (!collators.has(lang)) {
      let c;
      try {
        c = new Intl.Collator(lang);
      } catch {
        c = new Intl.Collator();
      }
      collators.set(lang, c.compare);
    }
    return collators.get(lang);
  }

  function wordList() {
    const q = fold($('wq').value.trim());
    const f = W.filter;
    if (f === 'seen') return seenList(q);
    const cmp = collator(W.lang);
    const az = (a, b) => cmp(a[0], b[0]);
    const recent = (a, b) => (W.times[b[0]] || 0) - (W.times[a[0]] || 0) || az(a, b);
    const SORT = {
      recent,
      oldest: (a, b) => (W.times[a[0]] || 0) - (W.times[b[0]] || 0) || az(a, b),
      az,
      za: (a, b) => az(b, a),
      status: (a, b) => a[1] - b[1] || az(a, b),
    };
    return Object.entries(W.words)
      .filter(([w, st]) => (f === 'all' || String(st) === f) && (!q || fold(w).includes(q)))
      .sort(SORT[W.sort] || recent);
  }

  // Round status buttons: learning, known, ignored (the one set is filled with its colour).
  const ST_BTN = [
    [1, 'Learning', 's-learning', 'learn'],
    [2, 'Known', 's-known', 'check'],
    [3, 'Ignored', 's-ignored', 'ignore'],
  ];
  function stSeg(word, status) {
    return `<span class="stl" data-stl="${status || 0}">${STN[status || 0]}</span><span class="st" role="group" aria-label="Status of ${SL.esc(word)}">${ST_BTN.map(
      ([v, name, cls, icon]) => `<button data-st="${v}" class="${cls}${status === v ? ' on' : ''}" aria-pressed="${status === v}" title="${name}" aria-label="${name}">${ICON(icon)}</button>`
    ).join('')}</span>`;
  }

  /** A row's buttons and status name after a change. */
  function paintStatus(row, status) {
    row.querySelectorAll('[data-st]').forEach((x) => {
      x.classList.toggle('on', +x.dataset.st === status);
      x.setAttribute('aria-pressed', String(+x.dataset.st === status));
    });
    const l = row.querySelector('.stl');
    if (l) {
      l.dataset.stl = String(status || 0);
      l.textContent = STN[status || 0];
    }
  }

  function ago(ts) {
    if (!ts) return '';
    const d = (Date.now() - ts) / 1000;
    if (d < 60) return 'now';
    if (d < 3600) return Math.round(d / 60) + ' min';
    if (d < 86400) return Math.round(d / 3600) + ' h';
    if (d < 86400 * 30) return Math.round(d / 86400) + ' d';
    return new Date(ts).toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: '2-digit' });
  }

  /** The line a word was looked up in (or met in a video), or nothing. */
  function ctxOf(w) {
    const c = W.filter !== 'seen' && ((W.ctx && W.ctx.get(w)) || (W.seen[w] && W.seen[w][2] && [W.seen[w][2], W.seen[w][1] || w]));
    return c ? `<span class="ex" dir="auto">${exMark(c[0], c[1])}</span>` : '';
  }

  function renderWords() {
    const entries = Object.entries(W.words);
    const seenAll = seenList('');
    const n = { all: entries.length, 1: 0, 2: 0, 3: 0, seen: seenAll.length };
    entries.forEach(([, st]) => (n[st] = (n[st] || 0) + 1));
    $('wSeenN').textContent = n.seen.toLocaleString();
    const seenMode = W.filter === 'seen';
    const has = entries.length || n.seen;
    $('wKnownN').textContent = n[2].toLocaleString();
    $('wKnownL').textContent = n[2] === 1 ? 'known word' : 'known words';
    $('wLearnN').textContent = n[1].toLocaleString();
    $('wSavedN').textContent = n.all.toLocaleString();
    $('wIgnN').textContent = n[3].toLocaleString();
    document.querySelectorAll('#t-words [data-f]').forEach((b) => b.setAttribute('aria-pressed', String(W.filter === b.dataset.f)));
    $('wFilter').innerHTML = [
      ['all', 'All words'],
      ['1', 'Learning'],
      ['2', 'Known'],
      ['3', 'Ignored'],
      ['seen', 'To learn next'],
    ]
      .map(([v, name]) => `<option value="${v}">${name} (${(n[v] || 0).toLocaleString()})</option>`)
      .join('');
    $('wFilter').value = W.filter;
    $('wSort').value = W.sort;
    const list = seenMode && !$('wq').value.trim() ? seenAll : wordList();
    const shown = list.slice(0, W.limit);
    // Selection: only words still listed stay selected.
    const listed = new Set(list.map(([w]) => w));
    for (const w of [...W.sel]) if (!listed.has(w)) W.sel.delete(w);
    $('wEmpty').hidden = !!has;
    $('wEmptyLang').textContent = SL.langName(W.lang);
    $('wTable').parentElement.hidden = !has;
    $('wSelBar').hidden = !has;
    document.querySelector('#t-words .wtools').hidden = !has;
    $('wSort').hidden = seenMode; // always most-met first
    $('wHeadWhen').textContent = seenMode ? 'Met' : 'Changed';
    document.querySelector('#t-words .wstats').hidden = !has;
    $('wLearnTop').hidden = !seenMode || !n.seen;
    $('wBulkCards').hidden = !seenMode;
    $('t-words').classList.toggle('seen', seenMode);
    // Met many times and never looked up: probably known already.
    const likely = seenMode ? likelyKnown(seenAll) : [];
    $('wSug').hidden = !likely.length;
    if (likely.length)
      $('wSugT').textContent = `${likely.length.toLocaleString()} ${likely.length === 1 ? 'word' : 'words'} you have met ${LIKELY_MIN} times or more and never looked up. You probably know ${likely.length === 1 ? 'it' : 'them'}: select, check, and mark Known.`;
    $('wLearnTop').textContent = n.seen >= 10 ? 'Practise the top 10' : `Practise ${n.seen === 1 ? 'this word' : `these ${n.seen}`}`;
    $('wCsv').disabled = $('wTsv').disabled = !has;
    $('wTable').innerHTML = shown.length
      ? shown
          .map(
            ([w, st]) =>
              `<div class="wrow${W.sel.has(w) ? ' sel' : ''}" role="listitem" data-w="${SL.esc(w)}"><label class="wck"><input type="checkbox" data-wsel${W.sel.has(w) ? ' checked' : ''} aria-label="Select ${SL.esc(w)}"></label><span class="w" lang="${SL.esc(W.lang)}" dir="auto">${
                seenMode
                  ? `<button type="button" class="wtr" data-wtr aria-expanded="false" title="Show the translation">${SL.esc((W.seen[w] && W.seen[w][1]) || w)}</button>`
                  : SL.esc(w)
              }${
                seenMode && W.seen[w] && W.seen[w][2] ? `<span class="ex" dir="auto">${exMark(W.seen[w][2], (W.seen[w] && W.seen[w][1]) || w)}</span>` : ctxOf(w)
              }</span>${
                seenMode
                  ? `<span class="when" title="Met ${W.seen[w][0].toLocaleString()} times in your videos">${W.seen[w][0].toLocaleString()}×</span>`
                  : `<span class="when" title="${W.times[w] ? SL.esc(new Date(W.times[w]).toLocaleString()) : ''}">${ago(W.times[w])}</span>`
              }${stSeg(w, st)}<button class="ib del" data-wdel title="Remove (back to New)" aria-label="Remove ${SL.esc(w)}">${ICON('x')}</button></div>`
          )
          .join('')
      : `<div class="more">${
          seenMode && !n.seen
            ? `Watch something in ${SL.esc(SL.langName(W.lang))} with subtitles: the words you meet most often, and don’t know yet, show here.`
            : 'No words match.'
        }</div>`;
    $('wMore').innerHTML =
      list.length > shown.length ? `Showing ${shown.length.toLocaleString()} of ${list.length.toLocaleString()} <button class="btn sm" id="wMoreBtn">Show more</button>` : '';
    const mb = $('wMoreBtn');
    if (mb)
      mb.onclick = () => {
        W.limit += 600;
        renderWords();
      };
    renderSel(shown);
  }

  function renderSel(shown) {
    shown = shown || wordList().slice(0, W.limit);
    const k = W.sel.size;
    $('wSelN').textContent = k ? `${k.toLocaleString()} selected` : '';
    $('wHead').hidden = k > 0;
    $('wSelBar').classList.toggle('has', k > 0);
    $('wBulk').hidden = !k;
    const all = $('wAll');
    all.checked = k > 0 && shown.every(([w]) => W.sel.has(w));
    all.indeterminate = k > 0 && !all.checked;
  }

  /** Of words being set to New, those that take their family's status now: sent as explicit so
   *  they stay New (the same rule as on the page). */
  function explicitNew(words, status, lang) {
    if (status || lang !== W.lang || !W.fam) return [];
    const inh = SL.familyResolver(W.words, W.fam, W.times);
    return words.filter((w) => !W.words[w] && inh(w));
  }
  /** The statuses and change times here, as the background keeps them after words.set. */
  function noteSet(words, status, explicit) {
    const now = Date.now();
    const ex = new Set(explicit);
    for (const w of words) {
      const was = W.words[w] || 0;
      if (status) W.words[w] = status;
      else delete W.words[w];
      if (was !== (status || 0) || (ex.has(w) && !(w in W.times))) W.times[w] = now;
    }
    levelSoon();
  }

  async function setWord(word, status, lang = W.lang) {
    const prev = (lang === W.lang ? W.words[word] : 0) || 0;
    const explicit = explicitNew([word], status, lang);
    try {
      await SL.send('words.set', { lang, words: [word], status, explicit });
    } catch (e) {
      return toast(e.message);
    }
    if (lang === W.lang) noteSet([word], status, explicit);
    return prev;
  }

  $('wTable').addEventListener('change', (e) => {
    const box = e.target.closest('[data-wsel]');
    const row = box && box.closest('.wrow');
    if (!row) return;
    if (box.checked) W.sel.add(row.dataset.w);
    else W.sel.delete(row.dataset.w);
    row.classList.toggle('sel', box.checked);
    renderSel();
  });
  $('wAll').onchange = (e) => {
    const shown = wordList().slice(0, W.limit);
    if (e.target.checked) shown.forEach(([w]) => W.sel.add(w));
    else W.sel.clear();
    renderWords();
  };
  $('wBulk').addEventListener('click', async (e) => {
    const b = e.target.closest('[data-bulk]');
    if (!b || !W.sel.size) return;
    if (b.dataset.bulk === 'cards') return makeCards([...W.sel], b);
    const status = +b.dataset.bulk;
    const words = [...W.sel];
    const prev = words.map((w) => [w, W.words[w] || 0]);
    const explicit = explicitNew(words, status, W.lang);
    try {
      await SL.send('words.set', { lang: W.lang, words, status, explicit });
    } catch (err) {
      return toast(err.message);
    }
    noteSet(words, status, explicit);
    W.sel.clear();
    renderWords();
    const what = status ? STN[status].toLowerCase() : 'New again';
    toast(`${words.length.toLocaleString()} word${words.length === 1 ? '' : 's'} ${status ? 'marked ' + what : what}`, {
      label: 'Undo',
      run: async () => {
        for (const st of [0, 1, 2, 3]) {
          const ws = prev.filter(([, p]) => p === st).map(([w]) => w);
          if (ws.length) await SL.send('words.set', { lang: W.lang, words: ws, status: st }).catch(() => {});
        }
        prev.forEach(([w, p]) => (p ? (W.words[w] = p) : delete W.words[w]));
        renderWords();
        levelSoon();
      },
    });
  });
  // To learn next: a click on the word (a button: Enter or Space too) shows its translation (and the line's) under it.
  const trCache = new Map();
  async function showTranslation(row) {
    const k = row.dataset.w;
    const box = row.querySelector('.w');
    const btn = box.querySelector('[data-wtr]');
    let el = box.querySelector('.tr');
    if (el) {
      if (btn) btn.setAttribute('aria-expanded', 'false');
      return el.remove();
    }
    el = document.createElement('span');
    el.className = 'tr';
    el.id = 'tr-' + Math.random().toString(36).slice(2, 9);
    el.setAttribute('aria-live', 'polite');
    el.textContent = '…';
    box.appendChild(el);
    if (btn) {
      btn.setAttribute('aria-expanded', 'true');
      btn.setAttribute('aria-controls', el.id);
    }
    const e = W.seen[k] || [];
    const key = W.lang + '|' + k;
    if (!trCache.has(key)) {
      const tl = S.nativeLang || 'en';
      const tr = (text) => SL.send('translate', { text, sl: W.lang, tl }).then((r) => (r && r.text) || '', () => '');
      trCache.set(key, Promise.all([tr(e[1] || k), e[2] ? tr(e[2]) : Promise.resolve('')]));
    }
    const [wt, st] = await trCache.get(key);
    el.textContent = wt ? (st ? `${wt} · ${st}` : wt) : 'No translation right now.';
  }

  $('wTable').addEventListener('click', async (e) => {
    const row = e.target.closest('.wrow');
    if (!row) return;
    if (W.filter === 'seen' && (e.target.closest('[data-wtr]') || (e.target.closest('.w') && !e.target.closest('button,input,label')))) return showTranslation(row);
    const w = row.dataset.w;
    const b = e.target.closest('[data-st],[data-wdel]');
    if (!b) return;
    const status = b.hasAttribute('data-wdel') ? 0 : +b.dataset.st;
    const prev = await setWord(w, status);
    if (prev === undefined) return;
    if (!status || (W.filter === 'seen' && status !== 1)) {
      renderWords();
      if (status) return;
      toast(`“${w}” is New again`, { label: 'Undo', run: () => setWord(w, prev).then(renderWords) });
    } else {
      // Keep the row where it is (it would jump to the top as "recent"); update its buttons.
      paintStatus(row, status);
      updateCounts();
    }
  });
  // The most-met words go to the home base's practice (home.js practiceFromVideo reads practiceSet).
  $('wLearnTop').onclick = async () => {
    const words = seenList('')
      .slice(0, 10)
      .map(([k]) => ({ word: (W.seen[k] && W.seen[k][1]) || k, sentence: (W.seen[k] && W.seen[k][2]) || '' }));
    if (!words.length) return;
    await api.storage.local.set({ practiceSet: { lang: W.lang, title: 'To learn next', words, at: Date.now() } });
    location.href = '../home/home.html#practice';
  };
  // The counts in the header, without redrawing the list.
  function updateCounts() {
    const n = { all: 0, 1: 0, 2: 0, 3: 0 };
    Object.values(W.words).forEach((st) => (n.all++, (n[st] = (n[st] || 0) + 1)));
    $('wKnownN').textContent = n[2].toLocaleString();
    $('wKnownL').textContent = n[2] === 1 ? 'known word' : 'known words';
    $('wLearnN').textContent = n[1].toLocaleString();
    $('wSavedN').textContent = n.all.toLocaleString();
    $('wIgnN').textContent = n[3].toLocaleString();
    n.seen = seenList('').length;
    $('wSeenN').textContent = n.seen.toLocaleString();
    [...$('wFilter').options].forEach((o) => (o.textContent = o.textContent.replace(/\([\d,.\s]+\)$/, `(${(n[o.value] || 0).toLocaleString()})`)));
  }
  const setFilter = (f) => {
    W.filter = W.filter === f && f !== 'all' ? 'all' : f; // a second click on the same count shows everything again
    W.limit = 300;
    renderWords();
  };
  document.querySelector('#t-words .wstats').addEventListener('click', (e) => {
    const b = e.target.closest('button[data-f]');
    if (b) setFilter(b.dataset.f);
  });
  $('wFilter').onchange = () => {
    W.filter = $('wFilter').value;
    W.limit = 300;
    renderWords();
  };
  $('wSort').onchange = () => {
    W.sort = $('wSort').value;
    renderWords();
  };
  $('wq').oninput = soon(() => {
    W.limit = 300;
    renderWords();
  });
  $('wLang').onchange = () => {
    W.lang = $('wLang').value;
    W.limit = 300;
    history.replaceState(null, '', '#words/' + encodeURIComponent(W.lang));
    loadWords();
  };

  function download(name, text, type) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([text], { type }));
    a.download = name;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 2000);
  }
  $('wCsv').onclick = () => {
    const cell = (v) => '"' + String(v == null ? '' : v).replace(/"/g, '""') + '"';
    const rows = wordList().map(([w, st]) => [w, STN[st] || st, W.times[w] ? new Date(W.times[w]).toISOString() : ''].map(cell).join(','));
    download(`subling-words-${W.lang}.csv`, '﻿' + ['word,status,changed'].concat(rows).join('\r\n'), 'text/csv');
  };
  // Anki: File → Import, "Fields separated by: Tab". Front = the word, Back = its status; tags from the status.
  $('wTsv').onclick = () => {
    const clean = (v) => String(v).replace(/[\t\r\n]+/g, ' ');
    const rows = wordList().map(([w, st]) => [clean(w), STN[st] || '', `subling subling::${(STN[st] || 'new').toLowerCase()} lang::${W.lang}`].join('\t'));
    download(`subling-words-${W.lang}-anki.txt`, ['#separator:tab', '#html:false', '#tags column:3'].concat(rows).join('\n'), 'text/plain');
  };

  // ================================================================ history
  const histStatus = {}; // lang -> { word: status }
  async function loadHistory() {
    hist = ((await api.storage.local.get('history')).history || []).filter((x) => x && x.word);
    const langs = [...new Set(hist.map((x) => SL.normLang(x.lang)).filter(Boolean))];
    const got = await api.storage.local.get(langs.map((l) => 'w:' + l));
    langs.forEach((l) => (histStatus[l] = SL.wordMap(got['w:' + l])));
    $('tnHistory').textContent = hist.length ? hist.length.toLocaleString() : '';
    const sel = $('hLang');
    const cur = sel.value;
    sel.innerHTML = '<option value="">All languages</option>' + langs.sort((a, b) => SL.langName(a).localeCompare(SL.langName(b))).map((l) => `<option value="${SL.esc(l)}">${SL.esc(SL.langName(l))}</option>`).join('');
    sel.value = langs.includes(cur) ? cur : '';
    sel.hidden = langs.length < 2;
    renderHistory();
  }

  function dayLabel(ts) {
    const d = new Date(ts);
    const today = new Date();
    const y = new Date(Date.now() - 86400000);
    if (d.toDateString() === today.toDateString()) return 'Today';
    if (d.toDateString() === y.toDateString()) return 'Yesterday';
    return d.toLocaleDateString(undefined, { weekday: 'long', month: 'long', day: 'numeric', year: d.getFullYear() === today.getFullYear() ? undefined : 'numeric' });
  }

  function markWord(sentence, word) {
    const s = String(sentence || '');
    const i = s.toLocaleLowerCase().indexOf(String(word).toLocaleLowerCase());
    if (i < 0 || !word) return SL.esc(s);
    return SL.esc(s.slice(0, i)) + '<mark>' + SL.esc(s.slice(i, i + word.length)) + '</mark>' + SL.esc(s.slice(i + word.length));
  }

  function renderHistory() {
    const q = fold($('hq').value.trim());
    const lang = $('hLang').value;
    const list = hist.filter((x) => (!lang || SL.normLang(x.lang) === lang) && (!q || fold(x.word).includes(q) || fold(x.sentence).includes(q) || fold(x.title).includes(q)));
    $('hEmpty').hidden = hist.length > 0 || TX.on;
    $('hClear').disabled = !hist.length;
    const days = [];
    for (const x of list.slice(0, 500)) {
      const label = dayLabel(x.at || 0);
      if (!days.length || days[days.length - 1].label !== label) days.push({ label, items: [] });
      days[days.length - 1].items.push(x);
    }
    $('hList').innerHTML = days.length
      ? days
          .map(
            (d) => `<section class="card hday"><h3>${SL.esc(d.label)}</h3>${d.items
              .map((x) => {
                const l = SL.normLang(x.lang);
                const k = SL.normWord(x.word, l);
                const st = (histStatus[l] || {})[k] || 0;
                let href = '';
                try {
                  const u = new URL(x.url);
                  if (u.protocol === 'https:' || u.protocol === 'http:') href = u.href;
                } catch {}
                return `<div class="hrow" data-hw="${SL.esc(x.word)}" data-hl="${SL.esc(l)}"><span class="hw">${otherFlag(l)}<b lang="${SL.esc(l)}" dir="auto">${SL.esc(x.word)}</b></span>${stSeg(x.word, st)}${
                  x.sentence ? `<div class="sent" lang="${SL.esc(l)}" dir="auto">${markWord(x.sentence, x.word)}</div>` : ''
                }<div class="src"><span>${x.at ? new Date(x.at).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' }) : ''}</span>${
                  href ? `<span>·</span><a href="${SL.esc(href)}" target="_blank" rel="noopener" title="${SL.esc(x.title || href)}">${SL.esc(x.title || new URL(href).hostname)}</a>` : x.title ? `<span>· ${SL.esc(x.title)}</span>` : ''
                }</div></div>`;
              })
              .join('')}</section>`
          )
          .join('')
      : hist.length
        ? '<div class="empty small muted">Nothing matches.</div>'
        : '';
    heads();
  }
  $('hList').addEventListener('click', async (e) => {
    const b = e.target.closest('[data-st]');
    const row = e.target.closest('.hrow');
    if (!b || !row) return;
    const l = row.dataset.hl;
    const w = row.dataset.hw;
    const st = +b.dataset.st;
    await setWord(w, st, l);
    const k = SL.normWord(w, l);
    histStatus[l] = histStatus[l] || SL.wordMap();
    if (st) histStatus[l][k] = st;
    else delete histStatus[l][k];
    // Every row of that word shows the new status.
    $$('.hrow').forEach((r) => {
      if (r.dataset.hl !== l || SL.normWord(r.dataset.hw, l) !== k) return;
      paintStatus(r, st);
    });
  });
  $('hq').oninput = soon(renderHistory);
  $('hLang').onchange = renderHistory;
  $('hClear').onclick = async () => {
    if (!confirm('Clear the list of looked-up words? Your saved words stay.')) return;
    await api.storage.local.set({ history: [] });
    loadHistory();
  };

  // ================================================================ streams
  // Subtitles made from a stream's sound, kept with their translations (shared/transcripts.js).
  const T = SL.Transcripts;
  const span = (sec) => {
    const m = Math.max(1, Math.round(sec / 60));
    return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${m % 60} min` : ''}`;
  };
  const nLines = (e) => Math.max(0, e.n - (e.from || 0) * T.PART);
  const metaOf = (e) =>
    [
      e.title && e.name ? SL.esc(e.name) : '',
      SL.esc(`${dayLabel(e.at)}, ${new Date(e.at).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' })}`),
      e.live ? span((e.end - e.at) / 1000) : '',
      `${nLines(e).toLocaleString()} ${nLines(e) === 1 ? 'line' : 'lines'}`,
    ].filter(Boolean);

  async function loadStreams() {
    TX.list = await T.list();
    $('hKind').hidden = !TX.list.length && !TX.on;
    for (const b of $('hKind').children) {
      const on = !!b.dataset.k === TX.on;
      b.classList.toggle('on', on);
      b.setAttribute('aria-pressed', String(on));
    }
    const e = TX.on && TX.id ? TX.list.find((x) => x.id === TX.id) : null;
    $('sList').hidden = !TX.on || !!e || !TX.list.length;
    $('sEmpty').hidden = !TX.on || TX.list.length > 0;
    $('sDoc').hidden = !e;
    $('hList').hidden = TX.on;
    if (TX.on) $('hEmpty').hidden = true;
    heads();
    if (!TX.on) return;
    if (e) return openStream(e);
    TX.doc = null;
    $('sList').innerHTML = TX.list
      .map(
        (x) => `<div class="srow" data-id="${SL.esc(x.id)}"><a href="#history/streams/${SL.esc(x.id)}"><b dir="auto">${otherFlag(SL.normLang(x.lang))}${SL.esc(x.title || x.name || 'Stream')}</b><span>${metaOf(x).join(' · ')}</span></a><button class="ib" data-del title="Delete" aria-label="Delete ${SL.esc(x.title || x.name)}">${ICON('trash')}</button></div>`
      )
      .join('');
  }

  async function openStream(e) {
    const seq = ++TX.seq;
    const same = TX.doc && TX.doc.id === e.id;
    const lines = await T.lines(e);
    if (seq !== TX.seq) return;
    TX.doc = e;
    TX.lines = lines;
    $('sTitle').textContent = e.title || e.name || 'Stream';
    $('sMeta').innerHTML = [SL.esc(SL.langName(e.lang)), ...metaOf(e)].join(' · ') + (e.url ? ` · <a href="${SL.esc(e.url)}" target="_blank" rel="noopener">${SL.esc(new URL(e.url).hostname.replace(/^www\./, ''))}</a>` : '') + (e.from ? '<br>The beginning was dropped: the stream was too long to keep whole.' : '');
    if (!same) {
      $('sq').value = '';
      scrollTo(0, 0);
    }
    drawStream();
  }

  function drawStream() {
    const e = TX.doc;
    if (!e) return;
    const q = $('sq').value.trim().toLocaleLowerCase();
    const mark = (s) => {
      if (!q) return SL.esc(s);
      const low = s.toLocaleLowerCase();
      if (low.length !== s.length) return SL.esc(s);
      let out = '';
      let i = 0;
      for (let j; (j = low.indexOf(q, i)) >= 0; i = j + q.length) out += SL.esc(s.slice(i, j)) + '<mark>' + SL.esc(s.slice(j, j + q.length)) + '</mark>';
      return out + SL.esc(s.slice(i));
    };
    const list = q ? TX.lines.filter((l) => l[2].toLocaleLowerCase().includes(q) || l[3].toLocaleLowerCase().includes(q)) : TX.lines;
    const lang = SL.esc(e.lang);
    $('sLines').innerHTML = list
      .map((l) => `<div class="sl"><time title="${e.live ? SL.esc(new Date(e.at + l[0] * 1000).toLocaleTimeString()) : ''}">${SL.fmtTime(l[0])}</time><p lang="${lang}" dir="auto">${mark(l[2])}</p>${l[3] ? `<p class="tr" dir="auto">${mark(l[3])}</p>` : ''}</div>`)
      .join('');
    $('sNone').hidden = list.length > 0;
    $('sCount').textContent = q && list.length ? `${list.length.toLocaleString()} found` : '';
  }
  $('sq').oninput = soon(drawStream);
  for (const b of $('hKind').children) b.onclick = () => (location.hash = b.dataset.k ? '#history/streams' : '#history');

  async function removeStream(id) {
    const e = TX.list.find((x) => x.id === id);
    if (!e || !confirm(`Delete the text of “${e.title || e.name || 'this stream'}”? This can’t be undone.`)) return;
    await SL.send('transcript.remove', { id });
    if (TX.id) location.hash = '#history/streams';
    else loadStreams();
  }
  $('sList').addEventListener('click', (e) => {
    const b = e.target.closest('[data-del]');
    if (b) removeStream(b.closest('.srow').dataset.id);
  });
  $('sDel').onclick = () => removeStream(TX.id);
  $('sCopy').onclick = async () => {
    await navigator.clipboard.writeText(TX.lines.map((l) => l[2] + (l[3] ? '\n' + l[3] : '')).join('\n'));
    toast('Copied');
  };
  $('sSave').onchange = () => {
    const f = $('sSave').value;
    $('sSave').value = '';
    const e = TX.doc;
    if (f && e) download(T.fileName([e.name, e.title].filter(Boolean).join(' '), e.lang, f), T.file(TX.lines, f), 'text/plain');
  };
  $('sRead').onclick = async () => {
    const e = TX.doc;
    const list = (await api.storage.local.get('readerTexts')).readerTexts || [];
    const id = 'stream-' + e.id;
    const text = TX.lines.map((l) => l[2]).join('\n').slice(-200000); // what the Reader takes
    await api.storage.local.set({ readerTexts: [{ id, title: e.title || e.name, text, lang: e.lang, url: e.url, at: Date.now() }, ...list.filter((t) => t.id !== id)].slice(0, 30) });
    location.href = '../reader/reader.html#' + id;
  };

  // ================================================================ word level
  // Like Language Reactor (owner 2026-12-08): a graph of the language's most common words in five
  // bands, and a level 0–5 picked on it. The words of the chosen bands count as known for
  // underlines, word translations and % understood (SL.levelWords). Nothing is marked: a word you
  // set yourself keeps its status, and changing the level changes nothing else.
  const LV = { lang: '', data: null, busy: false, seq: 0, t: 0, scroll: false };
  /** The graph again a moment after words change (its marked share); not for a search or a sort. */
  function levelSoon() {
    clearTimeout(LV.t);
    LV.t = setTimeout(renderLevel, 400);
  }
  const lvEsc = SL.esc;
  const nf = (n) => n.toLocaleString();
  const curLevel = (lang) => Math.max(0, Math.min(5, Math.round(+((S.knownLevel || {})[lang]) || 0)));
  async function setLevel(lang, level) {
    const cur = await SL.getSettings();
    const map = Object.assign({}, cur.knownLevel || {});
    if (level) map[lang] = level;
    else delete map[lang];
    S = await SL.setSettings({ knownLevel: map });
    drawLevel();
  }
  async function renderLevel() {
    const el = $('wLevel');
    if (!el) return;
    const lang = W.lang;
    const seq = ++LV.seq;
    try {
      const r = await SL.send('words.levelBands', { lang });
      if (seq !== LV.seq) return;
      LV.lang = lang;
      LV.data = r;
    } catch {
      if (seq !== LV.seq) return;
      LV.lang = lang;
      LV.data = { bands: [], undo: 0 };
    }
    drawLevel();
  }
  function drawLevel() {
    const el = $('wLevel');
    const d = LV.data;
    if (!el || !d || LV.lang !== W.lang) return;
    const name = lvEsc(SL.langName(W.lang));
    if (!d.bands.length) {
      el.hidden = true;
      el.innerHTML = '';
      $('lvGo').textContent = '';
      return;
    }
    // The graph is drawn again on every change: the keyboard stays on the button it was on.
    const a = document.activeElement;
    const keep = a && el.contains(a) && a.dataset.lvl != null ? (a.closest('.lv-seg') ? '.lv-seg ' : '.lv-graph ') + `[data-lvl="${a.dataset.lvl}"]` : '';
    const lvl = Math.min(curLevel(W.lang), d.bands.length);
    const n = lvl ? d.bands[lvl - 1].to : 0;
    const what = lvl
      ? `The ${nf(n)} most common ${name} words count as known: no underline, no word translation. Words you mark yourself keep their status.`
      : `Every ${name} word you haven’t marked is new. Pick the band you already know, and its words stop getting underlines and translations.`;
    const cols = d.bands
      .map((b) => {
        const on = b.level <= lvl;
        const pk = b.total ? (b.known / b.total) * 100 : 0;
        const pl = b.total ? (b.learning / b.total) * 100 : 0;
        const range = `${nf(b.from)}–<wbr>${nf(b.to)}`;
        const label = `Level ${b.level}: the ${nf(b.to)} most common words. ${Math.round(pk)}% marked known`;
        return `<button class="lv-col${on ? ' on' : ''}" data-lvl="${b.level}" aria-pressed="${b.level === lvl}" aria-label="${label}" title="Level ${b.level}: the ${nf(b.to)} most common words count as known. You marked ${nf(b.known)} of these ${nf(b.total)} known${b.learning ? `, ${nf(b.learning)} learning` : ''}.">
          <span class="lv-n">${b.level}</span><span class="lv-r num">${range}</span><span class="lv-pct num">${Math.round(pk)}%</span>
          <span class="lv-bar"><span class="lv-fill k" style="width:${pk.toFixed(1)}%"></span><span class="lv-fill l" style="width:${pl.toFixed(1)}%;left:${pk.toFixed(1)}%"></span></span>
        </button>`;
      })
      .join('');
    const seg = [0].concat(d.bands.map((b) => b.level)).map((v) => `<button data-lvl="${v}" class="${v === lvl ? 'on' : ''}" aria-pressed="${v === lvl}">${v ? v : 'Off'}</button>`).join('');
    el.innerHTML = `<div><h2 class="lv-t">Your ${name} level</h2><div class="muted small">${what}</div></div><div class="seg lv-seg" role="group" aria-label="Level">${seg}</div>
      <div class="lv-graph" role="group" aria-label="${name} words by how common they are">${cols}</div>
      <div class="lv-row lv-foot small muted"><span class="lv-key"><i class="sw-lvl"></i>Known by your level</span><span class="lv-key"><i class="sw-k"></i>Marked known</span><span class="lv-key"><i class="sw-l"></i>Learning</span>${
        d.undo ? `<button class="btn sm" data-lv="undo" title="The words the earlier level check (or “the most common”) marked known go back to new">Unmark the ${nf(d.undo)} words marked by the old level check</button>` : ''
      }</div>`;
    el.hidden = false;
    $('lvGo').textContent = lvl ? `Level ${lvl}` : 'Set your level';
    if (keep) {
      const k = el.querySelector(keep);
      if (k) k.focus({ preventScroll: true });
    }
    if (LV.scroll) {
      LV.scroll = false;
      el.scrollIntoView({ block: 'start' });
    }
  }
  $('lvGo').onclick = () => $('wLevel').scrollIntoView({ block: 'start' });
  $('wLevel').addEventListener('click', async (e) => {
    const b = e.target.closest('[data-lvl],[data-lv]');
    if (!b) return;
    if (b.dataset.lvl != null) return setLevel(W.lang, +b.dataset.lvl);
    if (b.dataset.lv === 'undo') {
      b.disabled = true;
      const r = await SL.send('words.knowTop.undo', { lang: W.lang }).catch(() => ({ removed: 0 }));
      toast(r.removed ? `${r.removed.toLocaleString()} words are new again.` : 'Nothing to undo.');
      await loadWords();
    }
  });

  // ================================================================ tabs
  function route() {
    let [tab, arg, more] = location.hash.slice(1).split('/');
    // #level (from the popup, the home page and Get started): the word level on the words page
    if (tab === 'level') {
      tab = 'words';
      LV.scroll = true; // once the graph is drawn

    }
    const t = TABS.includes(tab) ? tab : 'bookmarks';
    for (const x of TABS) {
      $('t-' + x).hidden = x !== t;
      const a = document.querySelector(`[data-tab="${x}"]`);
      a.classList.toggle('on', x === t);
      a.setAttribute('aria-selected', String(x === t));
    }
    TX.on = t === 'history' && arg === 'streams';
    TX.id = TX.on ? more || '' : '';
    heads();
    const name = { bookmarks: 'Bookmarks', words: 'Words', history: 'History' }[t];
    document.title = name + ' · Subling';
    if ($('libTitle')) $('libTitle').textContent = name;
    if (t === 'words') {
      if (arg) W.lang = SL.normLang(decodeURIComponent(arg));
      if (more) $('wq').value = decodeURIComponent(more); // from Search everything
      const ready = loadWords();
      if (more) Promise.resolve(ready).then(() => $('wq').scrollIntoView({ block: 'start' }));
    }
    if (t === 'history') loadHistory().then(loadStreams);
  }
  window.addEventListener('hashchange', route);

  // Live: words change in a video tab, or sync brings changes. A change this page made itself
  // (its list already has it) is not loaded again.
  let wt = 0;
  const sameWords = (a, b) => {
    a = a || {};
    const ka = Object.keys(a);
    if (ka.length !== Object.keys(b).length) return false;
    for (const k of ka) if (a[k] !== b[k]) return false;
    return true;
  };
  api.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local') return;
    if (changes.history && !$('t-history').hidden) loadHistory();
    if (changes.transcripts && !$('t-history').hidden && !$('sq').value) loadStreams(); // one is being written now
    const key = 'w:' + W.lang;
    if (changes[key] && !$('t-words').hidden) {
      const lang = W.lang;
      const stored = changes[key].newValue;
      clearTimeout(wt);
      // (checked after the pause: the page notes its own change when the background answers)
      wt = setTimeout(() => {
        if (W.lang === lang && sameWords(stored, W.words)) return;
        loadWords();
      }, 300);
    }
  });

  route();
  await load();
  // Tab counts for the tabs not shown yet.
  wordLangs().then(({ counts }) => {
    const total = Object.values(counts).reduce((n, c) => n + c.total, 0);
    $('tnWords').textContent = total ? total.toLocaleString() : '';
  });
  api.storage.local.get('history').then(({ history: h }) => ($('tnHistory').textContent = h && h.length ? h.length.toLocaleString() : ''));
})();

