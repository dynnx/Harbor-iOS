/* Subling — subtitles made from the sound, for a video that has none (docs/MADE-SUBTITLES.md):
 * taps the video's sound, sends it to offscreen/ears.js, and turns the words that come back into a
 * subtitle track like any other. Chrome only (the listening needs its offscreen page).
 * On a past Twitch broadcast the sound is read ahead of the video instead, and nothing is tapped.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const RATE = 16000;
  const BLOCK = 2048; // samples a message (0.13 s)

  const ENGINE_NAME = { mac: 'the Subling app', chrome: 'Chrome', ai: 'the AI model' };

  const b64 = (i16) => {
    const b = new Uint8Array(i16.buffer, i16.byteOffset, i16.byteLength);
    return btoa(String.fromCharCode.apply(null, b));
  };

  /** Sound time (seconds sent) ↔ video time: the video may pause, jump or play at another speed. */
  class Clock {
    constructor() {
      this.marks = []; // { s: seconds of sound at the block's start, v: video time there, rate }
    }
    mark(s, v, rate) {
      const l = this.marks[this.marks.length - 1];
      if (l && Math.abs(l.v + (s - l.s) * l.rate - v) < 0.25 && l.rate === rate) return;
      this.marks.push({ s, v, rate });
      if (this.marks.length > 400) this.marks.splice(0, 100);
    }
    video(s) {
      let i = this.marks.length - 1;
      while (i > 0 && this.marks[i].s > s) i--;
      const m = this.marks[i];
      return m ? m.v + (s - m.s) * m.rate : 0;
    }
  }

  /** The video's sound as 16 kHz mono blocks, while it plays. */
  class Tap {
    constructor(video, onBlock) {
      this.v = video;
      this.onBlock = onBlock;
    }
    /** true when the sound is coming; throws when this video can't be listened to. */
    async start() {
      let stream;
      try {
        stream = this.v.captureStream();
      } catch {
        throw Object.assign(new Error('This site doesn’t let its sound be read.'), { code: 'sound' });
      }
      const tracks = stream.getAudioTracks();
      if (!tracks.length) {
        stream.getTracks().forEach((t) => t.stop());
        return false; // not loaded yet
      }
      stream.getVideoTracks().forEach((t) => t.stop());
      const ctx = (this.ctx = new AudioContext({ sampleRate: RATE }));
      this.stream = stream;
      this.src = ctx.createMediaStreamSource(new MediaStream(tracks));
      const node = (this.node = ctx.createScriptProcessor(BLOCK, 2, 1));
      node.onaudioprocess = (e) => {
        const b = e.inputBuffer;
        const l = b.getChannelData(0);
        const r = b.numberOfChannels > 1 ? b.getChannelData(1) : l;
        const out = new Int16Array(l.length);
        let peak = 0;
        for (let i = 0; i < out.length; i++) {
          const x = Math.max(-1, Math.min(1, (l[i] + r[i]) / 2));
          if (x > peak) peak = x;
          out[i] = x * 0x7fff;
        }
        this.onBlock(out, peak);
      };
      this.src.connect(node);
      node.connect(ctx.destination); // silence out; it only runs when connected
      // A new source in the same element (the next stream, an ad ending): its tracks change.
      this.onTrack = () => this.onLost && this.onLost();
      tracks.forEach((t) => t.addEventListener('ended', this.onTrack));
      if (ctx.state === 'suspended') ctx.resume().catch(() => {});
      return true;
    }
    wake() {
      if (this.ctx && this.ctx.state === 'suspended') this.ctx.resume().catch(() => {});
    }
    stop() {
      try {
        if (this.node) this.node.onaudioprocess = null;
        if (this.src) this.src.disconnect();
        if (this.node) this.node.disconnect();
        if (this.stream) this.stream.getTracks().forEach((t) => (t.removeEventListener('ended', this.onTrack), t.stop()));
        if (this.ctx) this.ctx.close().catch(() => {});
      } catch {}
      this.ctx = this.node = this.src = this.stream = null;
    }
  }

  let gens = 0;

  /** How long a line stays up after it was written: time to read it. */
  const readTime = (text) => 2.4 + text.length * (/[\u3040-\u9fff\uac00-\ud7af]/.test(text) ? 0.15 : 0.055);

  /** A word the page's dictionary or your lists have: it was heard whole (MadeDraft). */
  function isWord(lang) {
    return (w) => {
      const W = SL.Words;
      if (!W || W.lang !== lang) return false;
      const has = (k) => !!k && ((W.fam && W.fam.has(k)) || (W.levelSet && W.levelSet.has(k)) || !!W.map[k] || SL.madeCommon(k, lang));
      return has(w) || (w.includes("'") && has(w.slice(w.lastIndexOf("'") + 1)));
    };
  }

  const Made = {
    ENGINE_NAME,
    state: { on: false, phase: 'off' },
    supported() {
      if (this.can == null) {
        try {
          // Only Chrome has the page that listens (offscreen/ears.js).
          this.can = !g.__SL_CTX && (SL.api.runtime.getManifest().permissions || []).includes('offscreen') && !!HTMLMediaElement.prototype.captureStream;
        } catch {
          this.can = false;
        }
      }
      return this.can;
    },
    /**
     * A stream held back by delay.js: { now, video }. While it is set,
     *   now()   says which moment is on screen, on the clock of the video that is listened to; finished
     *           lines then show at their own times, like any subtitles, and the half-said one doesn't;
     *   open    (optional) true: it does, from its start on (its words are there before they are said);
     *   video   (optional) is the element to listen to, when it isn't the one being watched. Its
     *           currentTime is that clock.
     * Set it with hold({ … }), and hold(null) when the stream is live again.
     */
    held: null,
    hold(h) {
      this.held = h || null;
      const run = this.run;
      if (!run) return;
      const v = (h && h.video) || run.watched;
      if (v !== run.video) {
        // The other element has a clock of its own: the lines so far stay, what follows is a new stretch.
        this.unwatch(run);
        run.video = v;
        this.watchVideo(run);
        run.at = null;
        if (run.tap) run.tap.onLost();
      }
    },

    set(p) {
      Object.assign(this.state, p);
      if (this.onState) this.onState(this.state);
    },

    /** video: the element; key: what identifies it (the page); vod: a past Twitch broadcast's id. */
    async start({ video, key, lang, vod, onTrack }) {
      this.stop();
      const run = (this.run = {});
      const live = () => this.run === run;
      Object.assign(run, { video, watched: video, key, lang, onTrack, voices: [], draft: new SL.MadeDraft({ lang, isWord: isWord(lang) }), fixKey: SL.Stream.key(), clock: new Clock(), sent: 0, peak: 0, quiet: 0, heard: [], cues: new WeakMap() });
      for (const t of SL.Tracks.list()) if (t.made && t.id !== `made:${key}:${lang}`) SL.Tracks.remove(t.id); // another language's
      this.state = { on: true, phase: 'starting', lang, error: '' };
      this.set({});
      try {
        const r = await SL.send('ears.open');
        if (!r || !r.ok) throw new Error('This browser can’t do it.');
        if (!live()) return;
        const port = (run.port = SL.api.runtime.connect({ name: 'subling-ears' }));
        port.onMessage.addListener((m) => live() && this.on(run, m));
        port.onDisconnect.addListener(() => live() && this.fail(run, 'The listening stopped. Start it again.'));
        if (this.held && this.held.video) run.video = this.held.video;
        run.onPause = () => this.gap(run);
        run.onSeek = () => {
          this.gap(run);
          this.restart(run);
          run.at = null; // what is heard from here on is a new stretch
          if (run.ahead) this.where(run);
        };
        // A new source in the same element (Twitch after a pause, an ad): the old tap stays silent.
        run.onLoad = () => run.tap && run.tap.onLost();
        run.onWake = () => run.tap && run.tap.wake();
        this.watchVideo(run);
        document.addEventListener('pointerdown', run.onWake, true);
        document.addEventListener('keydown', run.onWake, true);
        run.timer = setInterval(() => (run.ahead ? this.where(run) : this.watch(run)), 1000);
        const S = SL.S;
        run.hints = S.madeHints === false ? [] : SL.Stream.hints(lang);
        port.postMessage({
          type: 'start',
          lang,
          engine: S.madeEngine || 'auto',
          vod: vod ? { id: vod, at: video.currentTime } : null,
          hints: run.hints,
          second: S.madeSecondPass !== false,
          voices: !!S.madeVoices,
          livehead: vod ? null : SL.Delay.livehead(),
        });
        if (!vod) SL.Delay.attach(run); // held back, its sound read ahead (delay.js)
      } catch (e) {
        if (live()) this.fail(run, (e && e.message) || String(e));
      }
    },

    watchVideo(run) {
      const v = run.video;
      v.addEventListener('pause', run.onPause);
      v.addEventListener('seeked', run.onSeek);
      v.addEventListener('loadeddata', run.onLoad);
    },
    unwatch(run) {
      const v = run.video;
      v.removeEventListener('pause', run.onPause);
      v.removeEventListener('seeked', run.onSeek);
      v.removeEventListener('loadeddata', run.onLoad);
    },

    stop() {
      const run = this.run;
      this.run = null;
      if (!run) return;
      clearInterval(run.timer);
      clearTimeout(run.later);
      SL.Delay.detach(run);
      if (run.tap) run.tap.stop();
      this.unwatch(run);
      document.removeEventListener('pointerdown', run.onWake, true);
      document.removeEventListener('keydown', run.onWake, true);
      this.closeOpen(run);
      try {
        run.port && run.port.disconnect();
      } catch {}
      this.state = { on: false, phase: 'off' };
      this.set({});
    },

    fail(run, message, code) {
      this.stop();
      this.set({ phase: 'error', error: message, code: code || '' });
    },

    on(run, m) {
      if (SL.Delay.message(run, m)) return;
      if (m.type === 'error') return this.fail(run, m.message, m.code);
      if (m.type === 'state') {
        if (m.engine) run.engine = m.engine;
        if (m.settle != null) {
          run.settle = m.settle;
          if (run.lines) run.lines.settle = m.settle;
        }
        if (m.phase === 'listening') {
          const ahead = !!m.ahead;
          if (run.ahead != null && ahead !== run.ahead) {
            // From reading a past broadcast ahead to listening while it plays, or back.
            this.closeOpen(run);
            run.lines = null;
            run.job = null;
            run.at = null;
            if (ahead && run.tap) {
              run.tap.stop();
              run.tap = null;
            }
          }
          run.ahead = ahead;
          const t = SL.Tracks.get(`made:${run.key}:${run.lang}`);
          if (t) t.live = !ahead;
          if (!ahead && !run.tap) this.listen(run);
        }
        if (m.phase === 'done') this.leftOver(run);
        return this.set({ phase: m.phase, engine: run.engine, ahead: run.ahead, progress: m.progress, behind: !!m.behind, switched: m.switched || '', code: m.code || '', message: m.message || '' });
      }
      if (m.type === 'text') this.text(run, m);
      else if (m.type === 'fix') this.fix(run, m);
      else if (m.type === 'voice') this.voice(run, m);
    },

    /** Tell the recognizer which words to expect now, when they have changed enough to matter. */
    hint(run, now) {
      run.fixKey = SL.Stream.key(); // a past broadcast's channel is known a little later
      if (SL.S.madeHints === false || (!now && Date.now() - (run.hinted || 0) < 60000)) return;
      run.hinted = Date.now();
      const next = SL.Stream.hints(run.lang);
      const had = new Set((run.hints || []).map((x) => x.toLowerCase()));
      const fresh = next.filter((x) => !had.has(x.toLowerCase())).length;
      if (!(now ? fresh : fresh >= 4)) return;
      run.hints = next;
      this.post(run, { type: 'hints', hints: next });
    },

    /** A new stretch of listening: its sentences are numbered apart from the ones before (cue.sid). */
    cutter(run) {
      run.gen = ++gens;
      run.lines = new SL.MadeLines({ lang: run.lang, settle: run.settle || 0 });
    },

    /** Tap the sound (tried again until the video has some). */
    async listen(run) {
      const tap = new Tap(run.video, (pcm, peak) => this.block(run, pcm, peak));
      run.tap = tap;
      tap.onLost = () => {
        if (this.run !== run || run.tap !== tap) return;
        tap.stop();
        run.tap = null;
        this.gap(run);
        setTimeout(() => this.run === run && !run.tap && this.listen(run), 200);
      };
      try {
        if (await tap.start()) return;
        if (this.run !== run) return tap.stop();
        run.tap = null;
        setTimeout(() => this.run === run && !run.tap && this.listen(run), 1000);
      } catch (e) {
        if (this.run === run) this.fail(run, e.message, e.code);
      }
    },

    /** Twitch's ads play in the stream itself: not worth subtitles. */
    ad() {
      return !!document.querySelector('[data-a-target="video-ad-label"],[data-a-target="video-ad-countdown"],.ad-showing');
    },

    block(run, pcm, peak) {
      const v = run.video;
      if (v.paused || v.seeking || v.ended || v.readyState < 3 || run.adNow) return;
      const len = pcm.length / RATE;
      // The block ended about now.
      const rate = v.playbackRate || 1;
      run.clock.mark(run.sent, v.currentTime - len * rate, rate);
      if (SL.Replay) SL.Replay.feed(v.currentTime - len * rate, pcm, rate);
      run.sent += len;
      run.fresh = true;
      if (!run.at) run.heard.push((run.at = [v.currentTime, v.currentTime]));
      run.at[1] = Math.max(run.at[1], v.currentTime);
      run.peak = Math.max(run.peak, peak);
      this.post(run, { type: 'pcm', d: b64(pcm) });
      SL.Delay.hear(run, pcm);
    },

    /** The video stopped or jumped: a line may not go across, and some silence lets the last words out. */
    gap(run) {
      if (!run.fresh || run.ahead) return;
      run.fresh = false;
      run.lines && run.lines.breakAt(run.sent);
      const s = 1.5;
      run.clock.mark(run.sent, run.clock.video(run.sent), 0);
      for (let i = 0; i < Math.round((s * RATE) / BLOCK); i++) {
        run.sent += BLOCK / RATE;
        this.post(run, { type: 'pcm', d: b64(new Int16Array(BLOCK)) });
      }
    },

    post(run, m) {
      try {
        run.port.postMessage(m);
      } catch {}
    },

    /** Once a second while listening: is there any sound at all, is an ad playing? */
    watch(run) {
      const v = run.video;
      const ad = this.ad();
      if (ad && !run.adNow) this.gap(run);
      run.adNow = ad;
      this.hint(run);
      this.leftOver(run, run.sent - 1);
      if (run.tap) run.tap.wake();
      if (!v.paused && run.tap && !ad && v.readyState >= 3) {
        run.quiet = run.peak > 0.0005 ? 0 : run.quiet + 1;
        run.peak = 0;
        if (run.quiet % 4 === 3) run.tap.onLost(); // perhaps the tap, not the video
        const silent = run.quiet >= 12;
        if (silent !== !!this.state.silent) this.set({ silent });
      }
    },

    where(run) {
      this.hint(run);
      const t = run.video.currentTime;
      if (Math.abs(t - (run.told || -9)) < 2) return;
      run.told = t;
      this.post(run, { type: 'at', t });
    },

    /** The track the lines go into. */
    track(run) {
      const id = `made:${run.key}:${run.lang}`;
      let t = SL.Tracks.get(id);
      if (!t) {
        t = SL.Tracks.put({ id, lang: run.lang, label: 'Made by Subling', source: 'made', live: !run.ahead, cues: [] });
        t.made = true;
        run.onTrack && run.onTrack(t);
      }
      return t;
    },

    text(run, m) {
      if (run.ahead) return this.written(run, m);
      if (!run.lines) this.cutter(run);
      const r = run.lines.update({ words: m.words, final: m.final, heard: m.heard, loose: m.loose });
      const t = this.track(run);
      const now = run.video.currentTime;
      const C = run.clock;
      let changed = !!r.done.length;
      // Lines kept while they were being said get their exact times when the engine has them, and
      // its last word on what was said.
      for (const l of r.moved) {
        const c = run.cues.get(l);
        if (!c) continue;
        c.start = C.video(l.start);
        c.end = Math.max(c.start + 0.4, C.video(l.end));
        if (l.now && !c.fixed && !SL.madeSame(l.now, c.raw)) this.rewrite(run, c, l.now);
      }
      // (rough: kept while it was being said, its times are still about a second late)
      const rough = !!m.loose && !m.final;
      if (!rough) for (const c of t.cues.slice(-40)) if (c.rough) c.rough = false;
      if (r.done.length) run.draft.reset();
      const text = r.open && !this.before(run, now) ? run.draft.next(r.open.text) : '';
      const shown = run.open ? SL.madeNorm(run.open.raw) : '';
      if (r.done.length || !r.open) this.closeOpen(run, t);
      // The first was read while it was being said: it stays where it is, without a gap.
      r.done.forEach((l, i) => this.finish(run, t, l, now, !i && !!shown && (shown.startsWith(SL.madeNorm(l.text)) || SL.madeNorm(l.text).startsWith(shown)), rough));
      if (this.open(run, t, text, r.open)) changed = true;
      clearTimeout(run.later);
      if (run.draft.wait && r.open) {
        // The last word was perhaps only half heard, and nothing more came: show it.
        run.later = setTimeout(() => {
          if (this.run !== run || !run.open) return;
          if (!this.open(run, t, run.draft.next(null), r.open, run.open.start)) return;
          t.rev++;
          if (this.onLine) this.onLine(t, 0);
        }, run.draft.wait);
      }
      t.edge = C.video(m.heard);
      if (!changed) return;
      t.rev++;
      if (this.onLine) this.onLine(t, r.done.length);
    },

    /** A finished line goes into the track. */
    finish(run, t, l, now, shown, rough = false) {
      const C = run.clock;
      const start = C.video(l.start);
      const end = Math.max(start + 0.4, C.video(l.end));
      if (this.before(run, (start + end) / 2)) return; // a stretch played again: its lines are there already
      // Several lines at once (after a long sentence): one after the other, each long enough to read.
      const p = run.lastLine;
      const at = !shown && p && p.at <= now + 5 ? Math.min(now + 4, Math.max(now, p.at + Math.min(2.4, readTime(p.text) * 0.5))) : now;
      const text = SL.Fixes.apply(l.text, run.lang, run.fixKey);
      const cue = (run.lastLine = { start, end, text, raw: l.text, sid: run.gen + '.' + l.sid, at, until: at + readTime(text), rough });
      this.speaker(run, cue);
      run.cues.set(l, cue);
      this.place(t.cues, cue);
      run.count = (run.count || 0) + 1;
    },

    /** The line being said, as it is now: a new cue only when its text is another one. true: it changed. */
    open(run, t, raw, o, start) {
      const was = run.open;
      const text = raw ? SL.Fixes.apply(raw, run.lang, run.fixKey) : '';
      if (was && text === was.text) return false;
      if (!was && !text) return false;
      this.closeOpen(run, t);
      if (!text) return true;
      const sid = run.gen + '.' + o.sid;
      const from = start != null ? start : was && was.sid === sid ? was.start : Math.min(run.video.currentTime, run.clock.video(o.start));
      run.open = { start: from, end: Infinity, text, raw, sid, draft: true };
      t.cues.push(run.open);
      return true;
    },

    /** The end of a stretch that waited for more words, and none came. */
    leftOver(run, heard) {
      if (!run.lines) return;
      const list = heard == null ? run.lines.flush() : run.lines.tick(heard);
      if (!list.length) return;
      const t = this.track(run);
      if (run.ahead) this.put(run, t, list);
      else {
        run.draft.reset();
        this.closeOpen(run, t);
        for (const l of list) this.finish(run, t, l, run.video.currentTime);
      }
      t.rev++;
      if (this.onLine) this.onLine(t, list.length);
    },

    /** Is this line being looked at (pointed at, or its word's card open)? Then it stays as it is. */
    looking: () => false,

    /** A finished line gets another text: true when it did. Its translation is made again. */
    rewrite(run, cue, raw, how) {
      const text = SL.Fixes.apply(raw, run ? run.lang : SL.Made.langOf(cue), run ? run.fixKey : SL.Stream.key());
      if (this.looking(cue) || SL.Fixes.cue() === cue) return false;
      cue.raw = raw;
      if (how) Object.assign(cue, how);
      if (text === cue.text) return false;
      cue.text = text;
      if (cue.until) cue.until = Math.max(cue.until, (cue.at || 0) + readTime(text));
      const t = this.trackOf(cue);
      if (t) t.rev++;
      if (this.onRewrite) this.onRewrite(t, cue);
      return true;
    },
    trackOf: (cue) => SL.Tracks.list().find((t) => t.made && t.cues.includes(cue)) || null,
    langOf(cue) {
      const t = this.trackOf(cue);
      return t ? t.lang : SL.S.targetLang;
    },

    /** Typed over by hand (fixes.js): this line says exactly that. */
    correct(cue, text) {
      cue.text = cue.raw = text;
      cue.fixed = true;
      const t = this.trackOf(cue);
      if (t) t.rev++;
      if (this.onRewrite) this.onRewrite(t, cue);
    },
    /** The corrections changed: the lines already here follow, and the recognizer hears of them. */
    refix() {
      const key = SL.Stream.key();
      for (const t of SL.Tracks.list()) {
        if (!t.made) continue;
        for (const c of t.cues) {
          if (c.raw == null) continue;
          const text = SL.Fixes.apply(c.raw, t.lang, key);
          if (text === c.text) continue;
          c.text = text;
          t.rev++;
          if (this.onRewrite) this.onRewrite(t, c);
        }
      }
      if (this.run) this.hint(this.run, true);
    },

    /** The second pass heard a finished stretch again, better: its words go to the lines they belong to. */
    fix(run, m) {
      const t = SL.Tracks.get(`made:${run.key}:${run.lang}`);
      const C = run.clock;
      if (!t || run.ahead || !Array.isArray(m.words) || !m.words.length || !C.marks.length) return;
      const a = C.video(m.start) - 0.4;
      const b = C.video(m.end) + 0.4;
      if (!(b > a) || b - a > (m.end - m.start) * 3 + 5) return; // the video was moved in the middle of it
      const lines = t.cues.filter((c) => !c.draft && (c.start + c.end) / 2 > a && (c.start + c.end) / 2 < b);
      if (!lines.length) return;
      const texts = SL.madeShare(lines, m.words.map(([w, s, e]) => [w, C.video(s), C.video(e)]), run.lang);
      let n = 0;
      lines.forEach((c, i) => {
        const x = texts[i];
        // Nothing, or something of quite another size: the two didn't hear the same thing here.
        if (!x || c.fixed || x.length > c.raw.length * 2.2 + 12 || x.length < c.raw.length * 0.4 - 4) return;
        if (SL.madeSame(x, c.raw)) c.fixed = true;
        else if (this.rewrite(run, c, x, { fixed: true })) n++;
      });
      if (n && this.onLine) this.onLine(t, n);
    },

    /** Who speaks from `start` to `end`: the newest word on a moment counts. */
    voice(run, m) {
      if (!(m.end > m.start) || !Number.isInteger(m.id) || m.id < 0) return;
      const C = run.clock;
      const a = run.ahead ? m.start : C.video(m.start);
      const b = run.ahead ? m.end : C.video(m.end);
      const next = [];
      for (const v of run.voices) {
        if (v.b <= a || v.a >= b) next.push(v);
        else {
          if (v.a < a) next.push({ a: v.a, b: a, id: v.id });
          if (v.b > b) next.push({ a: b, b: v.b, id: v.id });
        }
      }
      next.push({ a, b, id: m.id });
      run.voices = next.slice(-400);
      const t = SL.Tracks.get(`made:${run.key}:${run.lang}`);
      if (!t) return;
      let n = 0;
      for (let i = t.cues.length - 1; i >= 0 && i > t.cues.length - 400; i--) {
        const c = t.cues[i];
        if (!c.draft && c.end > a && c.start < b && this.speaker(run, c)) n++;
      }
      if (!n) return;
      t.rev++;
      if (this.onLine) this.onLine(t, 0);
    },
    /** The voice heard for most of a line. true: it is another one than before. */
    speaker(run, cue) {
      const by = new Map();
      for (const v of run.voices) {
        const d = Math.min(v.b, cue.end) - Math.max(v.a, cue.start);
        if (d > 0.1) by.set(v.id, (by.get(v.id) || 0) + d);
      }
      const top = [...by].sort((x, y) => y[1] - x[1])[0];
      if (!top || cue.voice === top[0]) return false;
      cue.voice = top[0];
      return true;
    },

    /** The line still being written is always the track's last; it leaves before the next update. */
    closeOpen(run, track) {
      const t = track || SL.Tracks.get(`made:${run.key}:${run.lang}`);
      if (t && run.open) {
        const i = t.cues.lastIndexOf(run.open);
        if (i >= 0) t.cues.splice(i, 1);
      }
      run.open = null;
    },

    /**
     * Twitch starts a live stream's clock again at 0 after every pause: the lines so far move to
     * before it, so nothing new is taken for something heard already.
     */
    restart(run) {
      const v = run.video;
      const far = run.heard.reduce((m, h) => Math.max(m, h[1]), 0);
      if (isFinite(v.duration) || v.currentTime > 1.5 || run.ahead || far < v.currentTime + 1) return;
      const by = far + 5;
      run.clock.marks.forEach((m) => (m.v -= by));
      if (SL.Replay && SL.Replay.shift) SL.Replay.shift(by);
      run.voices.forEach((v) => ((v.a -= by), (v.b -= by)));
      const t = SL.Tracks.get(`made:${run.key}:${run.lang}`);
      if (t) {
        for (const c of t.cues) {
          c.start -= by;
          c.end -= by;
        }
        t.rev++;
      }
      run.heard = [];
      run.at = run.lastLine = null;
    },

    /** Was this moment listened to before the last jump? */
    before(run, t) {
      return run.heard.some((h) => h !== run.at && t >= h[0] && t < h[1] - 1);
    },

    /**
     * The lines of a live track to show at time t: the last finished one for as long as it takes to
     * read, and under it the one being written (settings.madeLines 'one': one of the two). A stretch
     * played again shows like any subtitles (null: the player's usual way).
     */
    showing(track, t) {
      const run = this.run;
      if (!run || !track.id.startsWith(`made:${run.key}:`)) return null;
      const c = track.cues;
      const n = run.open && c[c.length - 1] === run.open ? c.length - 1 : c.length;
      if (this.held) return this.onTime(c, this.held.open ? c.length : n, this.held.now());
      if (this.before(run, t)) return null;
      const out = [];
      for (let i = n - 1; i >= 0 && i > n - 12; i--) {
        if (c[i].at <= t + 0.05 && t < c[i].until) {
          out.push(i);
          break;
        }
      }
      // Written ahead, before this broadcast could only be listened to: at their own times.
      if (!out.length && n && c[n - 1].at == null) out.push(...this.onTime(c, n, t));
      if (n < c.length) {
        // One line: the finished one gives way once the next is more than a word or two and it was there long enough to read.
        if (out.length && SL.S.madeLines === 'one') {
          const l = c[out[0]];
          if (t < l.at + Math.min(2.2, readTime(l.text) * 0.45) || run.open.text.length < (/[\u3040-\u9fff]/.test(run.open.text) ? 4 : 14)) return out;
          out.pop();
        }
        out.push(n);
      }
      return out;
    },
    /** Lines at their own times (a stream held back): each stays until the next, or as long as it takes to read. */
    onTime(c, n, t) {
      let i = n - 1;
      while (i >= 0 && c[i].start > t + 0.1) i--;
      if (i < 0) return [];
      return t < Math.max(c[i].end + 0.3, c[i].start + readTime(c[i].text)) ? [i] : [];
    },

    /** In time order. */
    place(cues, cue) {
      let i = cues.length;
      while (i > 0 && cues[i - 1].start > cue.start) i--;
      cues.splice(i, 0, cue);
    },

    /** Lines of a past broadcast, where the video hasn't any yet. */
    put(run, t, list) {
      for (const l of list) {
        const text = SL.Fixes.apply(l.text, run.lang, run.fixKey);
        const cue = { start: l.start, end: Math.max(l.end, l.start + 0.8), text, raw: l.text, sid: run.gen + '.' + l.sid };
        const mid = (cue.start + cue.end) / 2;
        if (t.cues.some((c) => c.start < mid && mid < c.end)) continue;
        this.speaker(run, cue);
        this.place(t.cues, cue);
        run.count = (run.count || 0) + 1;
      }
    },

    /** A past broadcast: lines with the video's own times, ready before they are said. */
    written(run, m) {
      if (run.job !== m.job) {
        if (run.lines) this.put(run, this.track(run), run.lines.flush());
        run.job = m.job;
        this.cutter(run);
      }
      const r = run.lines.update({ words: m.words, final: m.final, heard: m.heard });
      if (!r.done.length) return;
      const t = this.track(run);
      this.put(run, t, r.done);
      // A burst of lines at the start: tell the player a few times a second at most.
      if (!run.tell) {
        run.tell = setTimeout(() => {
          run.tell = 0;
          t.rev++;
          SL.Tracks.emit();
        }, run.count < 20 ? 60 : 1500);
      }
    },
  };

  SL.Made = Made;
  SL.MadeClock = Clock;
  SL.MadeTap = Tap;
})(typeof globalThis !== 'undefined' ? globalThis : self);
