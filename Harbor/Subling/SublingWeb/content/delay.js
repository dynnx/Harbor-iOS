/* Subling — a live stream held back a few seconds (settings.madeDelay), so its lines are ready when they are said.
 *
 * Twitch's own player keeps the last half minute of a live stream, so it is only moved back in it:
 * the picture and the sound stay exactly Twitch's. Meanwhile offscreen/twitch-live.js reads the
 * stream's sound at its live edge, and the lines written from it get their exact place on the
 * video: now and then a few seconds of what the video plays are sent along and found in what was
 * read. When any of it can't be done, subtitles go on as usual for a live stream (made.js).
 *
 * made.js calls attach / detach (a run began, ended), message (from the offscreen page) and
 * livehead (what to ask it for); main.js and player.js use supported, choose and said.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const RATE = 16000;
  const PROBE = 3.2; // seconds of sound sent to find the place
  const NOT_CHANNELS = /^(directory|videos|settings|subscriptions|inventory|wallet|drops|search|jobs|turbo|prime|downloads|friends|messages|moderator|u|p|team|clip|clips|login|signup|store|following|privacy|legal|popout|embed|user|dashboard|broadcast|bits|redeem|products|events|creatorcamp|annual-recap)$/i;
  const CHOICES = [0, 5, 8, 12];

  // ------------------------------------------------------------------ pure parts
  /** The channel whose live stream this address shows, or ''. */
  function channelOf(href) {
    try {
      const u = new URL(href);
      if (!/(^|\.)twitch\.tv$/.test(u.hostname)) return '';
      if (u.hostname === 'player.twitch.tv') return (u.searchParams.get('channel') || '').toLowerCase();
      const m = u.pathname.match(/^\/(?:(?:popout|moderator|embed)\/)?(\w{2,25})(?:\/(?:live|player|embed))?\/?$/);
      return m && !NOT_CHANNELS.test(m[1]) ? m[1].toLowerCase() : '';
    } catch {
      return '';
    }
  }

  /**
   * What to do with the player now: lag, how far it is from the end of what it has loaded; room, how
   * far back it could go from there; target, where it should be. → 'back' | 'wait' | 'ok'
   */
  function holdStep({ lag, room, target }) {
    if (lag >= target - 0.9) return 'ok';
    return room >= target + 0.3 ? 'back' : 'wait';
  }

  /** Where the sound began in video time, from [video time, sound so far] at several moments. */
  function startOf(marks) {
    const d = marks.map(([v, s]) => v - s).sort((a, b) => a - b);
    return d.length ? d[d.length >> 1] : 0;
  }

  const b64 = (i16) => {
    const b = new Uint8Array(i16.buffer, i16.byteOffset, i16.byteLength);
    let s = '';
    for (let i = 0; i < b.length; i += 0x4000) s += String.fromCharCode.apply(null, b.subarray(i, i + 0x4000));
    return btoa(s);
  };

  const edgeOf = (v) => {
    const b = v.buffered;
    return b.length ? b.end(b.length - 1) : 0;
  };
  const firstOf = (v) => {
    const b = v.buffered;
    return b.length ? b.start(b.length - 1) : 0;
  };

  // ------------------------------------------------------------------ the player, held back
  const Delay = {
    CHOICES,
    on: false,
    channelOf,
    holdStep,
    startOf,
    drift: [], // the last corrections, in seconds (for the tests)

    supported() {
      return !!(SL.Made && SL.Made.supported() && SL.MadeTap && channelOf(location.href));
    },
    /** The seconds chosen in the settings; 0 when off. */
    seconds() {
      const n = +SL.S.madeDelay || 0;
      return n > 0 ? Math.min(15, Math.max(3, n)) : 0;
    },

    /** Hold the player back this many seconds more than Twitch does. */
    async start(video, seconds) {
      if (!video || !(seconds > 0) || isFinite(video.duration)) return false;
      this.stop(true);
      const h = (this.held = { v: video, seconds, base: this.natural(video), moves: [], stuck: 0, last: video.currentTime });
      h.onRate = () => this.pace(h);
      video.addEventListener('ratechange', h.onRate);
      this.pin(video, true);
      h.timer = setInterval(() => this.hold(h), 500);
      this.on = true;
      this.hold(h);
      return true;
    },

    /** How far behind its loaded end the player sits by itself. */
    natural(v) {
      const lag = edgeOf(v) - v.currentTime;
      return lag > 0.3 && lag < 5 ? lag : 2.5;
    },

    /** Let go of the player, and back to live (stay: where it is). */
    stop(stay) {
      const h = this.held;
      this.held = null;
      this.on = false;
      if (!h) return;
      clearInterval(h.timer);
      const v = h.v;
      v.removeEventListener('ratechange', h.onRate);
      this.pin(v, false);
      if (stay || !v.isConnected || v.paused || v.readyState < 1) return;
      const to = edgeOf(v) - h.base;
      if (to > v.currentTime + 1) {
        v.currentTime = to;
        this.pushOn(v);
      }
    },

    /**
     * Twitch plays a little faster to catch up with live. Not while held back: inject.js leaves that
     * out in the page (setting it back each time, 40 times a second, costs a lot), and what still
     * comes through is set back here.
     */
    pin(v, on) {
      const n = [...document.querySelectorAll('video')].indexOf(v);
      if (n >= 0) SL.page.call('hold-rate', { n, on }, 1000);
    },
    /** The speed: 1, or a little more when it is further back than asked (after a hiccup). */
    pace(h) {
      const v = h.v;
      const r = v.playbackRate;
      if (r < 0.9 || r > 1.1) return; // another speed was chosen by someone
      const over = edgeOf(v) - v.currentTime - h.base - h.seconds;
      const want = over > 1.5 || (r > 1 && over > 0.5) ? 1.03 : 1;
      if (Math.abs(r - want) > 0.001) v.playbackRate = want;
    },

    hold(h) {
      const v = h.v;
      if (this.held !== h) return;
      if (!v.isConnected) return this.stop(true);
      if (v.paused || v.seeking || v.ended || SL.Made.ad()) {
        h.stuck = 0;
        return;
      }
      const now = Date.now();
      // Moved back and not playing again: forward a little, and if that doesn't help, let go.
      if (v.currentTime === h.last && edgeOf(v) - v.currentTime > 1) {
        if (++h.stuck === 6) v.currentTime += 0.2;
        else if (h.stuck > 14) return this.giveUp('The player didn’t want to be held back, so it’s live again.');
      } else h.stuck = 0;
      h.last = v.currentTime;
      this.pace(h);
      const edge = edgeOf(v);
      const step = holdStep({ lag: edge - v.currentTime, room: edge - firstOf(v), target: h.base + h.seconds });
      if (step !== 'back' || now - (h.moves[h.moves.length - 1] || 0) < 4000) return;
      h.moves = h.moves.filter((x) => now - x < 90000);
      if (h.moves.length >= 5) return this.giveUp('The stream keeps jumping to live, so it isn’t held back any more.');
      h.moves.push(now);
      v.currentTime = edge - h.base - h.seconds;
      this.pushOn(v);
    },

    /** A jump of ours must never leave the player stopped. */
    pushOn(v) {
      if (this.cur) this.cur.lastT = v.currentTime; // (and isn't the stream starting afresh)
      const p = v.paused;
      setTimeout(() => !p && v.paused && v.isConnected && v.play().catch(() => {}), 400);
    },

    // ---------------------------------------------------------------- with the subtitles (made.js)
    livehead() {
      this.was = this.seconds();
      return this.seconds() && this.supported() ? { channel: channelOf(location.href) } : null;
    },

    attach(run) {
      if (!this.livehead()) return;
      const v = run.video;
      const c = (this.cur = { run, v, off: null, misses: 0, next: Date.now() + 1500, lastT: v.currentTime });
      c.onLoad = () => this.moved(c);
      c.onSeek = () => {
        this.dropProbe(c, 1000);
        if (c.ear) this.listen(c);
      };
      v.addEventListener('loadeddata', c.onLoad);
      v.addEventListener('seeked', c.onSeek);
      c.timer = setInterval(() => this.tick(c), 500);
    },

    detach(run) {
      const c = this.cur;
      if (!c || c.run !== run) return;
      this.cur = null;
      SL.Made.hold(null);
      clearInterval(c.timer);
      c.v.removeEventListener('loadeddata', c.onLoad);
      c.v.removeEventListener('seeked', c.onSeek);
      this.unlisten(c);
      // On another page the player shows something else already: nothing to go back from.
      this.stop(!!(SL.pageKey && SL.pageKey() !== run.key));
    },

    /** Something can't be done: live subtitles as usual, said once. */
    giveUp(text) {
      const c = this.cur;
      this.stop();
      if (!c || c.gone) return;
      c.gone = true;
      this.dropProbe(c);
      this.unlisten(c);
      this.post(c, { type: 'rest' });
      SL.toast(text || 'This stream can’t be read ahead, so its subtitles come live.');
    },

    post(c, m) {
      try {
        c.run.port.postMessage(m);
      } catch {}
    },

    /** What the subtitles menu says about it; '' when there is nothing to say. */
    said() {
      const c = this.cur;
      if (!c) return '';
      if (c.gone) return 'This stream can’t be held back';
      if (c.run.head) return this.on ? `Held back ${this.held.seconds} seconds` : '';
      if (this.on) return `Held back ${this.held.seconds} seconds. ${c.ads ? 'Twitch is showing ads, so lines come live until they end' : 'Getting the lines ready…'}`;
      return c.ads ? 'Waiting for Twitch’s ad to end before holding the stream back' : 'Getting ready to hold the stream back…';
    },

    trackOf: (run) => SL.Tracks.get(`made:${run.key}:${run.lang}`),

    tick(c) {
      const v = c.v;
      const now = Date.now();
      if (this.cur !== c || c.gone) return;
      const t = v.currentTime;
      this.moved(c);
      c.lastT = t;
      if (v.paused) {
        c.pausedAt = c.pausedAt || now;
        // A long pause: nothing needs writing meanwhile (Twitch goes on from live after it).
        if (now - c.pausedAt > 20000 && !c.resting) {
          c.resting = true;
          this.dropProbe(c);
          this.post(c, { type: 'rest' });
        }
        return;
      }
      if (c.pausedAt) {
        c.pausedAt = 0;
        c.resting = false;
        c.next = Math.min(c.next, now + 500);
      }
      const ad = SL.Made.ad();
      if (ad !== !!c.ad) {
        c.ad = ad;
        if (ad) {
          this.dropProbe(c);
          if (c.run.head) this.clearFrom(c, t);
        } else c.next = now + 500;
      }
      if (c.run.head) {
        if (!this.on && !ad) this.start(v, this.seconds());
        c.run.sent = edgeOf(v) - c.off; // about how far the sound was read: the last words of a stretch come out (Made.leftOver)
      }
      if (c.parts && now > c.by) this.dropProbe(c, 2000);
      if (!ad && !c.parts && now >= c.next && v.readyState >= 3 && !v.seeking) this.probe(c);
      if (c.ear && !ad && now - (c.heardAt || 0) > 3000) {
        // Silence for long: perhaps the tap, not the video.
        c.heardAt = now;
        c.ear.quiet = c.ear.peak > 0.0005 ? 0 : c.ear.quiet + 1;
        c.ear.peak = 0;
        if (c.ear.quiet % 4 === 1) this.listen(c);
        else c.ear.tap.wake();
      }
    },

    /** The player loaded the stream afresh, its clock at 0 again: the lines so far are from before. */
    moved(c) {
      const v = c.v;
      if (v.currentTime > 1.5 || v.currentTime > c.lastT - 3 || c.off == null) return;
      this.shift(c, -100000);
      if (SL.Replay && SL.Replay.shift) SL.Replay.shift(100000);
      c.lost = true;
      c.lastT = v.currentTime;
      this.dropProbe(c, 300);
      if (c.ear) this.listen(c);
    },

    /** Every line moves by this much. */
    shift(c, by) {
      const t = this.trackOf(c.run);
      if (t) {
        for (const x of t.cues) {
          x.start += by;
          x.end += by;
        }
        t.rev++;
      }
      for (const x of c.run.voices || []) {
        x.a += by;
        x.b += by;
      }
      if (c.run.head) c.run.head.had += by;
      c.off += by;
      c.run.clock.marks = [{ s: 0, v: c.off, rate: 1 }];
    },

    // ---------------------------------------------------------------- probes
    /** Keep a few seconds of what is heard from now on, then ask where that is in what was read. */
    probe(c) {
      c.parts = [];
      c.marks = [];
      c.len = 0;
      c.by = Date.now() + 10000;
    },
    dropProbe(c, again) {
      c.parts = null;
      if (again) c.next = Date.now() + again;
    },

    /** What the video plays, as it plays: from made.js's own tap, or from listen() below. */
    hear(run, pcm) {
      const c = this.cur;
      if (!c || c.run !== run || !c.parts) return;
      const v = c.v;
      const { marks } = c;
      const len = c.len + pcm.length;
      if (v.paused || v.seeking || v.readyState < 3 || (marks.length && Math.abs(v.currentTime - len / RATE - marks[0][0] + marks[0][1]) > 0.5)) return this.dropProbe(c, 1500);
      c.parts.push(pcm);
      c.len = len;
      marks.push([v.currentTime, len / RATE]);
      if (len < PROBE * RATE) return;
      const all = new Int16Array(len);
      let at = 0;
      for (const p of c.parts) {
        all.set(p, at);
        at += p.length;
      }
      this.dropProbe(c, 8000); // until the answer is here
      this.post(c, { type: 'probe', v: startOf(marks), m: marks.map(([a, s]) => +(a - s).toFixed(3)), d: b64(all) });
    },

    /**
     * While the words come from ahead, made.js doesn't listen to the video; the probes and the
     * replay of a line still need its sound. (Only one tap at a time: a second one on the same
     * video leaves the first with silence, and so does a jump.)
     */
    async listen(c) {
      this.unlisten(c);
      const v = c.v;
      const ear = (c.ear = { quiet: 0, peak: 0 });
      const tap = (ear.tap = new SL.MadeTap(v, (pcm, peak) => {
        if (c.ear !== ear || v.paused || v.seeking) return;
        ear.peak = Math.max(ear.peak, peak);
        const rate = v.playbackRate || 1;
        if (SL.Replay && !c.ad) SL.Replay.feed(v.currentTime - (pcm.length / RATE) * rate, pcm, rate);
        this.hear(c.run, pcm);
      }));
      tap.onLost = () => c.ear === ear && this.listen(c);
      let ok = false;
      try {
        ok = await tap.start();
      } catch {}
      if (c.ear !== ear) return tap.stop();
      if (!ok) setTimeout(() => c.ear === ear && this.listen(c), 1500);
    },
    unlisten(c) {
      if (c.ear) c.ear.tap.stop();
      c.ear = null;
    },

    // ---------------------------------------------------------------- from the offscreen page
    /** true: it was for here. */
    message(run, m) {
      const c = this.cur;
      if (!c || c.run !== run) return m.type === 'sync';
      if (m.type === 'sync') {
        this.sync(c, m);
        return true;
      }
      if (m.type === 'state' && m.phase === 'listening' && m.ahead != null) {
        if (m.ahead && m.live) {
          if (!run.head) this.began(c, m);
          // (else only another engine: it goes on where the last one stopped)
          if (m.engine) run.engine = m.engine;
          run.settle = m.settle || 0;
          if (run.lines) run.lines.settle = run.settle;
          SL.Made.set({ phase: m.phase, engine: run.engine, ahead: true, behind: false, switched: m.switched || '', code: '', message: '' });
          return true;
        }
        if (run.head) this.ended(c);
      } else if (m.type === 'text' && run.head) {
        this.text(c, m);
        return true;
      }
      return false;
    },

    sync(c, m) {
      const now = Date.now();
      this.last = m;
      c.ads = m.miss === 'ads';
      if (m.miss) {
        if (m.miss === 'end') return this.giveUp();
        if (m.miss === 'none') c.misses++;
        if (c.misses >= (c.run.head ? 6 : 12)) return this.giveUp();
        c.next = now + ({ ads: 4000, quiet: 4000, wait: 1500 }[m.miss] || 2500);
        return;
      }
      c.misses = 0;
      c.score = m.score;
      const off = m.v - m.p;
      const by = c.off == null ? 0 : off - c.off;
      if (c.run.head) {
        this.drift.push(+by.toFixed(3));
        if (this.drift.length > 200) this.drift.shift();
        // Less than that is how exactly it can be measured.
        if (Math.abs(by) > 0.06) {
          this.shift(c, by);
          if (SL.Made.onLine) SL.Made.onLine(this.trackOf(c.run), 0);
        }
      } else c.off = off;
      c.lost = false;
      c.next = now + (c.run.head ? (Math.abs(by) > 0.06 ? 10000 : 45000) : 3000);
    },

    /** From here on the words come from the sound read ahead. */
    began(c, m) {
      const run = c.run;
      const M = SL.Made;
      M.closeOpen(run);
      clearTimeout(run.later);
      run.draft.reset();
      if (run.tap) run.tap.stop();
      run.tap = run.lines = run.at = run.lastLine = null;
      run.fresh = false;
      run.heard = [];
      c.off = m.v - m.p;
      run.clock.marks = [{ s: 0, v: c.off, rate: 1 }];
      const t = this.trackOf(run);
      const now = c.v.currentTime;
      // What was written live so far stays; the first lines from ahead may repeat its last one.
      run.head = { had: t ? t.cues.reduce((e, x) => (x.start < now + 1 ? Math.max(e, Math.min(x.end, now + 1)) : e), -1e9) : -1e9 };
      M.hold({ now: () => c.v.currentTime, open: true });
      c.next = Date.now() + 12000;
      if (this.seconds()) this.start(c.v, this.seconds());
      this.listen(c);
    },

    /** Back to the page's own sound (an ad in what is read, say): made.js listens again. */
    ended(c) {
      const run = c.run;
      this.unlisten(c);
      SL.Made.hold(null);
      SL.Made.closeOpen(run);
      run.draft.reset();
      run.head = run.lines = run.at = run.lastLine = null;
      run.clock.marks = [];
      run.sent = 0;
      run.heard = [];
      c.off = null;
      // Written already, not said yet: they are written again from the page's sound.
      this.clearFrom(c, c.v.currentTime);
    },

    /** Lines with their exact place on the video, before it gets there (Made.text does it for the others). */
    text(c, m) {
      const run = c.run;
      const M = SL.Made;
      const C = run.clock;
      if (!run.lines) M.cutter(run);
      const r = run.lines.update({ words: m.words, final: m.final, heard: m.heard, loose: m.loose });
      const t = M.track(run);
      t.live = true;
      const rough = !!m.loose && !m.final;
      if (!rough) for (const x of t.cues.slice(-40)) if (x.rough) x.rough = false;
      for (const l of r.moved) {
        const x = run.cues.get(l);
        if (!x) continue;
        x.start = C.video(l.start);
        x.end = Math.max(x.start + 0.4, C.video(l.end));
        if (l.now && !x.fixed && !SL.madeSame(l.now, x.raw)) M.rewrite(run, x, l.now);
      }
      let n = 0;
      const was = run.open;
      if (r.done.length) run.draft.reset();
      if (r.done.length || !r.open || c.ad) M.closeOpen(run, t);
      for (const l of r.done) {
        if ((C.video(l.start) + C.video(l.end)) / 2 < run.head.had + 0.3 || c.ad) continue;
        M.finish(run, t, l, c.v.currentTime, true, rough);
        n++;
      }
      // A long sentence isn't finished yet when it begins on the video: what there is of it shows then, and grows.
      const from = r.open ? C.video(r.open.start) : 0;
      if (r.open && !c.ad && (from + C.video(m.heard)) / 2 >= run.head.had + 0.3) M.open(run, t, run.draft.next(r.open.text), r.open, from);
      t.edge = C.video(m.heard);
      if (!n && !r.moved.length && run.open === was) return;
      t.rev++;
      if (M.onLine) M.onLine(t, n);
      this.translate(t);
    },

    /** The translation is there in time too. */
    translate(t) {
      const P = SL.player;
      if (!P || P.secondaryId !== 'machine' || P.primary() !== t || !P.translateMade || SL.S.renderMode === 'light') return;
      const now = P.video.currentTime;
      // (player.js asks once for a sentence, and again when there is more of it)
      for (let i = Math.max(0, t.cues.length - 6); i < t.cues.length; i++) if (t.cues[i].start > now) P.translateMade(t, i, true);
    },

    /** An ad plays over the stream: the lines for what it hides go. */
    clearFrom(c, at) {
      const t = this.trackOf(c.run);
      if (!t) return;
      SL.Made.closeOpen(c.run, t);
      t.cues = t.cues.filter((x) => x.start <= at);
      t.rev++;
    },

    /** The switch in the subtitles menu and the settings. */
    choose(n) {
      return SL.setSettings({ madeDelay: n });
    },
    changed() {
      const n = this.seconds();
      if (n === this.was) return;
      const had = this.was;
      this.was = n;
      const run = SL.Made && SL.Made.run;
      if (!run || !SL.makeSubs) return;
      if (had && n && this.held) {
        // Only further or less far back.
        const { v, base } = this.held;
        this.held.seconds = n;
        const to = edgeOf(v) - base - n;
        if (n < had && !v.paused && to > v.currentTime + 1) {
          v.currentTime = to;
          this.pushOn(v);
        }
      }
      else if (this.supported()) SL.makeSubs.start(!(SL.player && SL.player.userPrimary));
    },
  };

  SL.Delay = Delay;
  if (SL.watchSettings) {
    SL.watchSettings(() => Delay.changed());
  }
})(typeof globalThis !== 'undefined' ? globalThis : self);
