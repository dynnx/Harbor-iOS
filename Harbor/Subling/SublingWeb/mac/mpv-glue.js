/* Subling for Harbor — the bridge between Subling's player and mpv, the player inside Harbor.
 *
 * Runs in the content scripts' world of the overlay page (mac/web/overlay.html), after
 * content/reader.js and before content/main.js. The Mac app (mac/Sources) talks to mpv over its
 * IPC socket and to this file through the `mpv` message handler; nothing in the extension's own
 * files knows about mpv:
 *
 *  - the page's <video> becomes a stand-in for mpv's picture: currentTime, paused, playbackRate,
 *    duration, play(), pause() and the media events follow mpv, and changes go back to it, so the
 *    player (content/player.js) works as on any site with a video;
 *  - the subtitle files mpv has loaded (Harbor's addon and OpenSubtitles files) become tracks, and
 *    a subtitle inside the video file becomes a track that fills in as its lines play (mpv gives
 *    each line's exact start and end);
 *  - card pictures and audio come from the video file itself (SL.mediaHost, used by player.js);
 *  - the app asks where the pointer is: over Subling's line, bar or card the overlay takes the
 *    click, anywhere else the click goes to Harbor underneath.
 *
 * A song in Apple Music or Cider goes the same way, with the cover for a picture and its synced
 * lyrics for the subtitles ('art', 'lyrics'), in a window of its own.
 *
 * App → page: __slMpv.recv(message), messages { t: 'state' | 'media' | 'tracks' | 'sub' | 'rect' | 'idle' | 'art' | 'lyrics' }.
 * Page → app: webkit.messageHandlers.mpv.postMessage({ op, … }) → the app's answer (a promise).
 */
