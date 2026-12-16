/* Subling for iPhone — subtitles made from the sound (docs/MADE-SUBTITLES.md). WebKit doesn't let a
 * page's sound be read, so the app reads the stream's own sound by itself and listens to it with
 * Apple's recognizer (ios/Subling/Ears). This file stands in for the extension's offscreen page
 * (offscreen/ears.js): made.js opens the same port and gets the same messages, so it stays unchanged.
 *
 * The app is ahead of the video: an iPhone plays a live Twitch channel some 15 seconds after its
 * sound is there. So a live channel is written ahead too, like a past broadcast, and each line has
 * its exact time. The app tells times of day for a live stream; the video's own clock comes from
 * getStartDate(), which WebKit takes from the same playlist.
 */
(function (g) {
  'use strict';
  const SL = g.SL;
  const app = g.webkit && g.webkit.messageHandlers && g.webkit.messageHandlers.ears;
  if (!SL || !SL.Made || !app || g.__slEars) return;
  const api = SL.api || g.chrome;
  const tell = (m) => app.postMessage(m).catch(() => {});

  const theVideo = () => (SL.Made.run && SL.Made.run.video) || (SL.player && SL.player.video) || document.querySelector('video');

  /** What the app can read for the video on this page, or null: { vod } { channel } { stream }, where
   * stream is the address its player has (for Twitch only used when that is for subscribers). */
  function source(v, u = location) {
    const src = v && (v.currentSrc || v.src);
    const stream = src && /^https?:[^?#]*\.m3u8([?#]|$)/i.test(src) ? { stream: src } : null;
    if (/(^|\.)twitch\.tv$/.test(u.hostname)) {
      const q = new URLSearchParams(u.search);
      const vod = (u.pathname.match(/\/videos?\/(\d+)/) || [])[1] || (q.get('video') || '').replace(/^v/, '');
      if (/^\d{5,}$/.test(vod)) return Object.assign({ vod }, stream);
      const channel = u.hostname.startsWith('player.') ? q.get('channel') : (u.pathname.match(/^\/(\w{2,25})\/?$/) || [])[1];
      if (channel) return Object.assign({ channel }, stream);
      return null; // clips: an ordinary file
    }
    // Any site whose player gives WebKit an HLS address (Kick does).
    return stream;
  }

  SL.Made.ENGINE_NAME.phone = 'this iPhone';
  SL.Made.supported = () => !!source(theVideo());

  /**
   * The video's clock ↔ the stream's. add: seconds to add to the video's time for the time of day.
   */
  class Wall {
    constructor() {
      this.add = null;
    }
    /** What to add now, or null while the video doesn't say. edge: how far the sound goes (time of day). */
    read(v, edge) {
      try {
        const d = v.getStartDate ? +v.getStartDate() : NaN;
        if (d > 1e12) return d / 1000;
      } catch {}
      // A player that feeds WebKit itself (iPad): its newest sound is about the app's newest.
      if (!edge || !v.buffered.length) return null;
      const a = edge - v.buffered.end(v.buffered.length - 1);
      return this.add != null && Math.abs(a - this.add) < 2.5 ? this.add : a;
    }
    /** Looks again; true when the video's clock is known. */
    update(v, edge) {
      const a = this.read(v, edge);
      if (a != null && (this.add == null || Math.abs(a - this.add) >= 0.2)) this.add = a;
      return this.add != null;
    }
  }

  /**
   * Lines that come after they were said (the video is close behind the stream) would never show:
   * they are put later together, by as little as needed. Usually 0.
   */
  class Late {
    constructor() {
      this.by = 0;
      this.last = [];
    }
    /** start, end: a text's times on the video's clock; now: where the video is. → seconds to add. */
    of(start, end, now) {
      this.last.push(now - start); // > 0: it began before it was ready
      if (this.last.length > 4) this.last.shift();
      if (this.last.length < 4) return this.by;
      const worst = Math.max(...this.last);
      if (Math.min(...this.last) > 0 && worst > this.by) this.by = Math.min(20, worst + 0.5);
      else if (worst < this.by - 3) this.by = Math.max(0, worst + 0.5);
      return this.by;
    }
  }

  /**
   * The lines written so far follow the video's clock: Twitch starts a live stream again at 0 after
   * a pause. `add` is what its times need now; each track remembers what its lines were written with.
   */
  function align(add) {
    const run = SL.Made.run;
    let moved = false;
    for (const t of SL.Tracks.list()) {
      if (!t.made || (run && run.key != null && !t.id.startsWith(`made:${run.key}:`))) continue;
      const by = t.wall == null ? 0 : t.wall - add;
      t.wall = add;
      if (!by) continue;
      for (const c of t.cues) for (const k of ['start', 'end', 'at', 'until']) if (typeof c[k] === 'number' && isFinite(c[k])) c[k] += by;
      t.rev++;
      moved = true;
    }
    if (moved) SL.Tracks.emit();
  }

  const event = () => {
    const ls = new Set();
    return { addListener: (f) => ls.add(f), removeListener: (f) => ls.delete(f), fire: (...a) => [...ls].forEach((f) => f(...a)) };
  };

  let open = null; // the port in use: one video at a time
  let ids = 0;

  class Port {
    constructor() {
      this.name = 'subling-ears';
      this.onMessage = event();
      this.onDisconnect = event();
      this.id = `${Date.now().toString(36)}-${++ids}`;
      this.wall = new Wall();
      this.late = new Late();
      this.edge = 0;
      this.wait = []; // live texts while the video hasn't told its clock yet
    }
    postMessage(m) {
      if (m.type === 'start') this.start(m);
      else if (m.type === 'hints') tell({ do: 'hints', id: this.id, hints: m.hints || [] });
      else if (m.type === 'stop') this.end();
      // ('at' goes out by itself below, with the time of day; the page has no sound to send.)
    }
    start(m) {
      const v = theVideo();
      const s = source(v);
      if (!s) return this.give({ type: 'error', code: 'sound', message: 'Subling can’t read the sound of this video.' });
      this.live = !s.vod && !isFinite(v.duration);
      this.wall.update(v, 0);
      tell(Object.assign({ do: 'start', id: this.id, lang: m.lang, hints: m.hints || [], t: this.now(v) }, s));
      clearInterval(this.timer);
      this.timer = setInterval(() => this.tick(), 1000);
    }
    /** Where the video is on the stream's clock. */
    now(v) {
      return this.live ? (this.wall.add == null ? Date.now() / 1000 - 15 : this.wall.add + v.currentTime) : v.currentTime;
    }
    tick() {
      const v = theVideo();
      if (!v) return;
      if (this.live) {
        if (this.wall.update(v, this.edge)) {
          align(this.wall.add);
          this.wait.splice(0).forEach((x) => this.text(x));
        }
      }
      tell({ do: 'at', id: this.id, t: this.now(v), paused: v.paused || v.ended });
    }
    give(m) {
      this.onMessage.fire(m, this);
    }
    on(m) {
      if (m.type === 'edge') this.edge = m.t;
      else if (m.type === 'text') this.text(m);
      else if (m.type === 'state') {
        if (m.phase !== 'starting') this.live = !!m.live;
        const o = { type: 'state', phase: m.phase, engine: 'phone', settle: 0, ahead: true };
        if (m.progress != null) o.progress = m.progress;
        if (m.message) Object.assign(o, { code: m.code, message: m.message });
        this.give(o);
      } else if (m.type === 'error') {
        this.give({ type: 'error', code: m.code, message: m.message });
        this.end();
      }
    }
    text(m) {
      let add = 0;
      if (this.live) {
        const v = theVideo();
        if (!v || !this.wall.update(v, this.edge)) return void (this.wait.push(m) > 50 && this.wait.shift());
        align(this.wall.add);
        add = -this.wall.add;
        const w = m.words;
        add += this.late.of(w[0][1] + add, w[w.length - 1][2] + add, v.currentTime);
      }
      this.give({ type: 'text', words: m.words.map(([t, a, b]) => [t, a + add, b + add]), final: true, heard: m.heard + add, job: m.job });
      if (this.live) align(this.wall.add); // (the first line makes the track)
    }
    end() {
      clearInterval(this.timer);
      if (open === this) open = null;
      tell({ do: 'stop', id: this.id });
    }
    disconnect() {
      this.end();
    }
  }

  /** The app's answers. */
  g.__slEars = (m) => open && m && m.id === open.id && open.on(m);

  const connect = api.runtime.connect;
  api.runtime.connect = function (...a) {
    const info = a[a.length - 1];
    if (!info || info.name !== 'subling-ears') return connect ? connect.apply(this, a) : undefined;
    if (open) open.end();
    return (open = new Port());
  };
  const send = SL.send;
  SL.send = function (type, ...rest) {
    return type === 'ears.open' ? Promise.resolve({ ok: true }) : send.call(this, type, ...rest);
  };
  addEventListener('pagehide', () => open && open.end());

  SL.PhoneEars = { source, Wall, Late, align }; // for the tests
})(typeof globalThis !== 'undefined' ? globalThis : self);
