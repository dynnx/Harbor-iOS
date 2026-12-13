/* Subling — Reader: paste text (or open an article) and read it with word colours, the lookup card,
 * word translations and sentence translations. Texts are kept locally (storage.local.readerTexts). */
(async function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const $ = (id) => document.getElementById(id);
  let S = await SL.loadSettings();
  const MAX_TEXTS = 30;
  const MAX_CHARS = 200000;

  // ---------------------------------------------------------------- helpers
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
  const shortName = SL.LangSheet.shortName;
  const ago = (ts) => {
    const d = (Date.now() - ts) / 1000;
    if (d < 3600) return Math.max(1, Math.round(d / 60)) + ' min';
    if (d < 86400) return Math.round(d / 3600) + ' h';
    return new Date(ts).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  };

  // ---------------------------------------------------------------- learning language (only through the flag + sheet)
  function renderLang() {
    const l = SL.normLang(S.targetLang);
    $('langFlag').innerHTML = SL.flagHTML(l);
    $('langName').textContent = shortName(l);
    $('text').placeholder = `Paste ${SL.langName(l)} text…`;
  }
  // The sidebar's flag changes the language too.
  window.addEventListener('sl:langchange', (e) => {
    S = e.detail;
    renderLang();
  });
  $('langBtn').onclick = () =>
    SL.LangSheet.open({
      onChange: (next) => {
        S = next;
        renderLang();
      },
    });

  // ---------------------------------------------------------------- saved texts
  async function texts() {
    return (await api.storage.local.get('readerTexts')).readerTexts || [];
  }
  async function saveText(doc) {
    const list = (await texts()).filter((t) => t.id !== doc.id);
    list.unshift(doc);
    await api.storage.local.set({ readerTexts: list.slice(0, MAX_TEXTS) });
  }
  async function renderRecent() {
    const list = await texts();
    $('recentBox').hidden = !list.length;
    $('recent').innerHTML = list
      .map(
        (t) => `<div class="rt" data-id="${SL.esc(t.id)}">${SL.flagHTML(t.lang)}<button class="t"><b dir="auto">${SL.esc(t.title || t.text.slice(0, 60))}</b><span dir="auto">${SL.esc(
          t.text.slice(0, 140).replace(/\s+/g, ' ')
        )}</span></button><span class="when">${ago(t.at)}</span><button class="ib" data-del title="Delete" aria-label="Delete ${SL.esc(t.title || t.text.slice(0, 40))}"><svg class="icon"><use href="#i-trash"/></svg></button></div>`
      )
      .join('');
  }
  $('recent').addEventListener('click', async (e) => {
    const row = e.target.closest('.rt');
    if (!row) return;
    const list = await texts();
    const t = list.find((x) => x.id === row.dataset.id);
    if (!t) return;
    if (e.target.closest('[data-del]')) {
      await api.storage.local.set({ readerTexts: list.filter((x) => x.id !== t.id) });
      renderRecent();
      toast('Text deleted', { label: 'Undo', run: () => saveText(t).then(renderRecent) });
      return;
    }
    open(t);
  });

  // ---------------------------------------------------------------- input
  const updateCount = () => {
    const n = $('text').value.length;
    $('count').textContent = n ? `${n.toLocaleString()} characters` : '';
  };
  $('text').oninput = updateCount;
  $('readBtn').onclick = () => {
    const text = $('text').value.replace(/\r\n?/g, '\n').trim().slice(0, MAX_CHARS);
    if (!text) return $('text').focus();
    const lang = SL.normLang(S.targetLang);
    open({ id: SL.hash(text.slice(0, 2000) + text.length), title: $('title').value.trim(), text, lang, url: $('url').dataset.loaded || '', at: Date.now() });
  };

  /** The readable text of an article page: headings, paragraphs, list items, quotes. */
  function articleText(html, base) {
    const d = new DOMParser().parseFromString(html, 'text/html');
    d.querySelectorAll('script,style,noscript,nav,header,footer,aside,form,figure,iframe,svg,button,[aria-hidden="true"],.ad,.ads,.advert,.comments,#comments').forEach((n) => n.remove());
    const title = (d.querySelector('meta[property="og:title"]') || {}).content || (d.querySelector('h1') || {}).textContent || d.title || '';
    // The element with the most paragraph text is the article.
    let root = d.querySelector('article') || d.querySelector('main') || d.body;
    let best = 0;
    for (const el of d.querySelectorAll('article,main,section,div')) {
      const len = [...el.querySelectorAll(':scope > p')].reduce((n, p) => n + p.textContent.length, 0);
      if (len > best) {
        best = len;
        root = el;
      }
    }
    const parts = [];
    for (const el of (root || d.body).querySelectorAll('h1,h2,h3,p,li,blockquote')) {
      if (el.closest('li') && el.tagName !== 'LI') continue;
      const t = el.textContent.replace(/\s+/g, ' ').trim();
      if (t.length > 1 && !parts.includes(t)) parts.push(t);
    }
    return { title: String(title).replace(/\s+/g, ' ').trim().slice(0, 300), text: parts.join('\n\n'), base };
  }
  $('fetchBtn').onclick = async () => {
    let u;
    try {
      u = new URL($('url').value.trim());
      if (!/^https?:$/.test(u.protocol)) throw 0;
    } catch {
      $('urlMsg').textContent = 'Type a full address that starts with https://';
      return $('url').focus();
    }
    $('urlMsg').textContent = 'Opening…';
    $('fetchBtn').disabled = true;
    let html = '';
    try {
      const r = await fetch(u.href, { credentials: 'omit' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      html = await r.text();
    } catch {
      // The page refuses extension requests: the background tries once.
      html = await SL.send('fetchText', { url: u.href }).catch(() => '');
    }
    $('fetchBtn').disabled = false;
    const a = html ? articleText(html, u.href) : null;
    if (!a || a.text.length < 40) {
      $('urlMsg').textContent = html ? 'No article text found on that page. Copy the text and paste it below.' : "That site doesn't let Subling read it. Copy the text and paste it below.";
      return;
    }
    $('urlMsg').textContent = `Loaded ${a.text.length.toLocaleString()} characters.`;
    $('title').value = a.title;
    $('text').value = a.text.slice(0, MAX_CHARS);
    $('url').dataset.loaded = u.href;
    updateCount();
  };
  $('url').addEventListener('keydown', (e) => e.key === 'Enter' && $('fetchBtn').click());
  $('url').addEventListener('input', () => delete $('url').dataset.loaded);

  // ---------------------------------------------------------------- reading
  let doc = null; // { id, title, text, lang, url, at }
  let paras = []; // [{ text, tokens, sents:[{a,b}] }]
  const glossCache = new Map(); // lang|native|word -> gloss
  const sentCache = new Map();

  function show(which) {
    $('input').hidden = which !== 'input';
    $('reading').hidden = which !== 'reading';
    if (which === 'input') {
      SL.Card.close();
      renderRecent();
      history.replaceState(null, '', location.pathname);
    }
  }
  $('backBtn').onclick = () => show('input');

  async function open(t) {
    doc = Object.assign({}, t, { at: Date.now() });
    await saveText(doc);
    $('docTitle').textContent = doc.title || '';
    $('docTitle').hidden = !doc.title || doc.text.trim().startsWith(doc.title.trim());
    let host = '';
    try {
      // only a web address becomes a link (a saved or restored text may carry anything)
      const u = doc.url ? new URL(doc.url) : null;
      host = u && /^https?:$/.test(u.protocol) ? u.hostname.replace(/^www\./, '') : '';
    } catch {}
    $('docSrc').innerHTML = host ? `<a href="${SL.esc(doc.url)}" target="_blank" rel="noopener">${SL.esc(host)}</a>` : '';
    history.replaceState(null, '', '#' + doc.id);
    show('reading');
    checkLang();
    await SL.Words.use(doc.lang);
    layout();
    render();
    window.scrollTo(0, 0);
  }

  /** A text that is clearly in another language than the one it was saved under (by script). */
  function checkLang() {
    const n = $('langNotice');
    const guess = SL.scriptGuess(doc.text.slice(0, 4000));
    n.hidden = true;
    if (!guess || SL.sameLang(guess, doc.lang) || (guess === 'zh-CN' && /^zh|^yue/.test(doc.lang)) || (guess === 'zh-CN' && doc.lang === 'ja')) return;
    n.innerHTML = `${SL.flagHTML(guess)}<span>This text looks like <b>${SL.esc(SL.langName(guess))}</b>, not ${SL.esc(SL.langName(doc.lang))}.</span><button class="btn sm">Read as ${SL.esc(shortName(guess))}</button>`;
    n.hidden = false;
    n.querySelector('button').onclick = () => open(Object.assign({}, doc, { lang: guess }));
  }

  function sentencesOf(text, lang) {
    const out = [];
    try {
      const seg = new Intl.Segmenter(lang, { granularity: 'sentence' });
      for (const s of seg.segment(text)) out.push({ a: s.index, b: s.index + s.segment.length });
    } catch {
      out.push({ a: 0, b: text.length });
    }
    return out;
  }

  function layout() {
    paras = doc.text
      .split(/\n\s*\n|\n/)
      .map((p) => p.trim())
      .filter(Boolean)
      .map((text) => ({ text, tokens: SL.tokenize(text, doc.lang), sents: sentencesOf(text, doc.lang) }));
  }

  const statusOf = (k) => SL.Words.status(k);
  const CLS = ['st-new', 'st-learning', 'st-known', 'st-ignored'];

  function render() {
    const body = $('body');
    const g = S.wordGlosses;
    body.className = 'body hl-' + (S.highlightStyle || 'underline') + (S.colorWords === false ? ' nocolor' : '') + (g !== 'none' ? ' glossed' : '');
    body.style.setProperty('--sl-new', S.colorNew);
    body.style.setProperty('--sl-learning', S.colorLearning);
    const html = [];
    const dir = SL.langInfo(doc.lang).rtl ? 'rtl' : 'auto'; // Arabic, Hebrew… read right to left
    $('docTitle').dir = dir;
    paras.forEach((p, pi) => {
      let out = '';
      let si = 0;
      let cur = false;
      const startSent = (pos) => {
        while (si < p.sents.length - 1 && pos >= p.sents[si].b) si++;
      };
      p.tokens.forEach((t, ti) => {
        startSent(t.i);
        const sAttr = `${pi}:${si}`;
        if (!cur || cur !== sAttr) {
          if (cur) out += '</span>';
          out += `<span class="s" data-s="${sAttr}">`;
          cur = sAttr;
        }
        if (!t.w) {
          out += SL.esc(t.t);
          return;
        }
        const st = statusOf(t.k);
        const gl = g === 'all' || (g === 'unknown' && (st === 0 || st === 1)) ? glossCache.get(gkey(t.k)) : '';
        const attrs = `class="w ${CLS[st] || 'st-new'}" data-p="${pi}" data-t="${ti}" data-k="${SL.esc(t.k)}"`;
        out += gl ? `<ruby ${attrs}>${SL.esc(t.t)}<rt>${SL.esc(gl)}</rt></ruby>` : `<span ${attrs}>${SL.esc(t.t)}</span>`;
      });
      if (cur) out += '</span>';
      html.push(`<p lang="${SL.esc(doc.lang)}" dir="${dir}">${out}</p>`);
    });
    body.innerHTML = html.join('');
    stats();
    if (g !== 'none') loadGlosses();
  }

  /** Recolour after a status change without rebuilding the text. */
  function recolor() {
    if (!doc) return;
    for (const el of $('body').querySelectorAll('.w')) {
      const st = statusOf(el.dataset.k);
      const want = CLS[st] || 'st-new';
      if (!el.classList.contains(want)) {
        CLS.forEach((c) => el.classList.remove(c));
        el.classList.add(want);
      }
    }
    stats();
  }

  function uniqueWords() {
    const seen = new Map();
    for (const p of paras) for (const t of p.tokens) if (t.w && t.k && !seen.has(t.k)) seen.set(t.k, t.t);
    return seen;
  }

  function stats() {
    const words = uniqueWords();
    let known = 0;
    let fresh = 0;
    for (const k of words.keys()) {
      const st = statusOf(k);
      if (st === 2 || st === 3) known++;
      else if (st === 0) fresh++;
    }
    const pct = words.size ? Math.round((100 * known) / words.size) : 0;
    const other = !SL.sameLang(doc.lang, S.targetLang) ? SL.langName(doc.lang) + ' · ' : '';
    $('stats').textContent = $('stats').title = `${other}${words.size.toLocaleString()} words · ${pct}% known · ${fresh.toLocaleString()} new${glossBusy ? ' · translating words…' : ''}`;
    $('allKnown').disabled = !fresh;
    $('allKnownLabel').textContent = fresh ? `Mark ${fresh.toLocaleString()} new as Known` : 'No new words';
  }

  $('allKnown').onclick = async () => {
    const list = [...uniqueWords().keys()].filter((k) => statusOf(k) === 0);
    if (!list.length) return;
    if (list.length > 20 && !confirm(`Mark ${list.length.toLocaleString()} words Known? Words you set to Learning or Ignored keep their status.`)) return;
    await SL.Words.set(list, 2, doc.lang);
    recolor();
    toast(`${list.length.toLocaleString()} words are Known now`, {
      label: 'Undo',
      run: async () => {
        await SL.Words.set(list, 0, doc.lang);
        recolor();
      },
    });
  };

  // ---------------------------------------------------------------- word translations (glosses)
  const gkey = (k) => `${doc.lang}|${SL.normLang(S.nativeLang)}|${k}`;
  let glossBusy = false;
  async function loadGlosses() {
    if (glossBusy || !doc) return;
    const g = S.wordGlosses;
    const want = [];
    for (const [k, surface] of uniqueWords()) {
      const st = statusOf(k);
      if (g === 'unknown' && st !== 0 && st !== 1) continue;
      if (!glossCache.has(gkey(k))) want.push([k, surface]);
    }
    if (!want.length) return;
    glossBusy = true;
    stats();
    const doc0 = doc;
    // A few hundred words at most per round, in batches the background sends together.
    const batch = want.slice(0, 300);
    try {
      for (let i = 0; i < batch.length; i += 100) {
        const part = batch.slice(i, i + 100);
        const res = await SL.send('translateBatch', { lines: part.map(([k]) => k), sl: doc.lang, tl: S.nativeLang });
        if (doc !== doc0) return;
        part.forEach(([k], j) => glossCache.set(gkey(k), shortGloss((res && res[j]) || '', k)));
      }
    } catch (e) {
      toast('Word translations: ' + e.message);
      batch.forEach(([k]) => glossCache.has(gkey(k)) || glossCache.set(gkey(k), ''));
    } finally {
      glossBusy = false;
    }
    if (doc === doc0) render();
  }
  /** One short meaning: no echo of the word itself, at most ~3 words. */
  function shortGloss(tr, k) {
    const s = String(tr || '').trim();
    if (!s || s.toLocaleLowerCase() === k) return '';
    return s.split(/[;,]/)[0].split(/\s+/).slice(0, 3).join(' ');
  }
  function renderGlossSeg() {
    for (const b of $('glossSeg').querySelectorAll('button')) {
      b.classList.toggle('on', b.dataset.v === (S.wordGlosses || 'none'));
      b.setAttribute('aria-pressed', String(b.dataset.v === (S.wordGlosses || 'none')));
    }
  }
  $('glossSeg').onclick = async (e) => {
    const b = e.target.closest('button[data-v]');
    if (!b) return;
    S = await SL.setSettings({ wordGlosses: b.dataset.v });
    SL.S = S;
    renderGlossSeg();
    if (doc) render();
  };

  // ---------------------------------------------------------------- lookups
  function sentenceTokens(pi, ti) {
    const p = paras[pi];
    const t = p.tokens[ti];
    const s = p.sents.find((x) => t.i >= x.a && t.i < x.b) || { a: 0, b: p.text.length };
    const toks = [];
    let index = 0;
    p.tokens.forEach((x, i) => {
      if (x.i >= s.a && x.i < s.b) {
        if (i === ti) index = toks.length;
        toks.push(x);
      }
    });
    return { sentence: p.text.slice(s.a, s.b).trim(), tokens: toks, index };
  }

  let openEl = null;
  $('body').addEventListener('click', (e) => {
    const el = e.target.closest('.w');
    if (!el || (window.getSelection() && String(window.getSelection()).length > 1)) return;
    const pi = +el.dataset.p;
    const ti = +el.dataset.t;
    const { sentence, tokens, index } = sentenceTokens(pi, ti);
    hideTip();
    if (openEl) openEl.classList.remove('open');
    openEl = el;
    el.classList.add('open');
    SL.Card.open({
      word: paras[pi].tokens[ti].t,
      lang: doc.lang,
      native: S.nativeLang,
      sentence,
      tokens,
      index,
      rect: el.getBoundingClientRect(),
      title: doc.title || 'Subling Reader',
      url: doc.url || location.href,
      onClose: () => {
        el.classList.remove('open');
        if (openEl === el) openEl = null;
      },
    });
  });
  // Close the card when clicking elsewhere on the page.
  document.addEventListener('mousedown', (e) => {
    if (SL.Card.isOpen() && !e.target.closest('.w') && !SL.isOurs(e.target)) SL.Card.close();
  });
  window.addEventListener('scroll', () => SL.Card.isOpen() && openEl && SL.Card.position(openEl.getBoundingClientRect()), { passive: true });

  // Status keys on the word under the pointer: 1/U New, 2/T Learning, 3/K Known, 4/I Ignored.
  let hovered = null;
  $('body').addEventListener('mouseover', (e) => {
    hovered = e.target.closest('.w');
    sentHover(e);
  });
  $('body').addEventListener('mouseleave', () => {
    hovered = null;
    hideTip();
  });
  const KEYS = { 1: 0, u: 0, 2: 1, t: 1, 3: 2, k: 2, 4: 3, i: 3 };
  SL.keys.add((e) => {
    if (!doc || $('reading').hidden || !hovered || SL.Card.isOpen() || e.ctrlKey || e.metaKey || e.altKey) return false;
    const st = KEYS[SL.keyChar(e)];
    if (st === undefined) return false;
    SL.Words.set([hovered.dataset.k], st, doc.lang).then(recolor);
    return true;
  }, 20);
  SL.Words.on(() => {
    recolor();
    if (S.wordGlosses === 'unknown') loadGlosses();
  });

  // ---------------------------------------------------------------- sentence translation on hover
  let sentTimer = 0;
  let sentEl = null;
  const tip = $('tip');
  function hideTip() {
    clearTimeout(sentTimer);
    tip.hidden = true;
    if (sentEl) sentEl.classList.remove('hov');
    sentEl = null;
  }
  function sentHover(e) {
    if (!$('sentHover').checked) return;
    const s = e.target.closest('.s');
    if (s === sentEl) return;
    hideTip();
    if (!s || SL.Card.isOpen()) return;
    sentEl = s;
    sentTimer = setTimeout(async () => {
      if (sentEl !== s) return;
      const text = s.textContent.trim();
      if (!text) return;
      s.classList.add('hov');
      const key = doc.lang + '|' + S.nativeLang + '|' + text;
      let r = sentCache.get(key);
      if (!r) {
        try {
          r = await SL.send('translate', { text, sl: doc.lang, tl: S.nativeLang });
          sentCache.set(key, r);
        } catch (err) {
          r = { text: err.message };
        }
      }
      if (sentEl !== s) return;
      tip.innerHTML = SL.esc(r.text || '') + (r.note ? `<span class="via">${SL.esc(r.note)}</span>` : '');
      const rects = s.getClientRects();
      const last = rects[rects.length - 1] || s.getBoundingClientRect();
      const first = rects[0] || last;
      tip.hidden = false;
      const w = tip.offsetWidth;
      const left = Math.max(8, Math.min(window.innerWidth - w - 8, first.left));
      tip.style.left = left + window.scrollX + 'px';
      tip.style.top = last.bottom + window.scrollY + 8 + 'px';
    }, 700);
  }
  $('sentHover').checked = localStorage.getItem('sl-reader-sent') !== '0';
  $('sentHover').onchange = () => {
    localStorage.setItem('sl-reader-sent', $('sentHover').checked ? '1' : '0');
    if (!$('sentHover').checked) hideTip();
  };

  // ---------------------------------------------------------------- settings + start
  SL.onSettings((s) => {
    const before = S;
    S = s;
    renderLang();
    renderGlossSeg();
    if (doc && (before.wordGlosses !== s.wordGlosses || before.highlightStyle !== s.highlightStyle || before.colorWords !== s.colorWords || before.colorNew !== s.colorNew || before.colorLearning !== s.colorLearning || before.nativeLang !== s.nativeLang)) render();
  });

  renderLang();
  renderGlossSeg();
  updateCount();
  const startId = location.hash.slice(1);
  const start = startId && (await texts()).find((t) => t.id === startId);
  if (start) open(start);
  else show('input');
})();
