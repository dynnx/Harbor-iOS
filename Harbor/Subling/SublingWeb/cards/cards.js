/* Subling — Cards: every card you made (with its picture, audio and video moment), and studying them
 * on a schedule (shared/srs.js, bg/cards.js, docs/CARDS.md).
 * cards.html#study starts studying; #card=<id> opens one card. The iPhone app shows this page in its
 * Cards tab. */
(async function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const $ = (id) => document.getElementById(id);
  const esc = SL.esc;
  const shim = globalThis.__slShim || null; // inside the iPhone/iPad app, or the Mac app
  if (shim && !shim.mac) document.documentElement.classList.add('sl-app');
  const appEvent = (name, data) => (shim && shim.call ? shim.call('app.event', Object.assign({ name }, data)).catch(() => {}) : null);
  const nf = (n) => Math.round(n || 0).toLocaleString();
  let S = await SL.getSettings();
  const lang = () => SL.normLang(S.targetLang);
  const touch = matchMedia('(hover:none) and (pointer:coarse)').matches;

  let tt = 0;
  const studying = () => {
    try {
      return R.open;
    } catch {
      return false; // not set up yet
    }
  };
  function toast(text, action) {
    const t = $('toast');
    t.textContent = text;
    t.classList.toggle('act', !!action);
    if (action) {
      const b = document.createElement('button');
      b.textContent = action.label;
      b.onclick = () => {
        t.classList.remove('show');
        action.run();
      };
      t.append(b);
    }
    // Studying covers the sidebar: centred on the screen, above the answer buttons.
    t.style.bottom = studying() ? '96px' : '';
    t.style.left = studying() ? '50%' : '';
    t.classList.add('show');
    clearTimeout(tt);
    tt = setTimeout(() => t.classList.remove('show'), action ? 6000 : 2600);
  }

  // ---------------------------------------------------------------- data
  let cards = [];
  const byId = new Map();
  let Q = null;
  const mediaCache = new Map(); // id → Promise<{ image, audio } | null>
  function media(id) {
    if (!mediaCache.has(id)) mediaCache.set(id, SL.send('cards.media', { id }).catch(() => null));
    return mediaCache.get(id);
  }
  const ytId = (c) => (String(c.key || '').startsWith('yt:') ? c.key.slice(3) : '');
  const ytThumb = (c) => (ytId(c) ? `https://i.ytimg.com/vi/${encodeURIComponent(ytId(c))}/mqdefault.jpg` : '');
  function audioSrc(a) {
    if (!a || !a.data) return '';
    if (/^data:/.test(a.data)) return a.data;
    const ext = String(a.ext || 'webm').toLowerCase();
    const type = { mp3: 'mpeg', m4a: 'mp4', aac: 'aac', ogg: 'ogg', wav: 'wav' }[ext] || 'webm';
    return `data:audio/${type};base64,${a.data}`;
  }

  async function load() {
    const l = lang();
    const [list, q] = await Promise.all([SL.send('cards.list', { lang: l }).catch(() => []), SL.send('cards.queue', { lang: l }).catch(() => null)]);
    cards = list || [];
    byId.clear();
    for (const c of cards) byId.set(c.id, c);
    Q = q;
    renderToday();
    renderGrid();
    renderAhead(l);
  }
  /** What's coming (the next 7 days) and how much you really remember (review cards, 30 days). */
  async function renderAhead(l) {
    const f = SL.srs.forecast(cards);
    const week = f.reduce((a, b) => a + b, 0);
    const act = await SL.send('activity.get', { days: 30, lang: l }).catch(() => null);
    let ok = 0, miss = 0;
    for (const d of Object.values((act && act.days) || {})) {
      ok += d.recalled || 0;
      miss += d.forgot || 0;
    }
    const parts = [];
    if (week) parts.push(`Next 7 days: ${plural(week, 'review', 'reviews')}${f[1] ? `, ${nf(f[1])} tomorrow` : ''}`);
    const aim = Math.round(([0.85, 0.9, 0.95].includes(+S.cardsRetain) ? +S.cardsRetain : 0.9) * 100);
    if (ok + miss >= 10) {
      const pct = Math.round((ok / (ok + miss)) * 100);
      parts.push(`<span title="Review cards you answered Hard, Good or Easy, past 30 days on this device. Remember aims for ${aim}%.">You remembered <b class="num">${pct}%</b> of ${plural(ok + miss, 'review', 'reviews')} in 30 days (aim ${aim}%)</span>`);
    }
    const el = $('tAhead');
    el.innerHTML = parts.join(' · ');
    el.hidden = !parts.length;
  }

  // ---------------------------------------------------------------- helpers
  function markIn(sentence, word) {
    const s = String(sentence || '');
    const w = String(word || '');
    if (!w) return esc(s);
    const i = s.toLocaleLowerCase().indexOf(w.toLocaleLowerCase());
    if (i < 0) return esc(s);
    return esc(s.slice(0, i)) + '<mark>' + esc(s.slice(i, i + w.length)) + '</mark>' + esc(s.slice(i + w.length));
  }
  const fmtT = (t) => (t == null ? '' : SL.fmtTime ? SL.fmtTime(t) : Math.round(t) + ' s');
  function dueInfo(c, now = Date.now()) {
    if (c.suspended) return { cls: 'paused', text: c.srs.lapses >= 8 ? 'Paused · often forgotten' : 'Paused' };
    const st = c.srs.state;
    if (st === 'new') return { cls: 'new', text: 'New' };
    if (st === 'learning' || st === 'relearning') return { cls: 'lrn', text: c.srs.due <= now ? 'Learning · now' : 'Learning · ' + SL.srs.fmt(c.srs.due - now) };
    if (c.srs.due < SL.srs.dayEnd(now)) return { cls: 'now', text: 'Due today' };
    return { cls: '', text: 'In ' + SL.srs.fmt(c.srs.due - now) };
  }
  const plural = (n, one, many) => `${nf(n)} ${n === 1 ? one : many}`;

  // ---------------------------------------------------------------- today
  function renderToday() {
    const c = (Q && Q.counts) || { fresh: 0, learning: 0, review: 0, due: 0, total: 0, newTotal: 0, newToday: 0, newLimit: 20 };
    $('cNew').textContent = nf(c.fresh);
    $('cLrn').textContent = nf(c.learning);
    $('cRev').textContent = nf(c.review);
    $('today').hidden = !c.total; // no cards: the note below says how to make one
    $('bar').hidden = !c.total;
    $('tCounts').hidden = !c.due;
    $('study').disabled = !c.due;
    $('study').hidden = !c.due;
    $('study').textContent = c.due ? `Study ${plural(c.due, 'card', 'cards')}` : 'Study now';
    let msg;
    if (!c.total) msg = `No ${SL.langName(lang())} cards yet.`;
    else if (c.due) msg = `${plural(c.total, 'card', 'cards')} in all${c.newTotal > c.fresh ? ` · ${nf(c.newTotal - c.fresh)} new ones wait for later days` : ''}.`;
    else if (Q && Q.nextDue) msg = `All done for now. The next card is due in ${SL.srs.fmt(Math.max(60e3, Q.nextDue - Date.now()))}.`;
    else msg = 'All done for now.';
    $('tMsg').textContent = msg;
    const v = String(S.cardsNewPerDay == null ? 20 : S.cardsNewPerDay);
    const sel = $('newPerDay');
    if (![...sel.options].some((o) => o.value === v)) sel.add(new Option(v, v));
    sel.value = v;
    $('autoplay').checked = S.cardsAutoplay !== false;
    $('cardsKnown').checked = S.cardsKnown !== false;
    $('retain').value = String([0.85, 0.9, 0.95].includes(+S.cardsRetain) ? +S.cardsRetain : 0.9);
    $('front').value = ['listen', 'say', 'gap', 'mix'].includes(S.cardsFront) ? S.cardsFront : 'read';
    $('badgeDue').checked = S.badgeDue !== false;
  }
  $('newPerDay').onchange = async (e) => {
    await SL.setSettings({ cardsNewPerDay: +e.target.value });
    S = await SL.getSettings();
    load();
  };
  $('badgeDue').onchange = async (e) => {
    await SL.setSettings({ badgeDue: e.target.checked });
    S = await SL.getSettings();
  };
  // Daily reminder (this computer only; the iPhone app has its own in Settings).
  const ext = globalThis.browser || globalThis.chrome;
  const hourName = (h) => new Date(2000, 0, 1, h).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  if (shim || !ext || !ext.permissions) $('remindBox').hidden = true;
  else {
    for (let h = 7; h <= 22; h++) $('remind').add(new Option(hourName(h), String(h)));
    ext.storage.local.get('remindHour').then(async (r) => {
      const h = +r.remindHour || 0;
      // Notifications turned off for Subling since: the reminder shows Off.
      const ok = h && (await ext.permissions.contains({ permissions: ['notifications'] }).catch(() => false));
      $('remind').value = ok ? String(h) : '0';
    });
    $('remind').onchange = async (e) => {
      const h = +e.target.value;
      if (h) {
        // Asked in the change itself (a user gesture), before anything else is awaited.
        const ok = await ext.permissions.request({ permissions: ['notifications'] }).catch(() => false);
        if (!ok) {
          e.target.value = '0';
          await ext.storage.local.set({ remindHour: 0 });
          return toast('Subling needs permission to show notifications for the reminder');
        }
      }
      await ext.storage.local.set({ remindHour: h });
      toast(h ? `A reminder at ${hourName(h)} on days with cards due` : 'Reminder off');
    };
  }
  $('retain').onchange = async (e) => {
    await SL.setSettings({ cardsRetain: +e.target.value });
    S = await SL.getSettings();
    renderAhead(lang());
  };
  $('front').onchange = async (e) => {
    await SL.setSettings({ cardsFront: e.target.value });
    S = await SL.getSettings();
  };
  $('autoplay').onchange = async (e) => {
    await SL.setSettings({ cardsAutoplay: e.target.checked });
    S = await SL.getSettings();
  };
  $('cardsKnown').onchange = async (e) => {
    await SL.setSettings({ cardsKnown: e.target.checked });
    S = await SL.getSettings();
  };

  // The settings stand open beside the cards; on a narrow window they are folded until asked for.
  const wide = matchMedia('(min-width:1181px)');
  const fold = () => ($('opts').open = wide.matches);
  wide.addEventListener('change', fold);
  fold();
  $('opts').querySelector('summary').addEventListener('click', (e) => wide.matches && e.preventDefault());

  // ---------------------------------------------------------------- grid
  let filter = 'all';
  let shown = 120;
  function visible() {
    const q = $('q').value.trim().toLocaleLowerCase();
    const now = Date.now();
    const end = SL.srs.dayEnd(now);
    let list = cards.filter((c) => {
      const st = c.srs.state;
      if (filter === 'new' && (st !== 'new' || c.suspended)) return false;
      if (filter === 'learning' && (!(st === 'learning' || st === 'relearning') || c.suspended)) return false;
      if (filter === 'due' && (st === 'new' || c.suspended || c.srs.due >= end)) return false;
      if (filter === 'suspended' && !c.suspended) return false;
      if (!q) return true;
      return [c.word, c.sentence, c.wordTranslation, c.sentenceTranslation, c.title, c.notes].some((x) => String(x || '').toLocaleLowerCase().includes(q));
    });
    const sort = $('sort').value;
    if (sort === 'old') list = list.slice().sort((a, b) => a.ts - b.ts);
    else if (sort === 'due') list = list.slice().sort((a, b) => (a.srs.state === 'new') - (b.srs.state === 'new') || a.srs.due - b.srs.due);
    else if (sort === 'hard') list = list.slice().sort((a, b) => b.srs.lapses - a.srs.lapses || a.srs.ease - b.srs.ease);
    return list;
  }
  function tileHTML(c) {
    const d = dueInfo(c);
    const t = c.time != null ? `<span class="pill">${c.media.audio ? '<svg class="icon"><use href="#i-sound"/></svg>' : ''}${esc(fmtT(c.time))}</span>` : '';
    const top = c.word
      ? `<div class="w" lang="${esc(c.lang)}">${esc(c.word)}${c.reading && c.reading !== c.word ? `<span class="rd">${esc(c.reading)}</span>` : ''}</div>${c.wordTranslation ? `<div class="m">${esc(c.wordTranslation)}</div>` : ''}`
      : '';
    return `<button class="tile" data-id="${esc(c.id)}" aria-label="${esc(c.word || c.sentence)}">
      <div class="ph" data-ph="${esc(c.id)}"><span class="none"><svg class="icon"><use href="#i-video"/></svg>${esc(c.site || '')}</span>${t}</div>
      <div class="tb">${top}${c.sentence ? `<div class="s" lang="${esc(c.lang)}">${markIn(c.sentence, c.word)}</div>` : ''}</div>
      <div class="tf"><span class="src">${esc(c.title || '')}</span><span class="due ${d.cls}">${esc(d.text)}</span></div>
    </button>`;
  }
  const io = 'IntersectionObserver' in window
    ? new IntersectionObserver((ents) => {
        for (const e of ents) {
          if (!e.isIntersecting) continue;
          io.unobserve(e.target);
          fillThumb(e.target);
        }
      }, { rootMargin: '300px' })
    : null;
  async function fillThumb(ph) {
    const c = byId.get(ph.dataset.ph);
    if (!c) return;
    let src = '';
    if (c.media.image) {
      const m = await media(c.id);
      src = (m && m.image) || '';
    }
    if (!src) src = ytThumb(c);
    if (!src || !ph.isConnected) return;
    const img = new Image();
    img.alt = '';
    img.decoding = 'async';
    img.onload = () => {
      const none = ph.querySelector('.none');
      if (none) none.remove();
      ph.prepend(img);
    };
    img.src = src;
  }
  function renderGrid() {
    const list = visible();
    $('fAll').textContent = cards.length ? nf(cards.length) : '';
    const grid = $('grid');
    const part = list.slice(0, shown);
    grid.innerHTML = part.map(tileHTML).join('') + (list.length > shown ? `<button class="btn more" id="more">Show ${nf(Math.min(240, list.length - shown))} more</button>` : '');
    for (const ph of grid.querySelectorAll('.ph')) io ? io.observe(ph) : fillThumb(ph);
    const empty = !list.length;
    $('empty').hidden = !empty;
    if (empty) {
      const any = cards.length > 0;
      $('emptyGo').hidden = any;
      $('emptyT').textContent = any ? 'No cards here' : 'No cards yet';
      $('emptyP').innerHTML = any
        ? 'Nothing matches this search or filter.'
        : `Click a word on a subtitle and choose <b>Add card</b>. The card keeps the line, a picture and the audio of that moment, and you can go back to the video from it.`;
    }
    const more = $('more');
    if (more) more.onclick = () => {
      shown += 240;
      renderGrid();
    };
  }
  $('grid').addEventListener('click', (e) => {
    const t = e.target.closest('.tile');
    if (t) openViewer(t.dataset.id);
  });
  $('q').addEventListener('input', () => {
    shown = 120;
    renderGrid();
  });
  $('sort').onchange = renderGrid;
  $('filter').addEventListener('click', (e) => {
    const b = e.target.closest('[data-f]');
    if (!b) return;
    filter = b.dataset.f;
    for (const x of $('filter').querySelectorAll('button')) x.classList.toggle('on', x === b);
    shown = 120;
    renderGrid();
  });

  // ---------------------------------------------------------------- one card face
  /** The card as HTML. answer: show the back. Media is filled in by fillFace. */
  /** The front a card is studied with: 'read', 'listen', 'say' (needs a translation to show) or
   *  'gap' (needs the word inside its line). */
  function modeFor(c) {
    const m = S.cardsFront;
    if (m === 'mix') {
      // A different way each time the card comes back: reading, listening, filling the gap,
      // saying it. Recalling a word in several ways makes it stick.
      // Listening needs a sound: the card's own, else a voice reading it.
      const ways = c.media && c.media.audio ? ['read', 'listen'] : 'speechSynthesis' in globalThis ? ['read', 'listen'] : ['read'];
      if (gapAt(c)) ways.push('gap');
      if (c.sentenceTranslation || c.wordTranslation) ways.push('say');
      const reps = (c.srs && c.srs.reps) || 0;
      return ways[(parseInt(SL.hash(String(c.id)), 36) + reps) % ways.length];
    }
    if (m === 'say') return c.sentenceTranslation || c.wordTranslation ? 'say' : 'read';
    if (m === 'gap') return gapAt(c) ? 'gap' : 'read';
    return m === 'listen' ? 'listen' : 'read';
  }
  /** Where the card's word sits in its line, as written there: { i, w }, or null. */
  function gapAt(c) {
    const s = String(c.sentence || ''), w = String(c.word || '');
    if (!w || !s || s.length <= w.length) return null;
    const i = s.toLocaleLowerCase().indexOf(w.toLocaleLowerCase());
    return i < 0 ? null : { i, w: s.slice(i, i + w.length) };
  }
  const PLAY_AGAIN = `<button class="chipbtn" data-act="say" title="Play the line (R)"><svg class="icon"><use href="#i-sound"/></svg>Play again</button>`;
  function faceHTML(c, answer, mode) {
    const word = !!c.word;
    const listen = mode === 'listen';
    const say = mode === 'say';
    const prompt = say ? c.sentenceTranslation || c.wordTranslation : '';
    const hide = (listen || say) && !answer ? ' hidden' : '';
    const gap = mode === 'gap' && !answer && gapAt(c);
    let front = gap
      ? `<p class="sent" lang="${esc(c.lang)}">${esc(c.sentence.slice(0, gap.i))}<input class="gapin" id="gapIn" lang="${esc(c.lang)}" autocomplete="off" autocapitalize="off" autocorrect="off" spellcheck="false" enterkeyhint="done" aria-label="The missing word" style="width:${Math.max(4, [...gap.w].length + 2)}ch">${esc(c.sentence.slice(gap.i + gap.w.length))}</p>` +
        `<div class="prompt"><p class="phint">${c.wordTranslation ? `Meaning: <b>${esc(c.wordTranslation)}</b>` : 'Type the missing word'}</p></div>`
      : c.sentence
      ? `<p class="sent" lang="${esc(c.lang)}"${hide}>${markIn(c.sentence, c.word)}</p>`
      : `<p class="sent" lang="${esc(c.lang)}"${hide}><mark>${esc(c.word)}</mark></p>`;
    // Listening: the line is heard first; its text comes with the answer.
    if (listen) front = `<button class="listen" data-act="say" title="Play the line again (R)"${answer ? ' hidden' : ''}><svg class="icon"><use href="#i-sound"/></svg><span>Listen, then show the answer</span></button>` + front;
    // Say it: the meaning first; you say the line in the language you learn, then hear it.
    if (say) front = `<div class="prompt"><p class="pq">${esc(prompt)}</p><p class="phint">Say it in ${esc(SL.langName(c.lang))}</p></div>` + front;
    const row = [];
    if (listen || say || mode === 'gap') {
      if (answer) row.push(PLAY_AGAIN);
    } else if (c.media.audio) row.push(`<button class="chipbtn" data-act="audio" title="Play the line (R)"><svg class="icon"><use href="#i-sound"/></svg>Play audio</button>`);
    if (c.url) row.push(`<button class="chipbtn" data-act="watch" title="${c.time == null ? 'Open the page it is from' : 'Open the video at this moment'}"><svg class="icon"><use href="#i-video"/></svg>${c.time == null ? 'Open the page' : 'Watch from ' + esc(fmtT(Math.max(0, c.time - 1)))}</button>`);
    const back = [];
    if (word && c.sentence) back.push(`<div class="aw" lang="${esc(c.lang)}">${esc(c.word)}${c.reading && c.reading !== c.word ? `<span class="rd">${esc(c.reading)}</span>` : ''}</div>`);
    if (c.wordTranslation) back.push(`<div class="am">${esc(c.wordTranslation)}</div>`);
    if (c.sentenceTranslation && !(say && prompt === c.sentenceTranslation)) back.push(`<div class="at">${esc(c.sentenceTranslation)}</div>`);
    const same = (a, b) => String(a || '').replace(/[\s•.,;]+/g, ' ').trim().toLocaleLowerCase() === String(b || '').replace(/[\s•.,;]+/g, ' ').trim().toLocaleLowerCase();
    if (c.definition && !same(c.definition, c.wordTranslation)) back.push(`<div class="ad">${esc(c.definition)}</div>`);
    if (c.notes) back.push(`<div class="an">${esc(c.notes)}</div>`);
    if (!back.length) back.push(`<div class="at muted">No meaning saved on this card. Edit it to add one.</div>`);
    const src = c.title || c.time != null ? `<div class="srcline">${esc(c.title || '')}${c.title && c.time != null ? ' · ' : ''}${c.time != null ? esc(fmtT(c.time)) : ''}</div>` : '';
    return `<div class="face" data-id="${esc(c.id)}">
      <div class="media" data-media></div>
      ${front}
      ${row.length ? `<div class="f-row">${row.join('')}</div>` : ''}
      <div class="ans" ${answer ? '' : 'hidden'}>${back.join('')}</div>
      ${src}
    </div>`;
  }
  /** Put the picture (or the YouTube clip button) into a face. */
  async function fillFace(root, c) {
    const box = root.querySelector('[data-media]');
    if (!box) return;
    const m = c.media.image || c.media.audio ? await media(c.id) : null;
    const src = (m && m.image) || ytThumb(c);
    if (!box.isConnected) return;
    if (src) {
      box.innerHTML = `<img alt="" src="${esc(src)}">`;
      box.firstChild.onerror = () => box.firstChild && box.firstChild.remove();
    }
    else if (!ytId(c)) {
      box.remove();
      return;
    } else box.classList.add('none');
    if (ytId(c)) {
      const b = document.createElement('button');
      b.className = 'clip';
      b.dataset.act = 'clip';
      b.title = 'Play this moment of the video (V)';
      b.innerHTML = '<svg class="icon"><use href="#i-play"/></svg>Play clip';
      box.append(b);
    }
  }
  function playClip(root, c) {
    const box = root.querySelector('[data-media]');
    const id = ytId(c);
    if (!box || !id) return false;
    stopAudio();
    const start = Math.max(0, Math.floor((c.time || 0) - 0.5));
    const end = Math.ceil(c.end != null && c.end > c.time ? c.end + 0.6 : start + 7);
    // The iPhone app plays it in its own sheet, the Mac app opens it in the browser (YouTube needs an
    // http(s) page around the player).
    if (shim) {
      appEvent('clip', { videoId: id, start, end, title: c.title || '' });
      return true;
    }
    const u = new URL('https://www.youtube-nocookie.com/embed/' + encodeURIComponent(id));
    u.searchParams.set('start', String(start));
    u.searchParams.set('end', String(end));
    u.searchParams.set('autoplay', '1');
    u.searchParams.set('playsinline', '1');
    u.searchParams.set('rel', '0');
    u.searchParams.set('modestbranding', '1');
    box.classList.remove('none');
    box.innerHTML = `<iframe src="${esc(u.href)}" title="Clip" allow="autoplay; encrypted-media; picture-in-picture" referrerpolicy="strict-origin-when-cross-origin" allowfullscreen></iframe>`;
    return true;
  }
  let audio = null;
  function stopAudio() {
    if (audio) {
      audio.pause();
      audio = null;
    }
    for (const b of document.querySelectorAll('.chipbtn.playing')) b.classList.remove('playing');
  }
  async function playAudio(root, c) {
    if (!c.media.audio) return false;
    const m = await media(c.id);
    const src = audioSrc(m && m.audio);
    if (!src) return false;
    stopAudio();
    const a = new Audio(src);
    audio = a;
    const b = root && root.querySelector('[data-act=audio],[data-act=say]');
    if (b) b.classList.add('playing');
    a.onended = a.onpause = () => b && b.classList.remove('playing');
    try {
      await a.play();
      return true;
    } catch {
      if (b) b.classList.remove('playing');
      return false;
    }
  }
  /** The line aloud: its own recorded audio, else the voice (Subling's, then the browser's). */
  async function sayLine(root, c) {
    if (c.media.audio && (await playAudio(root, c))) return true;
    stopAudio();
    const text = c.sentence || c.word;
    if (!text) return false;
    const b = root && root.querySelector('[data-act=say]');
    if (b) b.classList.add('playing');
    const done = () => b && b.classList.remove('playing');
    try {
      await SL.send('tts.play', { text, lang: c.lang });
      setTimeout(done, 1500);
      return true;
    } catch {
      try {
        speechSynthesis.cancel();
        const u = new SpeechSynthesisUtterance(text);
        u.lang = c.lang;
        u.rate = S.ttsRate || 1;
        u.onend = u.onerror = done;
        speechSynthesis.speak(u);
        return true;
      } catch {
        done();
        return false;
      }
    }
  }
  async function watch(c) {
    try {
      await SL.send('cards.open', { id: c.id });
    } catch (e) {
      toast(e.message || String(e));
    }
  }
  function faceAction(e, c) {
    const b = e.target.closest('[data-act]');
    if (!b) return false;
    const root = b.closest('.face');
    if (b.dataset.act === 'native') playNat();
    else if (b.dataset.act === 'audio') playAudio(root, c);
    else if (b.dataset.act === 'say') sayLine(root, c);
    else if (b.dataset.act === 'clip') playClip(root, c);
    else if (b.dataset.act === 'watch') watch(c);
    else return false;
    return true;
  }

  // ---------------------------------------------------------------- hands-free listening
  // The cards shown, one after another: the line, its translation read aloud, the line again.
  const L = { on: false, paused: false, list: [], i: 0, run: 0 };
  const wait = (ms, run) => new Promise((r) => setTimeout(r, ms)).then(() => run === L.run);
  function voiceFor(lang) {
    try {
      const vs = speechSynthesis.getVoices();
      const l = String(lang || '').toLowerCase();
      return vs.find((v) => v.lang.toLowerCase() === l) || vs.find((v) => v.lang.toLowerCase().split(/[-_]/)[0] === l.split(/[-_]/)[0]) || null;
    } catch {
      return null;
    }
  }
  /** Says text in lang and resolves when done: the browser's voice, else Subling's (timed). */
  function speakText(text, lang) {
    return new Promise((done) => {
      const v = voiceFor(lang);
      if (v) {
        try {
          speechSynthesis.cancel();
          const u = new SpeechSynthesisUtterance(text);
          u.voice = v;
          u.lang = v.lang;
          u.rate = S.ttsRate || 1;
          const t = setTimeout(done, 1500 + text.length * 120); // never stuck if the voice says nothing
          u.onend = u.onerror = () => (clearTimeout(t), done());
          speechSynthesis.speak(u);
          return;
        } catch {}
      }
      SL.send('tts.play', { text, lang }).catch(() => {});
      setTimeout(done, 900 + text.length * 70);
    });
  }
  async function playLine(c) {
    if (c.media.audio) {
      const m = await media(c.id);
      const src = audioSrc(m && m.audio);
      if (src) {
        const ok = await new Promise((done) => {
          stopAudio();
          const a = new Audio(src);
          audio = a;
          a.onended = () => done(true);
          a.onerror = () => done(false);
          a.play().catch(() => done(false));
        });
        if (ok) return;
      }
    }
    await speakText(c.sentence || c.word, c.lang);
  }
  async function listenCard() {
    const run = ++L.run;
    const c = L.list[L.i];
    if (!c) return listenStop(true);
    $('lbN').textContent = `${L.i + 1} of ${L.list.length}`;
    $('lbS').textContent = c.sentence || c.word || '';
    $('lbS').lang = c.lang || '';
    const tr = c.sentenceTranslation || c.wordTranslation || '';
    $('lbT').textContent = tr;
    await playLine(c);
    if (!(await wait(700, run))) return;
    if (tr) {
      await speakText(tr, S.nativeLang || 'en');
      if (!(await wait(700, run))) return;
    }
    await playLine(c);
    if (!(await wait(1400, run))) return;
    L.i++;
    listenCard();
  }
  function listenHalt() {
    L.run++;
    stopAudio();
    try {
      speechSynthesis.cancel();
    } catch {}
  }
  function listenStart() {
    const list = visible().filter((c) => c.sentence || c.word);
    if (!list.length) return toast('No cards to listen to here');
    L.on = true;
    L.paused = false;
    L.list = list;
    L.i = 0;
    $('lbar').hidden = false;
    document.body.classList.add('listening');
    appEvent('study', { on: true }); // the iPhone app's tab bar steps aside for the bar
    setPauseIcon();
    listenCard();
  }
  function listenStop(done) {
    if (!L.on) return;
    listenHalt();
    L.on = false;
    $('lbar').hidden = true;
    document.body.classList.remove('listening');
    appEvent('study', { on: false });
    if (done) toast(`Listened to ${plural(L.list.length, 'card', 'cards')}`);
  }
  function setPauseIcon() {
    const b = $('lbPause');
    b.innerHTML = `<svg class="icon"><use href="#i-${L.paused ? 'play' : 'pause'}"/></svg>`;
    b.title = L.paused ? 'Go on (Space)' : 'Pause (Space)';
    b.setAttribute('aria-label', L.paused ? 'Go on' : 'Pause');
  }
  function listenPause() {
    if (!L.on) return;
    L.paused = !L.paused;
    if (L.paused) listenHalt();
    else listenCard();
    setPauseIcon();
  }
  function listenNext() {
    if (!L.on) return;
    listenHalt();
    L.i++;
    L.paused = false;
    setPauseIcon();
    listenCard();
  }
  $('listenAll').onclick = listenStart;
  $('lbPause').onclick = listenPause;
  $('lbNext').onclick = listenNext;
  $('lbStop').onclick = () => listenStop(false);

  // ---------------------------------------------------------------- viewer
  let viewing = null;
  let lastFocus = null;
  function modalOpen(el) {
    lastFocus = document.activeElement;
    el.hidden = false;
    $('page').inert = true;
    if (SL.nav && SL.nav.el) SL.nav.el.inert = true;
  }
  function modalClose(el) {
    el.hidden = true;
    const any = !$('viewer').hidden || !$('rv').hidden || !$('editor').hidden;
    if (!any) {
      $('page').inert = false;
      if (SL.nav && SL.nav.el) SL.nav.el.inert = false;
    }
    if (lastFocus && lastFocus.focus && lastFocus.isConnected) lastFocus.focus();
  }
  function schedHTML(c) {
    const now = Date.now();
    const d = dueInfo(c, now);
    const ivl = c.srs.state === 'review' ? (c.srs.ivl === 1 ? '1 day' : `${nf(c.srs.ivl)} days`) : '—';
    return `<div class="sched">
      <div><b>${esc(d.text)}</b><span>Next</span></div>
      <div><b>${esc(ivl)}</b><span>Interval</span></div>
      ${
        c.srs.state === 'review' && c.srs.stab > 0 && c.srs.last
          ? `<div title="How likely you are to remember it now (FSRS)"><b>${Math.round(SL.srs.recallNow(c.srs, now) * 100)}%</b><span>Recall now</span></div>`
          : `<div><b>${nf(c.srs.reps)}</b><span>Answers</span></div>`
      }
      <div><b>${nf(c.srs.lapses)}</b><span>Forgotten</span></div>
    </div>
    <p class="small muted" style="margin:10px 0 0">Made ${esc(new Date(c.ts).toLocaleDateString(undefined, { year: 'numeric', month: 'short', day: 'numeric' }))}${c.site ? ' on ' + esc(c.site) : ''}.</p>`;
  }
  function openViewer(id) {
    const c = byId.get(id);
    if (!c) return;
    viewing = c;
    $('vTitle').textContent = c.word || 'Saved line';
    $('vBody').innerHTML = faceHTML(c, true) + schedHTML(c);
    fillFace($('vBody'), c);
    const study = c.sentence
      ? `<button class="btn" data-v="lookup" title="Look up any word of the line"><svg class="icon"><use href="#i-book"/></svg>Look up words</button>`
      : '';
    $('vFoot').innerHTML = `${study}
      <button class="btn" data-v="pause">${c.suspended ? 'Resume' : 'Pause'}</button>
      <button class="btn" data-v="reset" title="Start this card over as new"><svg class="icon"><use href="#i-reset"/></svg>Start over</button>
      <span class="grow"></span>
      <button class="btn" data-v="anki" title="Send this card to Anki"><svg class="icon"><use href="#i-send"/></svg>Send to Anki</button>
      <button class="btn danger" data-v="delete"><svg class="icon"><use href="#i-trash"/></svg>Delete</button>`;
    if (location.hash !== '#card=' + id) history.replaceState(null, '', '#card=' + encodeURIComponent(id));
    modalOpen($('viewer'));
    $('vClose').focus();
  }
  function closeViewer() {
    stopAudio();
    viewing = null;
    $('vBody').innerHTML = '';
    if (location.hash.startsWith('#card=')) history.replaceState(null, '', location.pathname);
    modalClose($('viewer'));
  }
  $('vClose').onclick = closeViewer;
  $('viewer').addEventListener('click', (e) => {
    if (e.target === $('viewer')) closeViewer();
  });
  $('vBody').addEventListener('click', (e) => viewing && faceAction(e, viewing));
  $('vEdit').onclick = () => viewing && openEditor(viewing, (c) => openViewer(c.id));
  $('vFoot').addEventListener('click', async (e) => {
    const b = e.target.closest('[data-v]');
    const c = viewing;
    if (!b || !c) return;
    const act = b.dataset.v;
    try {
      if (act === 'lookup') {
        const h = new URLSearchParams({ s: c.sentence, t: c.sentenceTranslation || '', w: c.word || '', l: c.lang, title: c.title || '', url: c.url || '', time: c.time != null ? String(c.time) : '' });
        location.href = '../study/study.html#' + h.toString();
      } else if (act === 'pause') {
        const n = await SL.send('cards.update', { id: c.id, patch: { suspended: !c.suspended } });
        byId.set(n.id, n);
        toast(n.suspended ? 'Paused: it won’t come up until you resume it' : 'Resumed');
        await load();
        openViewer(n.id);
      } else if (act === 'reset') {
        if (!confirm('Start this card over? Its schedule is cleared and it comes back as a new card.')) return;
        await SL.send('cards.update', { id: c.id, patch: { reset: true } });
        toast('This card is new again');
        await load();
        openViewer(c.id);
      } else if (act === 'anki') {
        b.disabled = true;
        const r = await SL.send('cards.sendToAnki', { id: c.id });
        b.disabled = false;
        toast(r && r.noteId ? `Added to “${r.deck}” in Anki` : r && r.queued ? 'Anki is closed. It goes to Anki when Anki is open.' : 'Anki did not take the card.');
      } else if (act === 'delete') {
        await SL.send('cards.remove', { id: c.id });
        closeViewer();
        await load();
        toast('Card deleted');
      }
    } catch (err) {
      b.disabled = false;
      toast(err.message || String(err));
    }
  });

  // ---------------------------------------------------------------- editor
  let onSaved = null;
  let editing = null;
  function openEditor(c, done) {
    editing = c;
    onSaved = done;
    const f = $('eForm');
    for (const k of ['word', 'wordTranslation', 'sentence', 'sentenceTranslation', 'definition', 'notes']) f.elements[k].value = c[k] || '';
    modalOpen($('editor'));
    f.elements[c.word ? 'wordTranslation' : 'sentenceTranslation'].focus();
  }
  function closeEditor() {
    editing = null;
    modalClose($('editor'));
  }
  $('eCancel').onclick = closeEditor;
  $('editor').addEventListener('click', (e) => {
    if (e.target === $('editor')) closeEditor();
  });
  $('eForm').onsubmit = async (e) => {
    e.preventDefault();
    if (!editing) return;
    const f = $('eForm');
    // Only the fields changed here: a change that synced in while the editor was open stays.
    const patch = {};
    const val = {};
    for (const k of ['word', 'wordTranslation', 'sentence', 'sentenceTranslation', 'definition', 'notes']) {
      val[k] = f.elements[k].value.trim();
      if (val[k] !== (editing[k] || '').trim()) patch[k] = val[k];
    }
    if (!val.word && !val.sentence) return toast('A card needs a word or a sentence.');
    try {
      const n = await SL.send('cards.update', { id: editing.id, patch });
      byId.set(n.id, n);
      const i = cards.findIndex((x) => x.id === n.id);
      if (i >= 0) cards[i] = n;
      const cb = onSaved;
      closeEditor();
      renderGrid();
      toast('Saved');
      if (cb) cb(n);
    } catch (err) {
      toast(err.message || String(err));
    }
  };

  // ---------------------------------------------------------------- study
  const R = { open: false, cur: null, kind: '', revealed: false, pending: [], learn: [], undo: [], done: 0, total: 0, stats: { 1: 0, 2: 0, 3: 0, 4: 0 }, timer: 0, forced: null };
  const LEARN_AHEAD = 20 * 60e3;

  /** Reviews first with new cards mixed in (one new after every few reviews), as Anki does. */
  function mix(review, fresh) {
    const out = [];
    const every = fresh.length ? Math.max(1, Math.floor(review.length / fresh.length)) : 0;
    let r = 0;
    let n = 0;
    while (r < review.length || n < fresh.length) {
      for (let k = 0; k < (every || review.length) && r < review.length; k++) out.push({ id: review[r++], kind: 'review' });
      if (n < fresh.length) out.push({ id: fresh[n++], kind: 'new' });
    }
    return out;
  }

  async function startStudy() {
    listenStop(false);
    const q = await SL.send('cards.queue', { lang: lang() }).catch(() => null);
    if (!q || !q.counts.due) {
      toast('Nothing to study right now');
      return;
    }
    const list = await SL.send('cards.list', { lang: lang() });
    for (const c of list) byId.set(c.id, c);
    R.pending = mix(q.review, q.fresh);
    R.learn = q.learning.map((id) => ({ id, due: (byId.get(id) || { srs: { due: 0 } }).srs.due }));
    R.undo = [];
    R.done = 0;
    R.total = R.pending.length + R.learn.length;
    R.stats = { 1: 0, 2: 0, 3: 0, 4: 0 };
    R.forced = null;
    R.open = true;
    if (location.hash !== '#study') history.replaceState(null, '', '#study');
    modalOpen($('rv'));
    appEvent('study', { on: true });
    nextCard();
  }
  function stopStudy() {
    stopAudio();
    clearInterval(R.timer);
    R.open = false;
    R.cur = null;
    $('rMain').innerHTML = '';
    if (location.hash === '#study') history.replaceState(null, '', location.pathname);
    modalClose($('rv'));
    appEvent('study', { on: false });
    load();
  }
  function takeNext() {
    if (R.forced) {
      const f = R.forced;
      R.forced = null;
      return f;
    }
    const now = Date.now();
    R.learn.sort((a, b) => a.due - b.due);
    if (R.learn.length && R.learn[0].due <= now) return Object.assign({ kind: 'learn' }, R.learn.shift());
    if (R.pending.length) return R.pending.shift();
    if (R.learn.length && R.learn[0].due <= now + LEARN_AHEAD) return Object.assign({ kind: 'learn' }, R.learn.shift());
    return null;
  }
  function renderCounts() {
    const n = R.pending.filter((x) => x.kind === 'new').length + (R.kind === 'new' ? 1 : 0);
    const r = R.pending.filter((x) => x.kind === 'review').length + (R.kind === 'review' ? 1 : 0);
    const l = R.learn.length + (R.kind === 'learn' ? 1 : 0);
    $('rCounts').innerHTML = `<span class="c-new ${R.kind === 'new' ? 'cur' : ''}" title="New">${nf(n)}</span><span class="c-lrn ${R.kind === 'learn' ? 'cur' : ''}" title="Learning">${nf(l)}</span><span class="c-rev ${R.kind === 'review' ? 'cur' : ''}" title="To review">${nf(r)}</span>`;
    const left = n + r + l;
    $('rProg').style.width = ((R.done / Math.max(1, R.done + left)) * 100).toFixed(1) + '%';
  }
  async function nextCard() {
    stopAudio();
    clearInterval(R.timer);
    const it = takeNext();
    if (!it) return renderDone();
    const c = (await SL.send('cards.get', { id: it.id }).catch(() => null)) || null;
    if (!c || c.suspended) return nextCard(); // removed or paused meanwhile
    byId.set(c.id, c);
    R.cur = c;
    R.kind = it.kind;
    R.revealed = false;
    natLoad(c);
    renderCounts();
    $('rUndo').disabled = !R.undo.length;
    $('rEdit').disabled = false;
    $('rPause').disabled = false;
    R.mode = modeFor(c);
    $('rMain').innerHTML = faceHTML(c, false, R.mode);
    $('rMain').dataset.mode = R.mode;
    $('rMain').scrollTop = 0;
    await fillFace($('rMain'), c);
    $('rFoot').innerHTML = R.mode === 'gap'
      ? `<button class="btn primary show" id="rShow">Check${touch ? '' : '<small>Enter</small>'}</button>`
      : `<button class="btn primary show" id="rShow">Show answer${touch ? '' : '<small>Space</small>'}</button>`;
    $('rShow').onclick = reveal;
    if (R.mode === 'gap') $('gapIn').focus({ preventScroll: true });
    else $('rShow').focus({ preventScroll: true });
    if (R.mode === 'listen') sayLine($('rMain'), c);
    else if (R.mode === 'say' || R.mode === 'gap') {
      // nothing plays: the line (or the word) is the answer
    } else if (S.cardsAutoplay !== false && c.media.audio) playAudio($('rMain'), c);
    // Fetch the next pictures and audio while this one is read.
    for (const x of R.pending.slice(0, 2)) media(x.id);
  }
  // ---------------------------------------------------------------- native speakers
  // With the answer, a button beside the word plays real people saying it, when Wiktionary has
  // recordings (fetched while the front is up); each press (or W) the next speaker.
  function natLoad(c) {
    R.nat = null;
    if (!c.word || c.word.length > 60) return;
    SL.send('lookup.audio', { word: c.word, lang: c.lang })
      .then((list) => {
        if (R.cur !== c || !Array.isArray(list) || !list.length) return;
        R.nat = { list, i: -1, busy: false };
        if (R.revealed) natShow();
      })
      .catch(() => {});
  }
  function natShow() {
    const aw = $('rMain').querySelector('.ans .aw');
    if (!R.nat || !aw || aw.querySelector('.natbtn')) return;
    const n = R.nat.list.length;
    aw.insertAdjacentHTML(
      'beforeend',
      `<button class="natbtn" data-act="native" title="Hear a native speaker say it (W)${n > 1 ? ` · ${n} recordings, each press plays the next` : ''} · from Wiktionary" aria-label="Hear a native speaker say it"><svg class="icon"><use href="#i-voice"/></svg></button><span class="natwho" aria-live="polite"></span>`
    );
  }
  async function playNat() {
    const nat = R.nat;
    const c = R.cur;
    if (!nat || nat.busy || !R.revealed) return;
    nat.i = (nat.i + 1) % nat.list.length;
    const r = nat.list[nat.i];
    const who = $('rMain').querySelector('.natwho');
    if (who) who.textContent = [r.accent, nat.list.length > 1 ? `${nat.i + 1}/${nat.list.length}` : ''].filter(Boolean).join(' · ');
    stopAudio();
    nat.busy = true;
    try {
      await SL.send('audio.native', { file: r.file });
    } catch {
      if (R.cur === c) toast('That recording didn’t load. Try the next one, or play the line.');
    } finally {
      nat.busy = false;
    }
  }
  function reveal() {
    if (!R.cur || R.revealed) return;
    R.revealed = true;
    const c = R.cur;
    const ans = $('rMain').querySelector('.ans');
    if (ans) ans.hidden = false;
    if (R.mode === 'listen' || R.mode === 'say') {
      // The line's text comes with the answer; play it again from the row under it.
      const face = $('rMain').querySelector('.face');
      face.querySelector('.sent').hidden = false;
      const lb = face.querySelector('.listen');
      if (lb) lb.hidden = true;
      const row = face.querySelector('.f-row');
      if (row) row.insertAdjacentHTML('afterbegin', PLAY_AGAIN);
      else face.querySelector('.sent').insertAdjacentHTML('afterend', `<div class="f-row">${PLAY_AGAIN}</div>`);
      // Say it: now hear how it is said.
      if (R.mode === 'say') sayLine($('rMain'), c);
    }
    // Fill the gap: the word goes in, marked right or wrong, with what was typed; then the line plays.
    let suggest = 3;
    if (R.mode === 'gap') {
      const face = $('rMain').querySelector('.face');
      const box = $('gapIn');
      const gap = gapAt(c);
      const typed = box ? box.value : '';
      const res = SL.srs.check(typed, gap ? gap.w : c.word);
      suggest = res === 'right' ? 3 : res === 'blank' || res === 'wrong' ? 1 : 2;
      R.gap = res;
      if (box) box.outerHTML = `<mark class="gap-${res}">${esc(gap ? gap.w : c.word)}</mark>`;
      const say = { right: 'Right', accent: 'Right, but mind the accents. You wrote', close: 'Almost. You wrote', wrong: 'You wrote', blank: 'No answer typed' }[res];
      const hint = face.querySelector('.prompt .phint');
      if (hint) {
        hint.className = 'phint res ' + res;
        hint.innerHTML = esc(say) + (res !== 'right' && res !== 'blank' ? ` <s lang="${esc(c.lang)}">${esc(typed.trim())}</s>` : '');
      }
      (face.querySelector('.prompt') || face.querySelector('.sent')).insertAdjacentHTML('afterend', `<div class="f-row">${PLAY_AGAIN}</div>`);
      const row2 = face.querySelectorAll('.f-row');
      if (row2.length > 1) {
        row2[0].append(...row2[1].children);
        row2[1].remove();
      }
      sayLine($('rMain'), c);
    }
    natShow();
    R.suggest = suggest;
    const p = SL.srs.preview(c.srs, Date.now(), { retain: S.cardsRetain, id: c.id });
    const b = (g, label, cls) => `<button class="btn ${cls || ''}" data-g="${g}">${label}<small>${esc(SL.srs.fmt(p[g]))}</small></button>`;
    $('rFoot').innerHTML = b(1, 'Again', 'g1') + b(2, 'Hard') + b(3, 'Good') + b(4, 'Easy', 'g4');
    const sug = $('rFoot').querySelector(`[data-g="${suggest}"]`);
    sug.classList.add('primary');
    sug.focus({ preventScroll: true });
    if (ans) ans.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }
  async function grade(g) {
    const c = R.cur;
    if (!c || !R.revealed) return;
    R.revealed = false;
    for (const x of $('rFoot').querySelectorAll('button')) x.disabled = true;
    try {
      const res = await SL.send('cards.grade', { id: c.id, grade: g });
      const n = res.card;
      byId.set(n.id, n);
      R.undo.push({ id: c.id, prev: res.prev, kind: R.kind, known: res.known, g });
      if (R.undo.length > 30) R.undo.shift();
      R.stats[g]++;
      R.done++;
      if (res.known) toast(`“${res.known.word}” is Known now: you remember it three weeks out`);
      if (res.leech) {
        // Forgotten again and again: paused, with a way to make it easier to remember.
        toast(`You’ve forgotten “${n.word || n.sentence}” ${n.srs.lapses} times, so it’s paused. A note, a picture or a simpler line can make it stick.`, {
          label: 'Edit',
          run: () => openEditor(n, (m) => byId.set(m.id, m)),
        });
      } else if ((n.srs.state === 'learning' || n.srs.state === 'relearning') && n.srs.due < SL.srs.dayEnd()) R.learn.push({ id: n.id, due: n.srs.due });
      nextCard();
    } catch (e) {
      toast(e.message || String(e));
      // Removed meanwhile (on another device, or in another tab): go on with the next one.
      if (!(await SL.send('cards.get', { id: c.id }).catch(() => null))) return nextCard();
      R.revealed = true;
      for (const x of $('rFoot').querySelectorAll('button')) x.disabled = false;
    }
  }
  /** Pause the card on screen (P): it stops coming up until resumed from the list; Z puts it back. */
  async function pauseCur() {
    const c = R.cur;
    if (!c) return;
    $('rPause').disabled = true;
    try {
      await SL.send('cards.update', { id: c.id, patch: { suspended: true } });
      R.undo.push({ id: c.id, prev: { srs: c.srs, intro: c.intro, suspended: !!c.suspended }, kind: R.kind, paused: true });
      if (R.undo.length > 30) R.undo.shift();
      R.learn = R.learn.filter((x) => x.id !== c.id);
      toast('Card paused. Find it under Paused to resume it.', { label: 'Undo', run: undo });
      nextCard();
    } catch (e) {
      $('rPause').disabled = false;
      toast(e.message || String(e));
    }
  }
  async function undo() {
    const u = R.undo.pop();
    if (!u) return;
    try {
      await SL.send('cards.update', { id: u.id, patch: { srs: u.prev.srs, intro: u.prev.intro, suspended: !!u.prev.suspended }, undone: u.g });
      // the word it marked Known goes back to what it was
      if (u.known) await SL.send('words.restore', { lang: u.known.lang, word: u.known.word, status: u.known.was, time: u.known.time, undoKnown: true }).catch(() => {});
      R.learn = R.learn.filter((x) => x.id !== u.id);
      // The card on screen goes back where it was.
      if (R.cur && R.cur.id !== u.id) {
        if (R.kind === 'learn') R.learn.push({ id: R.cur.id, due: R.cur.srs.due });
        else R.pending.unshift({ id: R.cur.id, kind: R.kind });
      }
      R.forced = { id: u.id, kind: u.kind };
      if (u.g) {
        R.done = Math.max(0, R.done - 1);
        R.stats[u.g] = Math.max(0, (R.stats[u.g] || 0) - 1);
      }
      nextCard();
    } catch (e) {
      toast(e.message || String(e));
    }
  }
  function renderDone() {
    R.cur = null;
    R.kind = '';
    renderCounts();
    $('rProg').style.width = '100%';
    $('rUndo').disabled = !R.undo.length;
    $('rEdit').disabled = true;
    $('rPause').disabled = true;
    const later = R.learn.slice().sort((a, b) => a.due - b.due)[0];
    const total = R.stats[1] + R.stats[2] + R.stats[3] + R.stats[4];
    $('rMain').innerHTML = `<div class="done">
      <h2>${later ? 'Done for now' : 'All done for today'}</h2>
      <p class="muted">${total ? `You answered ${plural(total, 'card', 'cards')}.` : ''} ${later ? `${plural(R.learn.length, 'card comes', 'cards come')} back in <span id="rWait">${esc(SL.srs.fmt(later.due - Date.now()))}</span>.` : 'Come back tomorrow for the next ones.'}</p>
      ${total ? `<div class="sum"><div><b class="num g1">${nf(R.stats[1])}</b><span>Again</span></div><div><b class="num">${nf(R.stats[2])}</b><span>Hard</span></div><div><b class="num">${nf(R.stats[3])}</b><span>Good</span></div><div><b class="num g4">${nf(R.stats[4])}</b><span>Easy</span></div></div>` : ''}
    </div>`;
    $('rFoot').innerHTML = `<button class="btn" id="rDone">Close</button>${later ? '<button class="btn primary" id="rGo" disabled>Continue</button>' : ''}`;
    $('rDone').onclick = stopStudy;
    $('rDone').focus({ preventScroll: true });
    if (later) {
      const go = $('rGo');
      go.onclick = nextCard;
      R.timer = setInterval(() => {
        const l = R.learn.slice().sort((a, b) => a.due - b.due)[0];
        if (!l || !R.open) return clearInterval(R.timer);
        const w = $('rWait');
        if (w) w.textContent = SL.srs.fmt(Math.max(0, l.due - Date.now()));
        if (l.due <= Date.now() + 1000) {
          go.disabled = false;
          go.focus({ preventScroll: true });
        }
      }, 5000);
    }
  }
  $('study').onclick = startStudy;
  $('rClose').onclick = stopStudy;
  $('rUndo').onclick = undo;
  $('rPause').onclick = pauseCur;
  $('rEdit').onclick = () =>
    R.cur &&
    openEditor(R.cur, (n) => {
      R.cur = n;
      const was = R.revealed;
      $('rMain').innerHTML = faceHTML(n, was, R.mode);
      fillFace($('rMain'), n);
      // Back where it was: the native speaker with the answer, the box to type in before it.
      if (was) natShow();
      else if (R.mode === 'gap' && $('gapIn')) $('gapIn').focus({ preventScroll: true });
      else if ($('rShow')) $('rShow').focus({ preventScroll: true });
    });
  $('rFoot').addEventListener('click', (e) => {
    const b = e.target.closest('[data-g]');
    if (b) grade(+b.dataset.g);
  });
  $('rMain').addEventListener('click', (e) => {
    if (R.cur && faceAction(e, R.cur)) return;
    // A tap on the card shows the answer (phones).
    if (R.cur && !R.revealed && !e.target.closest('a,button,iframe')) reveal();
  });

  // ---------------------------------------------------------------- keys
  document.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    const typing = e.target.closest && e.target.closest('input,textarea,select');
    if (!$('editor').hidden) {
      if (e.key === 'Escape') closeEditor();
      return;
    }
    if (!$('viewer').hidden) {
      if (e.key === 'Escape') closeViewer();
      else if (!typing && (e.key === 'r' || e.key === 'R') && viewing) playAudio($('vBody'), viewing);
      else if (!typing && (e.key === 'v' || e.key === 'V') && viewing) playClip($('vBody'), viewing);
      return;
    }
    if (L.on && !R.open && !typing) {
      if (e.key === 'Escape') return listenStop(false);
      if (e.key === ' ') {
        e.preventDefault();
        return listenPause();
      }
      if (e.key === 'ArrowRight') return listenNext();
    }
    if (R.open) {
      if (typing) {
        // Fill the gap: Enter checks the word (not while an input method is composing), Esc stops.
        if (e.target.id === 'gapIn' && e.key === 'Enter' && !e.isComposing) {
          e.preventDefault();
          reveal();
        } else if (e.target.id === 'gapIn' && e.key === 'Escape') stopStudy();
        return;
      }
      if (e.key === 'Escape') return stopStudy();
      if (e.key === 'z' || e.key === 'Z') return undo();
      if (!R.cur) return;
      if (e.key === 'r' || e.key === 'R') return R.mode !== 'read' ? sayLine($('rMain'), R.cur) : playAudio($('rMain'), R.cur);
      if (e.key === 'v' || e.key === 'V') return playClip($('rMain'), R.cur);
      if (e.key === 'p' || e.key === 'P') return pauseCur();
      if ((e.key === 'w' || e.key === 'W') && R.nat && R.revealed) return playNat();
      if (e.key === 'e' || e.key === 'E') {
        e.preventDefault();
        return $('rEdit').click();
      }
      if (e.key === ' ' || e.key === 'Enter') {
        e.preventDefault();
        // A grade button moved to with Tab is the answer taken; otherwise the suggested one.
        const gb = e.target.closest && e.target.closest('#rFoot [data-g]');
        if (!R.revealed) reveal();
        else grade(gb ? +gb.dataset.g : R.suggest || 3);
        return;
      }
      if (R.revealed && /^[1-4]$/.test(e.key)) grade(+e.key);
      return;
    }
    if (!typing && e.key === '/') {
      e.preventDefault();
      $('q').focus();
    }
  });

  // ---------------------------------------------------------------- live updates
  let lt = 0;
  function soon() {
    if (R.open) return; // studying: the session keeps its own list
    clearTimeout(lt);
    lt = setTimeout(load, 400);
  }
  api.runtime.onMessage.addListener((m) => {
    if (m && m.type === 'cards.changed') {
      for (const id of m.ids || []) mediaCache.delete(id);
      if (!m.ids) mediaCache.clear();
      soon();
    }
  });
  window.addEventListener('sl:langchange', (e) => {
    S = e.detail || S;
    shown = 120;
    load();
  });
  SL.onSettings((next) => {
    const changed = SL.normLang(next.targetLang) !== lang() || next.cardsNewPerDay !== S.cardsNewPerDay;
    S = next;
    if (changed) soon();
  });
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) soon();
  });

  await load();
  const h = location.hash;
  if (h === '#study' || h === '#review') startStudy();
  else if (h.startsWith('#card=')) openViewer(decodeURIComponent(h.slice(6)));
})();
