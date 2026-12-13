/* Subling — the last stretch of a video's sound, and one picture per line, kept while it plays, so a
 * card made just after hearing a line takes its audio and picture from here instead of moving the
 * video back to record them (player.js captureNow). Only for videos the page can read (not
 * protected ones such as Netflix): captureStream gives silence there, and the player records the
 * old way. Nothing leaves the page; the sound is kept in memory for KEEP seconds, then dropped.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const KEEP = 45; // seconds of sound kept
  const FRAMES = 12; // pictures kept (the last lines)
  const BLOCK = 4096; // frames per processing block

  class LineTape {
    constructor(video) {
      this.v = video;
      this.blocks = []; // { t: video time when the block ended, rate, n: samples, data }
      this.frames = new Map(); // cue -> base64 JPEG
      this.dead = false;
      this.lag = 0; // seconds between the video's time and the sound reaching the tape
    }

    supported() {
      return !this.dead && typeof this.v.captureStream === 'function' && typeof (g.AudioContext || g.webkitAudioContext) === 'function';
    }

    /** Start keeping the sound (when the video plays); again after a failed try. */
    start() {
      if (!this.supported() || this.node) return;
      let stream;
      try {
        stream = this.v.captureStream();
      } catch {
        this.dead = true; // protected, or not allowed on this page
        return;
      }
      const tracks = stream.getAudioTracks();
      if (!tracks.length) {
        // no sound yet (still loading): drop this stream and try again at the next play
        stream.getTracks().forEach((t) => t.stop());
        return;
      }
      try {
        const AC = g.AudioContext || g.webkitAudioContext;
        const ctx = new AC();
        const src = ctx.createMediaStreamSource(new MediaStream(tracks));
        const node = ctx.createScriptProcessor(BLOCK, Math.min(2, src.channelCount || 2), 1);
        const step = Math.max(1, Math.round(ctx.sampleRate / 24000));
        this.rate = ctx.sampleRate / step;
        node.onaudioprocess = (e) => this.take(e.inputBuffer, step);
        src.connect(node);
        node.connect(ctx.destination); // it writes nothing: silence out, but it only runs when connected
        this.ctx = ctx;
        this.node = node;
        this.src = src;
        this.stream = stream;
        // The video's time when a block arrives is about the time of its last sample (measured
        // with a test video of beeps: within 0.03 s), so no correction.
        this.lag = 0;
        if (ctx.state === 'suspended') ctx.resume().catch(() => {});
      } catch {
        this.stop();
        this.dead = true;
      }
    }

    /** The context may start suspended (no click on the page yet): try again on the next one. */
    wake() {
      if (this.ctx && this.ctx.state === 'suspended') this.ctx.resume().catch(() => {});
    }

    take(buf, step) {
      const v = this.v;
      if (v.paused || v.seeking || v.ended) return;
      const chs = [];
      for (let c = 0; c < buf.numberOfChannels; c++) chs.push(buf.getChannelData(c));
      const n = Math.floor(buf.length / step);
      const data = new Float32Array(n);
      for (let i = 0; i < n; i++) {
        let s = 0;
        for (const ch of chs) s += ch[i * step];
        data[i] = s / chs.length;
      }
      this.blocks.push({ t: v.currentTime - this.lag, rate: v.playbackRate || 1, n, data });
      // keep KEEP seconds
      let total = 0;
      for (let i = this.blocks.length - 1; i >= 0; i--) {
        total += this.blocks[i].n;
        if (total > KEEP * this.rate) {
          this.blocks.splice(0, i);
          break;
        }
      }
    }

    /** The latest video time the tape has the sound of (-1: none). */
    heard() {
      const b = this.blocks[this.blocks.length - 1];
      return this.node && b ? b.t : -1;
    }

    /**
     * The sound from video time a to b (seconds) as { data: base64 WAV, ext: 'wav' }, when the tape
     * heard all of it in one go at normal speed; else null (the player records it the old way).
     * inner = [a2, b2], the line itself: the padding around it may be cut short (a play mode that
     * stopped at the line's end, a replay that started at its start), the line may not.
     */
    clip(a, b, inner) {
      const [ia, ib] = inner || [a, b];
      if (!this.node || !(b > a) || b - a > KEEP - 2) return null;
      const bs = this.blocks;
      // The newest run of blocks that follow each other (no seek, pause or other speed between).
      let end = bs.length - 1;
      while (end >= 0) {
        let i = end;
        while (i > 0) {
          const p = bs[i - 1];
          const c = bs[i];
          const dt = c.t - p.t;
          const want = c.n / this.rate;
          if (c.rate !== 1 || p.rate !== 1 || Math.abs(dt - want) > 0.12) break;
          i--;
        }
        const t0 = bs[i].t - bs[i].n / this.rate; // the run's first sample
        const t1 = bs[end].t;
        if (bs[end].rate === 1 && t0 <= ia && t1 >= ib) return this.encode(bs.slice(i, end + 1), t0, Math.max(a, t0), Math.min(b, t1));
        if (t1 < ia) return null; // runs further back are older still
        end = i - 1;
      }
      return null;
    }

    encode(run, t0, a, b) {
      const total = run.reduce((s, x) => s + x.n, 0);
      const all = new Float32Array(total);
      let o = 0;
      for (const x of run) {
        all.set(x.data, o);
        o += x.n;
      }
      const s0 = Math.max(0, Math.round((a - t0) * this.rate));
      const s1 = Math.min(total, Math.round((b - t0) * this.rate));
      const pcm = all.subarray(s0, s1);
      let peak = 0;
      for (let i = 0; i < pcm.length; i += 7) peak = Math.max(peak, Math.abs(pcm[i]));
      if (peak < 1e-4) return null; // silence: a protected video, or the sound was off
      return { data: wavB64(pcm, Math.round(this.rate)), ext: 'wav' };
    }

    /** A picture of the line on screen now (called while it plays, past its middle). */
    snap(cue, maxW) {
      if (this.frames.has(cue)) return;
      const v = this.v;
      try {
        const w = Math.min(maxW, v.videoWidth || maxW);
        if (!w || !v.videoWidth) return;
        const h = Math.round((w * v.videoHeight) / v.videoWidth);
        const c = document.createElement('canvas');
        c.width = w;
        c.height = h;
        const x = c.getContext('2d');
        x.drawImage(v, 0, 0, w, h);
        const px = x.getImageData(0, 0, w, h).data;
        let lum = 0;
        let n = 0;
        for (let i = 0; i < px.length; i += 4 * 97) {
          lum += px[i] + px[i + 1] + px[i + 2];
          n++;
        }
        if (lum / n <= 6) return; // black: protected, or a dark frame; taken the old way
        this.frames.set(cue, c.toDataURL('image/jpeg', 0.85).split(',')[1]);
        if (this.frames.size > FRAMES) this.frames.delete(this.frames.keys().next().value);
      } catch {
        // a page that does not let the picture be read: the old way
      }
    }

    frame(cue) {
      return this.frames.get(cue) || null;
    }

    stop() {
      try {
        if (this.node) this.node.onaudioprocess = null;
        if (this.src) this.src.disconnect();
        if (this.node) this.node.disconnect();
        if (this.stream) this.stream.getTracks().forEach((t) => t.stop());
        if (this.ctx) this.ctx.close().catch(() => {});
      } catch {}
      this.node = this.src = this.ctx = this.stream = null;
      this.blocks = [];
    }
  }

  /** 16-bit mono WAV of the samples, as base64. */
  function wavB64(pcm, rate) {
    const buf = new ArrayBuffer(44 + pcm.length * 2);
    const d = new DataView(buf);
    const str = (o, s) => {
      for (let i = 0; i < s.length; i++) d.setUint8(o + i, s.charCodeAt(i));
    };
    str(0, 'RIFF');
    d.setUint32(4, 36 + pcm.length * 2, true);
    str(8, 'WAVE');
    str(12, 'fmt ');
    d.setUint32(16, 16, true);
    d.setUint16(20, 1, true);
    d.setUint16(22, 1, true);
    d.setUint32(24, rate, true);
    d.setUint32(28, rate * 2, true);
    d.setUint16(32, 2, true);
    d.setUint16(34, 16, true);
    str(36, 'data');
    d.setUint32(40, pcm.length * 2, true);
    for (let i = 0; i < pcm.length; i++) d.setInt16(44 + i * 2, Math.max(-1, Math.min(1, pcm[i])) * 0x7fff, true);
    const bytes = new Uint8Array(buf);
    let s = '';
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(s);
  }

  SL.LineTape = LineTape;
  SL.wavB64 = wavB64;
})(globalThis);
