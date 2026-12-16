/* Subling — toolbar popup: home page (language, this tab, Anki, library) plus every setting in pages
 * that slide in (built from ui/settings-schema.js by ui/settings-ui.js). */
(async function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const $ = (id) => document.getElementById(id);
  let S = await SL.getSettings();
  const shortName = SL.LangSheet.shortName;

  const UA = navigator.userAgent;
  const isFirefox = /Firefox\//.test(UA);
  const isSafari = /Safari\//.test(UA) && !/Chrome|Chromium|Edg\//.test(UA);
  const isMac = /mac/i.test((navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || UA);
  const version = api.runtime.getManifest().version;

  $('version').textContent = 'v' + version;

  // The tab the popup is about. Opened as a page (tests, or a pinned tab), ?tab=<id> picks one.
  let tab = null;
  const qTab = +new URLSearchParams(location.search).get('tab');
  try {
    tab = qTab ? await api.tabs.get(qTab) : (await api.tabs.query({ active: true, currentWindow: true }))[0];
  } catch {}
  const tabUrl = (tab && tab.url) || '';
  const webTab = /^https?:/.test(tabUrl);
  let host = '';
  try {
    host = webTab ? new URL(tabUrl).hostname : '';
  } catch {}

  const close = () => window.close();
  const openOptions = (hash) => SL.send('openOptions', hash ? { hash } : {}).then(close, close);
  /** An extension page in a new tab (through the background's whitelist; a plain tab if that refuses). */
  async function openPage(path) {
    try {
      await SL.send('openPage', { path });
    } catch {
      await api.tabs.create({ url: api.runtime.getURL(path) }).catch(() => {});
    }
    close();
  }
  const openUrl = (url) => api.tabs.create({ url }).then(close, close);

  // ------------------------------------------------------------ words per language
  // A dock badge stays small: 123,456 words show as 123K (the whole number is in its title).
  function badge(el, n, what) {
    el.textContent = !n ? '' : n < 10000 ? n.toLocaleString() : new Intl.NumberFormat(undefined, { notation: 'compact', maximumFractionDigits: n < 100000 ? 1 : 0 }).format(n);
    el.title = n ? `${n.toLocaleString()} ${what}` : '';
  }

  let wordCounts = {}; // { lang: { known, learning, ignored, total } }
  async function loadWordCounts() {
    wordCounts = await SL.LangSheet.counts();
    renderKnown();
  }
  function renderKnown() {
    const c = wordCounts[SL.normLang(S.targetLang)] || { known: 0, learning: 0, total: 0 };
    $('knownN').textContent = c.known.toLocaleString();
    $('knownPill').querySelector('span').textContent = c.known === 1 ? 'known word' : 'known words';
    $('knownPill').title = `${c.known.toLocaleString()} known · ${c.learning.toLocaleString()} learning — open the word list`;
    badge($('wordsN'), c.total, 'saved words');
  }
  $('knownPill').onclick = () => openPage('library/library.html#words');

  async function loadCards() {
    try {
      const sum = (await SL.send('cards.summary', {})) || {};
      const c = sum[SL.normLang(S.targetLang)] || Object.values(sum).reduce((a, x) => ({ due: a.due + (x.due || 0) }), { due: 0 });
      badge($('cardsN'), c.due, 'due');
    } catch {}
  }

  async function loadBookmarks() {
    try {
      const all = (await api.storage.local.get('bookmarks')).bookmarks || {};
      const n = Object.values(all).filter((b) => b && !b.deleted).length;
      badge($('bookmarksN'), n, 'bookmarks');
    } catch {}
  }

  // ------------------------------------------------------------ header
  function renderHeader() {
    const t = SL.langInfo(S.targetLang);
    $('langFlag').innerHTML = SL.flagHTML(t.code);
    $('langTitle').textContent = shortName(t.code);
    $('langTitle').title = t.name + (t.native !== t.name ? ' — ' + t.native : '');
    $('langSub').textContent = 'to ' + shortName(SL.normLang(S.nativeLang));
    $('langBtn').setAttribute('aria-label', `Learning ${t.name}. Change language`);
    $('targetLang').value = t.code;
    $('findLabel').textContent = hasPlayer ? 'Find videos' : `Find ${shortName(t.code)} videos`;
  }

  const showOn = (on) => {
    document.body.classList.toggle('off', !on);
    $('onLabel').textContent = on ? 'On' : 'Off';
  };
  $('enabled').checked = S.enabled;
  showOn(S.enabled);
  $('enabled').onchange = async (e) => {
    showOn(e.target.checked);
    S = await SL.setSettings({ enabled: e.target.checked });
  };

  // Light or dark, from the footer (Automatic stays in Settings → Appearance).
  function renderTheme() {
    const dark = S.theme === 'dark' || (S.theme !== 'light' && matchMedia('(prefers-color-scheme: dark)').matches);
    $('themeLabel').textContent = dark ? 'Light' : 'Dark';
    $('themeBtn').querySelector('use').setAttribute('href', dark ? '#i-sun' : '#i-moon');
    $('themeBtn').title = dark ? 'Use the light look' : 'Use the dark look';
  }
  $('themeBtn').onclick = async () => {
    const dark = S.theme === 'dark' || (S.theme !== 'light' && matchMedia('(prefers-color-scheme: dark)').matches);
    S = await SL.setSettings({ theme: dark ? 'light' : 'dark' });
    renderTheme();
  };
  renderTheme();

  // ------------------------------------------------------------ today at a glance (hidden when the background has no activity yet)
  async function today() {
    try {
      const a = await SL.send('activity.get', { days: 7 });
      const t = (a && a.today) || {};
      const min = Math.floor((t.watch || 0) / 60);
      const goal = Math.round(+S.goalMinutes || 0);
      $('tMin').textContent = goal ? `${min.toLocaleString()}/${goal.toLocaleString()}` : min.toLocaleString();
      $('tMinL').textContent = goal ? (min >= goal ? 'Goal reached' : 'Minutes of goal') : 'Minutes today';
      $('tMin').parentElement.classList.toggle('done', !!goal && min >= goal);
      $('tLook').textContent = (t.lookups || 0).toLocaleString();
      const streak = (a && a.streak) || 0;
      $('tStreak').textContent = streak.toLocaleString();
      $('tStreakL').textContent = 'Day streak';
      $('today').hidden = false;
      $('homeCard').hidden = false;
    } catch {
      $('today').hidden = true;
      $('homeCard').hidden = true;
    }
  }

  // ------------------------------------------------------------ segmented controls
  function seg(id, value) {
    for (const b of $(id).querySelectorAll('button')) {
      b.classList.toggle('on', b.dataset.v === value);
      b.setAttribute('aria-pressed', String(b.dataset.v === value));
    }
  }
  function renderControls() {
    seg('siteSeg', (S.disabledSites || []).includes(host) ? 'off' : 'on');
    seg('modeSeg', S.renderMode === 'light' ? 'light' : 'full');
    $('glossSel').value = ['unknown', 'all'].includes(S.wordGlosses) ? S.wordGlosses : 'none';
    $('trSel').value = S.hideSecondary || S.translationMode === 'hide' ? 'hide' : S.translationMode === 'blur' ? 'blur' : 'show';
    const pm = SL.PLAY_MODES.find((m) => m[0] === S.playMode) || SL.PLAY_MODES[0];
    $('playMode').value = pm[0];
    $('playMode').title = pm[2];
    if ($('knowSel').options.length) renderLevelSel();
  }
  $('playMode').innerHTML = SL.PLAY_MODES.map(([v, name]) => `<option value="${SL.esc(v)}">${SL.esc(name)}</option>`).join('');
  $('playMode').onchange = async (e) => {
    S = await SL.setSettings({ playMode: e.target.value });
    renderControls();
  };
  $('glossSel').onchange = async (e) => {
    S = await SL.setSettings({ wordGlosses: e.target.value });
  };
  $('trSel').onchange = async (e) => {
    S = await SL.setSettings({ translationMode: e.target.value, hideSecondary: false });
    renderControls();
  };

  // My level: the language's most common words count as known (SL.levelWords); nothing is marked.
  // "See the graph…" opens the Words page, where the bands show what you know.
  function renderLevelSel() {
    const lang = SL.normLang(S.targetLang);
    const L = SL.WORD_LEVELS;
    $('knowSel').innerHTML =
      L.map((n, i) => `<option value="${i}">${i ? `${i} · the ${n.toLocaleString()} most common` : 'Off · all words new'}</option>`).join('') + '<option value="graph">See the graph…</option>';
    $('knowSel').value = String(Math.max(0, Math.min(L.length - 1, Math.round(+((S.knownLevel || {})[lang]) || 0))));
  }
  renderLevelSel();
  $('knowSel').onchange = async (e) => {
    if (e.target.value === 'graph') {
      renderLevelSel();
      return openPage('library/library.html#level');
    }
    const lang = SL.normLang(S.targetLang);
    const map = Object.assign({}, S.knownLevel || {});
    if (+e.target.value) map[lang] = +e.target.value;
    else delete map[lang];
    S = await SL.setSettings({ knownLevel: map });
    renderLevelSel();
  };
  $('siteRow').hidden = !host;
  $('hostName').textContent = host;
  $('hostName').title = host;
  $('siteSeg').onclick = async (e) => {
    const b = e.target.closest('button');
    if (!b || !host) return;
    const list = new Set(S.disabledSites || []);
    if (b.dataset.v === 'on') list.delete(host);
    else list.add(host);
    seg('siteSeg', b.dataset.v);
    S = await SL.setSettings({ disabledSites: [...list] });
  };
  $('modeSeg').onclick = async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    seg('modeSeg', b.dataset.v);
    S = await SL.setSettings({ renderMode: b.dataset.v });
  };

  // Info tip: on hover or keyboard focus.
  const tipBtn = $('modeTipBtn');
  const tipShow = (on) => ($('modeTip').hidden = !on);
  tipBtn.addEventListener('mouseenter', () => tipShow(true));
  tipBtn.addEventListener('mouseleave', () => tipShow(false));
  tipBtn.addEventListener('focus', () => tipShow(true));
  tipBtn.addEventListener('blur', () => tipShow(false));
  tipBtn.addEventListener('click', () => tipShow($('modeTip').hidden));

  // ------------------------------------------------------------ capture permission (Chrome)
  async function captureRow() {
    if (isFirefox || isSafari || !api.tabCapture || !tab || !/^https?:|^file:/.test(tabUrl)) return;
    let st = null;
    try {
      st = await SL.send('capture.status', { tabId: tab.id });
    } catch {}
    if (st && st.supported === false) return;
    $('capRow').hidden = false;
    setCapture(!!(st && st.allowed));
    // The shortcut the user actually has (they can change it at chrome://extensions/shortcuts).
    let keys = isMac ? ['⌥', 'R'] : ['Alt', 'R'];
    try {
      const cmd = (await api.commands.getAll()).find((c) => c.name === 'allow-capture');
      if (cmd) keys = cmd.shortcut ? (isMac ? [...cmd.shortcut.replace(/\+/g, '')] : cmd.shortcut.split('+')) : [];
    } catch {}
    $('capKeys').innerHTML = keys.map((k) => `<kbd>${SL.esc(k)}</kbd>`).join(isMac ? '' : '<span>+</span>');
    $('capKeys').title = keys.length ? 'Shortcut on any tab' : '';
  }
  function setCapture(on, err) {
    $('capture').checked = on;
    $('capture').disabled = on;
    $('capRow').title = on ? 'Allowed for this tab until you leave the site or close it' : '';
    $('capSub').textContent = err || (on ? 'Allowed for this tab' : 'For protected videos (Netflix…), until you leave the site');
    $('capSub').style.color = err ? 'var(--bad)' : '';
  }
  // ------------------------------------------------------------ picture and audio on cards
  // The one switch for what a card records (ankiScreenshot + ankiAudio, for Subling's cards and
  // Anki's): off, making a card never moves the video back to record its line.
  async function mediaRow() {
    const s = await SL.getSettings();
    const on = !!(s.ankiScreenshot || s.ankiAudio);
    $('cardMedia').checked = !!(s.ankiScreenshot && s.ankiAudio);
    $('mediaSub').textContent = on ? 'The video goes back to record the line when you make a card' : 'Cards keep the line and its meaning, nothing is recorded';
    $('cardMedia').indeterminate = !!s.ankiScreenshot !== !!s.ankiAudio;
  }
  $('cardMedia').onchange = async (e) => {
    const on = e.target.checked;
    await SL.setSettings({ ankiScreenshot: on, ankiAudio: on });
    mediaRow();
  };
  mediaRow().catch(() => {});

  $('capture').onchange = async (e) => {
    if (!e.target.checked) return;
    let r;
    try {
      r = await SL.send('capture.allow', { tabId: tab.id });
    } catch (err) {
      r = { ok: false, error: err.message };
    }
    if (r && r.ok) setCapture(true);
    else setCapture(false, (r && r.error) || 'Chrome did not allow capture here');
  };

  // Firefox: host access is granted by the user.
  try {
    const has = await api.permissions.contains({ origins: ['<all_urls>'] });
    if (!has) {
      $('permRow').hidden = false;
      $('grant').onclick = async () => {
        const ok = await api.permissions.request({ origins: ['<all_urls>'] });
        if (ok) {
          $('permRow').hidden = true;
          if (tab) api.tabs.reload(tab.id);
        }
      };
    }
  } catch {}

  // ------------------------------------------------------------ current tab
  let hasPlayer = false;
  async function tabState() {
    const none = () => ['goTranscript', 'videoSettings', 'fileBtn', 'makeBtn'].forEach((id) => ($(id).hidden = true));
    if (!tab || !/^https?:|^file:/.test(tabUrl)) {
      $('tabTitle').textContent = 'Open a video page to start';
      $('tabSub').textContent = 'YouTube, Netflix, Disney+, Prime Video, Hulu, Max, Crunchyroll and any site with a video player.';
      return;
    }
    let st = null;
    try {
      st = await api.tabs.sendMessage(tab.id, { type: 'state' });
    } catch {
      st = null;
    }
    if (!st || st.noPlayer) none();
    if (!st) {
      $('tabDot').className = 'dot warn';
      $('tabTitle').textContent = 'Reload the page to use Subling here';
      $('tabSub').textContent = 'Subling was installed or updated after this page opened.';
      return;
    }
    if (st.noPlayer) {
      $('tabDot').className = 'dot';
      $('tabTitle').textContent = 'No video on this page';
      $('tabSub').innerHTML = `Hold <kbd>${SL.esc(S.pageLookupKey)}</kbd> and point at any word to look it up.`;
      return;
    }
    hasPlayer = true;
    $('goTranscript').hidden = false;
    $('videoSettings').hidden = false;
    $('fileBtn').hidden = false;
    renderHeader();
    const p = st.tracks.find((t) => t.id === st.primary);
    $('tabDot').className = 'dot ' + (p ? 'ok' : 'warn');
    if (p) {
      $('tabTitle').textContent = `${SL.langName(p.lang) || 'Subtitles'} · ${p.cues.toLocaleString()} lines`;
      const sec = st.secondary === 'machine' ? 'machine translation' : st.secondary === 'off' ? 'no translation' : (st.tracks.find((t) => t.id === st.secondary) || {}).label || '';
      $('tabSub').textContent = [st.stats ? `${st.stats.pct}% of words known, ${st.stats.newWords} new` : '', sec ? 'Translation: ' + sec : ''].filter(Boolean).join(' · ');
    } else {
      $('tabTitle').textContent = 'Video found, no subtitles yet';
      $('tabSub').textContent = `Turn on ${SL.langName(S.targetLang)} subtitles in the player, or load a subtitle file.`;
    }
    makeState(st);
  }
  // Subtitles made from the sound, for a video with none in the language being learned.
  let making = 0;
  function makeState(st) {
    const m = st.made || {};
    const p = st.tracks.find((t) => t.id === st.primary);
    const fits = p && (!p.lang || SL.sameLang(p.lang, SL.normLang(S.targetLang)));
    $('makeBtn').hidden = !(m.on || (m.can && !fits && S.enabled && S.subsEnabled && !(S.disabledSites || []).includes(host)));
    $('goTranscript').hidden = !p; // no lines to browse yet
    $('makeBtn').querySelector('span').textContent = m.on ? 'Stop making subtitles' : m.error ? 'Try again' : 'Make subtitles';
    $('makeBtn').dataset.on = m.on ? '1' : '';
    if (m.on && !fits) {
      $('tabTitle').textContent = 'Making subtitles';
      $('tabSub').textContent = m.message || 'The first line takes a few seconds.';
    } else if (m.error && !fits) $('tabSub').textContent = m.error;
    else if (!p && !$('makeBtn').hidden) $('tabSub').textContent = `Subling can listen and write them, or turn on ${SL.langName(S.targetLang)} subtitles in the player.`;
    clearTimeout(making);
    if (m.on) making = setTimeout(tabState, 1000);
  }
  $('makeBtn').onclick = async () => {
    await api.tabs.sendMessage(tab.id, { type: 'makeSubs', on: !$('makeBtn').dataset.on }).catch(() => {});
    tabState();
  };
  $('videoSettings').onclick = async () => {
    if (hasPlayer) await api.tabs.sendMessage(tab.id, { type: 'videoSettings' }).catch(() => {});
    close();
  };
  // YouTube search in the learning language, filtered to videos with subtitles (sp=EgIoAQ%3D%3D).
  $('findVideos').onclick = () => openUrl(SL.findVideosUrl(SL.normLang(S.targetLang)));

  $('file').onchange = async (e) => {
    const f = e.target.files[0];
    if (!f) return;
    const res = await api.tabs.sendMessage(tab.id, { type: 'loadText', name: f.name, text: await f.text() }).catch((err) => ({ ok: false, error: err.message }));
    await tabState();
    $('tabSub').textContent = res && res.ok ? `Loaded ${res.lines} lines.` : 'Could not load: ' + ((res && res.error) || 'unknown error');
  };

  // ------------------------------------------------------------ Anki deck for the language being learned
  // Saved per language (ankiDeckByLang), "" = the default deck.
  let ankiDecks = null;
  function deckRow() {
    const lang = SL.normLang(S.targetLang);
    const own = String((S.ankiDeckByLang || {})[lang] || '').trim();
    const def = String(S.ankiDeck || '').trim() || 'Subling';
    const sel = $('deckSel');
    $('deckLabel').textContent = `${shortName(lang)} deck`;
    $('deckLabel').title = `${SL.langName(lang)} deck`;
    const names = [...new Set((ankiDecks || []).concat(own ? [own] : []))].filter((d) => d !== def).sort((a, b) => a.localeCompare(b));
    sel.innerHTML =
      `<option value="">${SL.esc(def)} (default)</option>` +
      names.map((d) => `<option value="${SL.esc(d)}">${SL.esc(d)}</option>`).join('') +
      '<option value="__new">New deck…</option>';
    sel.value = own && own !== def ? own : '';
    sel.disabled = !ankiDecks;
    sel.title = ankiDecks ? '' : 'Open Anki to choose a deck';
    $('deckRow').hidden = false;
  }
  async function setDeck(v) {
    const lang = SL.normLang(S.targetLang);
    const next = Object.assign({}, S.ankiDeckByLang || {});
    if (v) next[lang] = v;
    else delete next[lang];
    S = await SL.setSettings({ ankiDeckByLang: next });
    deckRow();
  }
  $('deckSel').onchange = (e) => {
    if (e.target.value !== '__new') return setDeck(e.target.value);
    // Popups can't show prompt(): type the name in place of the menu.
    const inp = $('deckNew');
    inp.value = `${SL.langName(S.targetLang)}::Subling`;
    $('deckSel').parentNode.hidden = true;
    inp.hidden = false;
    inp.focus();
    inp.select();
  };
  function endNewDeck(keep) {
    const inp = $('deckNew');
    if (inp.hidden) return;
    const v = inp.value.replace(/\s+/g, ' ').trim();
    inp.hidden = true;
    $('deckSel').parentNode.hidden = false;
    if (keep && v) {
      ankiDecks = (ankiDecks || []).concat(v);
      setDeck(v);
    } else deckRow();
  }
  $('deckNew').onkeydown = (e) => {
    if (e.key === 'Enter') endNewDeck(true);
    else if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      endNewDeck(false);
    }
  };
  $('deckNew').onblur = () => endNewDeck(true);

  async function anki() {
    const pending = await SL.send('anki.queue').catch(() => 0);
    try {
      const v = await SL.send('anki.call', { action: 'version' });
      ankiDecks = await SL.send('anki.call', { action: 'deckNames' }).catch(() => null);
      $('ankiDot').className = 'dot ok';
      $('ankiTitle').textContent = 'Anki connected';
      $('ankiSub').textContent = pending ? `${pending} card${pending > 1 ? 's' : ''} waiting to be sent.` : `AnkiConnect v${v}`;
      deckRow();
      if (pending) {
        $('ankiAction').hidden = false;
        $('ankiAction').textContent = 'Send now';
        $('ankiAction').onclick = async () => {
          $('ankiAction').disabled = true;
          const r = await SL.send('anki.flush').catch((e) => ({ error: e.message }));
          $('ankiSub').textContent = r.error ? r.error : `Sent ${r.sent}. ${r.pending ? r.pending + ' still waiting.' : ''}${r.failed ? ` ${r.failed} failed: ${r.errors[0]}` : ''}`;
          $('ankiAction').hidden = !r.pending;
          $('ankiAction').disabled = false;
        };
      }
      // Cards due today, when the background can count them.
      SL.send('anki.stats', { lang: S.targetLang }).then(
        (st) => {
          if (!st || !st.ok) return;
          const bits = [];
          if (st.due) bits.push(`${st.due.toLocaleString()} due`);
          if (st.new) bits.push(`${st.new.toLocaleString()} new`);
          if (!pending && bits.length) $('ankiSub').textContent = `${st.deck}: ${bits.join(' · ')}`;
          if (st.due) {
            $('ankiReview').hidden = false;
            $('ankiReview').onclick = () => SL.send('anki.review', { deck: st.deck }).then(close, close);
          }
        },
        () => {}
      );
    } catch (e) {
      deckRow();
      $('ankiDot').className = 'dot ' + (pending ? 'warn' : '');
      $('ankiTitle').textContent = 'Anki not connected';
      $('ankiSub').textContent = pending
        ? `${pending} card${pending > 1 ? 's' : ''} saved here. They are sent when Anki is open.`
        : /refused|permission|denied/i.test(e.message)
          ? 'Open Anki settings and press Connect.'
          : 'Open Anki with the AnkiConnect add-on.';
      $('ankiAction').hidden = false;
      $('ankiAction').textContent = 'Set up';
      $('ankiAction').onclick = (ev) => openGroup('anki', null, ev.detail === 0);
    }
  }

  // ------------------------------------------------------------ library
  document.querySelector('.places').onclick = async (e) => {
    const b = e.target.closest('button[data-go]');
    if (!b || b.disabled) return;
    const go = b.dataset.go;
    if (go === 'home') return openPage('home/home.html');
    if (go === 'cards') return openPage('cards/cards.html');
    if (go === 'settings') {
      $('search').focus();
      return;
    }
    if (go === 'bookmarks') return openPage('library/library.html#bookmarks');
    if (go === 'words') return openPage('library/library.html#words');
    if (go === 'reader') return openPage('reader/reader.html');
  };
  // ------------------------------------------------------------ check this tab
  // Reads Subling's own state in every frame of the tab (the player can sit in a frame, as on
  // Netflix): nothing from the page itself. The report can be copied to send with a problem.
  function diagProbe() {
    const SL = globalThis.SL;
    const p = SL && SL.player;
    const S = (SL && SL.S) || {};
    const vids = [...document.querySelectorAll('video')].map((v) => {
      const r = v.getBoundingClientRect();
      return { w: Math.round(r.width), h: Math.round(r.height), playing: !v.paused, dur: isFinite(v.duration) ? Math.round(v.duration) : null };
    });
    let tracks = [];
    let primary = null;
    try {
      if (p) {
        const st = p.state();
        tracks = st.tracks.map((t) => ({ lang: t.lang, lines: t.cues, source: t.source }));
        const pr = st.tracks.find((t) => t.id === st.primary);
        primary = pr ? { lang: pr.lang, lines: pr.cues } : null;
      }
    } catch {}
    const hostEl = document.querySelector('subling-ui');
    let version = '';
    try {
      version = chrome.runtime.getManifest().version;
    } catch {}
    return {
      host: location.hostname,
      top: window === window.top,
      loaded: !!globalThis.__sublingContent,
      version,
      dead: !!(SL && SL.dead),
      enabled: S.enabled !== false,
      siteOff: (S.disabledSites || []).includes(location.hostname),
      subsOn: S.subsEnabled !== false,
      toolbar: S.toolbar || 'top',
      videos: vids,
      player: !!p,
      site: (p && p.site && p.site.name) || '',
      tracks,
      primary,
      errors: ((SL && SL.errors) || []).slice(-5),
      barBuilt: !!(p && p.bar),
      barOn: !!(p && p.stage && p.stage.classList.contains('bar-on')),
      overlay: !!hostEl && getComputedStyle(hostEl).display !== 'none',
      overlays: document.querySelectorAll('subling-ui').length,
      fullscreen: !!document.fullscreenElement,
    };
  }
  let diagText = '';
  async function runDiag() {
    const box = $('diag');
    box.hidden = false;
    $('diagList').innerHTML = '<li><span class="v muted">Checking…</span></li>';
    let frames = [];
    try {
      const res = await api.scripting.executeScript({ target: { tabId: tab.id, allFrames: true }, func: diagProbe });
      frames = (res || []).map((r) => r && r.result).filter(Boolean);
    } catch (e) {
      try {
        const st = await api.tabs.sendMessage(tab.id, { type: 'state' });
        frames = st ? [{ host: st.host, top: true, loaded: true, player: !st.noPlayer, tracks: (st.tracks || []).map((t) => ({ lang: t.lang, lines: t.cues })), videos: [] }] : [];
      } catch {}
    }
    const topF = frames.find((f) => f.top) || frames[0] || {};
    const withPlayer = frames.find((f) => f.player);
    const withVideo = frames.find((f) => f.videos && f.videos.some((v) => v.w >= 200));
    const f = withPlayer || withVideo || topF;
    const rows = [];
    const add = (k, v, level = '') => rows.push({ k, v, level });
    const ver = api.runtime.getManifest().version;
    if (!frames.length || !frames.some((x) => x.loaded)) add('Subling', 'Not running on this page. Reload the page.', 'bad');
    else if (frames.some((x) => x.loaded && x.version && x.version !== ver)) add('Subling', `An older copy (${frames.find((x) => x.version !== ver).version}) is still running. Reload the page.`, 'bad');
    else if (f.dead) add('Subling', 'An old copy stopped here. Reload the page.', 'bad');
    else add('Subling', `Running (${ver})${frames.length > 1 ? ` in ${frames.length} frames` : ''}`);
    if (topF.enabled === false) add('Switch', 'Subling is turned off.', 'bad');
    else if (topF.siteOff) add('This site', 'Turned off on this site.', 'bad');
    const big = (f.videos || []).filter((v) => v.w >= 200).sort((a, b) => b.w * b.h - a.w * a.h)[0];
    if (big) add('Video', `${big.w}×${big.h}${big.playing ? ', playing' : ', paused'}${big.dur ? `, ${Math.round(big.dur / 60)} min` : ''}${f.top ? '' : ` (in a frame on ${f.host})`}`);
    else add('Video', 'None found yet. Start the video.', 'warn');
    if (!f.player) add('Player', big ? 'Not attached to the video yet. Play it for a moment, or reload.' : 'Waiting for a video.', big ? 'bad' : 'warn');
    else add('Player', `Attached${f.site ? ` · ${f.site}` : ''}`);
    if (f.player) {
      if (f.primary) add('Subtitles', `${SL.langName(f.primary.lang) || f.primary.lang}, ${f.primary.lines.toLocaleString()} lines${f.tracks.length > 1 ? ` (${f.tracks.length} tracks found)` : ''}`);
      else add('Subtitles', f.tracks.length ? `${f.tracks.length} tracks, none in ${SL.langName(S.targetLang)}.` : 'None found yet. Turn on the site’s own subtitles (CC) once.', 'warn');
      if (f.toolbar === 'hidden') add('Top bar', 'Off in settings (Subtitles & video).', 'warn');
      else if (!f.barBuilt) add('Top bar', 'Not built on this video.', 'bad');
      else if (!f.overlay) add('Top bar', 'Built, but the overlay is hidden on this page.', 'bad');
      else add('Top bar', f.barOn ? 'Showing now' : `Ready: shows when you move the pointer over the video${f.toolbar === 'folded' ? ' (folded into a tab)' : ''}`);
      if (f.overlays > 1) add('Overlay', `${f.overlays} copies on the page. Reload it.`, 'bad');
    }
    const errs = frames.flatMap((x) => x.errors || []);
    if (errs.length) {
      const last = errs[errs.length - 1];
      add('Errors', `${errs.length} on this page; the last: ${last.msg}${last.v === 'old copy' ? ' (from an old copy: reload the page)' : ''}`, 'warn');
    }
    $('diagList').innerHTML = rows.map((r) => `<li class="${r.level}"><span class="k">${SL.esc(r.k)}</span><span class="v">${SL.esc(r.v)}</span></li>`).join('');
    const bad = rows.some((r) => r.level === 'bad');
    try {
      box.scrollIntoView({ block: 'nearest' });
    } catch {}
    $('diagNote').textContent = bad ? 'Something is off: the red line says what.' : 'Copy the report to send it with a problem.';
    diagText = [`Subling ${ver} · ${f.host || topF.host || ''}`, ...rows.map((r) => `${r.k}: ${r.v}`), '', 'frames: ' + JSON.stringify(frames)].join('\n');
  }
  $('diagBtn').onclick = () => {
    if (!$('diag').hidden) return ($('diag').hidden = true);
    runDiag();
  };
  $('diagCopy').onclick = async () => {
    try {
      await navigator.clipboard.writeText(diagText);
      $('diagCopy').textContent = 'Copied';
      setTimeout(() => ($('diagCopy').textContent = 'Copy report'), 1500);
    } catch {}
  };

  $('goTranscript').onclick = async () => {
    if (hasPlayer) await api.tabs.sendMessage(tab.id, { type: 'panel' }).catch(() => {});
    close();
  };
  $('guide').onclick = (e) => {
    e.preventDefault();
    openOptions('welcome');
  };
  $('feedback').onclick = () => setTimeout(close, 50);

  // ------------------------------------------------------------ language (only through the flag + sheet)
  const languageChanged = (next) => {
    S = next;
    ui.update(S);
    renderAll();
    loadWordCounts();
    tabState();
  };
  $('langBtn').onclick = () => SL.LangSheet.open({ full: true, showNative: true, onChange: languageChanged });

  // ============================================================ settings pages
  const ui = SL.SettingsUI.create({
    S: Object.assign({}, S),
    onChange: (s) => {
      S = Object.assign({}, s);
      renderAll();
    },
    onAction,
    custom: {
      ankiStatus: customAnki,
      disabledSites: customSites,
      made: (el) => {
        const up = SL.madeSetup(el);
        return (s) => up(s.targetLang);
      },
      pack: (el) => SL.packSetup(el),
      madeSites: customMadeSites,
      madeFixes: customMadeFixes,
      commands: customCommands,
      sync: customSync,
      about: customAbout,
    },
  });
  const GROUPS = SL.SETTINGS_SCHEMA;
  const icon = (name) => `<svg class="icon"><use href="#i-${name}"/></svg>`;

  $('groups').innerHTML = GROUPS.map(
    (g) =>
      `<button class="nrow" data-group="${g.id}"><span class="ico" style="--tint:${g.tint}">${icon(g.icon)}</span><span class="nl"><span class="nt">${SL.esc(g.title)}</span><span class="nh">${SL.esc(
        g.sub || ''
      )}</span></span><svg class="icon nchev"><use href="#i-right"/></svg></button>`
  ).join('');
  $('groups').addEventListener('click', (e) => {
    const b = e.target.closest('[data-group]');
    if (b) openGroup(b.dataset.group, null, e.detail === 0);
  });

  // ------------------------------------------------------------ page stack
  const stackEl = $('stack');
  const home = $('home');
  const stack = [{ el: home, opener: null }];
  const reduced = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
  const DUR = 240;
  const top = () => stack[stack.length - 1];

  function makePage(title, backLabel) {
    const el = document.createElement('section');
    el.className = 'page right';
    el.tabIndex = -1;
    el.setAttribute('aria-label', title);
    el.innerHTML = `<header class="nav"><button class="back" aria-label="Back to ${SL.esc(backLabel)}">${icon('left')}<span>${SL.esc(backLabel)}</span></button><h1>${SL.esc(title)}</h1><span></span></header><div class="scroll sub"></div>`;
    const scroll = el.querySelector('.scroll');
    const nav = el.querySelector('.nav');
    scroll.addEventListener('scroll', () => nav.classList.toggle('edge', scroll.scrollTop > 2), { passive: true });
    el.querySelector('.back').onclick = () => pop();
    return { el, body: scroll };
  }

  function push(page, focusFirst) {
    const prev = top();
    prev.opener = document.activeElement;
    stack.push({ el: page.el, opener: null });
    stackEl.appendChild(page.el);
    void page.el.offsetWidth; // start from the right edge
    page.el.classList.remove('right');
    prev.el.classList.add('left');
    prev.el.inert = true;
    clearTimeout(prev.el._t);
    prev.el._t = setTimeout(() => prev.el.classList.add('under'), reduced() ? 0 : DUR);
    page.el.focus({ preventScroll: true });
    if (focusFirst) setTimeout(() => move(1), reduced() ? 0 : 30);
  }

  function pop() {
    if (stack.length < 2) return;
    ui.stopListening();
    ui.flush();
    const cur = stack.pop();
    const prev = top();
    clearTimeout(prev.el._t);
    prev.el.classList.remove('under');
    void prev.el.offsetWidth;
    prev.el.classList.remove('left');
    prev.el.inert = false;
    cur.el.classList.add('right');
    cur.el.inert = true;
    setTimeout(
      () => {
        cur.el.remove();
        ui.prune();
      },
      reduced() ? 0 : DUR
    );
    const o = prev.opener;
    if (o && o.isConnected) o.focus({ preventScroll: true });
    else prev.el.focus({ preventScroll: true });
  }

  function openGroup(id, item, focusFirst) {
    const group = GROUPS.find((g) => g.id === id);
    if (!group) return;
    const page = makePage(group.title, 'Subling');
    page.body.appendChild(ui.renderGroup(id));
    push(page, focusFirst && !item);
    if (item) {
      const r = [...page.body.querySelectorAll('.sx-row')].find((x) => x._sxItem === item);
      if (!r) return;
      // Bring the row into view and mark it; a setting under a hidden section shows its section title instead.
      const target = r.closest('[hidden]') ? r.closest('.sx-sec') : r;
      setTimeout(
        () => {
          target.scrollIntoView({ block: 'center', behavior: reduced() ? 'auto' : 'smooth' });
          r.classList.add('sx-flash');
          const ctl = r.matches('button') ? r : r.querySelector('input,select,button,.sx-opt.on');
          if (ctl && !r.closest('[hidden]')) ctl.focus({ preventScroll: true });
        },
        reduced() ? 0 : DUR
      );
    }
  }

  // ------------------------------------------------------------ search across every setting
  const search = $('search');
  let found = [];
  function renderSearch() {
    const q = search.value.trim();
    $('searchClear').hidden = !q;
    if (!q) {
      $('results').hidden = true;
      $('noResults').hidden = true;
      $('groups').hidden = false;
      return;
    }
    found = ui.search(q);
    $('groups').hidden = true;
    $('noResults').hidden = !!found.length;
    $('results').hidden = !found.length;
    $('results').innerHTML = found
      .map(({ group, section, item }, i) => {
        const where = item ? [group.title, section && section.title].filter((x, j, a) => x && a.indexOf(x) === j).join(' › ') : group.sub || '';
        return `<button class="nrow" role="listitem" data-i="${i}"><span class="ico" style="--tint:${group.tint}">${icon(group.icon)}</span><span class="nl"><span class="nt">${SL.esc(item ? item.label : group.title)}</span><span class="nh crumb">${SL.esc(
          where
        )}</span></span><svg class="icon nchev"><use href="#i-right"/></svg></button>`;
      })
      .join('');
  }
  search.addEventListener('input', renderSearch);
  search.addEventListener('focus', () => {
    // Give the results room: the search field moves to the top of the page.
    const sc = $('homeScroll');
    const y = $('settingsHead').offsetTop - 8;
    if (sc.scrollTop < y) sc.scrollTo({ top: y, behavior: reduced() ? 'auto' : 'smooth' });
  });
  search.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && found.length) {
      e.preventDefault();
      $('results').querySelector('.nrow').click();
    } else if (e.key === 'Escape' && search.value) {
      e.preventDefault();
      e.stopPropagation();
      search.value = '';
      renderSearch();
    }
  });
  $('searchClear').onclick = (e) => {
    e.preventDefault();
    search.value = '';
    renderSearch();
    search.focus();
  };
  $('results').addEventListener('click', (e) => {
    const b = e.target.closest('[data-i]');
    if (!b) return;
    const f = found[+b.dataset.i];
    if (f) openGroup(f.group.id, f.item, e.detail === 0);
  });

  // ------------------------------------------------------------ keyboard: Esc goes back, arrows move through rows
  const FOCUSABLE = 'button:not([disabled]), input:not([disabled]):not([type=hidden]), select:not([disabled]), a[href], textarea';
  const visible = (el) => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length) && !el.closest('[hidden],[inert]');
  function move(dir) {
    const page = top().el;
    const list = [...page.querySelectorAll(FOCUSABLE)].filter((el) => {
      if (!visible(el) && !(el.type === 'checkbox' && visible(el.parentNode))) return false;
      const sg = el.closest('.seg');
      if (sg) return el === (sg.querySelector('button.on') || sg.querySelector('button'));
      return !el.closest('.tip');
    });
    if (!list.length) return;
    const a = document.activeElement;
    let i = list.indexOf(a);
    if (i < 0 && a && a.closest('.seg')) i = list.indexOf(a.closest('.seg').querySelector('button.on') || a.closest('.seg').querySelector('button'));
    const next = list[i < 0 ? (dir > 0 ? 0 : list.length - 1) : Math.max(0, Math.min(list.length - 1, i + dir))];
    next.focus();
    (next.closest('.sx-row,.nrow,.ctl,.tabst,.top') || next).scrollIntoView({ block: 'nearest' });
  }
  document.addEventListener('keydown', (e) => {
    if (SL.LangSheet.isOpen() || SL.Palette.isOpen() || ui.isListening() || e.defaultPrevented) return;
    const t = e.target;
    const typing = t.matches && t.matches('input:not([type=checkbox]):not([type=range]), select, textarea');
    if (e.key === 'Escape') {
      if (stack.length > 1) {
        e.preventDefault();
        pop();
      }
      return;
    }
    if (e.altKey || e.ctrlKey || e.metaKey) {
      if ((e.metaKey || e.ctrlKey) && !e.altKey && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        SL.Palette.open({ full: true, go: openPage, left: close, openSetting: (f) => openGroup(f.group.id, f.item), onLang: languageChanged });
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'f' && stack.length === 1) {
        e.preventDefault();
        search.focus();
      }
      return;
    }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      if (t.matches('select, input[type=range], input[type=number], textarea') || (typing && t !== search)) return;
      e.preventDefault();
      move(e.key === 'ArrowDown' ? 1 : -1);
      return;
    }
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      const sg = t.closest && t.closest('.seg');
      if (sg) {
        const bs = [...sg.querySelectorAll('button:not([disabled])')];
        const i = bs.indexOf(t) + (e.key === 'ArrowRight' ? 1 : -1);
        if (bs[i]) {
          e.preventDefault();
          bs[i].focus();
          bs[i].click();
        }
        return;
      }
      if (typing || t.matches('input[type=range]')) return;
      if (e.key === 'ArrowLeft' && stack.length > 1) {
        e.preventDefault();
        pop();
      } else if (e.key === 'ArrowRight' && t.matches('.nrow[data-group], #results .nrow')) {
        e.preventDefault();
        t.click();
      }
      return;
    }
    // Type to search: a letter on the home page goes into the search field.
    if (stack.length === 1 && !typing && e.key.length === 1 && /\S/.test(e.key) && t !== search && e.key !== ' ') {
      search.focus();
    }
  });

  // ------------------------------------------------------------ actions from settings rows
  function download(name, text, type) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([text], { type }));
    a.download = name;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 20000);
  }
  // The same as the settings page: never in a backup file are the sync token and bookkeeping,
  // word change times (wt:<lang>), the Anki queue and the update-check cache.
  const notBackedUp = (k) => k === 'ankiQueue' || k === 'syncConfig' || k === 'syncState' || k === 'syncSettingsTs' || k === 'updateCheck' || k.startsWith('wt:') || k.startsWith('sync');

  async function onAction(id, btn) {
    const sub = btn && btn.querySelector('.sx-h');
    if (id === 'cardDesign') return openOptions('anki');
    if (id === 'reader') return openPage('reader/reader.html');
    if (id === 'browserShortcuts') {
      if (isFirefox) {
        if (sub) sub.textContent = 'Open about:addons → ⚙ → Manage Extension Shortcuts';
        return;
      }
      return openUrl('chrome://extensions/shortcuts');
    }
    if (id === 'backupSave') {
      const local = await api.storage.local.get(null);
      for (const k of Object.keys(local)) if (notBackedUp(k)) delete local[k];
      const data = { app: 'subling', version: 1, exportedAt: new Date().toISOString(), settings: SL.settingsWithoutSecrets(await SL.getSettings()), local };
      download(`subling-backup-${new Date().toISOString().slice(0, 10)}.json`, JSON.stringify(data), 'application/json');
      return;
    }
    if (id === 'backupRestore') return openOptions('backup');
    if (id === 'settingsReset') {
      await api.storage.sync.set({ settings: { onboarded: true } });
      S = await SL.getSettings();
      ui.update(Object.assign({}, S));
      renderAll();
      return;
    }
    if (id === 'guide') return openOptions('welcome');
    if (id === 'feedback') return openUrl('https://github.com/dynnx/subling/issues/new');
    if (id === 'source') return openUrl('https://github.com/dynnx/subling');
    if (id === 'fullSettings') return openOptions('');
  }

  // ------------------------------------------------------------ custom rows
  const h = (html) => {
    const t = document.createElement('template');
    t.innerHTML = html.trim();
    return t.content.firstChild;
  };

  /** Anki: connection state, Connect, and cards waiting to be sent. */
  function customAnki(el) {
    el.innerHTML = `<div class="sx-row"><span class="dot" data-a="dot"></span><span class="sx-l"><span class="sx-t" data-a="state">Checking Anki…</span><span class="sx-h">Needs Anki open with the AnkiConnect add-on (code 2055492159).</span></span><button class="btn sm primary" data-a="connect">Connect</button></div>
<div class="sx-row"><span class="sx-l"><span class="sx-t num" data-a="queue">No cards waiting</span><span class="sx-h">When Anki is closed, cards are kept here and sent when it opens.</span></span><button class="btn sm" data-a="send" hidden>Send now</button></div>`;
    const q = (k) => el.querySelector(`[data-a="${k}"]`);
    const state = (ok, text) => {
      q('dot').className = 'dot ' + (ok ? 'ok' : 'bad');
      q('state').textContent = text;
    };
    async function queue() {
      const n = await SL.send('anki.queue').catch(() => 0);
      q('queue').textContent = n ? `${n.toLocaleString()} card${n === 1 ? '' : 's'} waiting` : 'No cards waiting';
      q('send').hidden = !n;
    }
    async function refresh() {
      queue();
      try {
        const v = await SL.send('anki.call', { action: 'version' });
        state(true, `Connected · AnkiConnect v${v}`);
      } catch (e) {
        state(false, /refused|permission|valid api key/i.test(e.message) ? 'Press Connect and allow Subling in Anki' : 'Not connected');
      }
    }
    q('connect').onclick = async () => {
      q('state').textContent = 'Connecting… (check Anki for a permission dialog)';
      try {
        const info = await SL.send('anki.connect');
        state(true, `Connected · AnkiConnect v${info.version}`);
        anki();
      } catch (e) {
        state(false, e.message);
      }
    };
    q('send').onclick = async () => {
      q('send').disabled = true;
      try {
        const r = await SL.send('anki.flush');
        q('queue').textContent = `Sent ${r.sent}${r.pending ? `, ${r.pending} still waiting` : ''}${r.failed ? `, ${r.failed} failed (${r.errors[0]})` : ''}`;
        q('send').hidden = !r.pending;
      } catch (e) {
        q('queue').textContent = e.message;
      }
      q('send').disabled = false;
    };
    refresh();
  }

  /** Sites where Subling is off, each with a button to turn it back on. */
  function customSites(el) {
    return (s) => {
      const list = s.disabledSites || [];
      el.innerHTML = list.length
        ? list
            .map(
              (x) =>
                `<div class="sx-row"><span class="sx-l"><span class="sx-t ell">${SL.esc(x)}</span></span><button class="btn sm" data-site="${SL.esc(x)}" aria-label="Turn Subling back on for ${SL.esc(x)}">Turn on</button></div>`
            )
            .join('')
        : '<div class="sx-empty">None. Turn Subling off for a site from “This site” on the first page.</div>';
      el.querySelectorAll('[data-site]').forEach(
        (b) => (b.onclick = () => ui.save({ disabledSites: (ui.S.disabledSites || []).filter((x) => x !== b.dataset.site) }))
      );
    };
  }

  function customMadeSites(el) {
    return (s) => {
      const list = s.madeSites || [];
      el.innerHTML = list.length
        ? list.map((x) => `<div class="sx-row"><span class="sx-l"><span class="sx-t ell">${SL.esc(x)}</span><span class="sx-h">Starts by itself</span></span><button class="btn sm" data-site="${SL.esc(x)}" aria-label="Stop making subtitles by themselves on ${SL.esc(x)}">Remove</button></div>`).join('')
        : '<div class="sx-empty">They start when you ask. To have a site start them by itself, turn on “Always” in the subtitles menu on one of its videos.</div>';
      el.querySelectorAll('[data-site]').forEach((b) => (b.onclick = () => ui.save({ madeSites: (ui.S.madeSites || []).filter((x) => x !== b.dataset.site) })));
    };
  }

  /** Words corrected on the video (content/fixes.js): settings.madeFixes, { lang: { channel: { heard: right } } }. */
  function customMadeFixes(el) {
    return (s) => {
      const list = [];
      for (const [lang, by] of Object.entries(s.madeFixes || {})) for (const [key, m] of Object.entries(by || {})) for (const [heard, right] of Object.entries(m || {})) list.push({ lang, key, heard, right });
      list.reverse();
      el.innerHTML = list.length
        ? list
            .map(
              (x, i) =>
                `<div class="sx-row"><span class="sx-l"><span class="sx-t ell">${SL.esc(x.heard)} → ${SL.esc(x.right)}</span><span class="sx-h">${SL.esc(SL.langName(x.lang))}, ${
                  x.key === '*' ? 'everywhere' : SL.esc(x.key.startsWith('youtube:') ? 'one YouTube channel' : x.key.split(':')[1])
                }</span></span><button class="btn sm" data-i="${i}" aria-label="Forget the correction of ${SL.esc(x.heard)}">Remove</button></div>`
            )
            .join('')
        : '<div class="sx-empty">No corrected words yet. When a word of a made line is wrong, point at the line and press the pencil beside it.</div>';
      el.querySelectorAll('[data-i]').forEach(
        (b) =>
          (b.onclick = () => {
            const x = list[+b.dataset.i];
            const next = structuredClone(ui.S.madeFixes || {});
            if (!next[x.lang] || !next[x.lang][x.key]) return;
            delete next[x.lang][x.key][x.heard];
            if (!Object.keys(next[x.lang][x.key]).length) delete next[x.lang][x.key];
            if (!Object.keys(next[x.lang]).length) delete next[x.lang];
            ui.save({ madeFixes: next });
          })
      );
    };
  }

  /** The browser's own shortcuts for Subling (manifest commands). */
  function customCommands(el) {
    (async () => {
      let cmds = [];
      try {
        cmds = (await api.commands.getAll()).filter((c) => c.name && !c.name.startsWith('_'));
      } catch {}
      const caps = (sc) => (isMac && !/\+/.test(sc) ? [...sc] : sc.split('+')).map((k) => `<kbd>${SL.esc(k)}</kbd>`).join('');
      el.innerHTML = cmds.length
        ? cmds
            .map(
              (c) =>
                `<div class="sx-row"><span class="sx-l"><span class="sx-t">${SL.esc(c.description || c.name)}</span></span><span class="sx-kfixed">${c.shortcut ? caps(c.shortcut) : '<span class="sx-off">Not set</span>'}</span></div>`
            )
            .join('')
        : '<div class="sx-empty">Shortcuts can be set in the browser’s extension settings.</div>';
    })();
  }

  /** Sync through a secret GitHub gist (the same messages as the settings page's Sync section). */
  function customSync(el) {
    const TOKEN_URL = 'https://github.com/settings/personal-access-tokens/new';
    el.innerHTML = `<div data-y="off">
  <div class="sx-row sx-stack"><span class="sx-l"><span class="sx-t">Connect GitHub</span><span class="sx-h">Keep your word list, settings, bookmarks and cards made on your phone in step between browsers and the Subling iPhone app. Everything goes to a secret gist in your own GitHub account.</span></span>
    <ol class="sx-steps"><li><a href="${TOKEN_URL}" target="_blank" rel="noopener">Create a fine-grained token</a> on GitHub. Under <b>Account permissions</b>, set <b>Gists</b> to <b>Read and write</b>.</li><li>Paste it here and choose Connect. Use the same token on your other browsers and in the iPhone app.</li></ol>
    <div class="sx-tokenrow"><input type="password" data-y="token" placeholder="github_pat_…" autocomplete="off" spellcheck="false" aria-label="GitHub token"><button class="btn sm primary" data-y="connect">Connect</button></div>
    <span class="sx-h">The token stays in this browser only and is sent to nobody but GitHub.</span>
  </div>
</div>
<div data-y="on" hidden>
  <div class="sx-row"><span class="dot" data-y="dot"></span><span class="sx-l"><span class="sx-t" data-y="state">Connected</span><span class="sx-h num" data-y="last">Never</span></span><button class="btn sm primary" data-y="now">Sync now</button></div>
  <div class="sx-row"><dl class="sx-facts grow"><dt>Account</dt><dd data-y="login">—</dd><dt>Words synced</dt><dd class="num" data-y="words">0</dd><dt>Gist</dt><dd data-y="gist">—</dd></dl></div>
  <div class="sx-row"><span class="sx-l"><span class="sx-h">Syncs when the browser starts, half a minute after you change a word, and every 15 minutes. If two devices change the same word, the later change wins.</span></span></div>
  <button class="sx-row sx-action danger" data-y="disc"><span class="sx-l"><span class="sx-t">Disconnect</span></span></button>
</div>
<div class="sx-row" data-y="msgrow" hidden><span class="sx-msg" data-y="msg" role="status" aria-live="polite"></span></div>`;
    el.querySelectorAll('a[target]').forEach((a) => a.addEventListener('click', () => setTimeout(close, 50)));
    const q = (k) => el.querySelector(`[data-y="${k}"]`);
    const ago = (ts) => {
      if (!ts) return 'Never';
      const s = Math.round((Date.now() - ts) / 1000);
      if (s < 45) return 'Just now';
      if (s < 3600) return Math.round(s / 60) + ' min ago';
      if (s < 86400) return Math.round(s / 3600) + ' h ago';
      return new Date(ts).toLocaleString();
    };
    const msg = (text, bad) => {
      q('msg').textContent = text || '';
      q('msg').className = 'sx-msg' + (bad ? ' bad' : '');
      q('msgrow').hidden = !text;
    };
    const summary = (r) => {
      if (!r || r.skipped) return 'Up to date.';
      const parts = [];
      if (r.pulled) parts.push(`${r.pulled} word${r.pulled === 1 ? '' : 's'} updated here`);
      if (r.pushed) parts.push(`${r.pushed} sent`);
      if (r.cards) parts.push(`${r.cards} card${r.cards === 1 ? '' : 's'} from your phone`);
      return parts.length ? 'Synced: ' + parts.join(', ') + '.' : 'Synced. Everything was already up to date.';
    };
    async function render() {
      let st;
      try {
        st = await SL.send('sync.status');
      } catch (e) {
        msg(e.message, true);
        return;
      }
      // A token GitHub no longer takes: connecting again is right here, without disconnecting first.
      q('off').hidden = !!st.connected && !st.signinAgain;
      q('on').hidden = !st.connected;
      if (!st.connected) return;
      q('login').textContent = st.login ? '@' + st.login : st.fromApp ? 'From the Subling app' : '—';
      q('last').textContent = 'Last sync: ' + (st.busy ? 'Syncing…' : ago(st.lastSync));
      q('words').textContent = Number(st.words || 0).toLocaleString();
      const g = q('gist');
      if (st.gistUrl && /^https:\/\/gist\.github\.com\//.test(st.gistUrl)) g.innerHTML = `<a href="${SL.esc(st.gistUrl)}" target="_blank" rel="noopener">Subling sync</a> <span class="muted">(secret)</span>`;
      else g.textContent = 'Not created yet';
      q('dot').className = 'dot ' + (st.lastError ? 'bad' : st.lastSync ? 'ok' : '');
      q('state').textContent = st.signinAgain ? 'Sign in again' : st.lastError ? 'Sync problem' : 'Connected';
      q('now').hidden = !!st.signinAgain;
      if (st.lastError) msg(st.lastError, true);
    }
    async function busy(btn, label, fn) {
      const was = btn.textContent;
      btn.disabled = true;
      btn.textContent = label;
      try {
        await fn();
      } finally {
        btn.disabled = false;
        btn.textContent = was;
      }
    }
    q('connect').onclick = () =>
      busy(q('connect'), 'Connecting…', async () => {
        const token = q('token').value.trim();
        if (!token) {
          msg('Paste a GitHub token first.', true);
          q('token').focus();
          return;
        }
        msg('Checking the token with GitHub…');
        try {
          const r = await SL.send('sync.config.set', { token });
          q('token').value = '';
          msg(summary(r));
        } catch (e) {
          msg(e.message, true);
        }
        await render();
      });
    q('token').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') q('connect').click();
    });
    q('now').onclick = () =>
      busy(q('now'), 'Syncing…', async () => {
        try {
          const r = await SL.send('sync.now');
          await render();
          msg(summary(r));
        } catch (e) {
          await render();
          msg(e.message, true);
        }
      });
    // confirm() doesn't show in a popup: the row asks again in place.
    let armT = 0;
    q('disc').onclick = async () => {
      const t = q('disc').querySelector('.sx-t');
      if (!q('disc').classList.contains('arm')) {
        q('disc').classList.add('arm');
        t.textContent = 'Tap again to stop syncing this browser';
        armT = setTimeout(() => {
          q('disc').classList.remove('arm');
          t.textContent = 'Disconnect';
        }, 3500);
        return;
      }
      clearTimeout(armT);
      q('disc').classList.remove('arm');
      t.textContent = 'Disconnect';
      try {
        await SL.send('sync.disconnect');
      } catch (e) {
        msg("Couldn't disconnect: " + e.message, true);
        return;
      }
      msg('Disconnected. Your words stay here and in the gist; the token is removed from this browser.');
      render();
    };
    const onStore = (changes, area) => {
      if (!el.isConnected) return api.storage.onChanged.removeListener(onStore);
      if (area === 'local' && (changes.syncState || changes.syncConfig)) render();
    };
    api.storage.onChanged.addListener(onStore);
    render();
  }

  /** Version, licence, data sources and privacy. */
  function customAbout(el) {
    el.appendChild(
      h(`<div class="sx-row sx-about"><span class="sx-l">
  <p><b>Subling</b> <span class="num">v${SL.esc(version)}</span> — free for everyone, no limits, open source.</p>
  <p>Dictionary data from Wiktionary (CC BY-SA), example sentences from Tatoeba (CC BY 2.0 FR), Japanese entries from Jisho (JMdict, CC BY-SA). Translations and pronunciation from Google Translate unless you choose another service.</p>
  <p>Privacy: Subling has no account and no server. Words you look up and subtitle lines go only to the dictionary and translation services above, and cards only to your own Anki.</p>
</span></div>`)
    );
  }

  // ------------------------------------------------------------ live updates
  function renderAll() {
    renderHeader();
    renderKnown();
    renderControls();
    $('enabled').checked = S.enabled;
    showOn(S.enabled);
    renderTheme();
    loadCards();
    today();
    if (!$('deckRow').hidden && $('deckNew').hidden) deckRow();
  }
  SL.onSettings((s) => {
    S = s;
    renderAll();
  });
  api.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local') return;
    if (Object.keys(changes).some((k) => k.startsWith('w:'))) loadWordCounts();
    if (changes.bookmarks) loadBookmarks();
    if (changes.deck) loadCards();
    if (changes.activity) today();
  });

  renderAll();
  loadWordCounts();
  loadBookmarks();
  loadCards();
  today();
  tabState();
  captureRow();
  anki();

  // ?page=<group> opens a settings page straight away (links from elsewhere, and tests).
  const startPage = new URLSearchParams(location.search).get('page');
  if (startPage && GROUPS.some((g) => g.id === startPage)) openGroup(startPage);
})();
