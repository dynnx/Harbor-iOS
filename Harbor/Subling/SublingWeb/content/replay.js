/* Subling — the last minute and a half of a live stream, kept in memory: a live stream can't be
 * wound back, so a line is heard again from here, over the stream, and a card made from a line takes
 * its sound and picture from here. made.js feeds it the sound it listens to; player.js a picture a
 * second. Nothing leaves the page, and a new page starts empty.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const RATE = 16000; // samples a second, as made.js taps it
  const KEEP = 90; // seconds kept
  const LOW = 0.12; // how loud the stream stays under a line played again (of its own volume)

  /** The last `seconds` of sound, found by the video's time. */
  class SoundRing {
    constructor(seconds = KEEP, rate = RATE) {
      this.rate = rate;
      this.size = Math.round(seconds * rate);
      this.buf = null; // Int16Array, made with the first sound
      this.n = 0; // samples taken so far; sample i is at i % size
      this.runs = []; // stretches heard in one go: { v: video time of the first sample, s: its number, n, rate }
    }

    /** Sound that starts at video time v; rate: the video's playing speed. */
    feed(v, pcm, rate = 1) {
      if (!pcm || !pcm.length || !isFinite(v) || !(rate > 0)) return;
      if (!this.buf) this.buf = new Int16Array(this.size);
      if (pcm.length > this.size) return;
      const at = this.n % this.size;
      const room = this.size - at;
      if (pcm.length <= room) this.buf.set(pcm, at);
      else {
        this.buf.set(pcm.subarray(0, room), at);
        this.buf.set(pcm.subarray(room), 0);
      }
      // The video's time is read a little early or late: only a real jump starts a new stretch.
      const l = this.runs[this.runs.length - 1];
      if (l && l.rate === rate && Math.abs(this.end(l) - v) < 0.25) l.n += pcm.length;
      else this.runs.push({ v, s: this.n, n: pcm.length, rate });
      this.n += pcm.length;
      const first = this.n - this.size;
      while (this.runs.length && this.runs[0].s + this.runs[0].n <= first) this.runs.shift();
    }

    /** The video time a stretch ends at. */
    end(r) {
      return r.v + (r.n / this.rate) * r.rate;
    }

    /** The video's clock was moved back by `by` seconds for everything heard so far (made.js restart). */
    shift(by) {
      for (const r of this.runs) r.v -= by;
    }

    /**
     * Where the sound of a line is: { from, to: sample numbers, rate }, or null when it isn't all
     * there. start to end is the line and must be there (a moment may be missing); before and after:
     * seconds wanted around it, as far as there are any.
     */
    find(start, end, before = 0, after = 0) {
      const oldest = Math.max(0, this.n - this.size);
      const SLACK = 0.25;
      for (let j = this.runs.length - 1; j >= 0; j--) {
        const z = this.runs[j];
        if (end <= z.v || end > this.end(z) + SLACK) continue;
        // Back to the stretch the line starts in, over moments the video merely stuttered.
        let i = j;
        while (i > 0 && this.runs[i].v > start + SLACK) {
          const p = this.runs[i - 1];
          if (Math.abs(this.runs[i].v - this.end(p)) > 0.8 || Math.abs(p.rate - z.rate) > 0.15) break;
          i--;
        }
        const a = this.runs[i];
        if (start < a.v - SLACK) continue;
        const sample = (r, t) => r.s + Math.round(((t - r.v) / r.rate) * this.rate);
        const own = sample(a, start);
        if (own < oldest - SLACK * this.rate) return null; // dropped already; further back is older still
        const from = Math.max(oldest, a.s, sample(a, start - before));
        const to = Math.min(z.s + z.n, sample(z, end + after));
        return to > from ? { from, to, rate: z.rate } : null;
      }
      return null;
    }

    /** The samples of a line, or null. */
    cut(start, end, before, after) {
      const f = this.find(start, end, before, after);
      if (!f) return null;
      const out = new Int16Array(f.to - f.from);
      const at = f.from % this.size;
      const n = Math.min(out.length, this.size - at);
      out.set(this.buf.subarray(at, at + n));
      if (n < out.length) out.set(this.buf.subarray(0, out.length - n), n);
      return { pcm: out, rate: f.rate };
    }

    clear() {
      this.buf = null;
      this.n = 0;
      this.runs = [];
    }
  }

  /** A WAV file (16-bit mono) as bytes. */
  function wav(pcm, rate) {
    const b = new Uint8Array(44 + pcm.length * 2);
    const d = new DataView(b.buffer);
    const str = (o, s) => [...s].forEach((c, i) => d.setUint8(o + i, c.charCodeAt(0)));
    str(0, 'RIFF');
    d.setUint32(4, 36 + pcm.length * 2, true);
    str(8, 'WAVEfmt ');
    d.setUint32(16, 16, true);
    d.setUint16(20, 1, true);
    d.setUint16(22, 1, true);
    d.setUint32(24, rate, true);
    d.setUint32(28, rate * 2, true);
    d.setUint16(32, 2, true);
    d.setUint16(34, 16, true);
    str(36, 'data');
    d.setUint32(40, pcm.length * 2, true);
    for (let i = 0; i < pcm.length; i++) d.setInt16(44 + i * 2, pcm[i], true);
    return b;
  }

  /** Is there anything to hear? (A protected or silent video gives zeros.) */
  function audible(pcm) {
    for (let i = 0; i < pcm.length; i += 5) if (pcm[i] > 40 || pcm[i] < -40) return true;
    return false;
  }

  /** How much of the shorter of two lines is in the other, 0 to 1: pairs of letters they share. */
  function like(a, b) {
    const pairs = (s) => {
      const t = [...String(s || '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '')];
      return new Set(t.length < 2 ? t : t.slice(1).map((c, i) => t[i] + c));
    };
    let x = pairs(a);
    let y = pairs(b);
    if (x.size > y.size) [x, y] = [y, x];
    if (!x.size) return 0;
    let n = 0;
    for (const k of x) if (y.has(k)) n++;
    return n / x.size;
  }

  const ring = new SoundRing();
  let key = '';
  let frames = []; // { v: video time, blob: JPEG }
  let low = null; // { video, was, to }: the stream's volume while a line plays over it
  let now = null; // what is playing: { stop }

  function lower(video) {
    if (!video || low) return;
    const was = video.volume;
    if (video.muted || !(was > 0)) return;
    try {
      video.volume = was * LOW;
      low = { video, was, to: video.volume };
    } catch {}
  }
  /** Back to exactly what it was, unless the volume was moved meanwhile. */
  function restore() {
    const l = low;
    low = null;
    if (!l) return;
    try {
      if (l.video.volume === l.to) l.video.volume = l.was;
    } catch {}
  }
  g.addEventListener && g.addEventListener('pagehide', restore);

  /** Plays the samples; { stop } once they sound. onEnd(): played to the end. */
  async function sound(pcm, speed, volume, onEnd) {
    let url = '';
    const a = new Audio();
    const done = () => {
      a.onended = a.onerror = null;
      try {
        a.pause();
      } catch {}
      if (url) URL.revokeObjectURL(url);
      url = '';
    };
    try {
      url = URL.createObjectURL(new Blob([wav(pcm, RATE)], { type: 'audio/wav' }));
      a.preservesPitch = true;
      a.src = url;
      a.volume = volume;
      a.playbackRate = speed;
      a.onended = () => {
        done();
        onEnd();
      };
      await a.play();
      return { stop: done };
    } catch {
      done();
    }
    // A page that doesn't allow such a sound: the plain way (slower is also deeper then).
    const ctx = new AudioContext();
    const buf = ctx.createBuffer(1, pcm.length, RATE);
    const ch = buf.getChannelData(0);
    for (let i = 0; i < pcm.length; i++) ch[i] = pcm[i] / 0x8000;
    const src = ctx.createBufferSource();
    const gain = ctx.createGain();
    gain.gain.value = volume;
    src.buffer = buf;
    src.playbackRate.value = speed;
    src.connect(gain).connect(ctx.destination);
    const end = () => {
      src.onended = null;
      ctx.close().catch(() => {});
    };
    src.onended = () => {
      end();
      onEnd();
    };
    if (ctx.state === 'suspended') await ctx.resume();
    src.start();
    return { stop: end };
  }

  SL.Replay = {
    like,
    KEEP,
    /** 16 kHz mono blocks as the tap hears them (made.js): start in video time, Int16Array, speed. */
    feed: (videoTime, pcm, rate) => ring.feed(videoTime, pcm, rate),
    /** Is all of this stretch still here? */
    has: (start, end) => !!ring.find(start, end),
    /** The video's clock starts again: what was heard moves back `by` seconds with its lines. */
    shift(by) {
      ring.shift(by);
      for (const f of frames) f.v -= by;
    },

    /**
     * Play a stretch over the (lowered) stream; true once it sounds, false when it is gone.
     * o: { video, speed, before, after: seconds around it, onEnd: played to its end }
     */
    async play(start, end, o = {}) {
      const c = ring.cut(start, end, o.before, o.after);
      if (!c || !audible(c.pcm)) return false;
      const me = {};
      if (now && now.stop) now.stop();
      now = me;
      const v = o.video;
      const vol = low ? low.was : v && v.volume > 0 ? v.volume : 0.6;
      lower(v);
      // (a video played faster was heard faster)
      const speed = Math.max(0.3, Math.min(2, (o.speed || 1) / (c.rate || 1)));
      try {
        const s = await sound(c.pcm, speed, vol, () => {
          if (now !== me) return;
          now = null;
          if (!o.hold) restore();
          if (o.onEnd) o.onEnd();
        });
        if (now !== me) {
          s.stop(); // another line, or stopped, while this one was starting
          return false;
        }
        me.stop = s.stop;
        return true;
      } catch {
        if (now === me) {
          now = null;
          restore();
        }
        return false;
      }
    },
    /** The stream at its own volume again, and nothing over it. */
    stop() {
      const n = now;
      now = null;
      if (n && n.stop) n.stop();
      restore();
    },
    playing: () => !!now,

    /** A WAV data: URL of a stretch, for a card; null when it is gone. before, after: seconds around it. */
    clip(start, end, before, after) {
      const c = ring.cut(start, end, before, after);
      if (!c || Math.abs(c.rate - 1) > 0.15 || !audible(c.pcm)) return null;
      const b = wav(c.pcm, RATE);
      let s = '';
      for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode.apply(null, b.subarray(i, i + 0x8000));
      return 'data:audio/wav;base64,' + btoa(s);
    },

    /** A picture of the video at a moment, for a card made later. */
    frame(v, blob) {
      frames.push({ v, blob });
      if (frames.length > KEEP + 5) frames.shift();
    },
    /** The pictures of a stretch, the one nearest its middle first. */
    frames(start, end) {
      const mid = (start + end) / 2;
      return frames
        .filter((f) => f.v >= start - 0.7 && f.v <= end + 0.7)
        .sort((a, b) => Math.abs(a.v - mid) - Math.abs(b.v - mid))
        .map((f) => f.blob);
    },

    /** What is kept belongs to this page: another one starts empty. */
    page(k) {
      if (k === key) return;
      if (key) this.clear();
      key = k;
    },
    clear() {
      this.stop();
      ring.clear();
      frames = [];
    },
  };
  SL.SoundRing = SoundRing;
  SL.wavBytes = wav;
})(typeof globalThis !== 'undefined' ? globalThis : self);
