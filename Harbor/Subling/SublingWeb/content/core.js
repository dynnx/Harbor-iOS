/* Subling — content-script core: page bridge, word cache, overlay root, toasts, icons. */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const api = SL.api;

  // ---------------- one copy per page ----------------
  // When Subling updates (or is reloaded), the browser stops the old copy's link to the extension
  // but leaves its code running in tabs that were open, and the background adds the new copy to
  // those tabs (background.js, refreshOpenTabs). The old copy's overlay is put away here, and a
  // copy that finds its extension gone takes itself off the page (SL.retire, from main.js).
  SL.lateStart = !!document.readyState && document.readyState !== 'loading'; // added to an open tab, not at page load
  SL.dead = false;
  SL.alive = () => {
    try {
      return !!(api && api.runtime && api.runtime.id);
    } catch {
      return false;
    }
  };
  if (!g.__sublingContent && typeof document.querySelectorAll === 'function') {
    document.querySelectorAll('subling-ui').forEach((old) => {
      old.style.setProperty('display', 'none', 'important'); // stays hidden if the old copy puts it back
      old.remove();
    });
  }

  // ---------------- errors (Check this tab → Copy report lists the last few) ----------------
  // Subling's own uncaught errors and unhandled rejections on this page, with where they came from.
  SL.errors = SL.errors || [];
  SL.noteError = (e, where) => {
    try {
      const msg = String((e && e.message) || e || '').slice(0, 300);
      const stack = String((e && e.stack) || where || '')
        .replace(/(chrome|moz|safari-web)-extension:\/\/[^/]+\//g, '')
        .split('\n')
        .filter((l) => /\.js:\d/.test(l))
        .slice(0, 4)
        .map((l) => l.trim());
      const v = SL.api && SL.alive() ? SL.api.runtime.getManifest().version : 'old copy';
      SL.errors.push({ msg, stack, where: where || '', v, t: Math.round(performance.now() / 1000) });
      if (SL.errors.length > 8) SL.errors.splice(0, SL.errors.length - 8);
    } catch {}
  };
  if (!g.__sublingErrHook && typeof addEventListener === 'function') {
    g.__sublingErrHook = true;
    const ours = (s) => /(chrome|moz|safari-web)-extension:/.test(String(s || ''));
    addEventListener('error', (e) => {
      if (ours(e.filename) || ours(e.error && e.error.stack)) SL.noteError(e.error || e.message, `${String(e.filename || '').replace(/^.*-extension:\/\/[^/]+\//, '')}:${e.lineno}`);
    });
    addEventListener('unhandledrejection', (e) => {
      const r = e.reason;
      if (ours(r && r.stack)) SL.noteError(r, 'promise');
    });
  }

  // ---------------- bridge to the page (MAIN world) ----------------
  const pending = new Map();
  const pageListeners = new Set();
  let early = []; // page messages that arrive before anyone listens (main.js awaits settings first)
  let seq = 0;
  document.addEventListener('subling:page', (e) => {
    let msg;
    try {
      msg = JSON.parse(e.detail);
    } catch {
      return;
    }
    if (msg.kind === 'reply') {
      const p = pending.get(msg.id);
      if (p) {
        pending.delete(msg.id);
        p(msg.data);
      }
      return;
    }
    if (early) {
      if (early.length < 500) early.push(msg);
      return;
    }
    pageListeners.forEach((fn) => {
      try {
        fn(msg);
      } catch (err) {
        console.warn('[Subling]', err);
      }
    });
  });

  SL.page = {
    on(fn) {
      pageListeners.add(fn);
      if (early) {
        const q = early;
        early = null;
        setTimeout(() =>
          q.forEach((msg) => {
            try {
              fn(msg);
            } catch (err) {
              console.warn('[Subling]', err);
            }
          })
        );
      }
      return () => pageListeners.delete(fn);
    },
    call(cmd, data, timeout = 4000) {
      const id = 'c' + ++seq;
      return new Promise((resolve) => {
        const t = setTimeout(() => {
          pending.delete(id);
          resolve(null);
        }, timeout);
        pending.set(id, (d) => {
          clearTimeout(t);
          resolve(d);
        });
        document.dispatchEvent(new CustomEvent('subling:cmd', { detail: JSON.stringify(Object.assign({ id, cmd }, data || {})) }));
      });
    },
  };

  // ---------------- settings snapshot ----------------
  SL.S = Object.assign({}, SL.DEFAULTS);
  // The language of this tab alone (main.js: a stream in another language you study): everything
  // here reads it as the learning language, and it is never saved. '' most of the time.
  let saved = SL.S;
  let tabLang = '';
  const withTab = (s) => (tabLang && !SL.sameLang(tabLang, s.targetLang) && !SL.sameLang(tabLang, s.nativeLang) ? Object.assign({}, s, { targetLang: tabLang }) : s);
  SL.tabLang = () => (SL.S.targetLang === saved.targetLang ? '' : SL.S.targetLang);
  /** The learning language as saved, whatever this tab uses. */
  SL.savedLang = () => saved.targetLang;
  SL.setTabLang = (code) => {
    code = SL.normLang(code || '');
    if (code === tabLang) return false;
    const was = SL.S.targetLang;
    tabLang = code;
    if (withTab(saved).targetLang === was) return false;
    takeSettings(saved);
    return true;
  };
  const settingsListeners = new Set();
  SL.loadSettings = async () => {
    SL.S = withTab((saved = await SL.getSettings()));
    await devOpen;
    return SL.S;
  };
  SL.onSettings((s) => takeSettings(s));
  function takeSettings(all) {
    const s = withTab((saved = all));
    SL.S = s;
    // A copy: listeners added while this runs (a new player) start with the next change; one
    // removed by an earlier listener (a player destroyed) is skipped; one failing stops no other.
    for (const fn of [...settingsListeners]) {
      if (!settingsListeners.has(fn)) continue;
      try {
        fn(s);
      } catch (e) {
        console.warn('[Subling] settings', e);
        SL.noteError(e, 'settings');
      }
    }
  }
  SL.watchSettings = (fn) => {
    settingsListeners.add(fn);
    return () => settingsListeners.delete(fn);
  };

  // ---------------- word status cache ----------------
  const NEW = 0,
    LEARNING = 1,
    KNOWN = 2,
    IGNORED = 3;
  const countKnown = (map) => {
    let n = 0;
    for (const k in map || {}) if (map[k] === KNOWN) n++;
    return n;
  };
  const famCache = new Map(); // lang -> Promise<Map form → base | null>
  let famOn = null;
  SL.watchSettings((s) => {
    const on = s.wordFamilies !== false;
    if (famOn === on) return;
    famOn = on;
    if (!on) {
      if (Words.fam) {
        Words.fam = null;
        Words.emit();
      }
    } else Words.loadFamilies();
  });
  // The word level (settings.knownLevel): its most common words count as known.
  SL.watchSettings(() => Words.loadLevel());
  const levelCache = new Map(); // 'lang:n' -> Promise<Set | null>
  const levelTries = new Map(); // 'lang:n' -> times nothing came
  const Words = {
    NEW,
    LEARNING,
    KNOWN,
    IGNORED,
    lang: null,
    map: SL.wordMap(),
    /** wt:<lang>: when each word last changed (a time without a status: set back to New by hand). */
    times: SL.wordMap(),
    /** Word families of the loaded language: Map form → base form, or null (none, or turned off). */
    fam: null,
    _inh: null,
    /** The most common words the word level counts as known (a Set), or null. */
    levelSet: null,
    levelN: 0,
    listeners: new Set(),
    async use(lang) {
      lang = SL.normLang(lang);
      if (this.lang === lang) return;
      this.lang = lang;
      this.fam = null;
      this.levelSet = null;
      this.levelN = 0;
      const key = 'w:' + lang;
      const got = await api.storage.local.get([key, 'wt:' + lang]);
      if (this.lang !== lang) return;
      // Without a prototype: "constructor" is a word, not Object.prototype.constructor.
      this.map = SL.wordMap(got[key]);
      this.times = SL.wordMap(got['wt:' + lang]);
      this.emit();
      this.loadFamilies();
      this.loadLevel();
    },
    /** Fetches the word level's common words for the loaded language (again when the level changes). */
    loadLevel() {
      const lang = this.lang;
      if (!lang || !SL.S) return;
      const n = SL.levelWords(SL.S, lang);
      if (n === this.levelN) return;
      this.levelN = n;
      if (!n) {
        if (this.levelSet) {
          this.levelSet = null;
          this.emit();
        }
        return;
      }
      const ck = lang + ':' + n;
      if (!levelCache.has(ck)) {
        levelCache.set(
          ck,
          SL.send('words.top', { lang, n }).then(
            (r) => (r && Array.isArray(r.words) && r.words.length ? new Set(r.words) : null),
            () => {
              levelCache.delete(ck);
              return null;
            }
          )
        );
      }
      levelCache.get(ck).then((set) => {
        if (this.lang !== lang || this.levelN !== n) return;
        clearTimeout(this._levelRetry);
        if (set) levelTries.delete(ck);
        else {
          // Nothing came (the background asleep or busy, the frequency list not downloaded yet):
          // not kept, and asked again a little later, three times at most.
          levelCache.delete(ck);
          this.levelN = 0;
          const tries = (levelTries.get(ck) || 0) + 1;
          levelTries.set(ck, tries);
          if (tries <= 3) this._levelRetry = setTimeout(() => this.lang === lang && this.loadLevel(), 5000 * tries * tries);
        }
        if (set === this.levelSet) return;
        this.levelSet = set;
        this.emit();
      });
    },
    /** A word known only through the word level: no status of its own or from its family, never set back to New. */
    byLevel(k) {
      return !!(this.levelSet && !this.map[k] && !(k in this.times) && this.levelSet.has(k) && !this.inherited(k));
    },
    /** Fetches the language's word families (once per page and language) when they are on. */
    loadFamilies() {
      const lang = this.lang;
      if (!lang || this.fam || (SL.S && SL.S.wordFamilies === false)) return;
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
              return m;
            },
            () => {
              famCache.delete(lang);
              return null;
            }
          )
        );
      }
      famCache.get(lang).then((m) => {
        if (!m || !m.size || this.lang !== lang || (SL.S && SL.S.wordFamilies === false)) return;
        this.fam = m;
        this.emit();
      });
    },
    status(k) {
      const s = this.map[k];
      if (s) return s;
      const r = this.inherited(k);
      if (r) return r.status;
      return this.byLevel(k) ? KNOWN : NEW;
    },
    /** A word with no status of its own that takes its family's: { status, base }, else null. */
    inherited(k) {
      if (!this.fam || this.map[k]) return null;
      if (!this._inh) this._inh = SL.familyResolver(this.map, this.fam, this.times);
      return this._inh(k);
    },
    /** Known words in any language (the bar's count follows its flag, which may not be the
     *  language of the subtitles loaded): null until read from storage, then kept up to date. */
    _counts: {},
    knownIn(lang) {
      lang = SL.normLang(lang);
      if (!lang) return null;
      if (lang === this.lang) return this.known();
      if (lang in this._counts) return this._counts[lang];
      this._counts[lang] = null;
      const key = 'w:' + lang;
      api.storage.local.get(key).then(
        (r) => {
          this._counts[lang] = countKnown(r[key]);
          this.emit();
        },
        () => delete this._counts[lang]
      );
      return null;
    },
    /** How many words of the loaded language are known. */
    known() {
      if (this._known == null) {
        let n = 0;
        for (const v of Object.values(this.map)) if (v === KNOWN) n++;
        this._known = n;
      }
      return this._known;
    },
    async set(words, status, lang) {
      lang = SL.normLang(lang || this.lang);
      const list = (Array.isArray(words) ? words : [words]).map((w) => SL.normWord(w, lang)).filter(Boolean);
      if (!list.length) return;
      // New for a word that takes its family's status: kept New (a change time without a status).
      // Only the words that take it now; the background records the time just for those.
      // So does a word the word level counts as known.
      const explicit = !status && lang === this.lang ? list.filter((k) => this.inherited(k) || this.byLevel(k)) : [];
      if (lang === this.lang) {
        const now = Date.now();
        const ex = new Set(explicit);
        for (const k of list) {
          const was = this.map[k] || 0;
          if (status) this.map[k] = status;
          else delete this.map[k];
          // the same change times the background keeps: a status change, or an explicit New
          if (was !== (status || 0) || (ex.has(k) && !(k in this.times))) this.times[k] = now;
        }
        this.emit();
      }
      if (SL.sessionTap) SL.sessionTap('mark', { lang, words: list, status });
      await SL.send('words.set', { lang, words: list, status, explicit });
    },
    on(fn) {
      this.listeners.add(fn);
      return () => this.listeners.delete(fn);
    },
    emit() {
      this._known = null;
      this._inh = null;
      this.listeners.forEach((fn) => {
        try {
          fn();
        } catch (e) {
          console.warn('[Subling]', e);
          SL.noteError(e, 'words');
        }
      });
    },
  };
  api.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local') return;
    let changed = false;
    for (const lang in Words._counts) {
      const k = changes['w:' + lang];
      if (k) {
        Words._counts[lang] = countKnown(k.newValue);
        changed = true;
      }
    }
    const c = Words.lang && changes['w:' + Words.lang];
    if (c) {
      Words.map = SL.wordMap(c.newValue);
      changed = true;
    }
    const ct = Words.lang && changes['wt:' + Words.lang];
    if (ct) {
      Words.times = SL.wordMap(ct.newValue);
      changed = true;
    }
    if (changed) Words.emit();
  });
  SL.Words = Words;

  SL.statusClass = (k) => {
    const s = Words.status(k);
    return s === LEARNING ? 'st-learning' : s === KNOWN ? 'st-known' : s === IGNORED ? 'st-ignored' : 'st-new';
  };

  // ---------------- overlay root (shadow DOM) ----------------
  // A closed shadow root: the page's own scripts can't read the overlay (the colours of the words
  // in the subtitles say which ones you know; the transcript lists your new words) nor press its
  // buttons. Subling keeps the only reference. The end-to-end tests ask for an open one
  // (storage.local.devOpenShadow, which pages can't write) because Playwright can't see into a
  // closed root.
  let host = null;
  let shadow = null;
  let openShadow = false;
  const devOpen = Promise.resolve()
    .then(() => api && api.storage && api.storage.local.get('devOpenShadow'))
    .then((r) => (openShadow = !!(r && r.devOpenShadow === true)))
    .catch(() => {});
  function applyTheme() {
    if (!host) return;
    const s = SL.S;
    host.style.setProperty('--sl-new', s.colorNew);
    host.style.setProperty('--sl-learning', s.colorLearning);
    host.style.setProperty('--sl-accent', SL.accentColor ? SL.accentColor(s.accent) : '#0a84ff');
    applyPageLight();
  }
  SL.watchSettings(applyTheme);

  // On Subling's own pages (<html data-sl-page>, e.g. the Reader) the card follows the page's
  // theme: <html data-theme> when set, else the system. On websites it stays dark.
  let lightWatch = false;
  function pageLight() {
    const d = document.documentElement;
    if (!d || !d.hasAttribute('data-sl-page')) return false;
    const t = d.getAttribute('data-theme');
    if (t === 'light' || t === 'dark') return t === 'light';
    try {
      return !matchMedia('(prefers-color-scheme: dark)').matches;
    } catch {
      return false;
    }
  }
  function applyPageLight() {
    if (!host) return;
    host.classList.toggle('sl-light', pageLight());
    const d = document.documentElement;
    if (lightWatch || !d || !d.hasAttribute('data-sl-page')) return;
    lightWatch = true;
    try {
      new MutationObserver(applyPageLight).observe(d, { attributes: true, attributeFilter: ['data-theme'] });
      matchMedia('(prefers-color-scheme: dark)').addEventListener('change', applyPageLight);
    } catch {}
  }

  SL.root = function () {
    if (shadow && host.isConnected) return shadow;
    if (!host) {
      host = document.createElement('subling-ui');
      host.setAttribute('style', 'all:initial;position:fixed;inset:0;pointer-events:none;z-index:2147483647;display:block;contain:layout style;');
      shadow = host.attachShadow({ mode: openShadow ? 'open' : 'closed' });
      let ok = false;
      try {
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(SL.CSS);
        shadow.adoptedStyleSheets = [sheet];
        ok = true;
      } catch {}
      if (!ok) {
        const st = document.createElement('style');
        st.textContent = SL.CSS;
        shadow.appendChild(st);
      }
      applyTheme();
    }
    placeHost();
    return shadow;
  };

  /**
   * Where the overlay goes: inside the element in fullscreen (anything outside it is hidden), or the
   * page. A player that keeps its parts in a shadow root reports its outer element as the one in
   * fullscreen: the innermost one is found through the shadow roots, and an element with a shadow
   * root of its own gets the overlay in that root (a plain child shows only if the player slots it).
   */
  function hostParent(doc) {
    let fs = doc.fullscreenElement || doc.webkitFullscreenElement;
    for (let i = 0; fs && fs.shadowRoot && i < 10; i++) {
      const inner = fs.shadowRoot.fullscreenElement;
      if (!inner || inner === fs) break;
      fs = inner;
    }
    if (!fs || fs.tagName === 'VIDEO') return doc.documentElement;
    return fs.shadowRoot || fs;
  }
  SL.hostParent = hostParent;

  function placeHost() {
    if (!host || SL.dead) return;
    const parent = hostParent(document);
    if (host.parentNode !== parent) parent.appendChild(host);
  }
  document.addEventListener('fullscreenchange', placeHost, true);
  document.addEventListener('webkitfullscreenchange', placeHost, true);
  SL.placeHost = placeHost;
  SL.hostEl = () => host;
  SL.isOurs = (node) => !!(node && host && (node === host || (node.getRootNode && node.getRootNode() === shadow)));
  /**
   * An event's path as composedPath() gives it inside the overlay. A listener outside the overlay
   * (on window or document) sees a closed shadow root's events as coming from the host element
   * only, so the inner part is found again: the focused element for keys and focus, the element at
   * the pointer for mouse, pointer, touch and drag events.
   */
  SL.evPath = (e) => {
    const p = e.composedPath ? e.composedPath() : [e.target];
    if (!shadow || !host || p[0] !== host) return p;
    let t = null;
    try {
      const pointer = typeof e.clientX === 'number' && !/^(key|focus|blur|input|beforeinput|composition)/.test(e.type);
      t = pointer ? shadow.elementFromPoint(e.clientX, e.clientY) : shadow.activeElement;
    } catch {}
    if (!t || t === host || !t.getRootNode || t.getRootNode() !== shadow) return p;
    const inner = [];
    for (let n = t; n && n !== shadow; n = n.parentNode) inner.push(n);
    return inner.concat(shadow, p);
  };

  // ---------------- toast ----------------
  let toastTimer = null;
  SL.toast = function (text, kind) {
    const root = SL.root();
    let t = root.querySelector('.sl-toast');
    if (!t) {
      t = document.createElement('div');
      t.className = 'sl-toast';
      root.appendChild(t);
    }
    t.textContent = text;
    t.dataset.kind = kind || '';
    t.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => t.classList.remove('show'), kind === 'error' ? 4500 : 2200);
  };

  // ---------------- icons (stroke SVG, 20px grid) ----------------
  const P = {
    speaker: '<path d="M4 8h3l4-3.5v11L7 12H4z"/><path d="M14 7.5a3.5 3.5 0 0 1 0 5M16 5a7 7 0 0 1 0 10"/>',
    close: '<path d="M5 5l10 10M15 5L5 15"/>',
    plus: '<path d="M10 4v12M4 10h12"/>',
    check: '<path d="M4.5 10.5l3.5 3.5 7.5-8"/>',
    stop: '<rect x="4.5" y="4.5" width="11" height="11" rx="2"/>',
    wave: '<path d="M3 8.5v3M6.5 6v8M10 3.5v13M13.5 6v8M17 8.5v3"/>',
    voice: '<circle cx="7" cy="6.5" r="2.8"/><path d="M2 17c0-3 2.2-5 5-5s5 2 5 5"/><path d="M14.5 5a3.5 3.5 0 0 1 0 5M16.8 3a6.5 6.5 0 0 1 0 9"/>',
    mic: '<rect x="7.5" y="2.5" width="5" height="9.5" rx="2.5"/><path d="M4.5 9.5a5.5 5.5 0 0 0 11 0M10 15v2.5"/>',
    learn: '<circle cx="10" cy="10" r="7.5"/><path d="M10 6.2V10l2.5 1.7"/>',
    ignore: '<circle cx="10" cy="10" r="7.5"/><path d="m4.7 4.7 10.6 10.6"/>',
    prev: '<path d="M12.5 5l-5 5 5 5"/>',
    next: '<path d="M7.5 5l5 5-5 5"/>',
    replay: '<path d="M4 10a6 6 0 1 0 2-4.5"/><path d="M4 3.5V7h3.5"/>',
    loop: '<path d="M4.5 8.5V8a3 3 0 0 1 3-3h9"/><path d="m14 2.5 2.5 2.5L14 7.5"/><path d="M15.5 11.5v.5a3 3 0 0 1-3 3h-9"/><path d="m6 17.5-2.5-2.5L6 12.5"/>',
    pause: '<path d="M7 5v10M13 5v10"/>',
    list: '<path d="M7 6h9M7 10h9M7 14h9M4 6h.01M4 10h.01M4 14h.01"/>',
    gear: '<circle cx="10" cy="10" r="2.5"/><path d="M10 2.5v2M10 15.5v2M2.5 10h2M15.5 10h2M4.7 4.7l1.4 1.4M13.9 13.9l1.4 1.4M4.7 15.3l1.4-1.4M13.9 6.1l1.4-1.4"/>',
    translate: '<path d="M3 5h8M7 3v2M5 5c0 3 2 5.5 5 6.5M9 5c0 2.5-2 5.5-5 6.5"/><path d="M11 17l3-7 3 7M12 15h4"/>',
    copy: '<rect x="7" y="7" width="9" height="9" rx="1.5"/><path d="M4 13V5.5A1.5 1.5 0 0 1 5.5 4H13"/>',
    file: '<path d="M6 3h6l3 3v11H6z"/><path d="M12 3v3h3"/>',
    download: '<path d="M10 4v9M6 9.5l4 4 4-4M4 16h12"/>',
    eye: '<path d="M2.5 10s2.7-5 7.5-5 7.5 5 7.5 5-2.7 5-7.5 5-7.5-5-7.5-5z"/><circle cx="10" cy="10" r="2"/>',
    cards: '<rect x="3" y="6" width="11" height="10" rx="1.5"/><path d="M6 3.5h9.5A1.5 1.5 0 0 1 17 5v9"/>',
    play: '<path d="M7 5l8 5-8 5z"/>',
    search: '<circle cx="9" cy="9" r="5"/><path d="M13 13l4 4"/>',
    link: '<path d="M8.5 11.5l3-3M7 9l-2 2a2.5 2.5 0 0 0 3.5 3.5l2-2M13 11l2-2a2.5 2.5 0 0 0-3.5-3.5l-2 2"/>',
    minus: '<path d="M4 10h12"/>',
    autopause: '<path d="M3.5 6h8M3.5 10h5.5M3.5 14h5.5"/><path d="M13 10.5v6M16.5 10.5v6"/>',
    subs: '<rect x="2.5" y="4.5" width="15" height="11" rx="2"/><path d="M5.5 11.5h4M11.5 11.5h3M5.5 8.5h2M9.5 8.5h5"/>',
    chevUp: '<path d="M5 12.5l5-5 5 5"/>',
    lock: '<rect x="4.5" y="9" width="11" height="8" rx="1.8"/><path d="M7 9V6.5a3 3 0 0 1 6 0V9"/>',
    lockOpen: '<rect x="4.5" y="9" width="11" height="8" rx="1.8"/><path d="M7 9V6.5a3 3 0 0 1 5.8-1.1"/>',
    chevDown: '<path d="M5 7.5l5 5 5-5"/>',
    open: '<path d="M11 4h5v5M16 4l-7 7"/><path d="M14 12v3.5a1 1 0 0 1-1 1H4.5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1H8"/>',
    eyeOff: '<path d="M2.5 10s2.7-5 7.5-5 7.5 5 7.5 5-2.7 5-7.5 5-7.5-5-7.5-5z"/><circle cx="10" cy="10" r="2.2"/><path d="M3.5 3.5l13 13"/>',
    bookmark: '<path d="M6.5 3.5h7a1 1 0 0 1 1 1v12l-4.5-3.2-4.5 3.2v-12a1 1 0 0 1 1-1z"/>',
    pencil: '<path d="M4 16l.8-3.4 8.4-8.4a1.6 1.6 0 0 1 2.3 0l.3.3a1.6 1.6 0 0 1 0 2.3l-8.4 8.4L4 16z"/><path d="M11.8 5.6l2.6 2.6"/>',
    more: '<circle cx="5" cy="10" r="1.3" fill="currentColor" stroke="none"/><circle cx="10" cy="10" r="1.3" fill="currentColor" stroke="none"/><circle cx="15" cy="10" r="1.3" fill="currentColor" stroke="none"/>',
    mark: '<rect x="3" y="5" width="14" height="10" rx="2.5"/><path d="M6 9h5M6 12h8"/>',
    sliders: '<path d="M4 6h8M15 6h1M4 14h2M9 14h7"/><circle cx="13.5" cy="6" r="1.6"/><circle cx="7.5" cy="14" r="1.6"/>',
    keyboard: '<rect x="2.5" y="5.5" width="15" height="9" rx="1.8"/><path d="M5.5 8.5h.01M8.5 8.5h.01M11.5 8.5h.01M14.5 8.5h.01M6.5 11.5h7"/>',
    bookmarkOn: '<path d="M6.5 3.5h7a1 1 0 0 1 1 1v12l-4.5-3.2-4.5 3.2v-12a1 1 0 0 1 1-1z" fill="currentColor"/>',
  };
  SL.icon = (name, size = 18) =>
    `<svg class="ico" width="${size}" height="${size}" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${P[name] || ''}</svg>`;

  // ---------------- helpers ----------------
  SL.isTyping = (e) => {
    const path = SL.evPath(e);
    for (const el of path) {
      if (!el || !el.tagName) continue;
      const tag = el.tagName;
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || el.isContentEditable) return true;
    }
    return false;
  };

  // ---------------- keyboard hub ----------------
  // One window keydown listener in the capture phase, added at document_start before any page
  // script, so it runs ahead of YouTube's / Netflix's own shortcuts. Handlers run from the
  // highest priority down (lookup card 100, transcript 80, player 50, page reader 10); a handler
  // returns true when it used the key, and the hub then stops the event and swallows the
  // matching keypress / keyup (some players act on keyup).
  if (!SL.keys) {
    const handlers = [];
    const swallowed = new Set();
    const id = (e) => e.code || e.key;
    const stop = (e) => {
      e.preventDefault();
      e.stopPropagation();
      e.stopImmediatePropagation();
    };
    SL.keys = {
      add(fn, priority = 0) {
        const h = { fn, priority };
        handlers.push(h);
        handlers.sort((a, b) => b.priority - a.priority);
        return () => {
          const i = handlers.indexOf(h);
          if (i >= 0) handlers.splice(i, 1);
        };
      },
    };
    // Typing in Subling's own fields (transcript search, deck filter): the page must not see
    // the keys (YouTube would read "k" as play/pause, since the event reaches it retargeted to
    // our host element). The event is stopped here and a copy is sent inside the shadow root
    // only (composed: false), so our own field handlers still run; the browser's default
    // action (the text going into the field) is left alone.
    const fwd = new WeakSet();
    const shieldOwnTyping = (e) => {
      if (!e.isTrusted || fwd.has(e) || !SL.isTyping(e)) return false;
      const t = SL.evPath(e)[0];
      if (!SL.isOurs || !SL.isOurs(t) || t === SL.hostEl()) return false;
      e.stopImmediatePropagation(); // also keeps the page's own window listeners (added after ours) out
      try {
        const copy = new KeyboardEvent(e.type, {
          key: e.key,
          code: e.code,
          location: e.location,
          repeat: e.repeat,
          isComposing: e.isComposing,
          ctrlKey: e.ctrlKey,
          shiftKey: e.shiftKey,
          altKey: e.altKey,
          metaKey: e.metaKey,
          bubbles: true,
          cancelable: true,
          composed: false,
        });
        fwd.add(copy);
        t.dispatchEvent(copy);
        if (copy.defaultPrevented) e.preventDefault();
      } catch {}
      return true;
    };
    window.addEventListener(
      'keydown',
      (e) => {
        if (SL.dead || shieldOwnTyping(e)) return;
        // Only real key presses: a page can send itself made-up keydown events, and those must
        // not mark words, make cards, bookmark or record for it.
        if (!e.isTrusted) return;
        if (!handlers.length || e.isComposing || e.keyCode === 229 || SL.isTyping(e)) return;
        for (const h of handlers.slice()) {
          let used = false;
          try {
            used = h.fn(e) === true;
          } catch (err) {
            console.warn('[Subling]', err);
          }
          if (used) {
            stop(e);
            swallowed.add(id(e));
            return;
          }
        }
      },
      true
    );
    window.addEventListener(
      'keypress',
      (e) => {
        if (SL.dead || shieldOwnTyping(e)) return;
        if (swallowed.has(id(e))) stop(e);
      },
      true
    );
    window.addEventListener(
      'keyup',
      (e) => {
        if (SL.dead || shieldOwnTyping(e)) return;
        const k = id(e);
        if (!swallowed.has(k)) return;
        swallowed.delete(k);
        stop(e);
      },
      true
    );
    // A key released while the tab was in the background never sends keyup.
    window.addEventListener('blur', () => swallowed.clear(), true);
  }

  // Letter for a shortcut: the typed character, or for non-Latin layouts (Cyrillic, Greek,
  // Hebrew, Arabic, kana…) the Latin key in the same place, so shortcuts keep working while
  // the keyboard is switched to the language being learned.
  SL.keyChar = (e) => {
    const k = e.key && e.key.length === 1 ? e.key.toLowerCase() : e.key || '';
    if (k.length === 1 && !/[a-z0-9]/.test(k) && /[^\x00-\x7f]/.test(k)) {
      const m = /^Key([A-Z])$/.exec(e.code || '');
      if (m) return m[1].toLowerCase();
    }
    return k;
  };

  /**
   * Does a keydown match a key spec? Specs: "a", "Shift+W", "Alt+ArrowRight", "Ctrl+Shift+K".
   * Letters and digits are case-insensitive and found by the physical key too (Alt on a Mac
   * types "∂" for D; Cyrillic layouts type "в"), so shortcuts keep working on any layout.
   * Modifiers must match exactly; Shift is ignored for symbols that need it (e.g. "?").
   */
  SL.keyMatch = (e, spec) => {
    if (!spec || !e) return false;
    const parts = String(spec).split('+');
    let key = parts.pop();
    if (key === '' && parts.length) key = '+'; // "Shift++"
    const mods = parts.map((m) => m.trim().toLowerCase());
    const want = {
      shift: mods.includes('shift'),
      alt: mods.includes('alt') || mods.includes('option'),
      ctrl: mods.includes('ctrl') || mods.includes('control'),
      meta: mods.includes('meta') || mods.includes('cmd') || mods.includes('command'),
    };
    if (!!e.altKey !== want.alt || !!e.ctrlKey !== want.ctrl || !!e.metaKey !== want.meta) return false;
    if (key.length === 1) {
      const k = key.toLowerCase();
      if (/[a-z]/.test(k)) {
        if (!!e.shiftKey !== want.shift) return false;
        if (e.code === 'Key' + k.toUpperCase() && (e.altKey || e.ctrlKey || e.metaKey)) return true;
        return SL.keyChar(e) === k;
      }
      if (/[0-9]/.test(k)) {
        if (!!e.shiftKey !== want.shift) return false;
        return e.code === 'Digit' + k || e.code === 'Numpad' + k || e.key === k;
      }
      // Symbols: the typed character decides (Shift is part of typing it).
      return e.key === key && (!want.shift || e.shiftKey);
    }
    if (!!e.shiftKey !== want.shift) return false;
    const alias = { esc: 'Escape', space: ' ', left: 'ArrowLeft', right: 'ArrowRight', up: 'ArrowUp', down: 'ArrowDown', return: 'Enter' };
    const name = alias[key.toLowerCase()] || key;
    return e.key === name || (name === ' ' && e.code === 'Space');
  };

  /** "Shift+K" → "⇧K", "Alt+ArrowRight" → "⌥→" (Mac) / "Alt+→", "q" → "Q". */
  SL.keyLabel = (spec) => {
    if (!spec) return '';
    const mac = /Mac|iPhone|iPad/i.test((navigator && (navigator.platform || navigator.userAgent)) || '');
    const sym = mac ? { shift: '⇧', alt: '⌥', option: '⌥', ctrl: '⌃', control: '⌃', meta: '⌘', cmd: '⌘' } : { shift: 'Shift+', alt: 'Alt+', option: 'Alt+', ctrl: 'Ctrl+', control: 'Ctrl+', meta: 'Win+', cmd: 'Win+' };
    const names = { ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓', Enter: '↩', Escape: 'Esc', ' ': 'Space' };
    const parts = String(spec).split('+');
    const key = parts.pop();
    return parts.map((m) => sym[m.toLowerCase()] || m + '+').join('') + (names[key] || (key.length === 1 ? key.toUpperCase() : key));
  };

  SL.detectLang = (text) =>
    new Promise((resolve) => {
      try {
        if (!api.i18n || !api.i18n.detectLanguage) return resolve(null);
        api.i18n.detectLanguage(String(text).slice(0, 4000), (r) => {
          if (!r || !r.languages || !r.languages.length) return resolve(null);
          const best = r.languages.sort((a, b) => b.percentage - a.percentage)[0];
          resolve({ lang: SL.normLang(best.language), reliable: r.isReliable, pct: best.percentage });
        });
      } catch {
        resolve(null);
      }
    });

  // Quick script-based guess (instant, used before the async detector answers).
  SL.scriptGuess = (text) => {
    const s = String(text);
    const count = (re) => (s.match(re) || []).length;
    const kana = count(/[぀-ヿ]/g);
    const han = count(/[一-鿿]/g);
    const hangul = count(/[가-힯]/g);
    if (kana > 2) return 'ja';
    if (hangul > 2) return 'ko';
    if (han > 2) return 'zh-CN';
    if (count(/[฀-๿]/g) > 2) return 'th';
    if (count(/[؀-ۿ]/g) > 2) return 'ar';
    if (count(/[֐-׿]/g) > 2) return 'he';
    if (count(/[Ѐ-ӿ]/g) > 2) return 'ru';
    if (count(/[ऀ-ॿ]/g) > 2) return 'hi';
    if (count(/[Ͱ-Ͽ]/g) > 2) return 'el';
    return null;
  };

  SL.langFromUrl = (url) => {
    const u = String(url || '');
    let m =
      u.match(/[?&](?:lang|language|lc|tlang|locale)=([a-zA-Z]{2,3}(?:[-_][a-zA-Z0-9]{2,4})?)/) ||
      u.match(/[/_.-]((?:[a-z]{2,3})(?:[-_](?:[A-Z]{2}|Hans|Hant|419|[a-z]{4}))?)(?:[_.-](?:forced|sdh|cc|full|subs?|captions?))*\.(?:vtt|srt|ttml2?|dfxp|ass|xml)/) ||
      // HLS/DASH segments keep the language in the folder: …/text_en_cc/seg_12.vtt, …/subs/es-419/3.vtt
      u.match(/\/(?:(?:text|subs?|subtitles?|captions?|cc|tt|textstream)[_-])?((?:[a-z]{2,3})(?:[-_](?:[A-Z]{2}|Hans|Hant|419))?)(?:[_-](?:forced|sdh|cc|subs?))*\/[^/?#]*\.(?:vtt|webvtt|srt|ttml2?|dfxp|m4s|mp4)(?:[?#]|$)/);
    if (!m) return '';
    const code = SL.normLang(m[1]);
    return SL.LANGS.some((l) => l.code === code || l.code.split('-')[0] === code) ? code : '';
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
