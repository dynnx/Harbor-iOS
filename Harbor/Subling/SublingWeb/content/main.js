/* Subling — content controller: finds the video, gathers subtitle tracks from every source,
 * runs the overlay, answers the popup.
 */
(async function (g) {
  const SL = g.SL;
  if (g.__sublingContent) return;
  g.__sublingContent = true;
  const api = SL.api;

  // Pointer movement over the video wakes the bar. Listening on window in the capture phase, at
  // document_start, puts this ahead of every listener the page adds later: a site's player that
  // stops mouse events (stopPropagation in its own window listener) still lets this one run.
  // A tap on a touch screen wakes it too, a little longer, like the sites' own controls on phones.
  const wakeOpts = { capture: true, passive: true };
  window.addEventListener('mousemove', (e) => SL.player && !SL.dead && SL.player.onMouseMove(e), wakeOpts);
  window.addEventListener('pointerdown', (e) => e.pointerType !== 'mouse' && SL.player && !SL.dead && SL.player.onMouseMove(e, 4000), wakeOpts);

  await SL.loadSettings();
  const site = SL.sites.detect(location.hostname);
  let player = null;

  const disabledHere = () => !SL.S.enabled || (SL.S.disabledSites || []).includes(location.hostname);

  SL.siteHint = (S) => {
    const lang = SL.langName(S.targetLang);
    switch (site.id) {
      case 'youtube':
        return `Looking for ${lang} captions on this video…`;
      case 'netflix':
        return 'Netflix subtitles load when the episode starts playing.';
      case 'tubi':
        // Tubi lists each film's subtitles: say so when it has none, instead of asking to turn them on.
        if (TB.none()) return 'Tubi has no subtitles for this video. If you have a subtitle file, drop it onto the video.';
        return `Turn on subtitles in the player, or drop a subtitle file onto the video.`;
      case 'crunchyroll':
      case 'hulu':
      case 'disney':
      case 'prime':
      case 'max':
        return `Turn on ${lang} subtitles in the player once. Subling picks them up and adds the translation.`;
      default:
        return `Turn on subtitles in the player, or drop a subtitle file onto the video.`;
    }
  };

  // ------------------------------------------------------------ page key (video identity)
  function pageKey() {
    try {
      const u = new URL(location.href);
      if (site.id === 'youtube') return u.searchParams.get('v') || (u.pathname.match(/\/(?:shorts|embed|live)\/([\w-]{6,})/) || [])[1] || u.pathname;
      if (site.id === 'netflix') return (u.pathname.match(/\/watch\/(\d+)/) || [])[1] || u.pathname;
      return u.pathname + (site.id === 'generic' ? '' : u.search);
    } catch {
      return location.href;
    }
  }
  let curKey = pageKey();
  SL.pageKey = pageKey;

  function onNavigate() {
    if (SL.dead) return; // retired: the new copy follows the page now (YouTube's event still reaches this one)
    const k = pageKey();
    if (k === curKey) return;
    curKey = k;
    SL.Tracks.clear();
    NF.loading.clear();
    SL.page.call('reset', null, 1000); // let a revisited video's subtitle files be reported again
    YT.reset();
    DOMSubs.reset();
    seenTrackEls = new WeakSet();
    if (player) {
      player.userPrimary = null;
      player.userSecondary = null;
    }
    if (site.id === 'youtube') setTimeout(() => YT.refresh(), 600);
    if (site.id === 'netflix') setTimeout(() => NF.ensure(), 400);
    if (site.id === 'tubi') setTimeout(() => TB.ensure(), 400);
    if (site.id === 'rtve') setTimeout(() => RT.ensure(), 400);
  }
  const navTimer = setInterval(onNavigate, 500);
  document.addEventListener('yt-navigate-finish', () => setTimeout(onNavigate, 50));

  // ------------------------------------------------------------ YouTube
  const YT = {
    videoId: null,
    info: null,
    template: null, // a captured timedtext URL (carries the player's proof-of-origin token)
    requested: new Set(),
    enabling: false,
    reset() {
      this.videoId = null;
      this.info = null;
      this.template = null;
      this.requested.clear();
      this.enabling = false;
    },
    async refresh() {
      if (site.id !== 'youtube' || disabledHere()) return;
      const vid = pageKey();
      if (!vid || vid.startsWith('/')) return;
      this.videoId = vid;
      let info = null;
      for (let i = 0; i < 12; i++) {
        info = await SL.page.call('yt-info');
        if (info && info.videoId === vid) break;
        info = null;
        await SL.sleep(600);
      }
      if (!info || pageKey() !== vid) return;
      this.info = info;
      this.ensure();
    },
    pick(lang) {
      const list = (this.info && this.info.tracks) || [];
      const m = list.filter((t) => SL.sameLang(t.lang, lang));
      m.sort((a, b) => (a.kind === 'asr') - (b.kind === 'asr'));
      return m[0] || null;
    },
    ensure() {
      if (!this.info || SL.dead) return;
      const S = SL.S;
      const tracks = this.info.tracks;
      if (!tracks.length) {
        SL.toast && player && SL.toast('This video has no captions. Drop a subtitle file on the video to use your own.', 'warn');
        return;
      }
      const tgt = this.pick(S.targetLang);
      const nat = this.pick(S.nativeLang);
      if (tgt) this.load(tgt);
      if (nat && nat !== tgt) this.load(nat);
      else if (tgt && S.translationSource !== 'machine' && (this.info.translatable || []).some((l) => SL.sameLang(l, S.nativeLang))) {
        this.load(tgt, SL.gcodeYT(S.nativeLang));
      }
      if (!tgt) {
        const other = tracks.find((t) => !SL.sameLang(t.lang, S.nativeLang) && t.kind !== 'asr') || tracks.find((t) => !SL.sameLang(t.lang, S.nativeLang)) || tracks[0];
        if (other && other !== nat) this.load(other);
      }
    },
    trackId(lang, kind, tlang) {
      return `yt:${this.videoId}:${lang}:${kind || ''}${tlang ? '>' + tlang : ''}`;
    },
    buildUrl(track, tlang) {
      let u;
      try {
        u = new URL(this.template || track.url, location.href);
        if (this.template) {
          u.searchParams.set('lang', track.lang);
          if (track.kind) u.searchParams.set('kind', track.kind);
          else u.searchParams.delete('kind');
          u.searchParams.delete('name');
          const base = new URL(track.url, location.href);
          if (base.searchParams.get('name')) u.searchParams.set('name', base.searchParams.get('name'));
        }
        u.searchParams.set('fmt', 'json3');
        if (tlang) u.searchParams.set('tlang', tlang);
        else u.searchParams.delete('tlang');
        return u.href;
      } catch {
        return track.url;
      }
    },
    async load(track, tlang) {
      const id = this.trackId(track.lang, track.kind, tlang);
      if (this.requested.has(id) || SL.Tracks.get(id)) return;
      this.requested.add(id);
      const page = pageKey();
      const res = await SL.page.call('fetch', { url: this.buildUrl(track, tlang) }, 10000);
      if (pageKey() !== page) return;
      const text = res && res.text;
      if (text && text.length > 50) {
        this.add(track, tlang, text);
        return;
      }
      // Empty answer: YouTube wants its own player to ask (it adds a proof-of-origin token).
      // Turn captions on once for this language, pick up the file the player downloads,
      // then fetch every other track with the same token.
      this.requested.delete(id);
      if (!this.template && !tlang && !this.enabling) {
        this.enabling = true;
        await SL.page.call('yt-enable', { lang: track.lang, kind: track.kind });
        setTimeout(() => (this.enabling = false), 8000);
      }
    },
    add(track, tlang, text) {
      let cues = [];
      try {
        cues = SL.parse.parseAny(text);
      } catch {}
      if (!cues.length) return;
      const lang = SL.normLang(tlang || track.lang);
      const label = tlang ? `${SL.langName(lang)} (YouTube translation)` : `${track.label || SL.langName(lang)}${track.kind === 'asr' && !/auto/i.test(track.label || '') ? ' (auto)' : ''}`;
      const id = this.trackId(track.lang, track.kind, tlang);
      this.requested.add(id);
      SL.Tracks.put({ id, lang, label, source: tlang ? 'youtube-tr' : track.kind === 'asr' ? 'youtube-asr' : 'youtube', cues });
    },
    onCapture(url, text) {
      let u;
      try {
        u = new URL(url, location.href);
      } catch {
        return;
      }
      const v = u.searchParams.get('v');
      if (this.videoId && v && v !== this.videoId) return;
      if (!this.videoId) this.videoId = v;
      const hadTemplate = !!this.template;
      if (u.searchParams.get('pot') || !this.template) this.template = u.href;
      const lang = u.searchParams.get('lang') || '';
      const kind = u.searchParams.get('kind') || '';
      const tlang = u.searchParams.get('tlang') || '';
      const known = this.info && this.info.tracks.find((t) => t.lang === lang && (t.kind || '') === kind);
      this.add(known || { lang, kind, label: '' }, tlang, text);
      if (!hadTemplate) setTimeout(() => this.ensure(), 60);
    },
  };
  /**
   * What YouTube offers for this video when the learning language has no track: the languages it
   * has, and a way to have YouTube translate one of them into the learning language.
   * null when not on YouTube or the track list is not known yet.
   */
  SL.subsOffer = () => {
    if (site.id !== 'youtube') return machineOffer();
    if (!YT.info || YT.info.videoId !== pageKey()) return null;
    const S = SL.S;
    const tracks = YT.info.tracks || [];
    const langs = [...new Set(tracks.map((t) => SL.normLang(t.lang)).filter(Boolean))];
    const hasTarget = tracks.some((t) => SL.sameLang(t.lang, S.targetLang));
    const canTr = (YT.info.translatable || []).some((l) => SL.sameLang(l, S.targetLang));
    const src = YT.pick(S.nativeLang) || tracks.find((t) => t.kind !== 'asr') || tracks[0];
    return {
      langs,
      hasTarget,
      translate: canTr && src ? { from: SL.normLang(src.lang), by: 'youtube', run: () => YT.load(src, SL.gcodeYT(S.targetLang)) } : null,
    };
  };

  // Everywhere else: no site translation to ask for, so offer a machine translation of a track we
  // have (the native language's first), made line by line with translateBatch from where the video is.
  const REAL = (t) => t.lang && t.cues.length && t.source !== 'dom' && t.source !== 'machine' && t.source !== 'youtube-tr';
  function machineOffer() {
    const S = SL.S;
    const T = SL.Tracks;
    const list = T.list().filter(REAL);
    if (!list.length) return null;
    const langs = [...new Set(list.map((t) => SL.normLang(t.lang)))];
    const hasTarget = list.some((t) => SL.sameLang(t.lang, S.targetLang));
    const bySize = (a, b) => b.cues.length - a.cues.length;
    const src = list.filter((t) => SL.sameLang(t.lang, S.nativeLang)).sort(bySize)[0] || list.slice().sort(bySize)[0];
    // partial: other sites list their tracks one by one, so the list may still grow.
    return { langs, hasTarget, partial: true, translate: hasTarget ? null : { from: SL.normLang(src.lang), by: 'machine', run: () => SL.machineTrack(src, S.targetLang) } };
  }

  SL.machineTrack = async (src, tl) => {
    const T = SL.Tracks;
    const gen = T.gen;
    const lang = SL.normLang(tl);
    const id = 'mt:' + src.id + ':' + lang;
    if (T.get(id) || SL.machineTrack.busy === id) return;
    SL.machineTrack.busy = id;
    const label = `${SL.langName(lang)} (machine translation)`;
    const done = new Set();
    const key = (c) => c.start + '|' + c.end;
    const video = () => document.querySelector('video');
    const run = async (batch) => {
      const res = await SL.send('translateBatch', { lines: batch.map((c) => c.text), sl: src.lang, tl: lang });
      if (T.gen !== gen) return false;
      batch.forEach((c) => done.add(key(c)));
      const out = batch.map((c, j) => ({ start: c.start, end: c.end, text: String((res && res[j]) || '').trim() })).filter((c) => c.text);
      out.sort((a, b) => a.start - b.start || a.end - b.end); // tracks are kept in time order
      if (out.length) T.put({ id, lang, label, source: 'machine', cues: out, append: true });
      return true;
    };
    const pending = (from) => src.cues.filter((c) => c.text && c.text.trim() && c.end >= from && !done.has(key(c)));
    try {
      // Whole track in big batches, from where the video is.
      const v = video();
      const now = v ? v.currentTime : 0;
      const order = pending(now).concat(pending(0).filter((c) => c.end < now));
      try {
        for (let i = 0; i < order.length; i += 80) {
          if (T.gen !== gen || !(await run(order.slice(i, i + 80)))) return;
        }
        return;
      } catch {}
      // Refused (rate limits): translate a few lines at a time just ahead of the video, as it plays.
      while (T.gen === gen && SL.Tracks === T) {
        const vv = video();
        const now = vv ? vv.currentTime : 0;
        // Only the next minute: the free per-line service has a daily limit.
        const ahead = pending(now - 1).filter((c) => c.start < now + 60).slice(0, 6);
        if (!ahead.length) {
          if (!pending(0).length) return;
          await SL.sleep(1000);
          continue;
        }
        try {
          if (!(await run(ahead))) return;
        } catch {
          await SL.sleep(4000);
        }
      }
    } finally {
      if (SL.machineTrack.busy === id) SL.machineTrack.busy = null;
    }
  };

  SL.gcodeYT = (code) => {
    const c = SL.normLang(code);
    if (c === 'zh-CN') return 'zh-Hans';
    if (c === 'zh-TW') return 'zh-Hant';
    if (c === 'he') return 'iw';
    return c;
  };

  // ------------------------------------------------------------ Netflix
  const NF = {
    byMovie: new Map(),
    lastMovie: null,
    loading: new Set(),
    onTracks(msg) {
      this.byMovie.set(msg.movieId, msg.tracks);
      this.lastMovie = msg.movieId;
      this.ensure();
    },
    ensure() {
      const movie = pageKey();
      const tracks = this.byMovie.get(movie) || (this.byMovie.size === 1 ? this.byMovie.get(this.lastMovie) : null);
      if (!tracks) return;
      const S = SL.S;
      const pick = (lang) => {
        const m = tracks.filter((t) => !t.forced && SL.sameLang(t.lang, lang));
        m.sort((a, b) => a.cc - b.cc);
        return m[0];
      };
      const tgt = pick(S.targetLang);
      const nat = pick(S.nativeLang);
      if (tgt) this.load(movie, tgt);
      if (nat) this.load(movie, nat);
      if (!tgt) {
        const other = tracks.find((t) => !t.forced && !SL.sameLang(t.lang, S.nativeLang));
        if (other) this.load(movie, other);
      }
    },
    async load(movie, t) {
      const id = `nf:${movie}:${t.id}`;
      if (this.loading.has(id) || SL.Tracks.get(id)) return;
      const url = t.urls['webvtt-lssdh-ios8'] || t.urls['dfxp-ls-sdh'] || t.urls['imsc1.1'] || Object.values(t.urls)[0];
      if (!nflxUrl(url)) return; // only Netflix's own hosts go through the privileged fetch
      this.loading.add(id);
      const page = pageKey();
      try {
        const text = await SL.send('fetchText', { url });
        if (pageKey() !== page) return;
        const cues = SL.parse.parseAny(text);
        if (cues.length) SL.Tracks.put({ id, lang: t.lang, label: t.label + (t.cc ? ' [CC]' : ''), source: 'netflix', forced: t.forced, cc: t.cc, cues });
      } catch (e) {
        console.warn('[Subling] Netflix subtitles', e);
      } finally {
        this.loading.delete(id);
      }
    },
  };

  // ------------------------------------------------------------ Tubi
  // The page lists each title's subtitle files (SRT); load the learning language and the
  // translation language without captions having to be turned on in Tubi's player.
  // TED streams its subtitles in HLS and loads only the one shown (its own captions read
  // <lang>/full.vtt). Once one such file is seen, the learning and translation languages' files sit
  // beside it, already in video time (TED's 3.5 s intro included); their codes come from the
  // video's tracks (es, pt-br, zh-cn…).
  const TED = {
    base: '',
    query: '',
    loaded: new Set(),
    onCapture(url) {
      const m = String(url).match(/^(https:\/\/hls\.ted\.com\/project_masters\/\d+\/subtitles\/)[\w-]+\/full\.vtt(\?[^#]*)?$/);
      if (!m) return;
      if (m[1] !== this.base) this.loaded.clear();
      this.base = m[1];
      this.query = m[2] || '';
      this.ensure();
    },
    ensure() {
      if (!this.base) return;
      const v = document.querySelector('video');
      const codes = [...((v && v.textTracks) || [])].filter((t) => /subtitles|captions/.test(t.kind) && t.language).map((t) => t.language);
      const S = SL.S;
      for (const lang of [S.targetLang, S.nativeLang]) {
        const code = codes.find((c) => c.toLowerCase() === String(lang).toLowerCase()) || codes.find((c) => SL.sameLang(c, lang));
        if (code) this.load(code, lang);
      }
    },
    async load(code, lang) {
      const url = `${this.base}${code}/full.vtt${this.query}`;
      if (this.loaded.has(url)) return;
      this.loaded.add(url);
      let text = '';
      try {
        const r = await fetch(url);
        text = r.ok ? await r.text() : '';
      } catch {}
      if (!text) text = await SL.send('fetchText', { url }).catch(() => '');
      if (!text) return this.loaded.delete(url);
      if (!url.startsWith(this.base)) return; // another talk meanwhile
      await SL.trackFromCapture(url, text, { lang: SL.normLang(lang), label: SL.langName(lang) + ' · TED', source: 'network' }).catch(() => {});
    },
  };

  // RTVE lists each video's subtitle files (often Spanish and English, plus Catalan, Galician,
  // Basque) at api.rtve.es/api/videos/<id>/subtitulos.json; its player loads one only when
  // captions are turned on, so Subling reads the list and loads the two languages it needs.
  const RT = {
    loaded: new Set(),
    lists: new Map(), // video id -> Promise<[{ src, lang }]>
    videoId() {
      const m = location.pathname.match(/\/(\d{5,})\/?$/);
      return m ? m[1] : '';
    },
    list(id) {
      if (!this.lists.has(id)) {
        const url = `https://api.rtve.es/api/videos/${id}/subtitulos.json`;
        const p = fetch(url)
          .then((r) => (r.ok ? r.text() : ''))
          .catch(() => '')
          .then((t) => t || SL.send('fetchText', { url }).catch(() => ''))
          .then((t) => {
            const items = (JSON.parse(t || '{}').page || {}).items;
            return Array.isArray(items) ? items.filter((x) => x && /^https:\/\/[\w.-]*rtve\.es\//.test(x.src) && x.lang) : [];
          })
          .catch(() => []);
        this.lists.set(id, p);
      }
      return this.lists.get(id);
    },
    async ensure() {
      const id = this.videoId();
      if (!id) return;
      const items = await this.list(id);
      if (this.videoId() !== id) return;
      const S = SL.S;
      for (const lang of [S.targetLang, S.nativeLang]) {
        const it = items.find((x) => SL.sameLang(x.lang, lang));
        if (it) this.load(id, it);
      }
    },
    async load(id, it) {
      if (this.loaded.has(it.src)) return;
      this.loaded.add(it.src);
      let text = '';
      try {
        const r = await fetch(it.src);
        text = r.ok ? await r.text() : '';
      } catch {}
      if (!text) text = await SL.send('fetchText', { url: it.src }).catch(() => '');
      if (!text) return this.loaded.delete(it.src);
      if (this.videoId() !== id) return this.loaded.delete(it.src);
      const lang = SL.normLang(it.lang);
      await SL.trackFromCapture(it.src, text, { lang, label: SL.langName(lang) + ' · RTVE', source: 'network' }).catch(() => {});
    },
  };

  const TB = {
    byId: new Map(),
    loading: new Set(),
    onTracks(msg) {
      for (const it of msg.items || []) {
        if (!it || !it.id || !Array.isArray(it.subs)) continue;
        const had = this.byId.get(String(it.id));
        if (!it.subs.length && had && had.length) continue; // a short listing never hides the files a full one gave
        this.byId.set(String(it.id), it.subs);
      }
      while (this.byId.size > 600) this.byId.delete(this.byId.keys().next().value);
      this.ensure();
      if (this.none() && SL.player && SL.player.updateHint) SL.player.updateHint();
    },
    contentId() {
      const m = location.pathname.match(/\/(?:movies|tv-shows|video)\/(\d+)/);
      return m ? m[1] : '';
    },
    /** Tubi listed this video's subtitles, and there are none. */
    none() {
      const subs = this.byId.get(this.contentId());
      return !!subs && !subs.length;
    },
    ensure() {
      const id = this.contentId();
      const subs = id && this.byId.get(id);
      if (!subs) return;
      const S = SL.S;
      const pick = (lang) => subs.find((x) => SL.sameLang(x.lang, lang));
      const tgt = pick(S.targetLang);
      const nat = pick(S.nativeLang);
      if (tgt) this.load(id, tgt);
      if (nat && nat !== tgt) this.load(id, nat);
      if (!tgt) {
        // No learning-language file: load another so the note can offer a machine translation.
        const other = subs.find((x) => x !== nat) || nat;
        if (other && other !== nat) this.load(id, other);
      }
    },
    async load(id, x) {
      const lang = SL.normLang(x.lang);
      const tid = `tubi:${id}:${lang}`;
      if (this.loading.has(tid) || SL.Tracks.get(tid)) return;
      this.loading.add(tid);
      const page = pageKey();
      try {
        const url = x.url.replace(/^\/\//, 'https://');
        // Tubi lists http:// links; the same files are served over https.
        const text = await SL.send('fetchText', { url: url.replace(/^http:/, 'https:') }).catch(() => SL.send('fetchText', { url }));
        if (pageKey() !== page) return;
        const cues = SL.parse.parseAny(text);
        if (cues.length) SL.Tracks.put({ id: tid, lang, label: x.label || SL.langName(lang), source: 'tubi', cues });
      } catch (e) {
        console.warn('[Subling] Tubi subtitles', e);
      } finally {
        this.loading.delete(tid);
      }
    },
  };

  function nflxUrl(url) {
    try {
      const u = new URL(url);
      return /^https?:$/.test(u.protocol) && /(^|\.)(nflxvideo\.net|nflxso\.net|netflix\.com)$/.test(u.hostname);
    } catch {
      return false;
    }
  }

  // ------------------------------------------------------------ captured files
  SL.page.on((msg) => {
    if (SL.dead) return;
    if (msg.kind === 'subs') {
      if (site.id === 'youtube' && /\/api\/timedtext/.test(msg.url)) return YT.onCapture(msg.url, msg.text);
      if (site.id === 'ted') TED.onCapture(msg.url);
      if (site.id === 'netflix' && /nflxvideo|oca\.nflx/.test(msg.url)) {
        // Netflix's own player downloading the selected track: covered by the manifest already.
        if (NF.byMovie.size) return;
      }
      SL.trackFromCapture(msg.url, msg.text).catch(() => {});
    } else if (msg.kind === 'netflix-tracks') {
      NF.onTracks(msg);
    } else if (msg.kind === 'tubi-tracks' && site.id === 'tubi') {
      TB.onTracks(msg);
    }
  });
  // Added to a tab that was already open (after an update): the page reported its subtitle
  // files and tracks to the old copy, so ask for them again.
  if (SL.lateStart) SL.page.call('replay', null, 1500);

  // ------------------------------------------------------------ <track> elements and TextTracks
  let seenTrackEls = new WeakSet();
  const wokenTracks = new WeakMap(); // TextTrack -> { n: times switched to hidden, at }
  async function scanTextTracks(video) {
    for (const el of video.querySelectorAll('track[src]')) {
      if (seenTrackEls.has(el)) continue;
      seenTrackEls.add(el);
      if (!/subtitles|captions|^$/.test(el.kind || '')) continue;
      try {
        let text;
        try {
          const r = await fetch(el.src, { credentials: 'include' });
          text = r.ok ? await r.text() : '';
        } catch {
          text = '';
        }
        // The background fetch sends cookies and skips CORS: same-origin files only.
        if (!text && new URL(el.src).origin === location.origin) text = await SL.send('fetchText', { url: el.src });
        await SL.trackFromCapture(el.src, text, { lang: el.srclang || '', label: el.label || '', source: 'track' });
      } catch {}
    }
    const tts = video.textTracks || [];
    for (let i = 0; i < tts.length; i++) {
      const tt = tts[i];
      // Players such as hls.js list the subtitles in the stream but load a track only once it is
      // switched on. "hidden" loads its lines without the player drawing them (Pluto TV and other
      // HLS sites); only the learning and translation languages. A player may switch its tracks
      // off again while it starts, so try up to 4 times, 3 s apart, then leave the track alone
      // (captions turned off in the player stay off).
      if (/subtitles|captions/.test(tt.kind) && tt.mode === 'disabled' && !disabledHere() && (!tt.cues || !tt.cues.length)) {
        const w = wokenTracks.get(tt) || { n: 0, at: 0 };
        if (w.n < 4 && Date.now() - w.at > 3000 && (!tt.language || SL.sameLang(tt.language, SL.S.targetLang) || SL.sameLang(tt.language, SL.S.nativeLang))) {
          wokenTracks.set(tt, { n: w.n + 1, at: Date.now() });
          try {
            tt.mode = 'hidden';
          } catch {}
        }
      }
      if (!/subtitles|captions/.test(tt.kind) || !tt.cues || !tt.cues.length) continue;
      const id = `tt:${i}:${tt.language}:${tt.label}`;
      const cur = SL.Tracks.get(id);
      if (cur && cur.cues.length === tt.cues.length) continue;
      const cues = [];
      for (const c of tt.cues) {
        const text = SL.parse.cleanText(c.text || '');
        if (text) cues.push({ start: c.startTime, end: c.endTime, text });
      }
      if (!cues.length) continue;
      const page = pageKey();
      const lang = tt.language || (await SL.guessTrackLang('', cues));
      if (pageKey() !== page) return;
      SL.Tracks.put({ id, lang, label: tt.label || SL.langName(lang), source: 'track', cues });
    }
  }

  // ------------------------------------------------------------ on-screen subtitles (fallback)
  const DOMSubs = {
    last: '',
    track: null,
    open: null,
    reset() {
      this.last = '';
      this.track = null;
      this.open = null;
    },
    read() {
      if (!site.dom || !site.dom.length) return null;
      const els = [];
      for (const sel of site.dom) {
        try {
          document.querySelectorAll(sel).forEach((e) => els.push(e));
        } catch {}
      }
      const top = els.filter((e) => !els.some((o) => o !== e && o.contains(e)));
      return top
        .map((e) => (e.innerText || e.textContent || '').trim())
        .filter(Boolean)
        .join('\n')
        .trim();
    },
    poll(video) {
      // Only needed when no real subtitle file is available.
      if (SL.Tracks.list().some((t) => !t.live)) return;
      const text = this.read();
      if (text == null || text === this.last) return;
      const t = video.currentTime;
      this.last = text;
      // The open cue stays last while it shows (player.currentCues reads the last cue of a live
      // track). Once it closes it moves to its place in time order, or is dropped when the same
      // line is already known there (after a backward seek).
      const open = this.open;
      this.open = null;
      if (open && this.track) {
        const cues = this.track.cues;
        const j = cues.lastIndexOf(open);
        if (j >= 0) {
          cues.splice(j, 1);
          open.end = Math.max(open.start + 0.1, t);
          if (!cues.some((c) => c.text === open.text && c.start <= open.start && open.start <= c.end)) {
            let i = cues.length;
            while (i > 0 && cues[i - 1].start > open.start) i--;
            cues.splice(i, 0, open);
          }
        }
      }
      if (text) {
        if (!this.track || !SL.Tracks.get(this.track.id)) {
          this.track = SL.Tracks.put({ id: 'dom:' + curKey, lang: SL.scriptGuess(text) || '', label: 'On-screen subtitles', source: 'dom', live: true, cues: [] });
        }
        this.open = { start: t, end: Infinity, text: SL.parse.cleanText(text) };
        this.track.cues.push(this.open);
        if (this.track.cues.length === 4 || (this.track.cues.length % 25 === 0 && !this.track.lang)) {
          SL.guessTrackLang('', this.track.cues).then((l) => {
            if (l && this.track && l !== this.track.lang) {
              this.track.lang = l;
              SL.Tracks.emit();
            }
          });
        }
      }
      if (this.track) {
        this.track.rev++;
        if (player) player.render(true);
        if (this.track.cues.length <= 1 || !this.track.lang) SL.Tracks.emit();
      }
    },
  };

  // ------------------------------------------------------------ finding the video
  function allVideos() {
    const vids = [...document.querySelectorAll('video')];
    if (!vids.length) {
      // Some players keep the <video> inside an open shadow root.
      const hosts = document.querySelectorAll('*');
      for (let i = 0; i < hosts.length && i < 6000; i++) {
        const sr = hosts[i].shadowRoot;
        if (sr) sr.querySelectorAll('video').forEach((v) => vids.push(v));
      }
    }
    return vids;
  }

  function bestVideo() {
    let best = null;
    let area = 0;
    for (const v of allVideos()) {
      const r = v.getBoundingClientRect();
      const a = r.width * r.height;
      if (r.width < 200 || r.height < 110) continue;
      const style = getComputedStyle(v);
      if (style.visibility === 'hidden' || style.display === 'none') continue;
      const score = a * (v.readyState > 0 ? 1 : 0.5) * (v.paused ? 1 : 1.5);
      if (score > area) {
        area = score;
        best = v;
      }
    }
    return best;
  }

  // Subling was updated or turned off: the browser has cut this copy off from the extension, and
  // the new copy (if any) is added to the tab by the background. This one leaves the page.
  const timers = [];
  SL.retire = () => {
    if (SL.dead) return;
    SL.dead = true;
    timers.forEach(clearInterval);
    clearInterval(navTimer);
    try {
      if (player) player.destroy();
    } catch {}
    player = null;
    SL.player = null;
    try {
      SL.Reader.stop();
    } catch {}
    const host = SL.hostEl && SL.hostEl();
    if (host) host.remove();
  };

  let lostAt = 0;
  function scan() {
    if (!SL.alive()) return SL.retire();
    if (disabledHere()) {
      if (player) {
        player.destroy();
        player = null;
      }
      return;
    }
    const v = bestVideo();
    if (v && (!player || player.video !== v)) {
      if (player) player.destroy();
      player = new SL.Player(v, site);
      SL.player = player;
      if (site.id === 'youtube') YT.refresh();
      if (site.id === 'netflix') NF.ensure();
      if (site.id === 'tubi') TB.ensure();
      if (site.id === 'rtve') RT.ensure();
    } else if (!v && player) {
      if (!lostAt) lostAt = Date.now();
      if (Date.now() - lostAt > 4000) {
        player.destroy();
        player = null;
        SL.player = null;
      }
      return;
    }
    lostAt = 0;
    if (player) scanTextTracks(player.video).catch(() => {});
  }

  timers.push(setInterval(scan, 1500));
  timers.push(setInterval(() => player && !disabledHere() && DOMSubs.poll(player.video), 200));
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', scan, { once: true });
  else scan();

  SL.watchSettings(() => {
    scan();
    if (site.id === 'youtube') YT.ensure();
    if (site.id === 'netflix') NF.ensure();
    if (site.id === 'tubi') TB.ensure();
    if (site.id === 'rtve') RT.ensure();
  });

  // ------------------------------------------------------------ messages from popup / background
  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg || !msg.type) return false;
    const top = window === window.top;
    switch (msg.type) {
      case 'state':
        if (player) {
          sendResponse(Object.assign({ ok: true, host: location.hostname }, player.state()));
          return false;
        }
        if (top) {
          // Let a frame that has a player answer first.
          setTimeout(() => sendResponse({ ok: true, noPlayer: true, host: location.hostname, site: site.name }), 250);
          return true;
        }
        return false;
      case 'panel':
        if (player) {
          player.togglePanel();
          sendResponse({ ok: true });
        }
        return false;
      case 'videoSettings':
        // The popup's "Video settings": the same sheet as the corner button.
        if (player) {
          player.toggleSheet(true);
          sendResponse({ ok: true });
        }
        return false;
      case 'loadText':
        if (player) {
          SL.trackFromFile(msg.name, msg.text).then(
            (t) => {
              player.userPrimary = t.id;
              player.onTracks();
              sendResponse({ ok: true, lines: t.cues.length, lang: t.lang });
            },
            (e) => sendResponse({ ok: false, error: e.message })
          );
          return true;
        }
        return false;
      case 'setTrack':
        if (player) {
          if (msg.kind === 'primary') player.userPrimary = msg.id;
          else player.userSecondary = msg.id;
          player.onTracks();
          sendResponse({ ok: true });
        }
        return false;
      case 'command':
        if (msg.command === 'add-line' && player) player.addLine();
        else if (msg.command === 'toggle-transcript' && player) player.togglePanel();
        else if (msg.command === 'replay-line' && player) player.jump(0);
        else if (msg.command === 'bookmark-line' && player) player.toggleBookmark();
        return false;
      case 'seek': {
        // A bookmark opened on a tab that already shows the video (contract C). Play state kept.
        const t = msg.time == null || msg.time === '' ? NaN : +msg.time; // null must not read as 0 s
        if (!player || !isFinite(t) || t < 0) return false;
        player.rawSeek(t, false);
        sendResponse({ ok: true });
        return false;
      }
      case 'bookmarks.changed':
        if (player && (!msg.key || msg.key === SL.videoKey(location.href))) player.loadBookmarks();
        return false;
      case 'toast':
        // From the background (e.g. the allow-capture shortcut): shown once, in the top frame,
        // or in a frame whose player is in fullscreen (the top frame's toast would be hidden).
        if (msg.text && (top || (player && document.fullscreenElement))) SL.toast(String(msg.text), msg.kind || '');
        return false;
      case 'ctx.lookup':
        if (top || document.hasFocus()) SL.Reader.lookupSelection(msg.text, false);
        return false;
      case 'ctx.anki':
        if (top || document.hasFocus()) SL.Reader.lookupSelection(msg.text, true);
        return false;
    }
    return false;
  });

  SL.Reader.init();
})(typeof globalThis !== 'undefined' ? globalThis : self);
