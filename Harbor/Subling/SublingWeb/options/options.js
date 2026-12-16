/* Subling — settings page. */
(async function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => [...root.querySelectorAll(sel)];
  let S = await SL.getSettings();
  const isMac = /mac/i.test((navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || '');
  const shortName = SL.LangSheet.shortName;

  function toast(text) {
    const t = $('#toast');
    t.textContent = text;
    t.classList.add('show');
    clearTimeout(toast.t);
    toast.t = setTimeout(() => t.classList.remove('show'), 2600);
  }

  // ---------------------------------------------------------------- navigation
  const ALIAS = { subtitles: 'video', made: 'video' }; // older links, and a part of a page
  function show(page) {
    // #set=<setting>/<section>, from Search everything: the page it is on, with its row marked.
    const want = /^set=([^/]*)\/?(.*)$/.exec(page);
    let row = null;
    if (want) {
      const k = decodeURIComponent(want[1]);
      const el = $$('[data-k],[data-cm],[data-keyname]').find((x) => x.dataset.k === k || 'customMode.' + x.dataset.cm === k);
      const on = el && el.closest('.page');
      page = on ? on.id : want[2];
      setTimeout(() => {
        const b = el || $(`[data-key="${CSS.escape(k)}"]`);
        row = b && b.closest('.f,.krow,label,.row');
        if (!row || row.closest('[hidden]')) return;
        row.scrollIntoView({ block: 'center' });
        row.classList.add('sx-flash');
        setTimeout(() => row.classList.remove('sx-flash'), 1800);
        const c = b.matches('input,select,button') ? b : b.querySelector('input,select,button');
        if (c) c.focus({ preventScroll: true });
      }, 80);
    }
    const part = page === 'made' ? document.getElementById(page) : null;
    page = ALIAS[page] || page;
    if (!document.getElementById(page) || !document.getElementById(page).classList.contains('page')) page = S.onboarded ? 'languages' : 'welcome';
    $$('.page').forEach((p) => p.classList.toggle('on', p.id === page));
    $$('[data-nav]').forEach((a) => {
      const on = a.dataset.nav === page;
      a.classList.toggle('on', on);
      if (on) a.setAttribute('aria-current', 'page');
      else a.removeAttribute('aria-current');
      // On a narrow window the sections are one row: keep the open one in sight.
      const side = a.parentElement;
      if (on && side.scrollWidth > side.clientWidth) side.scrollLeft = a.offsetLeft - (side.clientWidth - a.offsetWidth) / 2;
    });
    if (page === 'words') renderLangStats();
    if (page === 'languages' || page === 'welcome') renderLearn();
    if (page === 'anki') {
      refreshAnki();
      // After this script has finished setting up (show() first runs before the preview code below).
      setTimeout(() => {
        renderLangDecks();
        renderPreview();
      });
    }
    window.scrollTo(0, 0);
    if (part) setTimeout(() => part.scrollIntoView({ block: 'center' }), 50);
  }
  // Subtitles made from the sound: only where Chrome's offscreen page can listen (offscreen/ears.js).
  if (api.offscreen) {
    $('#made').hidden = false;
    const up = SL.madeSetup($('#madeSetup'));
    const pack = SL.packSetup($('#packSetup'));
    up(S.targetLang);
    pack(S);
    api.storage.onChanged.addListener((c) => c.settings && SL.getSettings().then((s) => (up(s.targetLang), pack(s))));
  }
  window.addEventListener('hashchange', () => show(location.hash.slice(1)));

  $('#ver').textContent = 'v' + api.runtime.getManifest().version;
  const isFirefox = /firefox/i.test(navigator.userAgent);
  if (isFirefox) $('#shortcutsUrl').textContent = 'about:addons → ⚙ → Manage Extension Shortcuts';

  // ---------------------------------------------------------------- languages (the learning language only through the sheet)
  const langOpts = SL.LANGS.slice()
    .sort((a, b) => a.name.localeCompare(b.name))
    .map((l) => `<option value="${SL.esc(l.code)}">${SL.esc(l.name)}${l.native !== l.name ? ' — ' + SL.esc(l.native) : ''}</option>`)
    .join('');
  $$('select[data-langs]').forEach((s) => (s.innerHTML = langOpts));
  $('#wLang').innerHTML = langOpts;

  let wc = {}; // saved words per language
  async function renderLearn() {
    wc = await SL.LangSheet.counts();
    const t = SL.langInfo(S.targetLang);
    const c = wc[t.code] || { known: 0, learning: 0, total: 0 };
    $$('[data-learn-flag]').forEach((el) => (el.innerHTML = SL.flagHTML(t.code)));
    $$('[data-learn-name]').forEach((el) => (el.textContent = t.name));
    $$('[data-learn-sub]').forEach(
      (el) =>
        (el.textContent = c.total
          ? `${t.native !== t.name ? t.native + ' · ' : ''}${c.known.toLocaleString()} known · ${c.learning.toLocaleString()} learning`
          : t.native !== t.name
            ? t.native
            : 'No saved words yet')
    );
    $$('[data-act="find-videos"]').forEach((b) => (b.textContent = `Find ${shortName(t.code)} videos`));
    // Every language with words, the one being learned first.
    const cur = t.code;
    const langs = [cur].concat(Object.keys(wc).filter((l) => l !== cur).sort((a, b) => wc[b].total - wc[a].total));
    $('#myLangs').innerHTML = langs
      .map((l) => {
        const n = wc[l] || { known: 0, learning: 0, ignored: 0, total: 0 };
        const pct = (x) => (n.total ? (100 * x) / n.total : 0).toFixed(2);
        return `<div class="ml">${SL.flagHTML(l)}<span class="nm">${SL.esc(SL.langName(l))}<span class="small muted num">${
          n.total ? `${n.total.toLocaleString()} words · ${n.known.toLocaleString()} known` : 'No words yet'
        }</span></span>${l === cur ? '<span class="now">Learning now</span>' : ''}<span class="bar" title="${n.known} known · ${n.learning} learning · ${n.ignored} ignored"><i class="k" style="width:${pct(n.known)}%"></i><i class="l" style="width:${pct(
          n.learning
        )}%"></i><i class="g" style="width:${pct(n.ignored)}%"></i></span></div>`;
      })
      .join('');
  }
  document.addEventListener('click', (e) => {
    const b = e.target.closest('[data-act="lang-sheet"]');
    if (!b) return;
    SL.LangSheet.open({
      onChange: (next) => {
        S = Object.assign(next, pending);
        fill();
        renderLearn();
        toast(`Now learning ${SL.langName(S.targetLang)}`);
      },
    });
  });
  $$('[data-act="find-videos"]').forEach((b) =>
    b.addEventListener('click', () => {
      const info = SL.langInfo(S.targetLang);
      api.tabs.create({ url: `https://www.youtube.com/results?search_query=${encodeURIComponent(info.native || info.name)}&sp=EgIoAQ%3D%3D` });
    })
  );

  // ---------------------------------------------------------------- play modes
  $('#modes').innerHTML = SL.PLAY_MODES.map(
    ([v, name, about]) => `<button class="mode" role="radio" data-mode="${SL.esc(v)}"><b>${SL.esc(name)}</b><span>${SL.esc(about)}</span></button>`
  ).join('');
  $('#modes').addEventListener('click', (e) => {
    const b = e.target.closest('[data-mode]');
    if (b) save({ playMode: b.dataset.mode });
  });
  // A radio group: one Tab stop (the mode chosen, see sync), and the arrow keys pick the next one.
  $('#modes').addEventListener('keydown', (e) => {
    const b = e.target.closest('[data-mode]');
    if (!b || e.altKey || e.ctrlKey || e.metaKey) return;
    const all = [...document.querySelectorAll('#modes [data-mode]')];
    const i = all.indexOf(b);
    const rtl = getComputedStyle(b).direction === 'rtl';
    const step = { ArrowDown: 1, ArrowUp: -1, ArrowRight: rtl ? -1 : 1, ArrowLeft: rtl ? 1 : -1 }[e.key];
    const next = e.key === 'Home' ? all[0] : e.key === 'End' ? all[all.length - 1] : step ? all[(i + step + all.length) % all.length] : null;
    if (!next) return;
    e.preventDefault();
    all.forEach((x) => (x.tabIndex = x === next ? 0 : -1));
    next.focus();
    save({ playMode: next.dataset.mode });
  });

  // ---------------------------------------------------------------- translation fallback chain (mirrors bg/translate.js chainFor)
  const PROVIDERS = {
    google: ['Google Translate', 'free · three servers tried in turn'],
    deepl: ['DeepL', 'your key'],
    libre: ['LibreTranslate', 'your server'],
    mymemory: ['MyMemory', 'free, slower'],
  };
  function renderChain() {
    const p = S.translator;
    const order =
      p === 'deepl' ? ['deepl', 'google', 'libre', 'mymemory'] : p === 'libre' ? ['libre', 'google', 'deepl', 'mymemory'] : p === 'mymemory' ? ['mymemory', 'google', 'deepl', 'libre'] : ['google', 'deepl', 'libre', 'mymemory'];
    const ok = { google: true, mymemory: true, deepl: !!String(S.deeplKey || '').trim(), libre: !!String(S.libreUrl || '').trim() };
    $('#chain').innerHTML = order
      .map((k) => `<li class="${ok[k] ? '' : 'skip'}"><b>${PROVIDERS[k][0]}</b><span class="small">${ok[k] ? PROVIDERS[k][1] : k === 'deepl' ? 'no key — skipped' : 'no address — skipped'}</span></li>`)
      .join('');
  }

  // ---------------------------------------------------------------- subtitle preview
  function renderSubPreview() {
    const pv = $('#subPreview');
    if (!pv) return;
    const inner = $('.subpv-in', pv);
    inner.style.background = S.subShade ? `rgba(0,0,0,${S.subShadeOpacity})` : 'none';
    inner.style.textShadow = S.subShade ? 'none' : '0 1px 3px rgba(0,0,0,.9)';
    $('.l1', pv).style.fontSize = Math.round(18 * Math.min(1.6, S.subtitleScale)) + 'px';
    $('.l2', pv).style.fontSize = Math.round(14 * Math.min(1.6, S.subtitleScale) * S.secondaryScale) + 'px';
    $('.l1', pv).hidden = !!S.hideTarget;
    $('.l2', pv).hidden = !!S.hideSecondary || S.translationMode === 'hide';
    $('.l2', pv).style.filter = S.translationMode === 'blur' ? 'blur(5px)' : '';
    const deco = (el, color) => {
      el.style.textDecoration = '';
      el.style.color = '';
      el.style.background = '';
      if (!S.colorWords) return;
      if (S.highlightStyle === 'text') el.style.color = color;
      else if (S.highlightStyle === 'background') el.style.background = color + '55';
      else el.style.textDecoration = `underline 2px ${color}`;
    };
    deco($('.w-new', pv), S.colorNew);
    deco($('.w-learning', pv), S.colorLearning);
  }

  // Custom play mode: one object, the same defaults as the in-video panel (player.js CUSTOM_DEFAULT).
  const CUSTOM_DEFAULT = { pauseBefore: false, beforeShow: 'target', pauseAfter: true, hidePlaying: false, showOnPause: false, onlyI1: false };
  const customMode = () => Object.assign({}, CUSTOM_DEFAULT, S.customMode || {});
  $$('[data-cm]').forEach((el) =>
    el.addEventListener('change', () => save({ customMode: Object.assign(customMode(), { [el.dataset.cm]: el.type === 'checkbox' ? el.checked : el.value }) }))
  );
  // Audio padding before / after the line (null = the older single ankiAudioPad).
  $$('[data-pad]').forEach((el) =>
    el.addEventListener('change', () => {
      let n = parseFloat(el.value);
      if (!isFinite(n)) n = S.ankiAudioPad || 0;
      save({ [el.dataset.pad]: Math.max(0, Math.min(3, n)) });
    })
  );

  // ---------------------------------------------------------------- generic bindings
  const FMT = {
    pct: (v) => Math.round(v * 100) + '%',
    'int%': (v) => Math.round(v) + '%',
  };
  function fill() {
    $$('[data-k]').forEach((el) => {
      // Don't yank a slider or colour picker out from under the user's pointer.
      if ((el.type === 'range' || el.type === 'color') && el === document.activeElement) return;
      const v = S[el.dataset.k];
      if (el.classList.contains('seg')) {
        $$('button', el).forEach((b) => {
          b.classList.toggle('on', b.dataset.v === String(v));
          b.setAttribute('aria-pressed', String(b.dataset.v === String(v)));
        });
      } else if (el.type === 'checkbox') el.checked = !!v;
      else if (el !== document.activeElement || el.tagName === 'SELECT') el.value = v == null ? '' : v;
    });
    $$('output[data-out]').forEach((o) => {
      const v = S[o.dataset.out];
      o.textContent = (FMT[o.dataset.fmt] || String)(v);
    });
    $$('[data-show]').forEach((el) => {
      const [k, v] = el.dataset.show.split('=');
      el.hidden = String(S[k]) !== v;
    });
    $$('#modes .mode').forEach((b) => {
      const on = b.dataset.mode === (S.playMode || 'default');
      b.classList.toggle('on', on);
      b.setAttribute('aria-checked', String(on));
      b.tabIndex = on ? 0 : -1;
    });
    $('#customBox').classList.toggle('on', S.playMode === 'custom');
    const cm = customMode();
    $$('[data-cm]').forEach((el) => (el.type === 'checkbox' ? (el.checked = !!cm[el.dataset.cm]) : (el.value = cm[el.dataset.cm])));
    $$('[data-cm-show]').forEach((el) => (el.hidden = !cm[el.dataset.cmShow]));
    $$('[data-pad]').forEach((el) => {
      if (el === document.activeElement) return;
      const v = S[el.dataset.pad];
      el.value = v != null ? v : S.ankiAudioPad;
    });
    $$('[data-keyname]').forEach((k) => (k.innerHTML = capsHTML(S[k.dataset.keyname]) || '—'));
    renderChain();
    renderSubPreview();
    renderDisabledSites();
    renderWelcomeKeys();
    renderKeys();
    fillLangDecks();
  }

  // ---------------------------------------------------------------- browser shortcuts (manifest commands)
  async function renderCommands() {
    const box = $('#cmdTable');
    if (!box) return;
    let cmds = [];
    try {
      cmds = (await api.commands.getAll()).filter((c) => c.name && !c.name.startsWith('_'));
    } catch {}
    const mac = /mac/i.test((navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || '');
    const caps = (sc) => (mac && !/\+/.test(sc) ? [...sc] : sc.split('+')).map((k) => `<kbd>${SL.esc(k)}</kbd>`).join(mac ? '' : ' + ');
    box.innerHTML = cmds.length
      ? cmds.map((c) => `<tr><td>${c.shortcut ? caps(c.shortcut) : '<span class="none small">Not set</span>'}</td><td>${SL.esc(c.description || c.name)}</td></tr>`).join('')
      : '<tr><td class="small muted">Shortcuts can be set in the browser\'s extension settings.</td></tr>';
  }
  renderCommands();
  window.addEventListener('focus', renderCommands);
  $('#cmdOpen').onclick = () => {
    if (isFirefox) return toast('Open about:addons → ⚙ → Manage Extension Shortcuts');
    api.tabs.create({ url: 'chrome://extensions/shortcuts' }).catch(() => toast('Open chrome://extensions/shortcuts'));
  };

  // ---------------------------------------------------------------- decks per language
  let deckLangs = [];
  async function renderLangDecks() {
    const local = await api.storage.local.get(null).catch(() => ({}));
    const counts = {};
    for (const [k, v] of Object.entries(local)) {
      if (k.startsWith('w:') && v && typeof v === 'object') counts[k.slice(2)] = Object.keys(v).length;
    }
    const langs = new Set([SL.normLang(S.targetLang)]);
    Object.keys(counts).forEach((l) => counts[l] && langs.add(l));
    Object.keys(S.ankiDeckByLang || {}).forEach((l) => langs.add(l));
    deckLangs = [...langs].filter(Boolean).sort((a, b) => (a === SL.normLang(S.targetLang) ? -1 : b === SL.normLang(S.targetLang) ? 1 : SL.langName(a).localeCompare(SL.langName(b))));
    $('#langDecks').innerHTML = deckLangs
      .map(
        (l) => `<label class="f lang-deck"><span class="lname">${SL.flagHTML(l)}${SL.esc(SL.langName(l))}${
          counts[l] ? ` <span class="small muted">${counts[l].toLocaleString()} word${counts[l] === 1 ? '' : 's'}</span>` : ''
        }${l === SL.normLang(S.targetLang) ? ' <span class="small muted">· learning now</span>' : ''}</span><input type="text" list="deckList" class="w280" autocomplete="off" data-lang-deck="${SL.esc(l)}"></label>`
      )
      .join('');
    $$('[data-lang-deck]').forEach((el) =>
      el.addEventListener('change', () => {
        const next = Object.assign({}, S.ankiDeckByLang || {});
        const v = el.value.trim();
        if (v) next[el.dataset.langDeck] = v;
        else delete next[el.dataset.langDeck];
        save({ ankiDeckByLang: next });
        toast(v ? `${SL.langName(el.dataset.langDeck)} cards go to “${v}”` : `${SL.langName(el.dataset.langDeck)} cards go to the default deck`);
      })
    );
    fillLangDecks();
  }
  function fillLangDecks() {
    $$('[data-lang-deck]').forEach((el) => {
      if (el === document.activeElement) return;
      el.value = (S.ankiDeckByLang || {})[el.dataset.langDeck] || '';
      el.placeholder = String(S.ankiDeck || '').trim() || 'Subling';
    });
  }

  // ---------------------------------------------------------------- card preview
  const pv = { card: 'Sentence', side: 'back', theme: 'light', width: 'desk' };
  const PV_IMG =
    'data:image/svg+xml,' +
    encodeURIComponent(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 360"><rect width="640" height="360" fill="#a9c1d3"/><circle cx="470" cy="110" r="38" fill="#f4e3b5"/><path d="M0 250 L130 170 L250 235 L380 150 L520 230 L640 185 L640 360 L0 360Z" fill="#6f8b78"/><path d="M0 300 L640 270 L640 360 L0 360Z" fill="#4d6656"/><rect x="0" y="0" width="640" height="360" fill="none" stroke="#00000010"/></svg>'
    );
  const SAMPLES = {
    ja: ['毎朝、駅前のパン屋で朝ごはんを食べる。', '食べる', 'たべる', 'I eat breakfast at the bakery by the station every morning.', ['verb', 'eat'], ['to eat', 'to live on (e.g. a salary)']],
    'zh-CN': ['我很喜欢在这家咖啡馆看书。', '喜欢', 'xǐhuan', 'I really like reading in this café.', ['verb', 'like, be fond of'], ['to like', 'to be fond of']],
    'zh-TW': ['我很喜歡在這家咖啡館看書。', '喜歡', 'xǐhuan', 'I really like reading in this café.', ['verb', 'like, be fond of'], ['to like', 'to be fond of']],
    ko: ['오늘은 친구랑 같이 영화를 보기로 했어요.', '친구', 'chingu', "Today I decided to watch a movie with a friend.", ['noun', 'friend'], ['friend', 'pal']],
    es: ['El perro se comió la comida de la cocina antes de que llegáramos.', 'perro', '', 'The dog ate the food from the kitchen before we arrived.', ['noun', 'dog, hound'], ['dog (animal)', '(colloquial) lazy person']],
    fr: ['On a pris le train de nuit pour arriver avant le lever du soleil.', 'lever', '', 'We took the night train to arrive before sunrise.', ['noun', 'rising, rise'], ['rising (of the sun)', 'getting up']],
    de: ['Wir haben uns am Bahnhof getroffen und sind zusammen gelaufen.', 'getroffen', '', 'We met at the station and walked together.', ['verb', 'met, hit'], ['past participle of treffen: to meet', 'to hit (a target)']],
    it: ['Abbiamo cenato in una piccola trattoria vicino al porto.', 'vicino', '', 'We had dinner at a small trattoria near the harbour.', ['adverb', 'near, nearby'], ['near, close to', 'neighbour (noun)']],
    pt: ['A gente ficou conversando até tarde na varanda.', 'varanda', '', 'We stayed talking until late on the balcony.', ['noun', 'balcony, porch'], ['balcony', 'veranda, porch']],
    ru: ['Мы долго гуляли по набережной после ужина.', 'гуляли', 'gulyali', 'We walked along the embankment for a long time after dinner.', ['verb', 'walked, strolled'], ['to walk, to stroll', 'to have fun']],
  };
  function sampleFields() {
    const l = SL.normLang(S.targetLang);
    const lang = SAMPLES[l] ? l : SAMPLES[l.split('-')[0]] ? l.split('-')[0] : 'es';
    const [sentence, word, reading, tr, [pos, terms], defs] = SAMPLES[lang];
    const i = sentence.indexOf(word);
    return {
      Sentence: SL.esc(sentence.slice(0, i)) + '<b>' + SL.esc(word) + '</b>' + SL.esc(sentence.slice(i + word.length)),
      SentenceTranslation: SL.esc(tr),
      Word: SL.esc(word),
      Reading: SL.esc(SL.anki.furiganaReading(word, reading, lang)),
      Definition: `<div><i>${SL.esc(pos)}</i> ${SL.esc(terms)}</div><ol>${defs.map((d) => `<li>${SL.esc(d)}</li>`).join('')}</ol>`,
      Image: S.ankiScreenshot ? `<img src="${PV_IMG}">` : '',
      SentenceAudio: S.ankiAudio ? '[sound:sentence.webm]' : '',
      WordAudio: S.ankiWordAudio ? '[sound:word.mp3]' : '',
      Source: `<a href="#">${SL.esc(SL.langName(lang))} video</a> · 4:12`,
      Notes: '',
      WordCard: '1',
    };
  }
  function renderPreview() {
    if (!SL.anki || !SL.anki.renderCard) return;
    const builtin = !S.ankiFieldMap || S.ankiModel === SL.anki.BUILTIN;
    $('#designNote').hidden = builtin;
    $('#designModel').textContent = S.ankiModel || '';
    const wordBtn = $('[data-pv="card"] [data-v="Word"]');
    wordBtn.disabled = !S.ankiWordCard;
    wordBtn.title = S.ankiWordCard ? '' : 'Turn on “Also make a word card” first';
    if (!S.ankiWordCard && pv.card === 'Word') pv.card = 'Sentence';
    $$('.seg[data-pv]').forEach((g) => $$('button', g).forEach((b) => b.classList.toggle('on', pv[g.dataset.pv] === b.dataset.v)));
    const c = SL.anki.renderCard(pv.card, sampleFields());
    const night = pv.theme === 'night';
    const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>body{margin:0}.replay-button{display:inline-flex}.replay-button svg{width:40px;height:40px}</style><style>${SL.anki.TEMPLATE.css}</style><style>/* the frame grows to fit, so vh would feed back */.sl-img img{max-height:${pv.width === 'phone' ? 260 : 340}px}.sl-ctx .sl-img img{max-height:${pv.width === 'phone' ? 200 : 240}px}</style></head><body class="card card1${night ? ' nightMode' : ''}"><div id="qa">${c[pv.side]}</div></body></html>`;
    const fr = $('#cardPreview');
    fr.srcdoc = html;
    $('.pv-stage').classList.toggle('phone', pv.width === 'phone');
    $('.pv-stage').classList.toggle('night', night);
    $('#pvNote').textContent =
      pv.card === 'Word'
        ? 'Word cards are made only while “Also make a word card” is on.'
        : 'Sample card. Audio plays on the back; the screenshot and audio follow your settings below.';
  }
  $('#cardPreview').addEventListener('load', () => {
    try {
      const d = $('#cardPreview').contentDocument;
      $('#cardPreview').style.height = Math.min(1400, Math.max(160, d.documentElement.scrollHeight)) + 'px';
    } catch {}
  });
  $$('.seg[data-pv]').forEach((g) =>
    $$('button', g).forEach((b) =>
      b.addEventListener('click', () => {
        pv[g.dataset.pv] = b.dataset.v;
        renderPreview();
      })
    )
  );

  async function save(patch) {
    S = Object.assign(await SL.setSettings(patch), pending);
    fill();
    if ($('#anki').classList.contains('on')) renderPreview();
  }

  // Sliders and colour pickers fire 'input' many times a second; storage.sync
  // allows ~120 writes a minute, so those are batched into one write.
  let pending = {};
  let pendingT = 0;
  function saveSoon(patch) {
    Object.assign(pending, patch);
    Object.assign(S, patch);
    fill();
    clearTimeout(pendingT);
    pendingT = setTimeout(saveNow, 300);
  }
  function saveNow() {
    clearTimeout(pendingT);
    const patch = pending;
    pending = {};
    if (Object.keys(patch).length) save(patch);
  }

  // Some switches write a second, older setting too, so every part of Subling agrees.
  const ALSO = {
    hoverLookup: (v) => ({ lookupTrigger: v ? 'hover' : 'click' }),
  };
  const withAlso = (k, v) => Object.assign({ [k]: v }, ALSO[k] ? ALSO[k](v) : {});

  $$('[data-k]').forEach((el) => {
    const k = el.dataset.k;
    if (el.classList.contains('seg')) {
      el.addEventListener('click', (e) => {
        const b = e.target.closest('button[data-v]');
        if (!b) return;
        const cur = S[k];
        const v = typeof cur === 'number' ? +b.dataset.v : b.dataset.v;
        if (k === 'theme') SL.applyPageTheme(v);
        if (k === 'accent') SL.applyPageAccent(v);
        save(withAlso(k, v));
      });
      return;
    }
    const live = el.type === 'range' || el.type === 'color';
    const read = () => {
      if (el.type === 'checkbox') return el.checked;
      if (el.type === 'number' || el.type === 'range') {
        let n = parseFloat(el.value);
        if (!isFinite(n)) n = SL.DEFAULTS[k] || 0;
        if (el.min !== '') n = Math.max(+el.min, n);
        if (el.max !== '') n = Math.min(+el.max, n);
        return n;
      }
      return el.value;
    };
    if (live) el.addEventListener('input', () => saveSoon({ [k]: read() }));
    el.addEventListener('change', () => {
      // The learning language changes only through the flag sheet, so "I speak" can't take its place.
      if (k === 'nativeLang' && SL.normLang(read()) === SL.normLang(S.targetLang)) {
        el.value = S.nativeLang;
        return toast(`You're learning ${SL.langName(S.targetLang)}. To change that, use the flag.`);
      }
      if (!live) return save(withAlso(k, read()));
      Object.assign(pending, { [k]: read() });
      saveNow();
    });
  });

  // ---------------------------------------------------------------- welcome
  function renderWelcomeKeys() {
    const c = (k) => capsHTML(S[k]) || '<span class="muted">off</span>';
    $('#welcomeKeys').innerHTML = [
      '<li><b>Click a word</b> for its meaning, examples and pronunciation.</li>',
      `<li>${c('keyPrev')} previous line · ${c('keyReplay')} replay · ${c('keyNext')} next line</li>`,
      `<li>${c('keyAddLine')} makes a card · ${c('keyBookmark')} bookmarks the line</li>`,
      `<li>${capsHTML('1')}–${capsHTML('4')} set a word to New, Learning, Known or Ignored</li>`,
      `<li>On any web page, hold ${capsHTML(S.pageLookupKey === 'Alt' ? 'Alt' : S.pageLookupKey === 'Control' ? 'Ctrl' : 'Shift')} and point at a word.</li>`,
    ].join('');
  }
  $$('[data-act="done-welcome"]').forEach((b) =>
    b.addEventListener('click', async () => {
      await save({ onboarded: true });
      location.hash = 'video';
    })
  );

  // ---------------------------------------------------------------- shortcuts
  // Spec strings: "a", "Shift+K", "Alt+ArrowRight" (modifiers Ctrl, Alt, Shift, Meta in that order).
  const MODS = ['Ctrl', 'Alt', 'Shift', 'Meta'];
  const FIXED = ['1', '2', '3', '4', 'u', 't', 'k', 'i'];
  const NAMES = { ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓', ' ': 'Space', Escape: 'Esc' };
  const MAC = { Ctrl: '⌃', Alt: '⌥', Shift: '⇧', Meta: '⌘' };
  const parts = (spec) => String(spec || '').split('+').filter(Boolean);
  const normSpec = (spec) => {
    const p = parts(spec);
    if (!p.length) return '';
    const key = p.pop();
    const mods = MODS.filter((m) => p.some((x) => x.toLowerCase() === m.toLowerCase() || (m === 'Ctrl' && /^control$/i.test(x))));
    return mods.concat(key.length === 1 ? key.toLowerCase() : key).join('+').toLowerCase();
  };
  function capsHTML(spec) {
    const p = parts(spec);
    if (!p.length) return '';
    return p
      .map((x, i) => {
        const last = i === p.length - 1;
        const label = last ? NAMES[x] || (x.length === 1 ? x.toUpperCase() : x) : isMac ? MAC[x] || x : x;
        return `<kbd>${SL.esc(label)}</kbd>`;
      })
      .join('');
  }
  const specText = (spec) =>
    parts(spec)
      .map((x, i, a) => (i === a.length - 1 ? NAMES[x] || (x.length === 1 ? x.toUpperCase() : x) : isMac ? MAC[x] || x : x))
      .join(isMac ? '' : ' + ');
  function specFromEvent(e) {
    if (['Shift', 'Alt', 'Control', 'Meta', 'CapsLock', 'Fn', 'AltGraph', 'Dead', 'Unidentified', 'Process'].includes(e.key)) return null;
    let key;
    let m;
    if ((m = /^Key([A-Z])$/.exec(e.code || ''))) key = m[1];
    else if ((m = /^Digit(\d)$/.exec(e.code || ''))) key = m[1];
    else key = e.key === ' ' ? 'Space' : e.key;
    const mods = [];
    if (e.ctrlKey) mods.push('Ctrl');
    if (e.altKey) mods.push('Alt');
    // Shift is part of a punctuation key's character ("?" is Shift+/): keep it only for letters, digits and named keys.
    if (e.shiftKey && !(key.length === 1 && !/[a-z0-9]/i.test(key))) mods.push('Shift');
    if (e.metaKey) mods.push('Meta');
    if (key.length === 1) key = mods.length ? key.toUpperCase() : key.toLowerCase();
    return mods.concat(key).join('+');
  }

  // [setting, label, note]
  const KEY_GROUPS = [
    [
      'Video',
      [
        ['keyPrev', 'Previous line'],
        ['keyReplay', 'Replay the line'],
        ['keySlow', 'Replay the line slower'],
        ['keyLoop', 'Loop the line'],
        ['keyDictate', 'Dictation (type what you hear)'],
        ['keyShadow', 'Shadowing (say the line after it)'],
        ['keyNext', 'Next line'],
        ['keySeek', 'Forward 5 seconds', 'seek'],
        ['keyPlayMode', 'Next play mode'],
      ],
    ],
    [
      'Subtitles',
      [
        ['keySubs', 'Show or hide Subling subtitles'],
        ['keyTarget', 'Show or hide the learning-language line', 'target'],
        ['keyTranslation', 'Translation: show, blur, hide'],
        ['keyTranscript', 'Subtitle browser'],
        ['keyCopy', 'Copy the line'],
      ],
    ],
    [
      'Learning status',
      [
        ['#1', 'New', 'On the open card, or the word under the pointer', ['1', 'u']],
        ['#2', 'Learning', '', ['2', 't']],
        ['#3', 'Known', '', ['3', 'k']],
        ['#4', 'Ignored', '', ['4', 'i']],
        ['keyNextUnknown', 'Look up the next unknown word'],
        ['keyKnownLine', 'Mark the line’s new words Known'],
      ],
    ],
    [
      'Cards',
      [
        ['keyAddLine', 'Make a card in one key', 'From the line on screen and the word you looked up last'],
        ['keyCreator', 'Open the card editor'],
        ['keyBookmark', 'Bookmark the line', 'Saved lines are in Bookmarks'],
      ],
    ],
  ];
  const EDITABLE = KEY_GROUPS.flatMap(([, rows]) => rows.map((r) => r[0]).filter((k) => !k.startsWith('#')));
  const LABEL = Object.fromEntries(KEY_GROUPS.flatMap(([, rows]) => rows.map((r) => [r[0], r[1]])));

  /** Keys a setting also takes: Shift + the target key (translation line), Alt+← for seeking back. */
  function derived(k, spec) {
    if (!spec) return [];
    if (k === 'keyTarget' && !/\+/.test(spec)) return ['Shift+' + spec.toUpperCase()];
    if (k === 'keySeek' && /ArrowRight$/.test(spec)) return [spec.replace(/ArrowRight$/, 'ArrowLeft')];
    return [];
  }
  const DERIVED_LABEL = { keySeek: 'Back 5 seconds', keyTarget: 'Show or hide the translation line' };
  /** Who already uses `spec` (other than setting k): a label, or ''. */
  function conflict(k, spec) {
    const n = normSpec(spec);
    if (FIXED.includes(n)) return `${spec.toUpperCase()} sets a word's status`;
    if (S.arrowKeys && ['arrowleft', 'arrowright', 'arrowup', 'arrowdown'].includes(n)) return 'Arrow keys move between lines (turn that off under Video)';
    if (['escape', 'enter', 'tab', 'space'].includes(n)) return `${spec} is kept for the card and the player`;
    if (/(^|\+)meta\+/.test(n)) return isMac ? '⌘ combinations belong to the browser and macOS' : 'Windows-key combinations belong to the system';
    for (const o of EDITABLE) {
      if (o === k) continue;
      if (normSpec(S[o]) === n) return `Already used for “${LABEL[o]}”`;
      if (derived(o, S[o]).some((d) => normSpec(d) === n)) return `Already used for “${DERIVED_LABEL[o] || LABEL[o]}”`;
    }
    for (const d of derived(k, spec)) {
      for (const o of EDITABLE) if (o !== k && normSpec(S[o]) === normSpec(d)) return `${d} would clash with “${LABEL[o]}”`;
    }
    return '';
  }

  let listening = null; // { k, btn }
  function renderKeys() {
    const grid = $('#keyGrid');
    if (!grid || listening) return;
    grid.innerHTML = KEY_GROUPS.map(
      ([title, rows]) => `<div class="card kgroup"><h3 class="ch">${SL.esc(title)}</h3>${rows
        .map(([k, label, note, fixed]) => {
          if (fixed)
            return `<div class="krow"><span class="kl">${SL.esc(label)}${note ? `<span class="small">${SL.esc(note)}</span>` : ''}</span><span class="kbtn fixed" title="Fixed">${capsHTML(fixed[0])}<span class="muted small">or</span>${capsHTML(
              fixed[1]
            )}</span><span class="kreset" hidden></span></div>`;
          const spec = S[k] || '';
          let extra = note === 'seek' ? (derived(k, spec)[0] ? `${capsHTML(derived(k, spec)[0])} goes back 5 seconds` : '') : note === 'target' ? (derived(k, spec)[0] ? `${capsHTML(derived(k, spec)[0])}: the translation line` : '') : SL.esc(note || '');
          const clash = spec ? conflict(k, spec) : '';
          return `<div class="krow" data-krow="${k}"><span class="kl">${SL.esc(label)}${extra ? `<span class="small">${extra}</span>` : ''}${
            clash ? `<span class="warn">${SL.esc(clash)}</span>` : ''
          }</span><button class="kbtn" data-key="${k}" aria-label="${SL.esc(label)}: ${SL.esc(spec || 'off')}. Change">${spec ? capsHTML(spec) : '<span class="off">Off</span>'}</button><button class="kreset" data-kreset="${k}" title="Back to ${SL.esc(
            SL.DEFAULTS[k] || 'off'
          )}" aria-label="Reset" ${normSpec(spec) === normSpec(SL.DEFAULTS[k]) ? 'hidden' : ''}><svg class="icon"><use href="#i-reset"/></svg></button></div>`;
        })
        .join('')}</div>`
    ).join('');
  }
  function stopListening() {
    if (!listening) return;
    window.removeEventListener('keydown', onKeyCapture, true);
    listening = null;
    renderKeys();
  }
  function onKeyCapture(e) {
    if (!listening) return;
    e.preventDefault();
    e.stopPropagation();
    const { k } = listening;
    if (e.key === 'Escape') return stopListening();
    if ((e.key === 'Backspace' || e.key === 'Delete') && !e.ctrlKey && !e.altKey && !e.metaKey) {
      stopListening();
      save({ [k]: '' });
      return toast(`${LABEL[k]}: off`);
    }
    const spec = specFromEvent(e);
    if (!spec) return;
    const clash = conflict(k, spec);
    if (clash) {
      listening.btn.innerHTML = `<span>${SL.esc(clash)}</span>`;
      return;
    }
    stopListening();
    save({ [k]: spec });
    toast(`${LABEL[k]}: ${specText(spec)}`);
  }
  $('#keyGrid').addEventListener('click', (e) => {
    const r = e.target.closest('[data-kreset]');
    if (r) {
      const k = r.dataset.kreset;
      const def = SL.DEFAULTS[k] || '';
      const clash = def ? conflict(k, def) : '';
      if (clash) return toast(`Can't reset: ${clash}`);
      return save({ [k]: def });
    }
    const b = e.target.closest('[data-key]');
    if (!b) return;
    if (listening && listening.btn === b) return stopListening();
    stopListening();
    const btn = $(`[data-key="${b.dataset.key}"]`);
    listening = { k: b.dataset.key, btn };
    btn.classList.add('listen');
    btn.textContent = 'Press a key…';
    btn.focus();
    window.addEventListener('keydown', onKeyCapture, true);
  });
  document.addEventListener('mousedown', (e) => {
    if (listening && !e.target.closest('[data-key]')) stopListening();
  });
  $('#keysReset').onclick = () => {
    if (!confirm('Put every shortcut back to its default?')) return;
    stopListening();
    save(Object.fromEntries(EDITABLE.map((k) => [k, SL.DEFAULTS[k] || ''])));
    toast('Shortcuts reset');
  };

  // ---------------------------------------------------------------- translation test
  const TEST = { es: '¿Dónde está la biblioteca?', fr: 'Où est la bibliothèque ?', de: 'Wo ist die Bibliothek?', it: "Dov'è la biblioteca?", pt: 'Onde fica a biblioteca?', ja: '図書館はどこですか？', ko: '도서관이 어디예요?', 'zh-CN': '图书馆在哪里？', ru: 'Где библиотека?' };
  $('#trTest').value = TEST[SL.normLang(S.targetLang)] || TEST.es;
  $('#trTestBtn').onclick = async () => {
    $('#trTestOut').textContent = 'Translating…';
    try {
      const r = await SL.send('translate', { text: $('#trTest').value, sl: S.targetLang, tl: S.nativeLang, translit: true });
      $('#trTestOut').textContent = r.text + (r.translit ? `  ·  ${r.translit}` : '') + (r.via ? `  ·  ${PROVIDERS[r.via] ? PROVIDERS[r.via][0] : r.via}` : '') + (r.note ? ` — ${r.note}` : '');
    } catch (e) {
      $('#trTestOut').textContent = 'Error: ' + e.message;
    }
  };

  // ---------------------------------------------------------------- word list: per-language numbers
  const STATUS = { 1: 'Learning', 2: 'Known', 3: 'Ignored' };
  $('#wLang').value = SL.normLang(S.targetLang);
  async function wordsFor(lang) {
    const key = 'w:' + SL.normLang(lang);
    return (await api.storage.local.get(key))[key] || {};
  }
  async function renderLangStats() {
    wc = await SL.LangSheet.counts();
    const cur = SL.normLang(S.targetLang);
    const langs = [cur].concat(Object.keys(wc).filter((l) => l !== cur).sort((a, b) => wc[b].total - wc[a].total));
    $('#langStats').innerHTML = langs
      .map((l) => {
        const n = wc[l] || { known: 0, learning: 0, ignored: 0, total: 0 };
        return `<a class="card lstat" href="../library/library.html#words/${encodeURIComponent(l)}" title="Open ${SL.esc(SL.langName(l))} words">${SL.flagHTML(l)}<span class="grow"><span class="nm">${SL.esc(SL.langName(l))}</span><span class="nums"><span><i style="background:var(--known)"></i>${n.known.toLocaleString()} known</span><span><i style="background:var(--learning)"></i>${n.learning.toLocaleString()} learning</span>${
          n.ignored ? `<span><i style="background:var(--ignored)"></i>${n.ignored.toLocaleString()} ignored</span>` : ''
        }</span></span></a>`;
      })
      .join('');
  }
  const renderWords = renderLangStats;

  // ---------------------------------------------------------------- Anki
  let ankiInfo = null;
  async function connectAnki() {
    $$('[data-anki-status]').forEach((e) => (e.textContent = 'Connecting… (check Anki for a permission dialog)'));
    $('#ankiState').textContent = 'Connecting…';
    try {
      ankiInfo = await SL.send('anki.connect');
      setAnkiState(true, `Connected · AnkiConnect v${ankiInfo.version}`);
      $$('[data-anki-status]').forEach((e) => (e.textContent = `Connected (AnkiConnect v${ankiInfo.version})`));
      renderAnkiSelects();
    } catch (e) {
      setAnkiState(false, e.message);
      $$('[data-anki-status]').forEach((x) => (x.textContent = e.message));
    }
  }
  $$('[data-act="anki-connect"]').forEach((b) => b.addEventListener('click', connectAnki));

  function setAnkiState(ok, text) {
    $('#ankiDot').className = 'dot ' + (ok ? 'ok' : 'bad');
    $('#ankiState').textContent = text;
  }

  async function refreshAnki() {
    updateQueue();
    try {
      const decks = await SL.send('anki.call', { action: 'deckNames' });
      const models = await SL.send('anki.call', { action: 'modelNames' });
      const version = await SL.send('anki.call', { action: 'version' });
      ankiInfo = { decks, models, version };
      setAnkiState(true, `Connected · AnkiConnect v${version}`);
    } catch (e) {
      ankiInfo = null;
      setAnkiState(false, /refused|permission|valid api key/i.test(e.message) ? 'Press Connect and allow Subling in Anki' : e.message);
    }
    renderAnkiSelects();
  }

  function renderAnkiSelects() {
    const decks = (ankiInfo && ankiInfo.decks) || [];
    $('#deckList').innerHTML = decks.map((d) => `<option value="${SL.esc(d)}"></option>`).join('');
    const models = ((ankiInfo && ankiInfo.models) || []).filter((m) => m !== 'Subling Sentence');
    const modelSel = $('#modelSel');
    const builtin = !S.ankiFieldMap || S.ankiModel === 'Subling Sentence';
    modelSel.innerHTML =
      `<option value="Subling Sentence" ${builtin ? 'selected' : ''}>Subling Sentence (built in)</option>` +
      models.map((m) => `<option ${!builtin && m === S.ankiModel ? 'selected' : ''}>${SL.esc(m)}</option>`).join('');
    modelSel.onchange = async () => {
      const m = modelSel.value;
      if (m === 'Subling Sentence') {
        await save({ ankiModel: m, ankiFieldMap: null });
        $('#mapping').hidden = true;
        return;
      }
      const fields = await SL.send('anki.call', { action: 'modelFieldNames', params: { modelName: m } });
      await save({ ankiModel: m, ankiFieldMap: guessMap(fields) });
      renderMapping(fields);
    };
    if (!builtin && ankiInfo) {
      SL.send('anki.call', { action: 'modelFieldNames', params: { modelName: S.ankiModel } }).then(renderMapping, () => {});
    } else $('#mapping').hidden = true;
  }

  function guessMap(fields) {
    const rules = [
      [/^(sentence|expression|front|text|example)$/i, 'sentenceHtml'],
      [/cloze/i, 'sentenceCloze'],
      [/(sentence|example).*(transl|meaning|english)|^back$|translation/i, 'sentenceTranslation'],
      [/^(word|vocab|target|term|key)/i, 'word'],
      [/reading|furigana|pinyin|kana|pronunciation|romaji/i, 'reading'],
      [/defin|meaning|gloss|english/i, 'definition'],
      [/^(sentence.?audio|audio|sound)$/i, 'sentenceAudio'],
      [/word.?audio|vocab.?audio/i, 'wordAudio'],
      [/image|picture|screenshot|pic/i, 'image'],
      [/source|url|link/i, 'source'],
      [/note|extra/i, 'notes'],
    ];
    const used = new Set();
    const map = {};
    for (const f of fields) {
      let src = '';
      for (const [re, s] of rules) {
        if (re.test(f) && !used.has(s)) {
          src = s;
          break;
        }
      }
      if (src) used.add(src);
      map[f] = src;
    }
    if (fields[0] && !map[fields[0]]) map[fields[0]] = 'sentenceHtml';
    return map;
  }

  function renderMapping(fields) {
    const map = S.ankiFieldMap || guessMap(fields);
    const opts = Object.entries(SL.SOURCE_LABELS);
    $('#mapBody').innerHTML = fields
      .map(
        (f) => `<tr><td>${SL.esc(f)}</td><td><select data-field="${SL.esc(f)}">${opts
          .map(([v, l]) => `<option value="${v}" ${map[f] === v ? 'selected' : ''}>${SL.esc(l)}</option>`)
          .join('')}</select></td></tr>`
      )
      .join('');
    $('#mapping').hidden = false;
    $$('#mapBody select').forEach((sel) =>
      sel.addEventListener('change', () => {
        const next = Object.assign({}, S.ankiFieldMap || map);
        for (const f of fields) if (!(f in next)) next[f] = '';
        next[sel.dataset.field] = sel.value;
        save({ ankiFieldMap: next });
      })
    );
  }

  async function updateQueue() {
    const n = await SL.send('anki.queue').catch(() => 0);
    $('#queueCount').textContent = `${n} card${n === 1 ? '' : 's'}`;
  }
  $('#qSend').onclick = async () => {
    try {
      const r = await SL.send('anki.flush');
      toast(`Sent ${r.sent}${r.pending ? `, ${r.pending} still waiting` : ''}${r.failed ? `, ${r.failed} failed (${r.errors[0]})` : ''}`);
    } catch (e) {
      toast(e.message);
    }
    updateQueue();
  };
  $('#qExport').onclick = async () => {
    download('subling-cards.txt', await SL.send('anki.exportQueue'), 'text/plain');
  };
  $('#qClear').onclick = async () => {
    if (!confirm('Delete the cards waiting to be sent?')) return;
    await SL.send('anki.clearQueue');
    updateQueue();
  };

  // ---------------------------------------------------------------- words: import
  // One word per line, or the first column of a CSV/TSV (a quoted first column may hold commas
  // and "" for a quote, as Export writes it). A byte-order mark and a "word" header are skipped.
  function parseWordList(text) {
    return String(text || '')
      .replace(/^﻿/, '')
      .split(/\r?\n/)
      .map((l) => {
        const q = /^\s*"((?:[^"]|"")*)"/.exec(l);
        return (q ? q[1].replace(/""/g, '"') : l.split(/[\t,;]/)[0]).trim();
      })
      .filter((w) => w && w.length < 60 && !/^word$/i.test(w));
  }

  async function importWords(list) {
    const lang = $('#wLang').value;
    if (!list.length) return toast('No words found');
    const n = await SL.send('words.set', { lang, words: list, status: +$('#wImportStatus').value });
    toast(`Added ${list.length.toLocaleString()} words (${n.toLocaleString()} in the list)`);
    renderWords();
  }
  $('#wImportBtn').onclick = () => importWords(parseWordList($('#wImportText').value)).then(() => ($('#wImportText').value = ''));
  $('#wImportFile').onchange = async (e) => {
    const f = e.target.files[0];
    if (f) importWords(parseWordList(await f.text()));
    e.target.value = '';
  };
  $('#wExport').onclick = async () => {
    const lang = $('#wLang').value;
    const words = await wordsFor(lang);
    const rows = Object.entries(words).map(([w, s]) => `"${w.replace(/"/g, '""')}",${STATUS[s] || s}`);
    download(`subling-words-${lang}.csv`, 'word,status\n' + rows.join('\n'), 'text/csv');
  };
  $('#wReset').onclick = async () => {
    const lang = $('#wLang').value;
    const { syncConfig } = await api.storage.local.get('syncConfig');
    const synced = !!(syncConfig && syncConfig.token);
    const name = SL.langName(lang);
    const msg = synced
      ? `Delete every saved ${name} word? Sync is on, so this clears ${name} on every device that syncs with you. This can't be undone.`
      : `Delete every saved ${name} word? This can't be undone.`;
    if (!confirm(msg)) return;
    await api.storage.local.remove('w:' + SL.normLang(lang));
    renderWords();
  };
  $('#aiBtn').onclick = async () => {
    $('#aiOut').textContent = 'Reading Anki…';
    try {
      const r = await SL.send('anki.importKnown', { query: $('#aiQuery').value, field: $('#aiField').value.trim(), lang: $('#wLang').value });
      $('#aiOut').textContent = `Read ${r.notes} notes: ${r.known} words now known, ${r.learning} now learning (words never go down a step).`;
      renderWords();
    } catch (e) {
      $('#aiOut').textContent = e.message;
    }
  };

  // ---------------------------------------------------------------- disabled sites
  function renderDisabledSites() {
    const box = $('#disabledSites');
    if (!box) return;
    const list = S.disabledSites || [];
    box.innerHTML = list.length
      ? list.map((h) => `<span class="chip">${SL.esc(h)}<button data-site="${SL.esc(h)}" title="Turn Subling back on here" aria-label="Turn Subling back on for ${SL.esc(h)}">✕</button></span>`).join('')
      : '<span class="small muted">None. Turn Subling off for a site from its menu in the toolbar.</span>';
    $$('[data-site]', box).forEach((b) => (b.onclick = () => save({ disabledSites: list.filter((x) => x !== b.dataset.site) })));
  }

  // ---------------------------------------------------------------- backup
  function download(name, text, type) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([text], { type }));
    a.download = name;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 2000);
  }
  // Never in a backup file, never restored from one: the sync token and sync bookkeeping,
  // word change times (wt:<lang>, re-stamped when words are written), the Anki queue, the
  // text of streams (large, shared/transcripts.js) and the update-check cache. Home base data (activity, recent) is backed up like everything else.
  const notBackedUp = (k) => k === 'ankiQueue' || k === 'syncConfig' || k === 'syncState' || k === 'syncSettingsTs' || k === 'updateCheck' || k.startsWith('wt:') || k === 'transcripts' || k.startsWith('tr:') || k.startsWith('sync');
  $('#bExport').onclick = async () => {
    const local = await api.storage.local.get(null);
    for (const k of Object.keys(local)) if (notBackedUp(k)) delete local[k];
    // (keys and tokens of your own stay on this computer: SL.settingsWithoutSecrets)
    const data = { app: 'subling', version: 1, exportedAt: new Date().toISOString(), settings: SL.settingsWithoutSecrets(S), local };
    download(`subling-backup-${new Date().toISOString().slice(0, 10)}.json`, JSON.stringify(data), 'application/json');
  };
  $('#bImport').onchange = async (e) => {
    const f = e.target.files[0];
    if (!f) return;
    try {
      const data = JSON.parse(await f.text());
      if (data.app !== 'subling') throw new Error('Not a Subling backup');
      if (data.local && typeof data.local === 'object') {
        const local = {};
        for (const [k, v] of Object.entries(data.local)) if (!notBackedUp(k)) local[k] = v;
        // Bookmarks merge with the ones here (newer entry per id wins, as in sync).
        if (local.bookmarks && typeof local.bookmarks === 'object') {
          const cur = (await api.storage.local.get('bookmarks')).bookmarks || {};
          const merged = Object.assign({}, cur);
          for (const [id, b] of Object.entries(local.bookmarks)) if (b && (!cur[id] || (b.ts || 0) > (cur[id].ts || 0))) merged[id] = b;
          local.bookmarks = merged;
        }
        // Cards merge with the ones here in the background (the only writer of the deck): a card
        // answered or made since the backup is kept.
        if (local.deck && typeof local.deck === 'object') await SL.send('cards.restore', { deck: local.deck });
        delete local.deck;
        // Words fill in: a word here keeps its status, and a word learned since the backup isn't
        // removed (sync would remove it everywhere). Restored words go in without change times:
        // sync stamps them as changed now.
        for (const k of Object.keys(local)) {
          if (!/^w:/.test(k) || !local[k] || typeof local[k] !== 'object') continue;
          const cur = (await api.storage.local.get(k))[k] || {};
          local[k] = Object.assign({}, local[k], cur);
        }
        await api.storage.local.set(local);
      }
      // This computer's own keys stay as they are (an older backup may carry keys, or empty ones).
      if (data.settings && typeof data.settings === 'object') await save(SL.settingsWithoutSecrets(data.settings));
      $('#bOut').textContent = 'Restored.';
    } catch (err) {
      $('#bOut').textContent = 'Could not restore: ' + err.message;
    }
    e.target.value = '';
  };
  $('#bReset').onclick = async () => {
    if (!confirm('Reset all settings?')) return;
    await api.storage.sync.set({ settings: { onboarded: true } });
    S = await SL.getSettings();
    fill();
    toast('Settings reset');
  };

  SL.onSettings((s) => {
    S = Object.assign(s, pending);
    fill();
    if ($('#anki').classList.contains('on')) renderPreview();
    if ($('#languages').classList.contains('on') || $('#welcome').classList.contains('on')) renderLearn();
  });
  api.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local' || !Object.keys(changes).some((k) => k.startsWith('w:'))) return;
    if ($('#words').classList.contains('on')) renderLangStats();
    if ($('#languages').classList.contains('on') || $('#welcome').classList.contains('on')) renderLearn();
  });

  fill();
  show(location.hash.slice(1));
})();