(function (g) {
  'use strict';
  const SL = g.SL;
  if (!SL || g.__slMpv) return;
  const H = g.webkit && g.webkit.messageHandlers && g.webkit.messageHandlers.mpv;
  if (!H) return;

  const post = (op, data) => {
    try {
      return Promise.resolve(H.postMessage(Object.assign({ op }, data || {})));
    } catch (e) {
      return Promise.reject(e);
    }
  };

  // ------------------------------------------------------------------ the site
  // One "site": the overlay page, whatever video Harbor plays. Its key (SL.pageKey) is the page's
  // ?m= part, set per video below, so bookmarks, progress and the recap belong to that video.
  const SITE = { id: 'mpv', name: 'Harbor', host: /^$/, hide: [], dom: [] };
  if (SL.sites) {
    SL.sites.SITES.unshift(SITE);
    SL.sites.detect = () => SITE;
  }
  const VIDEO_HINT = 'Pick a subtitle track in Harbor (the CC button under the video), in the language you learn. Subling adds the translation.';
  let hint = VIDEO_HINT;
  Object.defineProperty(SL, 'siteHint', {
    configurable: true,
    get: () => () => hint,
    set() {}, // main.js sets its own: Harbor's wording wins
  });

  // ------------------------------------------------------------------ mpv's clock
  const st = {
    media: null, // { id, title, duration, w, h }
    time: 0, // seconds, at `at` (performance.now)
    at: performance.now(),
    skew: 0, // a little slower while mpv reports a time behind ours (never step back for small drift)
    paused: true,
    speed: 1,
    duration: NaN,
    seeking: false,
    ended: false,
    w: 1920,
    h: 1080,
  };
  // What the page changed itself wins over older reports from mpv for a moment.
  const hold = { paused: 0, speed: 0, seek: 0 };

  function now() {
    if (st.paused || st.seeking || !st.media) return st.time;
    const t = st.time + ((performance.now() - st.at) / 1000) * st.speed * (1 + st.skew);
    return isFinite(st.duration) && st.duration > 0 ? Math.min(t, st.duration) : t;
  }
  function rebase(t) {
    st.time = Math.max(0, t);
    st.at = performance.now();
    st.skew = 0;
  }

  let video = null;
  const fire = (type) => {
    if (video) video.dispatchEvent(new Event(type));
  };

  function seek(t) {
    if (!isFinite(t)) return;
    t = Math.max(0, isFinite(st.duration) && st.duration > 0 ? Math.min(t, st.duration - 0.05) : t);
    rebase(t);
    st.ended = false;
    st.seeking = true;
    hold.seek = performance.now() + 2500;
    fire('seeking');
    fire('timeupdate');
    post('seek', { time: t }).catch(() => {});
    clearTimeout(seek.timer);
    seek.timer = setTimeout(seekDone, 2500); // mpv said nothing: carry on anyway
  }
  function seekDone() {
    clearTimeout(seek.timer);
    hold.seek = 0;
    if (!st.seeking) return;
    st.seeking = false;
    st.at = performance.now();
    fire('seeked');
    fire('timeupdate');
  }

  function setPaused(p) {
    if (!st.media) return;
    hold.paused = performance.now() + 900;
    if (st.paused === p) return;
    rebase(now());
    st.paused = p;
    if (!p) st.ended = false;
    fire(p ? 'pause' : 'play');
    if (!p) fire('playing');
    post('pause', { on: p }).catch(() => {});
  }

  function setSpeed(r) {
    if (!isFinite(r) || r <= 0) return;
    r = Math.min(16, Math.max(0.1, r));
    hold.speed = performance.now() + 900;
    if (Math.abs(r - st.speed) < 1e-3) return;
    rebase(now());
    st.speed = r;
    fire('ratechange');
    post('speed', { value: r }).catch(() => {});
  }

  // ------------------------------------------------------------------ the stand-in <video>
  function patch(v) {
    const def = (k, get, set) => {
      try {
        Object.defineProperty(v, k, { configurable: true, enumerable: true, get, set: set || (() => {}) });
      } catch {}
    };
    def('currentTime', now, (t) => seek(+t));
    def('duration', () => st.duration);
    def('paused', () => st.paused);
    def('ended', () => st.ended);
    def('seeking', () => st.seeking);
    def('readyState', () => (st.media ? 4 : 0));
    def('networkState', () => (st.media ? 1 : 0));
    def('videoWidth', () => (st.media ? st.w : 0));
    def('videoHeight', () => (st.media ? st.h : 0));
    def('playbackRate', () => st.speed, (r) => setSpeed(+r));
    def('defaultPlaybackRate', () => 1);
    def('currentSrc', () => (st.media ? 'mpv:' + st.media.id : ''));
    def('src', () => (st.media ? 'mpv:' + st.media.id : ''));
    // No captureStream: the picture and sound come from the file (SL.mediaHost below).
    def('captureStream', () => undefined);
    def('mozCaptureStream', () => undefined);
    v.play = () => {
      setPaused(false);
      return Promise.resolve();
    };
    v.pause = () => setPaused(true);
    v.load = () => {};
    video = v;
  }

  function findVideo() {
    const v = document.getElementById('mpv');
    if (v && v !== video) patch(v);
    return v;
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', findVideo, { once: true });
  else findVideo();

  // timeupdate while playing, like a real video (4 a second).
  setInterval(() => {
    if (video && st.media && !st.paused && !st.seeking) {
      if (isFinite(st.duration) && st.duration > 0 && now() >= st.duration - 0.05 && !st.ended) {
        st.ended = true;
        fire('ended');
      }
      fire('timeupdate');
    }
  }, 250);

  // ------------------------------------------------------------------ subtitles
  // Tracks wanted for this video, put again if the page's navigation check cleared them.
  let wanted = new Map(); // id → track spec
  let live = null; // { id, lang, label } the subtitle inside the file, filled in as it plays

  async function makeTrack(t) {
    let cues = [];
    try {
      cues = SL.parse.parseAny(t.text || '');
    } catch {}
    cues = cues.filter((c) => c && c.text && isFinite(c.start));
    if (!cues.length) return null;
    let lang = SL.normLang(t.lang || '');
    if (!lang || lang === 'und') lang = (await SL.guessTrackLang(t.title || '', cues).catch(() => '')) || '';
    // Harbor names some subtitle files after the whole release ("Parasite · BluRay REMUX · 2160p…"):
    // those read as the language and the track's number instead.
    const name = SL.langName(lang) || 'Subtitles';
    const own = t.title && t.title.length <= 40 && !(st.media.title && t.title.startsWith(st.media.title));
    const label = own ? `${t.title}${lang && !t.title.includes(name) ? ' · ' + name : ''}` : `${name} #${t.key}`;
    return { id: 'mpv:' + st.media.id + ':' + t.key, lang, label, source: 'file', cues };
  }

  async function onTracks(m) {
    if (!st.media || m.media !== st.media.id) return;
    const next = new Map();
    for (const t of m.list || []) {
      const id = 'mpv:' + st.media.id + ':' + t.key;
      const have = wanted.get(id);
      if (have) {
        next.set(id, have);
        continue;
      }
      if (!t.text) continue;
      const tr = await makeTrack(t);
      if (!st.media || m.media !== st.media.id) return;
      if (tr) next.set(id, tr);
    }
    wanted = next;
    // The subtitle mpv shows that has no file (inside the video): lines as they play.
    const sel = m.liveKey ? (m.list || []).find((t) => t.key === m.liveKey) : null;
    if (sel) {
      const id = 'mpv:' + st.media.id + ':live:' + sel.key;
      if (!live || live.id !== id) live = { id, lang: SL.normLang(sel.lang || ''), label: `${sel.title || SL.langName(sel.lang) || 'Subtitles'} (from the video, fills in as it plays)`, cues: [] };
    } else live = null;
    ensureTracks();
  }

  function ensureTracks() {
    if (!st.media || !SL.Tracks) return;
    for (const t of wanted.values()) if (!SL.Tracks.get(t.id)) SL.Tracks.put(Object.assign({}, t, { cues: t.cues.slice() }));
    if (live && live.cues.length && !SL.Tracks.get(live.id)) SL.Tracks.put({ id: live.id, lang: live.lang, label: live.label, source: 'track', cues: live.cues.slice() });
  }
  setInterval(ensureTracks, 400);

  function onSub(m) {
    if (!live || !st.media || m.media !== st.media.id) return;
    const text = SL.parse.cleanText(String(m.text || ''));
    if (!text || !isFinite(m.start)) return;
    const end = isFinite(m.end) && m.end > m.start ? m.end : m.start + 4;
    const cue = { start: +m.start, end, text };
    if (live.cues.some((c) => Math.abs(c.start - cue.start) < 0.05 && c.text === cue.text)) return;
    live.cues.push(cue);
    live.cues.sort((a, b) => a.start - b.start || a.end - b.end);
    const first = live.cues.length === 1;
    const tr = SL.Tracks.put({ id: live.id, lang: live.lang, label: live.label, source: 'track', cues: [cue], append: true });
    if ((first || live.cues.length === 4) && !live.lang) {
      SL.guessTrackLang('', live.cues).then((l) => {
        if (l && live && !live.lang) {
          live.lang = l;
          tr.lang = SL.normLang(l);
          SL.Tracks.emit();
        }
      });
    }
    if (SL.player) SL.player.render(true);
  }

  // ------------------------------------------------------------------ pictures and sound for cards
  // player.js asks SL.mediaHost before trying the video element: the frame and the audio of a line
  // are cut from the file Harbor plays (by the app, with the ffmpeg Harbor ships), so the video
  // never has to jump back and play the line again.
  SL.mediaHost = {
    name: 'Harbor',
    async frame(time, maxW) {
      const r = await post('frame', { time: Math.max(0, time), maxW: maxW || 640 });
      if (!r || !r.data) throw new Error((r && r.error) || 'no picture');
      return r.data;
    },
    async audio(start, end) {
      if (music) throw new Error('Songs from Apple Music are protected, so the card gets the cover and the line without the sound.');
      const r = await post('audio', { start: Math.max(0, start), end });
      if (!r || !r.data) throw new Error((r && r.error) || 'no audio');
      return { data: r.data, ext: r.ext || 'ogg' };
    },
  };

  // ------------------------------------------------------------------ songs (Apple Music, Cider)
  // A song is a "video" with no picture: the cover shows instead (mac/web/overlay.html #art) and
  // its synced lyrics (LRC, from LRCLIB through the app) are the subtitle track.
  let music = false;

  /** LRC ("[01:02.50] line", several stamps per line allowed) → cues; a line ends where the next
   * starts (an empty line ends the one before: an instrumental gap), at most 10 s on screen. */
  function parseLrc(text, duration) {
    const stamps = [];
    for (const raw of String(text || '').split(/\r?\n/)) {
      const times = [];
      let rest = raw;
      let m;
      while ((m = /^\s*\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]/.exec(rest))) {
        times.push(+m[1] * 60 + parseFloat(m[2].replace(':', '.')));
        rest = rest.slice(m[0].length);
      }
      if (!times.length) continue; // [ar:], [ti:] and other tags, or no stamp
      const line = SL.parse && SL.parse.cleanText ? SL.parse.cleanText(rest.trim()) : rest.trim();
      for (const t of times) stamps.push({ t, text: line });
    }
    stamps.sort((a, b) => a.t - b.t);
    const cues = [];
    for (let i = 0; i < stamps.length; i++) {
      const s = stamps[i];
      if (!s.text || /^[♪♫\s]*$/.test(s.text)) continue;
      const next = stamps[i + 1];
      let end = next ? next.t : isFinite(duration) && duration > s.t ? duration : s.t + 6;
      end = Math.min(end, s.t + 10);
      if (end - s.t < 0.3) end = s.t + 0.3;
      cues.push({ start: s.t, end, text: s.text });
    }
    return cues;
  }

  // The whole lyrics, not just the line: the subtitle browser opens by itself for songs, docked at
  // the right of the window, the cover beside it. Closing it is remembered (and opening it again).
  const PANEL_PREF = 'sl-music-lyrics-list';
  let panelAuto = null; // the song the list was opened for
  let panelSeen = false; // the list was open (so a close now is the person's)
  function lyricsListWanted() {
    try {
      return localStorage.getItem(PANEL_PREF) !== 'off';
    } catch {
      return true;
    }
  }
  // The list's title says what it holds.
  function titleList() {
    const p = SL.player;
    const t = p && p.panel && p.panel.querySelector('.ph strong');
    if (t) t.textContent = music ? 'Lyrics' : 'Subtitles';
    if (p && p.panel) p.panel.setAttribute('aria-label', music ? 'Lyrics' : 'Subtitle browser');
  }

  function openLyricsList() {
    const p = SL.player;
    if (!music || !p || !st.media || panelAuto === st.media.id || !lyricsListWanted()) return;
    panelAuto = st.media.id;
    if (!p.panelOpen) p.togglePanel(true);
  }
  function followLyricsList() {
    const p = SL.player;
    if (p && p.panel && !!music !== (p.panel.getAttribute('aria-label') === 'Lyrics')) titleList();
    if (!music || !p) return;
    if (p.panelOpen) {
      if (!panelSeen) {
        panelSeen = true;
        try {
          localStorage.setItem(PANEL_PREF, 'on');
        } catch {}
      }
    } else if (panelSeen) {
      panelSeen = false;
      try {
        localStorage.setItem(PANEL_PREF, 'off');
      } catch {}
    }
    layoutMusic();
  }
  setInterval(followLyricsList, 400);

  // The picture (the cover) and the line take the room left of the docked list.
  let lastRect = null;
  let lastDock = -1;
  function dockWidth() {
    const p = SL.player;
    return music && p && p.panelOpen && p.panel && p.panel.classList.contains('docked') ? p.panel.getBoundingClientRect().width : 0;
  }
  function layoutMusic(force) {
    const d = Math.round(dockWidth());
    if (!force && d === lastDock) return;
    lastDock = d;
    const art = document.getElementById('art');
    if (art) art.style.right = d + 'px';
    if (lastRect) placeVideo(lastRect, d);
  }
  function placeVideo(m, d) {
    const v = findVideo();
    if (!v) return;
    const s = v.style;
    s.left = m.x + 'px';
    s.top = m.y + 'px';
    s.width = Math.max(0, m.w - (d || 0)) + 'px';
    s.height = Math.max(0, m.h) + 'px';
    if (SL.player && d !== undefined) SL.player.render(true);
  }

  function onArt(m) {
    music = !!m.music;
    SL.dock = music ? { min: 640, room: 300 } : null;
    document.body.classList.toggle('music', music);
    const box = document.getElementById('art');
    if (!box) return;
    box.hidden = !music;
    if (!music) {
      hint = VIDEO_HINT;
      if (SL.player && SL.player.panelOpen && panelAuto) SL.player.togglePanel(false);
      panelAuto = null;
      layoutMusic(true);
      return;
    }
    const t = box.querySelector('.t');
    const a = box.querySelector('.a');
    if (t) t.textContent = m.title || '';
    if (a) a.textContent = [m.artist, m.source].filter(Boolean).join(' · ');
    const img = box.querySelector('.cover');
    const bg = box.querySelector('.bg');
    if (m.image) {
      const url = 'data:image/jpeg;base64,' + m.image;
      if (img) {
        img.src = url;
        img.hidden = false;
      }
      if (bg) bg.style.backgroundImage = `url("${url}")`;
    } else if (img && !img.src) img.hidden = true;
  }

  async function onLyrics(m) {
    if (!st.media || m.media !== st.media.id) return;
    const note = document.querySelector('#art .note');
    const say = (text) => {
      hint = text;
      if (note) note.textContent = text;
    };
    if (m.state === 'looking') return say('Looking for the lyrics…');
    if (!m.lrc) {
      wanted = new Map();
      return say(
        m.state === 'plain'
          ? 'Only lyrics without timings were found for this song, so Subling can’t follow along.'
          : m.state === 'offline'
            ? 'Couldn’t reach LRCLIB for the lyrics. Check your internet connection.'
            : 'No synced lyrics for this song on LRCLIB yet.'
      );
    }
    say('');
    const cues = parseLrc(m.lrc, st.duration);
    if (!cues.length) return say('No synced lyrics for this song on LRCLIB yet.');
    let lang = (await SL.guessTrackLang(m.title || '', cues).catch(() => '')) || '';
    lang = SL.normLang(lang);
    if (!st.media || m.media !== st.media.id) return;
    const id = 'mpv:' + st.media.id + ':lyrics';
    wanted = new Map([[id, { id, lang, label: `Lyrics${lang ? ' · ' + SL.langName(lang) : ''} (LRCLIB)`, source: 'file', cues }]]);
    ensureTracks();
    if (SL.player) SL.player.render(true);
    setTimeout(openLyricsList, 300);
  }

  // ------------------------------------------------------------------ messages from the app
  function onMedia(m) {
    const changed = !st.media || st.media.id !== m.id;
    st.media = { id: m.id, title: m.title || '' };
    st.duration = isFinite(m.duration) && m.duration > 0 ? +m.duration : NaN;
    if (m.w > 0 && m.h > 0) {
      st.w = m.w;
      st.h = m.h;
    }
    document.title = m.title || 'Harbor';
    if (!changed) return;
    wanted = new Map();
    live = null;
    rebase(isFinite(m.time) ? m.time : 0);
    st.paused = m.paused !== false;
    st.ended = false;
    st.seeking = false;
    try {
      history.replaceState(null, '', location.pathname + '?m=' + encodeURIComponent(m.id));
    } catch {}
    findVideo();
    ['emptied', 'loadstart', 'durationchange', 'loadedmetadata', 'loadeddata', 'canplay', 'canplaythrough'].forEach(fire);
    if (!st.paused) {
      fire('play');
      fire('playing');
    }
  }

  function onState(m) {
    if (!st.media) return;
    const t = performance.now();
    if (isFinite(m.duration) && m.duration > 0 && m.duration !== st.duration) {
      st.duration = +m.duration;
      fire('durationchange');
    }
    if (typeof m.speed === 'number' && t > hold.speed && Math.abs(m.speed - st.speed) > 1e-3) {
      rebase(now());
      st.speed = m.speed;
      fire('ratechange');
    }
    if (typeof m.paused === 'boolean' && t > hold.paused && m.paused !== st.paused) {
      rebase(isFinite(m.time) ? m.time : now());
      st.paused = m.paused;
      fire(m.paused ? 'pause' : 'play');
      if (!m.paused) fire('playing');
    }
    if (m.restart) seekDone(); // mpv finished a seek (ours or Harbor's)
    if (isFinite(m.time) && t > hold.seek) {
      const pred = now();
      const d = m.time - pred;
      if (st.paused || Math.abs(d) > 0.6) {
        // Harbor seeked, or paused somewhere: follow at once.
        const jumped = !st.paused && Math.abs(d) > 0.6;
        rebase(m.time);
        if (jumped) {
          fire('seeking');
          fire('seeked');
        }
      } else if (d >= 0) {
        rebase(m.time);
      } else {
        // Our clock ran ahead a little: run slower until mpv catches up (no step back).
        st.time = pred;
        st.at = t;
        st.skew = Math.max(-0.5, d / 0.5);
      }
    }
    if (m.eof && !st.ended) {
      st.ended = true;
      fire('ended');
    }
  }

  function onRect(m) {
    lastRect = { x: m.x, y: m.y, w: m.w, h: m.h };
    placeVideo(lastRect, Math.round(dockWidth()));
    if (SL.player && SL.player.panelOpen) SL.player.dock(); // the window changed size: dock or lie over
  }

  function onIdle() {
    onArt({ music: false });
    if (!st.media) return;
    st.media = null;
    st.paused = true;
    wanted = new Map();
    live = null;
    fire('pause');
    fire('emptied');
    try {
      history.replaceState(null, '', location.pathname);
    } catch {}
  }

  // Is the pointer over something of Subling's (its line, bar, buttons, card, panels)?
  function hit(x, y) {
    let el = null;
    try {
      const root = SL.root && SL.hostEl && SL.hostEl() ? SL.root() : null;
      el = root ? root.elementFromPoint(x, y) : null;
    } catch {}
    return !!(el && el !== SL.hostEl() && el.getRootNode && SL.isOurs && SL.isOurs(el));
  }

  // The pointer moved over the video while the overlay lets clicks through: the page sees no
  // mouse events then, so the bar's wake-up and hover lookups get one made here.
  let lastMove = { x: -1, y: -1 };
  function onMouse(m) {
    const over = hit(m.x, m.y);
    if (m.x !== lastMove.x || m.y !== lastMove.y) {
      lastMove = { x: m.x, y: m.y };
      if (!over && !m.inside) {
        // Pointer over Harbor's own controls: nothing to wake.
      } else if (!over) {
        try {
          const target = video || document.body;
          target.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, composed: true, clientX: m.x, clientY: m.y }));
        } catch {}
      }
    }
    return over;
  }

  const api = {
    recv(m) {
      if (!m || !m.t) return null;
      switch (m.t) {
        case 'media':
          onMedia(m);
          return true;
        case 'state':
          onState(m);
          return true;
        case 'tracks':
          onTracks(m);
          return true;
        case 'sub':
          onSub(m);
          return true;
        case 'rect':
          onRect(m);
          return true;
        case 'idle':
          onIdle();
          return true;
        case 'art':
          onArt(m);
          return true;
        case 'lyrics':
          onLyrics(m);
          return true;
        case 'mouse':
          return onMouse(m);
        case 'key':
          // A key pressed while Harbor had the keyboard and the app passed it on (see the app's
          // key settings): delivered to the page as if typed over the video.
          try {
            document.dispatchEvent(new KeyboardEvent('keydown', { key: m.key, code: m.code || '', shiftKey: !!m.shift, altKey: !!m.alt, bubbles: true, composed: true, cancelable: true }));
          } catch {}
          return true;
        case 'status':
          // What the overlay shows about itself, for the app's menu.
          return {
            media: st.media && st.media.title,
            tracks: SL.Tracks ? SL.Tracks.list().map((t) => ({ id: t.id, lang: t.lang, label: t.label, lines: t.cues.length })) : [],
            player: !!SL.player,
            music,
          };
      }
      return null;
    },
  };
  api._parseLrc = parseLrc; // for tests
  Object.defineProperty(g, '__slMpv', { value: api });
  post('ready', {}).catch(() => {});
})(typeof globalThis !== 'undefined' ? globalThis : self);
