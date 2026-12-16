/* Subling — lookup card (dictionary, translations, examples, word status, Anki) and the card
 * editor (every field that goes to Anki, editable before adding). */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const esc = SL.esc;
  const W = () => SL.Words;
  /** The word's base form: the translator's, else the word-family list's ('' when it is one). */
  function baseOf(st) {
    const g = st.data && st.data.google;
    const nk = st.word ? SL.normWord(st.word, st.lang) : '';
    let b = (g && g.base) || '';
    if (!b && nk && W() && W().lang === st.lang && W().fam) b = W().fam.get(nk) || '';
    return b && SL.normWord(b, st.lang) !== nk ? b : '';
  }

  let el = null; // the card (.sl-card)
  let inner = null; // everything render() rebuilds (display:contents)
  let menuEl = null; // status / deck / keys menu; survives re-renders so the filter keeps focus
  let cur = null; // current lookup state
  let offKeys = null;

  // [value, label, key, colour, letter]
  const STATUS = [
    [0, 'New', '1', 'var(--sl-new,#4ea1ff)', 'U'],
    [1, 'Learning', '2', 'var(--sl-learning,#ffb02e)', 'T'],
    [2, 'Known', '3', '#30d158', 'K'],
    [3, 'Ignored', '4', '#8e8e93', 'I'],
  ];
  const STATUS_LETTER = { u: 0, t: 1, k: 2, i: 3 };

  const CHEV = '<svg class="ico" width="12" height="12" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 8l4 4 4-4"/></svg>';
  const CHEV_UP = '<svg class="ico" width="12" height="12" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 12l4-4 4 4"/></svg>';
  const BOOKMARK = (on) =>
    `<svg class="ico" width="16" height="16" viewBox="0 0 20 20" fill="${on ? 'currentColor' : 'none'}" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round" aria-hidden="true"><path d="M6 3.5h8a1 1 0 0 1 1 1V17l-5-3.6L5 17V4.5a1 1 0 0 1 1-1z"/></svg>`;
  const PENCIL = '<svg class="ico" width="15" height="15" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12.5 4.5l3 3L7 16H4v-3z"/><path d="M11 6l3 3"/></svg>';
  const PLAY = '<svg class="ico" width="14" height="14" viewBox="0 0 20 20" aria-hidden="true"><path d="M6 4.5v11l9-5.5z" fill="currentColor"/></svg>';
  const STOP = '<svg class="ico" width="14" height="14" viewBox="0 0 20 20" aria-hidden="true"><rect x="5" y="5" width="10" height="10" rx="1.5" fill="currentColor"/></svg>';

  /** Anki deck for a learning language (falls back to the general deck). */
  function deckFor(lang) {
    const S = SL.S || {};
    const map = S.ankiDeckByLang || {};
    return map[SL.normLang(lang)] || S.ankiDeck || 'Subling';
  }

  // Deck names from Anki, fetched once per page session (only successful answers are kept).
  let deckList = null;
  let deckReq = null;
  function loadDecks() {
    if (deckList) return Promise.resolve(deckList);
    if (!deckReq) {
      deckReq = SL.send('anki.call', { action: 'deckNames' })
        .then((list) => {
          deckList = (Array.isArray(list) ? list : []).slice().sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
          return deckList;
        })
        .finally(() => {
          deckReq = null;
        });
    }
    return deckReq;
  }

  function links(word, lang) {
    const q = encodeURIComponent(word);
    const base = SL.normLang(lang);
    const l2 = base.split('-')[0];
    const list = [
      ['Images', `https://www.google.com/search?tbm=isch&q=${q}`],
      ['Wiktionary', `https://en.wiktionary.org/wiki/${q}`],
      ['Forvo', `https://forvo.com/word/${q}/#${l2}`],
      ['YouGlish', `https://youglish.com/pronounce/${q}/${encodeURIComponent(SL.langName(lang).toLowerCase().replace(/ \(.*\)/, ''))}`],
      ['Reverso', `https://context.reverso.net/translation/${encodeURIComponent(SL.langName(lang).toLowerCase().replace(/ \(.*\)/, ''))}-english/${q}`],
    ];
    if (base === 'ja') list.push(['Jisho', `https://jisho.org/search/${q}`], ['Weblio', `https://www.weblio.jp/content/${q}`]);
    if (base.startsWith('zh')) list.push(['MDBG', `https://www.mdbg.net/chinese/dictionary?wdqb=${q}`], ['Pleco', `https://www.pleco.com/`]);
    if (base === 'ko') list.push(['Naver', `https://korean.dict.naver.com/koendict/#/search?query=${q}`]);
    if (base === 'ru') list.push(['OpenRussian', `https://en.openrussian.org/ru/${q}`]);
    if (base === 'de') list.push(['DWDS', `https://www.dwds.de/wb/${q}`]);
    if (base === 'fr') list.push(['Larousse', `https://www.larousse.fr/dictionnaires/francais/${q}`]);
    if (base === 'es') list.push(['RAE', `https://dle.rae.es/${q}`], ['SpanishDict', `https://www.spanishdict.com/translate/${q}`]);
    if (base === 'it') list.push(['Treccani', `https://www.treccani.it/vocabolario/ricerca/${q}`]);
    if (base === 'pt') list.push(['Priberam', `https://dicionario.priberam.org/${q}`]);
    return list;
  }

  // ---------------- keys ----------------
  /** Does a keydown match a key spec like "e", "Shift+K", "Alt+ArrowRight"? (core.js's SL.keyMatch when present) */
  function keyIs(e, spec) {
    if (!spec) return false;
    if (SL.keyMatch) return SL.keyMatch(e, spec);
    const parts = String(spec).split('+');
    const key = parts.pop();
    const mods = parts.map((m) => m.toLowerCase());
    const want = {
      shift: mods.includes('shift'),
      alt: mods.includes('alt') || mods.includes('option'),
      ctrl: mods.includes('ctrl') || mods.includes('control'),
      meta: mods.includes('meta') || mods.includes('cmd'),
    };
    if (!!e.shiftKey !== want.shift || !!e.altKey !== want.alt || !!e.ctrlKey !== want.ctrl || !!e.metaKey !== want.meta) return false;
    if (key.length === 1) return (SL.keyChar ? SL.keyChar(e) : String(e.key).toLowerCase()) === key.toLowerCase();
    return e.key === key;
  }

  /** "Shift+K" → "⇧K", "q" → "Q" (for the keys sheet and button hints). */
  function keyLabel(spec) {
    if (!spec) return '';
    const sym = { shift: '⇧', alt: '⌥', option: '⌥', ctrl: '⌃', control: '⌃', meta: '⌘', cmd: '⌘' };
    const arrows = { ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓', Enter: '↩', Escape: 'Esc' };
    const parts = String(spec).split('+');
    const key = parts.pop();
    return parts.map((m) => sym[m.toLowerCase()] || m).join('') + (arrows[key] || (key.length === 1 ? key.toUpperCase() : key));
  }

  const S = () => SL.S || {};
  const kAdd = () => S().keyAddLine || 'q';
  const kEdit = () => S().keyCreator || 'e';
  const kBookmark = () => S().keyBookmark || 'b';
  const kCopy = () => S().keyCopy || 'c';
  const isMac = /Mac|iPhone|iPad/i.test((g.navigator && (g.navigator.platform || g.navigator.userAgent)) || '');

  function close() {
    if (!el) return;
    stopPreview();
    el.remove();
    el = null;
    inner = null;
    menuEl = null;
    if (offKeys) {
      offKeys();
      offKeys = null;
    }
    const c = cur;
    cur = null;
    if (c && c.onClose) c.onClose();
  }

  function isOpen() {
    return !!el;
  }

  function phrase(st) {
    if (!st.tokens || st.a == null) return st.word;
    return st.tokens
      .slice(st.a, st.b + 1)
      .map((t) => t.t)
      .join('')
      .replace(/\s+/g, ' ') // the same key as the line's expression (SL.phrases)
      .trim();
  }

  /** Card keys go through the shared keyboard hub (priority 100) when it exists. */
  function bindKeys() {
    if (SL.keys && SL.keys.add) {
      offKeys = SL.keys.add((e) => handleKey(e), 100);
      return;
    }
    const h = (e) => {
      if (!e.isTrusted || SL.isTyping(e)) return;
      if (handleKey(e)) {
        e.preventDefault();
        e.stopPropagation();
        e.stopImmediatePropagation();
      }
    };
    window.addEventListener('keydown', h, true);
    offKeys = () => window.removeEventListener('keydown', h, true);
  }

  /** Normalised lookup state from the caller's options. */
  function makeState(opts) {
    const st = Object.assign({}, opts);
    st.lang = SL.normLang(st.lang || (SL.S && SL.S.targetLang) || '');
    st.native = SL.normLang(st.native || SL.S.nativeLang);
    if (st.tokens && st.index != null) {
      st.a = st.index;
      st.b = st.end > st.index && st.tokens[st.end] ? st.end : st.index;
    }
    st.word = String(phrase(st) || st.word || '').trim();
    st.sentence = st.sentence || (st.cue ? String(st.cue.text || '').replace(/\s*\n\s*/g, ' ').trim() : '');
    st.gen = 0;
    st.data = {};
    st.menu = null;
    st.mode = 'card';
    return st;
  }

  /**
   * opts: { word, lang, native, sentence, tokens, index, rect, player, cue, title, url, time, onClose, edit }
   * edit: true opens straight into the card editor (Cancel then closes the card).
   */
  function open(opts) {
    close();
    const st = makeState(opts);
    cur = st;

    const root = SL.root();
    el = document.createElement('div');
    el.className = 'sl-card';
    el.setAttribute('role', 'dialog');
    el.setAttribute('aria-label', 'Word lookup');
    el.dir = 'ltr';
    el.addEventListener('mousedown', (e) => {
      e.stopPropagation();
      // Buttons never take focus from a mouse click, so Space / Enter keep their card and
      // player meaning afterwards; Tab still reaches them for keyboard use.
      if (e.button === 0 && e.target.closest && e.target.closest('button,summary')) e.preventDefault();
    });
    el.addEventListener('click', onClick);
    el.addEventListener('input', onInput);
    el.addEventListener('change', onChange);
    // Keys typed in the editor's own fields (the hub forwards them inside the shadow root only).
    el.addEventListener('keydown', onFieldKey);
    el.addEventListener('wheel', (e) => e.stopPropagation(), { passive: true });
    inner = document.createElement('div');
    inner.className = 'cin';
    el.appendChild(inner);
    root.appendChild(el);

    bindKeys();

    if (opts.edit) {
      st.editOnly = true;
      startEditor(st);
    }
    render();
    position(st.rect);
    load();
    if (st.word) {
      SL.send('history.add', { entry: { word: st.word, lang: st.lang, sentence: st.sentence || '', title: st.title || document.title, url: st.url || location.href } }).catch(() => {});
      if (SL.sessionTap) SL.sessionTap('lookup', { word: st.word, lang: st.lang, sentence: st.sentence || '' });
      if (SL.S.ttsOnLookup && !opts.edit) speak();
    }
  }

  /** Where Subling's bar over the video ends, if a card this wide at `left` would lie over it (else 0). */
  function barBottom(left, w) {
    const bar = SL.player && SL.player.bar;
    const tb = bar && bar.querySelector('.tb');
    const b = tb && tb.getBoundingClientRect();
    return b && b.height && b.bottom > 0 && b.left < left + w && b.right > left ? b.bottom : 0;
  }

  function position(rect) {
    if (!el) return;
    if (rect) cur && (cur.rect = rect);
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const editing = cur && cur.mode === 'edit';
    const w = Math.min(editing ? 440 : 380, vw - 16);
    el.style.width = w + 'px';
    const r = rect || (cur && cur.rect) || { left: vw / 2, right: vw / 2, top: vh / 2, bottom: vh / 2, width: 0, height: 0 };
    let left = r.left + (r.width || 0) / 2 - w / 2;
    left = Math.max(8, Math.min(vw - w - 8, left));
    el.style.left = left + 'px';
    if (editing) {
      // The editor is taller than a lookup: it uses the window's height, centred.
      const m = Math.min(640, vh - 16);
      el.style.bottom = '';
      el.style.top = Math.max(8, Math.round((vh - m) / 2)) + 'px';
      el.style.maxHeight = m + 'px';
      el.classList.toggle('compact', m < 300 || w < 330);
      el.classList.add('editing');
      return placeMenu();
    }
    const bar = barBottom(left, w);
    const spaceBelow = vh - r.bottom - 12;
    // Under the bar over the video, unless that leaves too little of the card.
    const under = r.top - 12 - bar;
    const spaceAbove = bar && under >= 240 ? under : r.top - 12;
    // Never taller than the window; on small players the body scrolls and the footer stays.
    const most = editing ? 640 : 560;
    const cap = (space) => Math.max(Math.min(editing ? 260 : 180, vh - 16), Math.min(space - 8, vh - 16, most));
    // When neither side has room (tiny window), the card slides over the word but stays on screen.
    if (spaceAbove >= spaceBelow) {
      const m = cap(spaceAbove);
      el.style.top = '';
      el.style.bottom = Math.max(8, Math.min(vh - r.top + 10, vh - 8 - m)) + 'px';
      el.style.maxHeight = m + 'px';
    } else {
      const m = cap(spaceBelow);
      el.style.bottom = '';
      el.style.top = Math.max(8, Math.min(r.bottom + 10, vh - 8 - m)) + 'px';
      el.style.maxHeight = m + 'px';
    }
    el.classList.toggle('compact', parseFloat(el.style.maxHeight) < 300 || w < 330);
    el.classList.toggle('editing', !!editing);
    placeMenu();
  }

  function statusOf(st) {
    if (!st.word) return 0;
    return W().lang === st.lang ? W().status(SL.normWord(st.word, st.lang)) : 0;
  }

  function readingOf(st) {
    const d = st.data;
    const g1 = d.google;
    return (d.jisho && d.jisho[0] && d.jisho[0].reading && d.jisho[0].reading !== st.word ? d.jisho[0].reading : '') || (g1 && g1.translit && g1.translit.toLowerCase() !== st.word.toLowerCase() ? g1.translit : '');
  }

  // ---------------- frequency / gender (answers from the data lane; nothing shown when missing) ----------------
  /** Rank of the word from a 'freq' answer: a number, [rank], { word: rank }, { ranks: { word: rank } } or [{ rank }]. */
  function freqRank(r, word) {
    if (r == null) return undefined;
    const w = String(word || '');
    const lw = w.toLocaleLowerCase();
    const pick = (o) => (o && typeof o === 'object' && !Array.isArray(o) ? (w in o ? o[w] : lw in o ? o[lw] : undefined) : undefined);
    let v = r;
    if (Array.isArray(r)) v = r[0];
    else if (typeof r === 'object') {
      if (r.ranks) v = pick(r.ranks);
      else if ('rank' in r) v = r.rank;
      else v = pick(r);
    }
    if (v && typeof v === 'object') v = 'rank' in v ? v.rank : undefined;
    if (v === null || v === 0 || v === false) return null; // the list has no entry: rare
    return typeof v === 'number' && isFinite(v) && v > 0 ? v : undefined;
  }

  function freqLabel(rank) {
    if (rank === undefined) return '';
    if (rank === null) return 'Rare';
    for (const n of [1000, 2000, 5000, 10000, 20000]) if (rank <= n) return `Top ${n / 1000}k`;
    return 'Rare';
  }

  /** Grammatical gender from a 'gender' answer: "m" | "f" | "n" | "c" | { gender } | { word: g }. */
  function genderOf(r, word) {
    if (!r) return '';
    let v = r;
    if (Array.isArray(r)) v = r[0];
    else if (typeof r === 'object') v = r.gender || r[word] || r[String(word).toLocaleLowerCase()] || (r.genders && r.genders[word]) || '';
    if (v && typeof v === 'object') v = v.gender || '';
    v = String(v || '').toLowerCase();
    const map = { m: 'm', masc: 'm', masculine: 'm', f: 'f', fem: 'f', feminine: 'f', n: 'n', neut: 'n', neuter: 'n', c: 'c', common: 'c', mf: 'm/f', 'm/f': 'm/f' };
    return map[v] || '';
  }
  const GENDER_NAME = { m: 'Masculine', f: 'Feminine', n: 'Neuter', c: 'Common gender', 'm/f': 'Masculine or feminine' };

  // ---------------- render ----------------
  function render() {
    if (!el || !cur) return;
    if (cur.mode === 'edit') return renderEditor();
    const st = cur;
    const d = st.data;
    const s = SL.S;
    const g1 = d.google;
    const status = statusOf(st);
    const reading = readingOf(st);
    st.reading = reading;
    const rtl = SL.langInfo(st.lang).rtl;
    const dirAttr = rtl ? 'dir="rtl"' : '';

    // Header: word · reading · gender · listen · frequency   …   selection · keys · close
    const gender = genderOf(d.gender, st.word);
    const fl = freqLabel(freqRank(d.freq, st.word));
    let h = '';
    h += `<div class="hd">
      <div class="hl">
        <div class="hw"><span class="word" ${dirAttr}>${esc(st.word)}</span>${reading ? `<span class="reading">${esc(reading)}</span>` : ''}${
          gender ? `<span class="gen" title="${esc(GENDER_NAME[gender] || '')}">${esc(gender)}</span>` : ''
        }</div>
        <button class="ib play" data-act="speak" title="Listen (P)" aria-label="Listen">${SL.icon('speaker', 17)}</button>
        ${nativeBtn(st)}
        ${fl ? `<span class="freq${fl === 'Rare' ? ' rare' : ''}" title="How common this word is">${esc(fl)}</span>` : ''}
        ${d.seen && d.seen.n > 1 ? `<span class="freq met" title="You have met this word ${d.seen.n} times in your videos">Met ${d.seen.n}×</span>` : ''}
      </div>
      <div class="hr">
      ${
        st.tokens
          ? `<span class="span-ctl"><button class="ib sm" data-act="shrink" title="Shorter selection (←)" aria-label="Shorter selection">${SL.icon('minus', 13)}</button><button class="ib sm" data-act="grow" title="Add the next word (→)" aria-label="Add the next word">${SL.icon('plus', 13)}</button></span>`
          : ''
      }
        <button class="ib sm help${st.menu === 'keys' ? ' open' : ''}" data-act="keys" title="Keyboard shortcuts (?)" aria-label="Keyboard shortcuts" aria-haspopup="dialog" aria-expanded="${st.menu === 'keys'}">?</button>
        <button class="ib sm" data-act="close" title="Close (Esc)" aria-label="Close">${SL.icon('close', 15)}</button>
      </div>
    </div>`;

    h += `<div class="bd">`;

    // Translation first
    if (g1) {
      const terms = g1.dict && g1.dict.length ? g1.dict : [];
      h += `<section class="sec tr-sec"><div class="gloss">${esc(g1.translation)}</div>`;
      for (const d1 of terms.slice(0, 4)) {
        h += `<div class="pos-row"><span class="pos">${esc(d1.pos)}</span>${d1.terms.map((t) => `<span class="chip">${esc(t)}</span>`).join('')}</div>`;
      }
      const base = baseOf(st);
      if (base) h += `<div class="base">Base form <button class="lnk" data-act="lookup" data-word="${esc(base)}">${esc(base)}</button></div>`;
      h += `</section>`;
    } else if (d.googleErr) {
      h += `<section class="sec tr-sec unav"><div class="ut">Translation unavailable<button class="lnk retry" data-act="retry">Try again</button></div><div class="why">${esc(shortErr(d.googleErr))}</div></section>`;
    } else {
      h += `<section class="sec tr-sec"><div class="sk big"></div><div class="sk short"></div></section>`;
    }

    // Slang: what it means on streams and in chats, whatever the dictionaries say
    if (d.slang) {
      const g = d.slang;
      h += `<section class="sec slang"><h4>Slang${g.register === 'vulgar' ? '<span class="tag">vulgar</span>' : ''}</h4><div>${SL.normWord(g.word, st.lang) !== SL.normWord(st.word, st.lang) ? `<b>${esc(g.word)}</b> ` : ''}${esc(g.gloss)}</div>${
        g.plain ? `<div class="base">In plain words: ${esc(g.plain)}</div>` : ''
      }${g.note ? `<div class="base">${esc(g.note)}</div>` : ''}</section>`;
    }

    // Jisho
    if (d.jisho && d.jisho.length) {
      h += `<section class="sec"><h4>Jisho</h4>`;
      for (const j of d.jisho.slice(0, 2)) {
        const tags = [j.common ? 'common' : '', ...(j.jlpt || [])].filter(Boolean);
        h += `<div class="jentry"><div class="jhw">${esc(j.word)} <span class="reading">${esc(j.reading)}</span>${tags.map((t) => `<span class="tag">${esc(t)}</span>`).join('')}</div><ol>`;
        for (const sense of j.senses.slice(0, 4)) h += `<li>${sense.pos ? `<span class="pos">${esc(sense.pos)}</span> ` : ''}${esc(sense.defs.join('; '))}</li>`;
        h += `</ol></div>`;
      }
      h += `</section>`;
    } else if (s.dictJisho && st.lang === 'ja' && d.jisho === undefined) {
      h += `<section class="sec"><h4>Jisho</h4><div class="sk"></div><div class="sk short"></div></section>`;
    }

    // Wiktionary
    if (d.wiki && d.wiki.entries && d.wiki.entries.length) {
      h += `<section class="sec"><h4>Wiktionary${d.wiki.word !== st.word ? ` · ${esc(d.wiki.word)}` : ''}</h4>`;
      for (const e of d.wiki.entries.slice(0, 3)) {
        h += `<div class="pos">${esc(e.pos)}</div><ol>`;
        for (const def of e.defs.slice(0, 4)) {
          h += `<li>${esc(def.text)}`;
          for (const ex of (def.examples || []).slice(0, 1)) h += `<div class="ex-mini" ${dirAttr}>${esc(ex.text)}${ex.translation ? `<span> — ${esc(ex.translation)}</span>` : ''}</div>`;
          h += `</li>`;
        }
        h += `</ol>`;
      }
      h += `</section>`;
    } else if (s.dictWiktionary && d.wiki === undefined) {
      h += `<section class="sec"><h4>Wiktionary</h4><div class="sk"></div><div class="sk short"></div></section>`;
    }

    // Monolingual definitions from Google
    if (g1 && g1.defs && g1.defs.length) {
      h += `<details class="sec" ${st.defsOpen ? 'open' : ''}><summary><h4>Definitions in ${esc(SL.langName(st.lang))}</h4></summary>`;
      for (const dd of g1.defs.slice(0, 3)) {
        h += `<div class="pos">${esc(dd.pos)}</div><ol ${dirAttr}>`;
        for (const e of dd.entries) h += `<li>${esc(e.gloss)}${e.example ? `<div class="ex-mini">${esc(e.example)}</div>` : ''}</li>`;
        h += `</ol>`;
      }
      h += `</details>`;
    }

    // Examples
    const inVideo = st.player && st.player.examplesFor ? st.player.examplesFor(st.word, st.cue) : [];
    if (inVideo.length) {
      h += `<section class="sec"><h4>In this video</h4>`;
      for (const c of inVideo.slice(0, 4)) {
        h += `<button class="ex row" data-act="seek" data-time="${c.start}" ${dirAttr}><span class="t">${st.live ? SL.icon('replay', 12) : SL.fmtTime(c.start)}</span><span>${highlight(c.text, st.word)}</span></button>`;
      }
      h += `</section>`;
    }
    // A line from another of your videos (words stick better met in more than one place).
    const flat = (x) => String(x || '').replace(/\s+/g, ' ').trim().toLocaleLowerCase();
    const other = d.seen && d.seen.example;
    if (other && flat(other) !== flat(st.sentence) && !inVideo.some((c) => flat(c.text) === flat(other))) {
      h += `<section class="sec"><h4>From your videos</h4><div class="ex mine" ${dirAttr}>${highlight(other, st.word)} <button class="ib xs" data-act="say" data-text="${esc(other)}" title="Listen" aria-label="Listen">${SL.icon('speaker', 14)}</button></div></section>`;
    }
    if (s.exTatoeba) {
      if (d.tatoeba && d.tatoeba.length) {
        h += `<section class="sec"><h4>Example sentences</h4>`;
        for (const ex of d.tatoeba.slice(0, 5)) {
          h += `<div class="ex"><div ${dirAttr}>${highlight(ex.text, st.word)} <button class="ib xs" data-act="say" data-text="${esc(ex.text)}" title="Listen" aria-label="Listen">${SL.icon('speaker', 14)}</button></div>${ex.translation ? `<div class="tr">${esc(ex.translation)}</div>` : ''}</div>`;
        }
        h += `</section>`;
      } else if (!d.tatoebaDone) {
        h += `<section class="sec"><h4>Example sentences</h4><div class="sk"></div><div class="sk short"></div></section>`;
      }
    }
    if (s.exGoogle && g1 && g1.examples && g1.examples.length && !(d.tatoeba && d.tatoeba.length >= 3)) {
      h += `<section class="sec"><h4>More examples</h4>${g1.examples
        .slice(0, 3)
        .map((x) => `<div class="ex" ${dirAttr}>${highlight(x, st.word)}</div>`)
        .join('')}</section>`;
    }

    // Sentence
    if (st.sentence) {
      h += `<section class="sec sent"><h4>Sentence</h4><div class="s" ${dirAttr}>${highlight(st.sentence, st.word)}</div>${
        d.sentenceTr ? `<div class="tr">${esc(d.sentenceTr)}</div>` : d.sentenceTrErr ? '' : '<div class="sk short"></div>'
      }</section>`;
    }

    if (s.externalLinks) {
      h += `<div class="links">${links(st.word, st.lang)
        .map(([n, u]) => `<a href="${esc(u)}" target="_blank" rel="noopener noreferrer">${esc(n)}</a>`)
        .join('')}</div>`;
    }
    h += `</div>`;

    // Footer: status line (word … status pill), then Add · Edit · deck · bookmark · copy
    const [, sLabel, , sColor] = STATUS[status] || STATUS[0];
    const added = st.added;
    const deck = deckFor(st.lang);
    const bmOn = !!st.bm;
    // Bookmarks open a web page again later: none for cards on other addresses (the Reader).
    const canBm = canBookmark(st);
    // A status that comes from the word's family (comer known → comemos known).
    const nk = st.word ? SL.normWord(st.word, st.lang) : '';
    const inh = nk && W().lang === st.lang && W().inherited ? W().inherited(nk) : null;
    const famNote = inh
      ? `<div class="famn" title="A status set here changes this form only.">${inh.status === 2 ? 'Known' : 'Learning'} ${
          inh.base === nk ? 'from its other forms' : `as a form of <button class="lnk" data-act="lookup" data-word="${esc(inh.base)}">${esc(inh.base)}</button>`
        }</div>`
      : '';
    h += `<div class="ft">
      <div class="strow">
        <span class="stw" ${dirAttr}>${esc(st.word)}</span>
        <button class="ib xs cp" data-act="copy" title="Copy word (${esc(keyLabel(kCopy()))})" aria-label="Copy word">${SL.icon('copy', 13)}</button>
        <span class="sp"></span>
        <button class="pill s${status}" data-act="statuscycle" style="--c:${sColor}" title="Word status: tap for the next one (or 1–4)" aria-label="Word status: ${esc(sLabel)}. Tap for the next status."><i class="dot"></i><span>${sLabel}</span></button>
      </div>${famNote}
      <div class="acts">
        <button class="btn primary" data-act="anki" ${st.adding ? 'disabled' : ''} title="Save as a card (${esc(keyLabel(kAdd()))} or ↩)">${SL.icon(added ? 'check' : 'cards', 16)}<span class="lbl">${st.adding ? esc(st.adding) : added ? esc(added) : 'Add card'}</span><kbd>${esc(keyLabel(kAdd()))}</kbd></button>
        <button class="btn icon edit" data-act="edit" ${st.adding ? 'disabled' : ''} title="Edit the card before adding (${esc(keyLabel(kEdit()))})" aria-label="Edit card">${PENCIL}</button>
        <button class="btn deck${st.menu === 'deck' ? ' open' : ''}" data-act="deck" aria-haspopup="menu" aria-expanded="${st.menu === 'deck'}" title="Anki deck for ${esc(SL.langName(st.lang))}: ${esc(deck)}"><span class="dn">${esc(shortDeck(deck))}</span>${CHEV}</button>
        ${canBm ? `<button class="btn icon bm${bmOn ? ' on' : ''}" data-act="bookmark" aria-pressed="${bmOn}" ${st.bmBusy ? 'disabled' : ''} title="${bmOn ? 'Remove bookmark' : st.player && st.cue ? 'Bookmark this line' : 'Bookmark this sentence'} (${esc(keyLabel(kBookmark()))})" aria-label="${bmOn ? 'Remove bookmark' : 'Bookmark'}">${BOOKMARK(bmOn)}</button>` : ''}
      </div>
    </div>`;

    const bd = inner.querySelector('.bd');
    const scroll = bd ? bd.scrollTop : 0;
    const det = inner.querySelector('details.sec');
    if (det) st.defsOpen = det.open;
    inner.innerHTML = h;
    const bd2 = inner.querySelector('.bd');
    if (bd2) bd2.scrollTop = scroll;
    if (st.menu === 'status') renderStatusMenu();
    placeMenu();
  }

  function shortDeck(name) {
    // "Languages::Spanish::Mining" → "Mining"; the full path is in the title and the menu.
    const parts = String(name).split('::');
    return parts[parts.length - 1] || name;
  }

  function highlight(text, word) {
    const e = esc(text);
    if (!word) return e;
    const w = esc(word);
    const i = e.toLocaleLowerCase().indexOf(w.toLocaleLowerCase());
    if (i < 0) return e;
    return e.slice(0, i) + '<mark>' + e.slice(i, i + w.length) + '</mark>' + e.slice(i + w.length);
  }

  // ---------------- menus (status, deck, keys) ----------------
  function ensureMenu(kind) {
    if (!menuEl) {
      menuEl = document.createElement('div');
      el.appendChild(menuEl);
    }
    menuEl.setAttribute('role', kind === 'keys' ? 'dialog' : 'menu');
    if (menuEl.dataset.kind !== kind) {
      menuEl.dataset.kind = kind;
      delete menuEl.dataset.now;
      menuEl.textContent = '';
    }
    menuEl.className = 'cmenu ' + kind;
    return menuEl;
  }

  function dropMenu() {
    if (!cur || !cur.menu) return false;
    cur.menu = null;
    if (menuEl) {
      menuEl.remove();
      menuEl = null;
    }
    return true;
  }

  function closeMenu() {
    if (!dropMenu()) return false;
    render();
    return true;
  }

  /**
   * Menus never cover the card's other controls: the keys menu hangs below the header,
   * right-aligned under "?"; the status and deck menus stand on top of the footer, right-aligned
   * to their button. Only one is open at a time. When the preferred side has no room they flip
   * to the outside of the card.
   */
  function placeMenu() {
    if (!menuEl || !cur || !cur.menu || !inner || !el) return;
    const kind = cur.menu;
    const btn = inner.querySelector(kind === 'deck' ? '[data-act="deck"]' : kind === 'keys' ? '[data-act="keys"]' : '[data-act="statusmenu"]');
    const hd = inner.querySelector('.hd');
    const ft = inner.querySelector('.ft');
    if (!btn || !hd || !ft) return;
    const r = btn.getBoundingClientRect();
    const hr = hd.getBoundingClientRect();
    const fr = ft.getBoundingClientRect();
    const cr = el.getBoundingClientRect();
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    menuEl.style.maxHeight = '';
    const mw = menuEl.offsetWidth || 220;
    const mh = menuEl.offsetHeight || 160;
    menuEl.style.left = Math.max(8, Math.min(vw - mw - 8, r.right - mw)) + 'px';
    const GAP = 6;
    const down = (y) => {
      menuEl.style.bottom = '';
      menuEl.style.top = y + 'px';
      menuEl.style.maxHeight = Math.max(96, vh - y - 8) + 'px';
    };
    const up = (y) => {
      menuEl.style.top = '';
      menuEl.style.bottom = vh - y + 'px';
      menuEl.style.maxHeight = Math.max(96, y - 8) + 'px';
    };
    if (kind === 'deck' || kind === 'status') {
      const want = Math.min(mh, 220);
      if (fr.top - GAP - want >= Math.max(8, kind === 'status' ? hr.bottom : 8)) up(fr.top - GAP);
      else if (vh - cr.bottom - GAP - want >= 8) down(cr.bottom + GAP);
      else if (cr.top - GAP - want >= 8) up(cr.top - GAP);
      else up(fr.top - GAP);
    } else {
      // Below the header, as long as it stays clear of the footer.
      const above = cr.top - GAP - 8;
      const below = vh - cr.bottom - GAP - 8;
      if (hr.bottom + GAP + mh <= fr.top - GAP) down(hr.bottom + GAP);
      else if (above >= mh) up(cr.top - GAP);
      else if (below >= mh) down(cr.bottom + GAP);
      else if (Math.max(above, below) >= 96) (above > below ? up(cr.top - GAP) : down(cr.bottom + GAP));
      else down(hr.bottom + GAP);
    }
  }

  function toggleKeysMenu() {
    const st = cur;
    if (!st || st.mode !== 'card') return;
    if (st.menu === 'keys') return closeMenu();
    dropMenu();
    st.menu = 'keys';
    const m = ensureMenu('keys');
    m.setAttribute('role', 'dialog');
    m.setAttribute('aria-label', 'Keyboard shortcuts');
    const L = (k) => esc(keyLabel(k));
    const rows = [
      [[L(kAdd()), '↩'], 'Add card'],
      [[L(kEdit())], 'Edit card first'],
      [['1', '–', '4'], 'Set status'],
      [['U', 'T', 'K', 'I'], '…or by letter'],
      [[L(kBookmark())], st.player && st.cue ? 'Bookmark line' : 'Bookmark sentence'],
      [['P'], 'Listen'],
      [['⇧', 'P'], 'Native speaker', 'nat'],
      [[L(kCopy())], 'Copy word'],
      [['→', '←'], 'Longer / shorter', 'sel'],
      [['⇧', '←'], 'Add previous word', 'sel'],
      [['Esc'], 'Close'],
    ];
    if (!canBookmark(st)) rows.splice(4, 1);
    const shown = rows.filter((r) => (st.tokens || r[2] !== 'sel') && (r[2] !== 'nat' || (st.data.audio && st.data.audio.length)));
    m.innerHTML =
      `<div class="mh">Card keys</div>` +
      shown.map(([keys, label]) => `<div class="kr"><span class="ml">${label}</span><span class="ks">${keys.map((k) => (k === '–' ? '<span class="to">–</span>' : `<kbd>${k}</kbd>`)).join('')}</span></div>`).join('');
    render();
  }

  function renderStatusMenu() {
    const st = cur;
    const m = ensureMenu('status');
    const now = statusOf(st);
    // Rebuild only when the status changed, so keyboard focus survives sections loading in.
    if (m.dataset.now === String(now) && m.firstChild) return;
    m.dataset.now = String(now);
    m.setAttribute('aria-label', 'Word status');
    m.innerHTML = STATUS.map(
      ([v, label, key, color]) =>
        `<button role="menuitemradio" aria-checked="${now === v}" class="mi${now === v ? ' on' : ''}" data-status="${v}" style="--c:${color}"><i class="dot"></i><span class="ml">${label}</span><span class="ck">${now === v ? SL.icon('check', 14) : ''}</span><kbd>${key}</kbd></button>`
    ).join('');
  }

  function toggleStatusMenu() {
    const st = cur;
    if (!st) return;
    if (st.menu === 'status') return closeMenu();
    dropMenu();
    st.menu = 'status';
    render(); // renders the menu too
    const first = menuEl && menuEl.querySelector('.mi.on');
    if (first) first.focus({ preventScroll: true });
  }

  function toggleDeckMenu() {
    const st = cur;
    if (!st) return;
    if (st.menu === 'deck') return closeMenu();
    dropMenu();
    st.menu = 'deck';
    st.deckFilter = '';
    st.deckErr = '';
    const m = ensureMenu('deck');
    m.setAttribute('aria-label', 'Anki deck');
    m.innerHTML = `<div class="mh">Deck for ${esc(SL.langName(st.lang))}</div>
      <div class="mf">${SL.icon('search', 14)}<input type="text" placeholder="Filter or new deck name" aria-label="Filter decks" spellcheck="false" autocomplete="off"></div>
      <div class="ml-list" role="group"></div>`;
    const input = m.querySelector('input');
    // Keys typed here belong to this field only; keep them away from the video site.
    for (const t of ['keydown', 'keyup', 'keypress']) input.addEventListener(t, (e) => e.stopPropagation());
    input.addEventListener('keydown', onDeckKey);
    input.addEventListener('input', () => {
      st.deckFilter = input.value;
      fillDecks();
    });
    render();
    fillDecks();
    input.focus({ preventScroll: true });
    if (!deckList) {
      loadDecks()
        .then(() => cur === st && st.menu === 'deck' && fillDecks())
        .catch((e) => {
          if (cur !== st || st.menu !== 'deck') return;
          st.deckErr = String((e && e.message) || e);
          fillDecks();
        });
    }
  }

  function deckOptions() {
    const st = cur;
    const saved = deckFor(st.lang);
    const q = (st.deckFilter || '').trim();
    const ql = q.toLocaleLowerCase();
    let names = deckList ? deckList.slice() : [saved];
    if (!names.includes(saved)) names.unshift(saved);
    if (ql) names = names.filter((n) => n.toLocaleLowerCase().includes(ql));
    const exact = q && (deckList || [saved]).some((n) => n.toLocaleLowerCase() === ql);
    return { saved, names, create: q && !exact ? q : '' };
  }

  function fillDecks() {
    const st = cur;
    if (!menuEl || !st || st.menu !== 'deck') return;
    const list = menuEl.querySelector('.ml-list');
    const { saved, names, create } = deckOptions();
    let h = '';
    for (const n of names.slice(0, 200)) {
      const on = n === saved;
      h += `<button role="menuitemradio" aria-checked="${on}" class="mi deck-i${on ? ' on' : ''}" data-deck="${esc(n)}" title="${esc(n)}"><span class="ml">${esc(n)}</span><span class="ck">${on ? SL.icon('check', 14) : ''}</span></button>`;
    }
    if (create) h += `<button role="menuitem" class="mi deck-i new" data-deck="${esc(create)}">${SL.icon('plus', 14)}<span class="ml">New deck “${esc(create)}”</span></button>`;
    if (!deckList && !st.deckErr) h += `<div class="mnote"><span class="sk"></span></div>`;
    if (st.deckErr) h += `<div class="mnote">Anki isn't reachable, so only the saved deck is listed. Open Anki to see all decks, or type a new name.</div>`;
    else if (deckList && !names.length && !create) h += `<div class="mnote">No decks match.</div>`;
    list.innerHTML = h;
    placeMenu();
  }

  function onDeckKey(e) {
    const items = menuEl ? [...menuEl.querySelectorAll('.deck-i')] : [];
    if (e.key === 'Escape') {
      e.preventDefault();
      closeMenu();
      el && el.focus && el.focus({ preventScroll: true });
    } else if (e.key === 'Enter') {
      e.preventDefault();
      const pick = items.find((b) => b.classList.contains('kb')) || (cur.deckFilter ? items[0] : null);
      if (pick) chooseDeck(pick.dataset.deck);
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (!items.length) return;
      let i = items.findIndex((b) => b.classList.contains('kb'));
      items.forEach((b) => b.classList.remove('kb'));
      i = e.key === 'ArrowDown' ? (i + 1) % items.length : (i <= 0 ? items.length : i) - 1;
      items[i].classList.add('kb');
      items[i].scrollIntoView({ block: 'nearest' });
    }
  }

  function chooseDeck(deck) {
    const st = cur;
    if (!st || !deck) return;
    const lang = SL.normLang(st.lang);
    const map = Object.assign({}, SL.S.ankiDeckByLang || {}, { [lang]: deck });
    SL.S = Object.assign({}, SL.S, { ankiDeckByLang: map }); // the next card goes there straight away
    SL.setSettings({ ankiDeckByLang: map }).catch((e) => SL.toast(String(e.message || e), 'error'));
    if (deckList && !deckList.includes(deck)) deckList = deckList.concat(deck).sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
    st.added = null;
    closeMenu();
    SL.toast(`${SL.langName(lang)} cards go to “${deck}”`, 'ok');
  }

  // ---------------- data ----------------
  async function load() {
    const st = cur;
    if (!st) return;
    const gen = ++st.gen;
    const s = SL.S;
    const word = st.word;
    const alive = () => cur === st && st.gen === gen;
    const set = (k, v) => {
      if (!alive()) return;
      st.data[k] = v;
      render();
    };
    // The sentence translation doesn't depend on the word: keep it across phrase changes.
    const keep = st.data && st.data.sentenceTr;
    st.data = keep ? { sentenceTr: keep } : {};

    if (word) {
      loadGoogle(st, set);
      if (s.slang !== false) SL.send('slang', { word, lang: st.lang, line: st.sentence || '' }).then((r) => r && set('slang', r), () => {});
      if (s.dictWiktionary) {
        SL.send('lookup.wiktionary', { word, lang: st.lang })
          .then(async (w) => {
            const b = !w.entries.length && baseOf(st);
            if (b) {
              const w2 = await SL.send('lookup.wiktionary', { word: b, lang: st.lang }).catch(() => null);
              if (w2 && w2.entries.length) return set('wiki', w2);
            }
            set('wiki', w);
          })
          .catch(() => set('wiki', { entries: [] }));
      }
      if (s.dictWiktionary) {
        st.natNow = null;
        SL.send('lookup.audio', { word, lang: st.lang }).then((a) => Array.isArray(a) && a.length && set('audio', a), () => {});
      }
      if (s.dictJisho && st.lang === 'ja') {
        SL.send('lookup.jisho', { word }).then((j) => set('jisho', j || []), () => set('jisho', []));
      }
      if (s.exTatoeba) {
        SL.send('examples.tatoeba', { word, lang: st.lang, native: st.native })
          .then((t) => {
            if (!alive()) return;
            st.data.tatoebaDone = true;
            set('tatoeba', t);
          })
          .catch(() => {
            if (!alive()) return;
            st.data.tatoebaDone = true;
            render();
          });
      }
      // Frequency and gender: shown only when the background knows them.
      // How often you have met it in your videos, and a line it was in.
      SL.send('seen.get', { lang: st.lang, word }).then((r) => r && r.n > 0 && set('seen', r), () => {});
      SL.send('freq', { lang: st.lang, words: [word] }).then((r) => r != null && set('freq', r), () => {});
      SL.send('gender', { lang: st.lang, word, words: [word] }).then((r) => r && set('gender', r), () => {});
    } else {
      st.data.tatoebaDone = true;
    }
    if (st.sentence && !st.data.sentenceTr) {
      const known = st.sentenceTr || (st.player && st.cue && st.player.translationFor && st.player.translationFor(st.cue));
      if (known) set('sentenceTr', known);
      else
        SL.send('translate', { text: st.sentence, sl: st.lang, tl: st.native }).then(
          (r) => (r && r.text ? set('sentenceTr', r.text) : set('sentenceTrErr', true)),
          () => set('sentenceTrErr', true)
        );
    }
    if (st.bm === undefined) loadBookmark(st);
  }

  function loadGoogle(st, set) {
    const s = SL.S;
    SL.send('lookup.google', { word: st.word, sl: st.lang, tl: st.native })
      .then((r) => {
        set('google', r);
        // If Wiktionary has nothing for the inflected form, try the base form.
        if (r && r.base && s.dictWiktionary && st.data.wiki && !st.data.wiki.entries.length) {
          SL.send('lookup.wiktionary', { word: r.base, lang: st.lang }).then((w) => w.entries.length && set('wiki', w), () => {});
        }
      })
      .catch((e) => set('googleErr', String((e && e.message) || e || 'no answer')));
  }

  /** "Try again" after a failed translation: only the translation is asked again. */
  function retryGoogle() {
    const st = cur;
    if (!st) return;
    const gen = st.gen;
    st.data.googleErr = null;
    render();
    loadGoogle(st, (k, v) => {
      if (cur !== st || st.gen !== gen) return;
      st.data[k] = v;
      render();
    });
  }

  /** Error text for the "unavailable" state: short, no URLs or stack noise. */
  function shortErr(msg) {
    const m = String(msg || '');
    if (/\b429\b|rate|sorry|too many/i.test(m)) return 'The translation service is busy. Try again in a minute.';
    if (/fetch|network|offline|ERR_/i.test(m)) return 'No connection to the translation service.';
    return m.replace(/https?:\/\/\S+/g, '').replace(/\s+from\s+\S+$/, '').slice(0, 120);
  }

  // ---------------- bookmarks ----------------
  /** What a bookmark of this card points at: the subtitle line (video) or the page sentence. */
  function bmTarget(st) {
    const video = !!(st.player && st.cue);
    const url = video ? location.href : st.url || location.href;
    return {
      video,
      url,
      key: SL.videoKey ? SL.videoKey(url) : url,
      time: video ? st.cue.start : null,
      end: video ? st.cue.end : null,
      text: video ? String(st.cue.text || '').replace(/\s*\n\s*/g, ' ').trim() : st.sentence || st.word,
    };
  }

  function canBookmark(st) {
    return /^https?:\/\//i.test(bmTarget(st).url || '');
  }

  function sameBookmark(b, t) {
    if (!b || b.deleted) return false;
    if (t.video) return b.time != null && Math.round(b.time * 10) === Math.round(t.time * 10);
    // Page sentences: matched by text (the time is empty or 0 for them).
    return !b.time && b.text === t.text;
  }

  function loadBookmark(st) {
    if (!canBookmark(st)) return;
    const t = bmTarget(st);
    SL.send('bookmarks.list', { key: t.key }).then(
      (list) => {
        if (cur !== st) return;
        const found = (Array.isArray(list) ? list : []).find((b) => sameBookmark(b, t)) || null;
        if ((found && found.id) !== (st.bm && st.bm.id)) {
          st.bm = found;
          if (st.mode === 'card') render();
        } else st.bm = found;
      },
      () => cur === st && (st.bm = null)
    );
  }

  /** A small JPEG of the current frame (≤192 px wide); '' when the video is DRM / cross-origin. */
  function frameThumb(video) {
    try {
      if (!video || !video.videoWidth || video.readyState < 2) return '';
      const w = Math.min(192, video.videoWidth);
      const h = Math.max(1, Math.round((w * video.videoHeight) / video.videoWidth));
      const c = document.createElement('canvas');
      c.width = w;
      c.height = h;
      c.getContext('2d').drawImage(video, 0, 0, w, h);
      const url = c.toDataURL('image/jpeg', 0.72);
      return url.length > 32 ? url : '';
    } catch {
      return '';
    }
  }

  async function toggleBookmark() {
    const st = cur;
    if (!st || st.bmBusy) return;
    if (!canBookmark(st)) return SL.toast('Only lines and sentences from web pages can be bookmarked');
    const t = bmTarget(st);
    st.bmBusy = true;
    render();
    try {
      if (st.bm) {
        await SL.send('bookmarks.remove', { id: st.bm.id });
        if (cur === st) st.bm = null;
        SL.toast('Bookmark removed');
      } else {
        const p = st.player;
        const bookmark = {
          url: t.url,
          title: st.title || document.title,
          site: (p && p.site && p.site.id !== 'generic' && p.site.name) || location.hostname.replace(/^www\./, ''),
          time: t.time,
          end: t.end,
          text: t.text,
          translation: st.data.sentenceTr || (p && st.cue && p.translationFor && p.translationFor(st.cue)) || st.sentenceTr || '',
          lang: st.lang,
        };
        const thumb = t.video ? frameThumb(p.video) : '';
        if (thumb) bookmark.thumb = thumb;
        const saved = await SL.send('bookmarks.add', { bookmark });
        if (cur === st) st.bm = saved || { id: '' };
        SL.toast(t.video ? `Bookmarked ${SL.fmtTime ? SL.fmtTime(t.time) : ''}`.trim() : 'Sentence bookmarked', 'ok');
      }
    } catch (e) {
      SL.toast(String((e && e.message) || e), 'error');
    } finally {
      if (cur === st) {
        st.bmBusy = false;
        render();
      }
    }
  }

  // Native speakers' recordings from Wiktionary: the button shows when there are any; each press
  // plays the next speaker (accents differ), with who it was beside the button.
  function nativeBtn(st) {
    const list = st.data.audio;
    if (!list || !list.length) return '';
    const n = list.length;
    const now = st.natNow;
    const cur1 = now != null ? list[now] : null;
    const tip = `Hear a native speaker (Shift+P)${n > 1 ? ` · ${n} recordings, each press plays the next` : ''} · from Wiktionary`;
    const who = cur1 ? [cur1.accent, n > 1 ? `${now + 1}/${n}` : ''].filter(Boolean).join(' · ') : '';
    return `<button class="ib play native${st.natBusy ? ' busy' : ''}" data-act="native" title="${esc(tip)}" aria-label="Hear a native speaker">${SL.icon('voice', 17)}</button>${
      who ? `<span class="nat" aria-live="polite">${esc(who)}</span>` : ''
    }`;
  }

  async function playNative() {
    const st = cur;
    const list = st && st.data.audio;
    if (!list || !list.length || st.natBusy) return false;
    const i = st.natNow == null ? 0 : (st.natNow + 1) % list.length;
    st.natNow = i;
    st.natBusy = true;
    render();
    try {
      await SL.send('audio.native', { file: list[i].file });
    } catch {
      if (cur === st) SL.toast('That recording didn’t load, so you hear the computer voice instead.', 'error');
      speak();
    } finally {
      st.natBusy = false;
      if (cur === st) render();
    }
    return true;
  }

  function speak(text) {
    const st = cur;
    if (!st) return;
    const t = text || st.word;
    if (!t) return;
    SL.send('tts.play', { text: t, lang: st.lang }).catch(() => {
      try {
        const u = new SpeechSynthesisUtterance(t);
        u.lang = st.lang;
        u.rate = SL.S.ttsRate || 1;
        speechSynthesis.speak(u);
      } catch {}
    });
  }

  async function setStatus(v) {
    const st = cur;
    if (!st || !st.word) return;
    dropMenu();
    await SL.Words.use(st.lang);
    await SL.Words.set(st.word, v, st.lang);
    render();
  }

  /** The status pill is a button: each tap moves the word on, New → Learning → Known → Ignored → New. */
  function cycleStatus() {
    const st = cur;
    if (!st || !st.word) return;
    const i = STATUS.findIndex(([v]) => v === statusOf(st));
    const [v] = STATUS[(i + 1) % STATUS.length];
    setStatus(v).then(() => {
      const b = inner && inner.querySelector('[data-act="statuscycle"]');
      if (b) b.focus({ preventScroll: true });
      try {
        navigator.vibrate && navigator.vibrate(8);
      } catch {}
    });
  }

  function copyWord() {
    const st = cur;
    if (!st || !st.word) return;
    const done = () => SL.toast(`Copied “${st.word}”`);
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(st.word).then(done, fallback);
      else fallback();
    } catch {
      fallback();
    }
    function fallback() {
      try {
        const ta = document.createElement('textarea');
        ta.value = st.word;
        ta.style.cssText = 'position:fixed;left:-9999px;top:0';
        document.body.appendChild(ta);
        ta.select();
        document.execCommand('copy');
        ta.remove();
        done();
      } catch {}
    }
  }

  // ---------------- Anki: notes, media, adding ----------------
  function definitionFor(st) {
    const d = st.data;
    const parts = [];
    const g1 = d.google;
    if (g1 && g1.dict && g1.dict.length) {
      for (const x of g1.dict.slice(0, 3)) parts.push(`<div><i>${esc(x.pos)}</i> ${esc(x.terms.slice(0, 5).join(', '))}</div>`);
    } else if (g1 && g1.translation) parts.push(`<div>${esc(g1.translation)}</div>`);
    if (d.jisho && d.jisho[0]) {
      parts.push('<ol>' + d.jisho[0].senses.slice(0, 3).map((x) => `<li>${esc(x.defs.join('; '))}</li>`).join('') + '</ol>');
    } else if (d.wiki && d.wiki.entries && d.wiki.entries.length) {
      const e = d.wiki.entries[0];
      parts.push(`<div><i>${esc(e.pos)}</i></div><ol>` + e.defs.slice(0, 3).map((x) => `<li>${esc(x.text)}</li>`).join('') + '</ol>');
    }
    return parts.join('');
  }

  function plainDefinition(st) {
    const g1 = st.data.google;
    if (g1 && g1.dict && g1.dict.length) return g1.dict.map((x) => `${x.pos}: ${x.terms.slice(0, 5).join(', ')}`).join('\n');
    return (g1 && g1.translation) || '';
  }

  /**
   * A word clicked while its line was still being written from a live stream's sound (made.js): the
   * card gets the finished line, with its own translation. Waits for it a few seconds.
   */
  async function settleLine(st) {
    if (!st.cue || !st.cue.draft || !st.player || !st.player.finished) return;
    const c = await st.player.finished(st.cue, st.word);
    if (!c || c === st.cue) return;
    st.cue = c;
    const text = String(st.player.cueText(c) || '').replace(/\s*\n\s*/g, ' ').trim();
    if (!text || text === st.sentence) return;
    st.sentence = text;
    if (cur !== st) st.tokens = st.a = st.b = null; // (an open card keeps its own line to choose words from)
    st.sentenceTr = st.data.sentenceTr = st.player.translationFor(c) || '';
    if (!st.sentenceTr) await SL.send('translate', { text, sl: st.lang, tl: st.native }).then((r) => (st.data.sentenceTr = (r && r.text) || ''), () => {});
  }

  /** The note quick add sends: the lookup's defaults. */
  function noteFromLookup(st) {
    return {
      word: st.word,
      lemma: (st.data.google && st.data.google.base) || st.word,
      reading: st.reading || readingOf(st) || '',
      sentence: st.sentence || '',
      sentenceTranslation: st.data.sentenceTr || '',
      definition: plainDefinition(st),
      definitionHtml: definitionFor(st),
      wordTranslation: (st.data.google && st.data.google.translation) || '',
      lang: st.lang,
      deck: deckFor(st.lang),
      title: st.title || document.title,
      url: st.url || location.href,
      time: st.cue && !st.live ? st.cue.start : null,
      end: st.cue && !st.live && isFinite(st.cue.end) ? st.cue.end : null,
    };
  }

  /**
   * Image / sentence audio from the player. Prefers the player's own capture API
   * (player.capture(cue, { image, audio, padStart, padEnd, now })); otherwise uses its
   * screenshot / recordAudio pieces in the same one-at-a-time chain as mediaFor, and puts the
   * video back where it was afterwards.
   */
  function padDefault(which) {
    const S1 = SL.S || {};
    const v = which === 's' ? S1.ankiAudioPadStart : S1.ankiAudioPadEnd;
    const n = v != null && v !== '' ? +v : +S1.ankiAudioPad || 0;
    return isFinite(n) ? Math.max(0, n) : 0;
  }

  function captureMedia(st, want) {
    const p = st.player;
    const cue = st.cue;
    if (!p || !cue) return Promise.resolve({});
    const S1 = SL.S;
    const defPad = +S1.ankiAudioPad || 0;
    const padS = want.padStart != null ? want.padStart : padDefault('s');
    const padE = want.padEnd != null ? want.padEnd : padDefault('e');
    if (typeof p.capture === 'function') {
      // Editor values (padStart / padEnd) go as they are; without them the player uses the
      // padding from the video settings (padsFromSettings).
      const own = want.padStart != null || want.padEnd != null;
      return p.capture(cue, {
        image: !!want.image,
        audio: !!want.audio,
        padStart: own ? +padS : undefined,
        padEnd: own ? +padE : undefined,
        padsFromSettings: !own,
        now: !!want.now,
      });
    }
    if (typeof p.screenshot !== 'function' || typeof p.recordAudio !== 'function') {
      // Only the combined capture exists: take what it gives.
      return p.mediaFor ? p.mediaFor(cue) : Promise.resolve({});
    }
    const run = (p.mediaChain || Promise.resolve()).then(async () => {
      const out = {};
      const v = p.video;
      const oldT = v.currentTime;
      const wasPaused = v.paused;
      p.recording = true;
      p.capMoved = false;
      try {
        if (want.image) {
          try {
            out.image = await p.screenshot(want.now ? null : cue);
          } catch (e) {
            out.imageErr = String((e && e.message) || e);
          }
        }
        if (want.audio && cue.end !== Infinity) {
          // recordAudio pads both ends by ankiAudioPad: shift the line so the padding comes out as asked.
          const c2 = Object.assign({}, cue, { start: cue.start - (padS - defPad), end: cue.end + (padE - defPad) });
          try {
            out.audio = await p.recordAudio(c2);
          } catch (e) {
            out.audioErr = String((e && e.message) || e);
          }
        }
      } finally {
        try {
          if (p.capMoved) {
            v.pause();
            if (p.waitSeek) await p.waitSeek(oldT);
            else v.currentTime = oldT;
          }
        } finally {
          p.recording = false;
          if (!wasPaused && v.paused) v.play().catch(() => {});
        }
      }
      return out;
    });
    p.mediaChain = run.catch(() => {});
    return run;
  }

  /** Sends a note and reports where it went. Returns { deck, queued, noteId }. */
  async function sendNote(st, note) {
    const res = await SL.send('anki.add', { note });
    if (SL.sessionTap) SL.sessionTap('card');
    if (SL.S.markLearningOnAdd && note.word) {
      try {
        await SL.Words.use(st.lang);
        if (SL.Words.status(SL.normWord(note.word, st.lang)) === 0) await SL.Words.set(note.word, 1, st.lang);
      } catch {}
    }
    const deckName = (res && res.deck) || note.deck;
    const queued = !!(res && res.queued);
    const msg = SL.cardSavedText(res, deckName);
    SL.toast(msg.text, msg.kind);
    const out = { deck: deckName, queued, noteId: res && res.noteId, cardId: res && res.cardId };
    if (cur === st) st.added = res && res.noteId ? `Added to ${shortDeck(deckName)}` : 'Saved to Cards';
    try {
      el && el.dispatchEvent(new CustomEvent('subling:card-added', { detail: out }));
    } catch {}
    return out;
  }

  /** Waits (briefly) for the lookups a quick card uses. */
  async function waitForData(st, ms) {
    const t0 = Date.now();
    while (Date.now() - t0 < ms) {
      const d = st.data;
      const wordDone = !st.word || d.google || d.googleErr;
      const sentDone = !st.sentence || d.sentenceTr || d.sentenceTrErr;
      if (wordDone && sentDone) return;
      await new Promise((r) => setTimeout(r, 120));
    }
  }

  /**
   * One-key card with the defaults (what Q does). ctx: lookup options for a card that isn't
   * open (e.g. a hovered word); without ctx it adds the open card. Returns { deck, queued }.
   */
  async function quickAdd(ctx) {
    let st = cur;
    if (ctx && !(cur && (ctx === cur || (ctx.word === cur.word && ctx.cue === cur.cue)))) {
      // A card that isn't on screen: look it up quietly, then add.
      st = makeState(ctx);
      const set = (k, v) => (st.data[k] = v);
      if (st.word) loadGoogle(st, set);
      if (st.sentence) {
        const known = st.sentenceTr || (st.player && st.cue && st.player.translationFor && st.player.translationFor(st.cue));
        if (known) st.data.sentenceTr = known;
        else SL.send('translate', { text: st.sentence, sl: st.lang, tl: st.native }).then((r) => set(r && r.text ? 'sentenceTr' : 'sentenceTrErr', (r && r.text) || true), () => set('sentenceTrErr', true));
      }
      SL.toast('Adding card…');
      try {
        await waitForData(st, 6000);
        await settleLine(st);
        const note = noteFromLookup(st);
        if (st.player && st.cue) Object.assign(note, stripErr(await captureMedia(st, { image: SL.S.ankiScreenshot, audio: SL.S.ankiAudio })));
        return await sendNote(st, note);
      } catch (e) {
        SL.toast(String((e && e.message) || e), 'error');
        return null;
      }
    }
    if (!st || st.adding) return null;
    if (st.mode === 'edit') return submitEditor();
    dropMenu();
    st.adding = 'Adding…';
    render();
    try {
      await waitForData(st, 4000);
      await settleLine(st);
      const note = noteFromLookup(st);
      if (st.player && st.cue) {
        st.adding = 'Recording…';
        render();
        Object.assign(note, stripErr(await captureMedia(st, { image: SL.S.ankiScreenshot, audio: SL.S.ankiAudio })));
      }
      return await sendNote(st, note);
    } catch (e) {
      SL.toast(String((e && e.message) || e), 'error');
      return null;
    } finally {
      if (cur === st) {
        st.adding = null;
        render();
      }
    }
  }

  function stripErr(m) {
    const o = Object.assign({}, m || {});
    if (o.audioErr) SL.toast('Could not record audio here: ' + o.audioErr, 'warn');
    delete o.imageErr;
    delete o.audioErr;
    return o;
  }

  // ---------------- card editor ----------------
  /**
   * The editor shows what goes to Anki: sentence (target word bold, click another word to
   * change it), sentence translation, word, reading, definition (checkboxes), image, sentence
   * audio, word audio, deck, tags and notes.
   */
  function startEditor(st) {
    const ed = (st.ed = {
      word: st.word,
      reading: '',
      sentence: st.sentence || '',
      sentTr: '',
      notes: '',
      tags: String(SL.S.ankiTags || ''),
      deck: deckFor(st.lang),
      wordAudio: SL.S.ankiWordAudio !== false,
      touched: {},
      defs: [],
      defsKey: '',
      image: null,
      imageState: st.player && st.cue && SL.S.ankiScreenshot ? 'busy' : 'none',
      audio: null,
      audioState: st.player && st.cue && SL.S.ankiAudio && (st.cue.end !== Infinity || st.cue.draft) ? 'busy' : 'none',
      // The video settings' start / end padding (ankiAudioPadStart / End win over ankiAudioPad).
      padS: padDefault('s'),
      padE: padDefault('e'),
      editSentence: false,
      tokens: [],
      a: -1,
      b: -1,
    });
    st.mode = 'edit';
    dropMenu();
    edTokenize(st, true);
    edFillFromData(st);
    // Media: the frame and the line's audio, one after the other (the audio plays the line).
    const wantImg = ed.imageState === 'busy';
    const wantAud = ed.audioState === 'busy';
    if (wantImg || wantAud) {
      const go = () => {
        if (wantImg) edImage(st, false);
        if (wantAud) edAudio(st);
      };
      if (!st.cue.draft) go();
      else
        settleLine(st).then(() => {
          if (cur !== st || st.ed !== ed) return;
          if (!ed.touched.sentence && !ed.editSentence && ed.sentence !== st.sentence) {
            ed.sentence = st.sentence;
            if (!ed.touched.sentTr) ed.sentTr = '';
            edTokenize(st, false);
            edFillFromData(st);
            render();
          }
          go();
        }, go);
    }
    if (!deckList) loadDecks().then(() => cur === st && st.mode === 'edit' && edPart('deck'), () => {});
  }

  /** Tokens of the editor's sentence and the target word's place in it. */
  function edTokenize(st, first) {
    const ed = st.ed;
    ed.tokens = ed.sentence ? (SL.tokenize ? SL.tokenize(ed.sentence, st.lang) : ed.sentence.split(/(\s+)/).map((t) => ({ t, w: /\S/.test(t) }))) : [];
    ed.a = ed.b = -1;
    // Same sentence as the lookup: keep its exact selection (by character offset).
    let from = -1;
    let to = -1;
    if (first && st.tokens && st.a != null && st.sentence === ed.sentence) {
      from = st.tokens.slice(0, st.a).map((t) => t.t).join('').length;
      to = from + st.tokens.slice(st.a, st.b + 1).map((t) => t.t).join('').length;
    } else if (ed.word) {
      const i = ed.sentence.toLocaleLowerCase().indexOf(ed.word.toLocaleLowerCase());
      if (i >= 0) {
        from = i;
        to = i + ed.word.length;
      }
    }
    if (from < 0) return;
    let pos = 0;
    ed.tokens.forEach((t, i) => {
      const s = pos;
      const e = pos + t.t.length;
      pos = e;
      if (!t.w || e <= from || s >= to) return;
      if (ed.a < 0) ed.a = i;
      ed.b = i;
    });
  }

  /** Definition choices from the lookup; the defaults match what quick add sends. */
  function defChoices(st) {
    const d = st.data;
    const list = [];
    const g1 = d.google;
    if (g1 && g1.dict && g1.dict.length) {
      g1.dict.slice(0, 6).forEach((x, i) =>
        list.push({ id: 'g' + i, src: 'Translation', html: `<i>${esc(x.pos)}</i> ${esc(x.terms.slice(0, 5).join(', '))}`, text: `${x.pos}: ${x.terms.slice(0, 5).join(', ')}`, on: i < 3 })
      );
    } else if (g1 && g1.translation) list.push({ id: 'gt', src: 'Translation', html: esc(g1.translation), text: g1.translation, on: true });
    if (d.jisho && d.jisho[0]) {
      d.jisho[0].senses.slice(0, 6).forEach((x, i) =>
        list.push({ id: 'j' + i, src: 'Jisho', html: `${x.pos ? `<i>${esc(x.pos)}</i> ` : ''}${esc(x.defs.join('; '))}`, text: x.defs.join('; '), on: i < 3 })
      );
    }
    if (d.wiki && d.wiki.entries && d.wiki.entries.length) {
      let n = 0;
      for (const e of d.wiki.entries.slice(0, 2)) {
        for (const def of e.defs.slice(0, 4)) {
          list.push({ id: 'w' + n, src: 'Wiktionary', html: `<i>${esc(e.pos)}</i> ${esc(def.text)}`, text: def.text, on: !(d.jisho && d.jisho[0]) && n < 3 && e === d.wiki.entries[0] });
          n++;
        }
      }
    }
    return list;
  }

  /** Lookup data arriving while the editor is open fills fields the user hasn't changed. */
  function edFillFromData(st) {
    const ed = st.ed;
    if (!ed) return;
    if (!ed.touched.reading) ed.reading = readingOf(st);
    if (!ed.touched.sentTr) ed.sentTr = st.data.sentenceTr || '';
    if (!ed.touched.defs) {
      const list = defChoices(st);
      const key = list.map((x) => x.id + x.text).join('|');
      if (key !== ed.defsKey) {
        ed.defs = list;
        ed.defsKey = key;
      }
    }
  }

  function edSentenceHtml(st) {
    const ed = st.ed;
    const rtl = SL.langInfo(st.lang).rtl;
    if (ed.editSentence) {
      return `<textarea class="inp" data-f="sentence" rows="${rowsFor(ed.sentence)}" ${rtl ? 'dir="rtl"' : ''} spellcheck="false" aria-label="Sentence">${esc(ed.sentence)}</textarea>`;
    }
    if (!ed.tokens.length) return `<div class="etoks empty">No sentence</div>`;
    return `<div class="etoks" ${rtl ? 'dir="rtl"' : ''} title="Click a word to make it the card's word; Shift-click to add words">${ed.tokens
      .map((t, i) => (t.w ? `<span class="etok${i >= ed.a && i <= ed.b && ed.a >= 0 ? ' on' : ''}" data-tok="${i}">${esc(t.t)}</span>` : esc(t.t)))
      .join('')}</div>`;
  }

  const rowsFor = (t) => Math.max(2, Math.min(5, Math.ceil(String(t || '').length / 46)));

  function edDefsHtml(st) {
    const ed = st.ed;
    if (!ed.defs.length) {
      const d = st.data;
      const loading = st.word && !d.google && !d.googleErr;
      if (!ed.word.trim() && !st.word) return `<div class="enote">Click a word in the sentence to make it the card's word.</div>`;
      return loading ? `<div class="sk"></div><div class="sk short"></div>` : `<div class="enote">No definitions found. Write one in Notes, or pick another word.</div>`;
    }
    let src = '';
    let h = '';
    for (const x of ed.defs) {
      if (x.src !== src) {
        src = x.src;
        h += `<div class="esrc">${esc(src)}</div>`;
      }
      h += `<label class="edef"><input type="checkbox" data-def="${esc(x.id)}" ${x.on ? 'checked' : ''}><span>${x.html}</span></label>`;
    }
    return h;
  }

  function imgSrc(data) {
    const s = String(data || '');
    return s.startsWith('data:') ? s : 'data:image/jpeg;base64,' + s;
  }

  function edImageHtml(st) {
    const ed = st.ed;
    const canCapture = !!(st.player && st.cue);
    let h = '<div class="emedia">';
    if (ed.imageState === 'busy') h += `<div class="ethumb sk-box"></div>`;
    else if (ed.image) h += `<img class="ethumb" alt="Frame for the card" src="${esc(imgSrc(ed.image))}">`;
    else h += `<div class="ethumb none">${canCapture ? (ed.imageErr ? 'Not available' : 'No image') : 'No video'}</div>`;
    h += `<div class="ebtns">`;
    if (canCapture) h += `<button class="btn sm" data-act="ed-retake" ${ed.imageState === 'busy' ? 'disabled' : ''} title="Use the frame showing now">${ed.image ? 'Retake' : 'Take frame'}</button>`;
    if (ed.image) h += `<button class="btn sm ghost" data-act="ed-noimg">Remove</button>`;
    if (ed.imageErr && !ed.image) h += `<span class="enote">${esc(String(ed.imageErr).slice(0, 80))}</span>`;
    h += `</div></div>`;
    return h;
  }

  function edAudioHtml(st) {
    const ed = st.ed;
    const canCapture = !!(st.player && st.cue && st.cue.end !== Infinity);
    if (!canCapture) return `<div class="enote">${st.player ? 'This line has no end time.' : 'Sentence audio comes from a video.'}</div>`;
    const busy = ed.audioState === 'busy';
    const playing = !!previewAudio;
    const pad = (k, v) =>
      `<span class="epad" title="${k === 'S' ? 'Start' : 'End'} padding"><span class="pl">${k === 'S' ? 'Start' : 'End'}</span><button class="ib xs" data-act="ed-pad" data-pad="${k}" data-d="-1" aria-label="Less padding">${SL.icon('minus', 12)}</button><span class="pv">${v.toFixed(2)} s</span><button class="ib xs" data-act="ed-pad" data-pad="${k}" data-d="1" aria-label="More padding">${SL.icon('plus', 12)}</button></span>`;
    let h = `<div class="eaud">`;
    if (busy) h += `<span class="eplay busy"><span class="spin"></span>Recording…</span>`;
    else if (ed.audio) h += `<button class="btn sm eplay" data-act="ed-play" aria-label="${playing ? 'Stop' : 'Play'}">${playing ? STOP : PLAY}<span>${playing ? 'Stop' : 'Play'}</span></button>`;
    else h += `<span class="eplay none">${ed.audioErr ? 'Not recorded' : 'No audio'}</span>`;
    if (!busy) h += `<button class="btn sm" data-act="ed-rerec" title="Record the line again with this padding">${ed.audio ? 'Re-record' : 'Record'}</button>`;
    if (ed.audio && !busy) h += `<button class="btn sm ghost" data-act="ed-noaud">Remove</button>`;
    h += `</div><div class="epads">${pad('S', ed.padS)}${pad('E', ed.padE)}</div>`;
    if (ed.audioErr && !ed.audio) h += `<div class="enote">${esc(String(ed.audioErr).slice(0, 140))}</div>`;
    return h;
  }

  function edDeckHtml(st) {
    const ed = st.ed;
    const names = (deckList || []).slice();
    const saved = deckFor(st.lang);
    for (const n of [saved, ed.deck]) if (n && !names.includes(n)) names.unshift(n);
    return `<select class="inp" data-f="deck" aria-label="Deck">${names.map((n) => `<option value="${esc(n)}" ${n === ed.deck ? 'selected' : ''}>${esc(n)}</option>`).join('')}</select>`;
  }

  function edAddLabel(st) {
    const ed = st.ed;
    return st.adding ? esc(st.adding) : `Add to ${esc(shortDeck(ed.deck))}`;
  }

  function renderEditor() {
    const st = cur;
    const ed = st.ed;
    edFillFromData(st);
    // Built once; later updates touch single parts so typing and focus are never disturbed.
    if (inner.dataset.mode === 'edit' && inner.firstChild) {
      edPart('defs');
      edPart('sentTr');
      edPart('reading');
      edPart('add');
      return;
    }
    inner.dataset.mode = 'edit';
    const rtl = SL.langInfo(st.lang).rtl;
    const dir = rtl ? 'dir="rtl"' : '';
    const mod = isMac ? '⌘' : 'Ctrl';
    const field = (label, body, cls = '') => `<div class="ef ${cls}"><div class="el">${label}</div>${body}</div>`;
    let h = `<div class="hd ehd">
      <div class="hl"><div class="etitle">Card for Anki</div><span class="elang">${esc(SL.langName(st.lang))}</span></div>
      <div class="hr"><button class="ib sm" data-act="ed-cancel" title="Cancel (Esc)" aria-label="Cancel">${SL.icon('close', 15)}</button></div>
    </div>`;
    h += `<div class="bd ebd">`;
    h += field(
      `Sentence <button class="lnk sm" data-act="ed-sentedit">${ed.editSentence ? 'Done' : 'Edit text'}</button>`,
      `<div class="ed-sent">${edSentenceHtml(st)}</div>`,
      'f-sent'
    );
    h += field('Sentence translation', `<textarea class="inp" data-f="sentTr" rows="${rowsFor(ed.sentTr)}" spellcheck="false" aria-label="Sentence translation">${esc(ed.sentTr)}</textarea>`);
    h += `<div class="erow">${field('Word', `<input class="inp" data-f="word" ${dir} value="${esc(ed.word)}" spellcheck="false" aria-label="Word">`)}${field(
      'Reading',
      `<input class="inp" data-f="reading" value="${esc(ed.reading)}" spellcheck="false" aria-label="Reading">`
    )}</div>`;
    h += field('Definition', `<div class="ed-defs">${edDefsHtml(st)}</div>`);
    h += `<div class="erow media">${field('Image', `<div class="ed-img">${edImageHtml(st)}</div>`)}${field('Sentence audio', `<div class="ed-aud">${edAudioHtml(st)}</div>`)}</div>`;
    h += `<label class="echk"><input type="checkbox" data-f="wordAudio" ${ed.wordAudio ? 'checked' : ''}><span>Word audio</span><span class="enote">spoken word on the card</span></label>`;
    h += `<div class="erow">${field('Deck', `<div class="ed-deck">${edDeckHtml(st)}</div>`)}${field('Tags', `<input class="inp" data-f="tags" value="${esc(ed.tags)}" spellcheck="false" placeholder="space separated" aria-label="Tags">`)}</div>`;
    h += field('Notes', `<textarea class="inp" data-f="notes" rows="2" aria-label="Notes">${esc(ed.notes)}</textarea>`);
    h += `</div>`;
    h += `<div class="ft eft">
      <span class="ehint"><kbd>${mod}</kbd><kbd>↩</kbd> add</span>
      <span class="sp"></span>
      <button class="btn" data-act="ed-cancel">Cancel</button>
      <button class="btn primary ed-add" data-act="ed-add" ${st.adding ? 'disabled' : ''}>${SL.icon('cards', 16)}<span class="lbl">${edAddLabel(st)}</span></button>
    </div>`;
    inner.innerHTML = h;
  }

  /** Re-renders one part of the editor. */
  function edPart(part) {
    const st = cur;
    if (!st || st.mode !== 'edit' || !inner) return;
    const ed = st.ed;
    const q = (sel) => inner.querySelector(sel);
    const active = el && el.getRootNode && el.getRootNode().activeElement;
    if (part === 'defs') {
      const box = q('.ed-defs');
      if (box) {
        const h = edDefsHtml(st);
        if (box.dataset.h !== h) {
          box.innerHTML = h;
          box.dataset.h = h;
        }
      }
    } else if (part === 'sent') {
      const box = q('.ed-sent');
      if (box) box.innerHTML = edSentenceHtml(st);
      const t = q('[data-act="ed-sentedit"]');
      if (t) t.textContent = ed.editSentence ? 'Done' : 'Edit text';
    } else if (part === 'img') {
      const box = q('.ed-img');
      if (box) box.innerHTML = edImageHtml(st);
    } else if (part === 'aud') {
      const box = q('.ed-aud');
      if (box) box.innerHTML = edAudioHtml(st);
    } else if (part === 'deck') {
      const box = q('.ed-deck');
      if (box && !(active && box.contains(active))) box.innerHTML = edDeckHtml(st);
      edPart('add');
    } else if (part === 'add') {
      const b = q('.ed-add');
      if (b) {
        b.disabled = !!st.adding;
        const l = b.querySelector('.lbl');
        if (l) l.innerHTML = edAddLabel(st);
      }
    } else if (part === 'sentTr' || part === 'reading' || part === 'word') {
      const f = q(`[data-f="${part}"]`);
      if (f && f !== active && f.value !== ed[part]) {
        f.value = ed[part];
        if (f.tagName === 'TEXTAREA') f.rows = rowsFor(ed[part]);
      }
    }
  }

  async function edImage(st, now) {
    const ed = st.ed;
    ed.imageState = 'busy';
    ed.imageErr = '';
    edPart('img');
    const m = await captureMedia(st, { image: true, now }).catch((e) => ({ imageErr: String((e && e.message) || e) }));
    if (cur !== st || st.ed !== ed) return;
    ed.image = m.image || null;
    ed.imageErr = m.image ? '' : m.imageErr || 'no frame';
    ed.imageState = 'done';
    edPart('img');
  }

  async function edAudio(st) {
    const ed = st.ed;
    stopPreview();
    ed.audioState = 'busy';
    ed.audioErr = '';
    edPart('aud');
    const m = await captureMedia(st, { audio: true, padStart: ed.padS, padEnd: ed.padE }).catch((e) => ({ audioErr: String((e && e.message) || e) }));
    if (cur !== st || st.ed !== ed) return;
    ed.audio = m.audio || null;
    ed.audioErr = m.audio ? '' : m.audioErr || 'no audio';
    ed.audioState = 'done';
    edPart('aud');
  }

  let previewAudio = null;
  let previewUrl = '';
  function stopPreview() {
    if (previewAudio) {
      try {
        previewAudio.pause();
      } catch {}
    }
    previewAudio = null;
    if (previewUrl) URL.revokeObjectURL(previewUrl);
    previewUrl = '';
  }

  function togglePreview(st) {
    const ed = st.ed;
    if (previewAudio) {
      stopPreview();
      return edPart('aud');
    }
    if (!ed.audio || !ed.audio.data) return;
    try {
      const bin = atob(String(ed.audio.data).replace(/^data:[^,]*,/, ''));
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const type = { ogg: 'audio/ogg', mp3: 'audio/mpeg', wav: 'audio/wav' }[ed.audio.ext] || 'audio/webm';
      previewUrl = URL.createObjectURL(new Blob([bytes], { type }));
      const a = new Audio(previewUrl);
      previewAudio = a;
      const end = () => {
        if (previewAudio === a) {
          stopPreview();
          edPart('aud');
        }
      };
      a.addEventListener('ended', end);
      a.addEventListener('error', end);
      a.play().catch(end);
    } catch {
      stopPreview();
    }
    edPart('aud');
  }

  /** Clicking a word in the editor's sentence makes it the card's word (Shift-click adds words). */
  function edPickToken(i, extend) {
    const st = cur;
    const ed = st.ed;
    if (!ed.tokens[i] || !ed.tokens[i].w) return;
    if (extend && ed.a >= 0) {
      ed.a = Math.min(ed.a, i);
      ed.b = Math.max(ed.b, i);
    } else ed.a = ed.b = i;
    const w = ed.tokens
      .slice(ed.a, ed.b + 1)
      .map((t) => t.t)
      .join('')
      .trim();
    ed.word = w;
    ed.touched.word = false;
    ed.touched.reading = false;
    ed.touched.defs = false;
    edPart('sent');
    edPart('word');
    if (w && w !== st.word) {
      st.word = w;
      st.tokens = null;
      st.added = null;
      load();
      render(); // the old word's definitions give way to placeholders until the new lookup answers
    }
  }

  function edToggleSentence() {
    const st = cur;
    const ed = st.ed;
    if (ed.editSentence) {
      const f = inner.querySelector('[data-f="sentence"]');
      if (f) ed.sentence = f.value.replace(/\s*\n\s*/g, ' ').trim();
      ed.editSentence = false;
      edTokenize(st, false);
      edPart('sent');
    } else {
      ed.editSentence = true;
      edPart('sent');
      const f = inner.querySelector('[data-f="sentence"]');
      if (f) f.focus({ preventScroll: true });
    }
  }

  function edNote(st) {
    const ed = st.ed;
    const picked = ed.defs.filter((x) => x.on);
    const sentence = ed.editSentence ? (inner.querySelector('[data-f="sentence"]') || {}).value || ed.sentence : ed.sentence;
    return {
      word: ed.word.trim(),
      lemma: (st.data.google && st.data.google.base && SL.normWord(ed.word, st.lang) === SL.normWord(st.word, st.lang) ? st.data.google.base : '') || ed.word.trim(),
      reading: ed.reading.trim(),
      sentence: String(sentence).replace(/\s*\n\s*/g, ' ').trim(),
      sentenceTranslation: ed.sentTr.trim(),
      definition: picked.map((x) => x.text).join('\n'),
      definitionHtml: picked.map((x) => `<div>${x.html}</div>`).join(''),
      wordTranslation: (st.data.google && st.data.google.translation) || '',
      lang: st.lang,
      deck: ed.deck,
      tags: ed.tags.trim(),
      notes: ed.notes,
      wordAudio: !!ed.wordAudio,
      title: st.title || document.title,
      url: st.url || location.href,
      time: st.cue && !st.live ? st.cue.start : null,
      end: st.cue && !st.live && isFinite(st.cue.end) ? st.cue.end : null,
    };
  }

  async function submitEditor() {
    const st = cur;
    if (!st || st.mode !== 'edit' || st.adding) return null;
    const ed = st.ed;
    if (!ed.word.trim() && !ed.sentence.trim()) {
      SL.toast('Add a word or a sentence first', 'warn');
      return null;
    }
    st.adding = 'Adding…';
    edPart('add');
    try {
      // A word picked a moment ago: give its lookup a few seconds so the definition isn't empty.
      if (!ed.touched.defs && !ed.defs.length) {
        await waitForData(st, 4000);
        edFillFromData(st);
        edPart('defs');
      }
      // Media still being captured goes on the card when it's ready.
      while (cur === st && (ed.imageState === 'busy' || ed.audioState === 'busy')) {
        st.adding = ed.audioState === 'busy' ? 'Recording…' : 'Adding…';
        edPart('add');
        await new Promise((r) => setTimeout(r, 150));
      }
      const note = edNote(st);
      if (ed.image) note.image = ed.image;
      if (ed.audio) note.audio = ed.audio;
      const res = await sendNote(st, note);
      if (cur === st) {
        st.adding = null;
        stopPreview();
        if (st.editOnly) close();
        else leaveEditor();
      }
      return res;
    } catch (e) {
      SL.toast(String((e && e.message) || e), 'error');
      if (cur === st) {
        st.adding = null;
        edPart('add');
      }
      return null;
    }
  }

  function leaveEditor() {
    const st = cur;
    if (!st) return;
    stopPreview();
    st.mode = 'card';
    if (inner) delete inner.dataset.mode;
    position(st.rect);
    render();
  }

  function cancelEditor() {
    const st = cur;
    if (!st) return;
    if (st.editOnly) return close();
    leaveEditor();
  }

  /**
   * Opens the card editor. Without ctx it edits the open card; with ctx (lookup options, word
   * optional: e.g. the current subtitle line) it opens a card straight into the editor.
   */
  function openCreator(ctx) {
    if (!ctx || (cur && (ctx === cur || (ctx.cue && ctx.cue === cur.cue && (!ctx.word || ctx.word === cur.word))))) {
      const st = cur;
      if (!st) return false;
      if (st.mode === 'edit') return true;
      startEditor(st);
      position(st.rect);
      render();
      return true;
    }
    open(Object.assign({}, ctx, { edit: true }));
    return true;
  }

  function onInput(e) {
    const st = cur;
    if (!st || st.mode !== 'edit') return;
    const f = e.target && e.target.dataset && e.target.dataset.f;
    if (!f) return;
    const ed = st.ed;
    if (f === 'sentence') return; // read when editing ends
    if (f === 'wordAudio') return;
    ed[f] = e.target.value;
    ed.touched[f] = true;
    if (f === 'deck') edPart('add');
  }

  function onChange(e) {
    const st = cur;
    if (!st || st.mode !== 'edit') return;
    const t = e.target;
    const ed = st.ed;
    if (t.dataset.def) {
      const x = ed.defs.find((d) => d.id === t.dataset.def);
      if (x) x.on = t.checked;
      ed.touched.defs = true;
    } else if (t.dataset.f === 'wordAudio') ed.wordAudio = t.checked;
    else if (t.dataset.f === 'deck') {
      ed.deck = t.value;
      edPart('add');
    }
  }

  /** Keys inside the editor's fields: ⌘/Ctrl+Enter adds, Enter in a one-line field adds, Esc cancels. */
  function onFieldKey(e) {
    const st = cur;
    if (!st || st.mode !== 'edit') return;
    const t = e.target;
    if (!t || !/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)) return;
    if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) {
      e.preventDefault();
      if (st.ed.editSentence && t.dataset.f === 'sentence') edToggleSentence();
      submitEditor();
    } else if (e.key === 'Enter' && !e.shiftKey && t.tagName === 'INPUT') {
      // One-line fields and the definition / word-audio checkboxes (Enter means nothing there).
      e.preventDefault();
      submitEditor();
    } else if (e.key === 'Enter' && t.dataset.f === 'sentence') {
      e.preventDefault();
      edToggleSentence();
    } else if (e.key === 'Escape') {
      e.preventDefault();
      if (t.dataset.f === 'sentence') edToggleSentence();
      else if (t.type === 'checkbox') cancelEditor();
      else t.blur();
    }
  }

  // ---------------- selection ----------------
  function changeSelection(which) {
    const st = cur;
    if (!st || !st.tokens || st.a == null) return;
    const toks = st.tokens;
    const nextWord = (i, dir) => {
      for (let j = i + dir; j >= 0 && j < toks.length; j += dir) if (toks[j].w) return j;
      return -1;
    };
    if (which === 'grow') {
      const j = nextWord(st.b, 1);
      if (j >= 0) st.b = j;
    } else if (which === 'growLeft') {
      const j = nextWord(st.a, -1);
      if (j >= 0) st.a = j;
    } else if (which === 'shrink') {
      if (st.b > st.a) {
        const j = nextWord(st.b, -1);
        st.b = j >= st.a ? j : st.a;
      }
    } else if (which === 'shrinkLeft') {
      if (st.b > st.a) {
        const j = nextWord(st.a, 1);
        st.a = j <= st.b ? j : st.b;
      }
    }
    const w = phrase(st);
    if (w && w !== st.word) {
      st.word = w;
      st.added = null;
      st.defsOpen = false;
      render();
      load();
    }
  }

  function lookupWord(word) {
    const st = cur;
    if (!st) return;
    st.word = word;
    st.tokens = null;
    st.a = st.b = null;
    st.added = null;
    st.defsOpen = false;
    render();
    load();
  }

  function onClick(e) {
    const st = cur;
    if (!st) return;
    // Editor: words in the sentence.
    const tok = e.target.closest && e.target.closest('[data-tok]');
    if (tok && st.mode === 'edit') {
      e.preventDefault();
      return edPickToken(+tok.dataset.tok, e.shiftKey);
    }
    const b = e.target.closest('[data-act],[data-status],[data-deck]');
    // A click anywhere else in the card closes an open menu.
    if (st.menu && (!menuEl || !menuEl.contains(e.target)) && !(b && /^(deck|keys)$/.test(b.dataset.act || ''))) closeMenu();
    if (!b) return;
    if (b.tagName === 'A') return;
    e.preventDefault();
    e.stopPropagation();
    if (b.dataset.status != null) return setStatus(+b.dataset.status);
    if (b.dataset.deck != null) return chooseDeck(b.dataset.deck);
    switch (b.dataset.act) {
      case 'close':
        return close();
      case 'speak':
        return speak();
      case 'native':
        return playNative();
      case 'say':
        return speak(b.dataset.text);
      case 'anki':
        return quickAdd();
      case 'edit':
        return openCreator();
      case 'statuscycle':
        return cycleStatus();
      case 'deck':
        return toggleDeckMenu();
      case 'keys':
        return toggleKeysMenu();
      case 'bookmark':
        return toggleBookmark();
      case 'retry':
        return retryGoogle();
      case 'copy':
        return copyWord();
      case 'grow':
        return changeSelection('grow');
      case 'shrink':
        return changeSelection('shrink');
      case 'lookup':
        return lookupWord(b.dataset.word);
      case 'seek':
        // (a live stream can't go back: the line from memory, while it is there)
        if (st.live) st.player.hear(st.player.primary().cues.find((c) => c.start === +b.dataset.time));
        else if (st.player) st.player.seek(+b.dataset.time, true);
        return;
      // editor
      case 'ed-cancel':
        return cancelEditor();
      case 'ed-add':
        return submitEditor();
      case 'ed-sentedit':
        return edToggleSentence();
      case 'ed-retake':
        return edImage(st, true);
      case 'ed-noimg':
        st.ed.image = null;
        st.ed.imageErr = '';
        return edPart('img');
      case 'ed-rerec':
        return edAudio(st);
      case 'ed-noaud':
        stopPreview();
        st.ed.audio = null;
        st.ed.audioErr = '';
        return edPart('aud');
      case 'ed-play':
        return togglePreview(st);
      case 'ed-pad': {
        const k = b.dataset.pad === 'S' ? 'padS' : 'padE';
        st.ed[k] = Math.max(0, Math.min(3, Math.round((st.ed[k] + 0.25 * +b.dataset.d) * 100) / 100));
        return edPart('aud');
      }
    }
  }

  /** Digit from a key event by its physical key (AZERTY's "é" key is still 2 for YouTube). */
  function digitOf(e) {
    const m = /^(?:Digit|Numpad)([0-9])$/.exec(e.code || '');
    if (m) return m[1];
    return /^[0-9]$/.test(e.key) ? e.key : '';
  }

  /**
   * Returns true when the key was used; the hub then stops it reaching the page, so YouTube
   * never sees a key the card acts on (number keys would jump the video to 10–90 %).
   */
  function handleKey(e) {
    if (!el || !cur) return false;
    if (cur.mode === 'edit') return handleEditorKey(e);
    const k = e.key;
    if (e.ctrlKey || e.metaKey) return false;
    if (e.altKey) return false; // Alt+←/→ seek etc. belong to the player
    if (k === 'Escape') {
      if (!closeMenu()) close();
      return true;
    }
    if (k === '?') {
      toggleKeysMenu();
      return true;
    }
    const digit = digitOf(e);
    if (digit) {
      if (digit >= '1' && digit <= '4' && !e.shiftKey) setStatus(+digit - 1);
      // Other number keys do nothing while the card is open (YouTube would jump the video).
      return true;
    }
    if (k === 'Enter' || k === ' ') {
      // Enter / Space on a focused control (reached with Tab, or a menu item) presses it.
      // Mouse clicks never focus card buttons (see mousedown in open), so otherwise Enter adds
      // the card and Space goes on to the player.
      const t = SL.evPath ? SL.evPath(e)[0] : e.target;
      if (t && t.tagName && el.contains(t) && /^(BUTTON|A|SUMMARY)$/.test(t.tagName)) {
        t.click();
        return true;
      }
      if (k === ' ') return false;
      if (e.shiftKey) return false;
      quickAdd();
      return true;
    }
    if (keyIs(e, kAdd())) {
      quickAdd();
      return true;
    }
    if (keyIs(e, kEdit())) {
      openCreator();
      return true;
    }
    if (keyIs(e, kBookmark()) && canBookmark(cur)) {
      toggleBookmark();
      return true;
    }
    if (keyIs(e, kCopy())) {
      copyWord();
      return true;
    }
    // keyChar maps non-Latin layouts (Cyrillic, Greek…) to the Latin key in the same place.
    const c = SL.keyChar ? SL.keyChar(e) : String(k).toLowerCase();
    if (!e.shiftKey && c in STATUS_LETTER) {
      setStatus(STATUS_LETTER[c]);
      return true;
    }
    if (!e.shiftKey && c === 'p') {
      speak();
      return true;
    }
    if (e.shiftKey && c === 'p' && cur && cur.data.audio && cur.data.audio.length) {
      playNative();
      return true;
    }
    if (k === 'ArrowRight') {
      changeSelection(e.shiftKey ? 'shrinkLeft' : 'grow');
      return true;
    }
    if (k === 'ArrowLeft') {
      changeSelection(e.shiftKey ? 'growLeft' : 'shrink');
      return true;
    }
    if (cur.menu === 'status' && (k === 'ArrowDown' || k === 'ArrowUp')) {
      const items = [...menuEl.querySelectorAll('.mi')];
      const i = items.indexOf(menuEl.getRootNode().activeElement);
      const n = k === 'ArrowDown' ? (i + 1) % items.length : (i <= 0 ? items.length : i) - 1;
      items[n].focus({ preventScroll: true });
      return true;
    }
    return false;
  }

  /** Keys outside the editor's fields: Enter / ⌘↩ add, Esc cancels; other plain keys stay away from the page. */
  function handleEditorKey(e) {
    const k = e.key;
    if (k === 'Enter' && (e.metaKey || e.ctrlKey)) {
      submitEditor();
      return true;
    }
    if (e.ctrlKey || e.metaKey || e.altKey) return false;
    if (k === 'Escape') {
      cancelEditor();
      return true;
    }
    if (k === 'Tab') return false;
    if (k === 'Enter' || k === ' ') {
      const t = SL.evPath ? SL.evPath(e)[0] : e.target;
      if (t && t.tagName && el.contains(t) && /^(BUTTON|A|SUMMARY|LABEL)$/.test(t.tagName)) {
        t.click();
        return true;
      }
      if (k === 'Enter') submitEditor();
      return true;
    }
    // While the editor is open, letters, digits and arrows don't drive the video.
    return k.length === 1 || /^Arrow/.test(k);
  }

  // Close when clicking elsewhere (the editor stays until Add / Cancel, so a click on the page
  // doesn't throw away what was typed).
  document.addEventListener(
    'mousedown',
    (e) => {
      if (!el) return;
      const path = SL.evPath(e);
      if (path.includes(el)) return;
      if (cur && cur.mode === 'edit') return;
      if (cur && cur.keepOpenOn && path.some((n) => cur.keepOpenOn(n))) return;
      close();
    },
    true
  );

  window.addEventListener('resize', () => placeMenu());

  // Bookmarks changed elsewhere (another tab, the library, sync): refresh the button.
  try {
    SL.api.runtime.onMessage.addListener((msg) => {
      if (!msg || msg.type !== 'bookmarks.changed' || !el || !cur) return;
      if (msg.key && msg.key !== bmTarget(cur).key) return;
      loadBookmark(cur);
    });
  } catch {}

  SL.deckFor = SL.deckFor || deckFor;
  SL.Card = {
    open,
    close,
    isOpen,
    isEditing: () => !!(cur && cur.mode === 'edit'),
    position,
    addToAnki: () => quickAdd(),
    quickAdd,
    openCreator,
    toggleBookmark,
    setStatus,
    current: () => cur,
    rerender: render,
    deckFor,
    _test: { freqRank, freqLabel, genderOf, keyLabel },
  };
  SL.Words && SL.Words.on(() => el && cur && cur.mode === 'card' && render());
  SL.watchSettings && SL.watchSettings(() => el && cur && cur.mode === 'card' && render());
})(typeof globalThis !== 'undefined' ? globalThis : self);
