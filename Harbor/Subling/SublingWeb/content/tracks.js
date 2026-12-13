/* Subling — the set of subtitle tracks known for the current video, from any source:
 * captured files, Netflix manifest, YouTube, <track> elements, on-screen text, user files.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  const RANK = { file: 6, netflix: 5, tubi: 5, youtube: 5, network: 4, track: 4, 'youtube-asr': 3, 'youtube-tr': 2, machine: 2, dom: 1 };

  const Tracks = {
    map: new Map(),
    listeners: new Set(),
    pageKey: '',

    on(fn) {
      this.listeners.add(fn);
      return () => this.listeners.delete(fn);
    },
    emit() {
      clearTimeout(this._t);
      this._t = setTimeout(() => this.listeners.forEach((fn) => fn()), 30);
    },
    list() {
      // The same subtitles reached twice (a page's <track> is both fetched and read from the
      // player's text tracks): listed once, the first one kept.
      const seen = new Set();
      return [...this.map.values()].filter((t) => {
        if (!t.cues.length) return t.source === 'dom';
        if (t.live || t.source === 'dom' || t.source === 'machine') return true;
        const a = t.cues[0];
        const z = t.cues[t.cues.length - 1];
        const fp = [t.lang, t.forced ? 'f' : '', t.cues.length, a.start.toFixed(1), a.text, z.start.toFixed(1), z.text].join('|');
        if (seen.has(fp)) return false;
        seen.add(fp);
        return true;
      });
    },
    get(id) {
      return this.map.get(id);
    },
    clear(reason) {
      this.gen = (this.gen || 0) + 1;
      this.map.clear();
      this.emit();
    },

    /** Add or extend a track. Returns the track. */
    put(t) {
      const cur = this.map.get(t.id);
      if (cur) {
        if (t.append) {
          cur.cues = mergeCues(cur.cues, t.cues);
        } else if (t.cues && t.cues.length >= cur.cues.length) {
          cur.cues = t.cues;
        }
        if (t.lang && !cur.lang) cur.lang = t.lang;
        cur.rev = (cur.rev || 0) + 1;
        this.emit();
        return cur;
      }
      const track = {
        id: t.id,
        lang: SL.normLang(t.lang || ''),
        label: t.label || '',
        source: t.source || 'network',
        url: t.url || '',
        forced: !!t.forced,
        cc: !!t.cc,
        cues: t.cues || [],
        rev: 1,
        live: !!t.live,
      };
      this.map.set(track.id, track);
      this.emit();
      return track;
    },

    remove(id) {
      this.map.delete(id);
      this.emit();
    },

    /** Best track in a language, by source quality and size. */
    best(lang, exceptId) {
      const list = this.list().filter((t) => t.id !== exceptId && t.lang && SL.sameLang(t.lang, lang));
      list.sort((a, b) => score(b) - score(a));
      return list[0] || null;
    },
  };

  function score(t) {
    let s = (RANK[t.source] || 0) * 1000 + Math.min(t.cues.length, 999);
    if (t.forced) s -= 4000;
    if (t.cc) s -= 300; // plain subtitles read better than SDH
    return s;
  }

  function mergeCues(a, b) {
    if (!a.length) return b.slice();
    const all = a.concat(b).sort((x, y) => x.start - y.start || x.end - y.end);
    const out = [];
    const seen = new Set();
    for (const c of all) {
      const k = c.start + '|' + c.end + '|' + c.text;
      if (seen.has(k)) continue;
      seen.add(k);
      const p = out[out.length - 1];
      if (p && p.text === c.text && c.start - p.end < 0.1) {
        p.end = Math.max(p.end, c.end);
        continue;
      }
      out.push(c);
    }
    return out;
  }

  /** Group key for segmented subtitle streams (HLS/DASH): same path with the number removed. */
  function groupKey(url, cues) {
    try {
      const u = new URL(url, location.href);
      const parts = u.pathname.split('/');
      const last = parts.pop() || '';
      const normLast = last.replace(/\d+/g, '#');
      const dir = parts.join('/');
      // fileSequence12.webvtt, sub_vtt3.vtt: a number right before the extension is a segment
      // index when the name says so, or when the file covers under a minute (full files like
      // en1.vtt / en2.vtt stay apart).
      const span = cues && cues.length ? cues.reduce((m, c) => Math.max(m, c.end), 0) - cues[0].start : Infinity;
      const segmented =
        /\d/.test(last) &&
        (/seg|frag|chunk|part|seq|-\d+\.|_\d+\.|\/\d+\.(vtt|webvtt)/i.test('/' + last) || (/[a-z]\d+\.(vtt|webvtt)$/i.test(last) && span < 60));
      const q = ['v', 'lang', 'tlang', 'kind', 'name', 'track', 'language'].map((k) => u.searchParams.get(k) || '').join('|');
      return u.host + (segmented ? dir + '/' + normLast : u.pathname + '?' + q);
    } catch {
      return String(url);
    }
  }

  // Below this many letters a detected language is a guess (CLD reads "(MUSIC PLAYING)" as Samoan).
  const SHORT_SAMPLE = 300;
  const letters = (s) => (s.match(/\p{L}/gu) || []).length;

  async function guessLang(url, cues) {
    const fromUrl = SL.langFromUrl(url);
    const sample = cues
      .slice(0, 80)
      .map((c) => c.text)
      .join('\n');
    if (fromUrl && letters(sample) < SHORT_SAMPLE) return fromUrl;
    const det = await SL.detectLang(sample);
    if (det && det.pct >= 60 && letters(sample) >= 40) return det.lang;
    if (fromUrl) return fromUrl;
    if (det) return det.lang;
    return SL.scriptGuess(sample) || '';
  }

  /** A subtitle file captured from the network. */
  async function fromCapture(url, text, hint = {}) {
    let cues;
    try {
      cues = SL.parse.parseAny(text);
    } catch {
      cues = [];
    }
    if (!cues.length) return null;
    const key = groupKey(url, cues);
    const existing = Tracks.get('net:' + key);
    if (existing) {
      Tracks.put({ id: existing.id, cues, append: true });
      // A stream's first segments may hold a few short lines: guess again once there is enough text.
      if (existing.guessFrom && letters(existing.cues.slice(0, 80).map((c) => c.text).join(' ')) >= SHORT_SAMPLE) {
        existing.guessFrom = 0;
        const lang = await guessLang(url, existing.cues);
        if (lang && lang !== existing.lang && Tracks.get(existing.id) === existing) {
          existing.lang = lang;
          if (/^[^·]*· /.test(existing.label)) existing.label = SL.langName(lang) + existing.label.slice(existing.label.indexOf(' ·'));
          Tracks.put({ id: existing.id, cues: [], append: true });
        }
      }
      return existing;
    }
    const gen = Tracks.gen;
    const page = SL.pageKey ? SL.pageKey() : '';
    const lang = hint.lang ? SL.normLang(hint.lang) : await guessLang(url, cues);
    if (Tracks.gen !== gen || (SL.pageKey && SL.pageKey() !== page)) return null; // the video changed meanwhile
    let host = '';
    try {
      host = new URL(url, location.href).hostname.replace(/^www\./, '');
    } catch {}
    const made = Tracks.put({
      id: 'net:' + key,
      lang,
      label: hint.label || (lang ? SL.langName(lang) : 'Subtitles') + (host ? ' · ' + host : ''),
      source: hint.source || 'network',
      url,
      cues,
      append: true, // another segment of this group may have landed while the language was guessed
    });
    if (!hint.lang && made && letters(cues.slice(0, 80).map((c) => c.text).join(' ')) < SHORT_SAMPLE) made.guessFrom = cues.length;
    return made;
  }

  async function fromFile(name, text) {
    const ext = (name.split('.').pop() || '').toLowerCase();
    const cues = SL.parse.parseAny(text, ['vtt', 'srt', 'ass', 'ssa', 'ttml', 'dfxp', 'xml'].includes(ext) ? (ext === 'xml' || ext === 'dfxp' ? 'ttml' : ext) : null);
    if (!cues.length) throw new Error('No subtitles found in ' + name);
    const lang = await guessLang(name, cues);
    return Tracks.put({ id: 'file:' + name + ':' + cues.length, lang, label: name, source: 'file', cues });
  }

  SL.Tracks = Tracks;
  SL.trackFromCapture = fromCapture;
  SL.trackFromFile = fromFile;
  SL.guessTrackLang = guessLang;
})(typeof globalThis !== 'undefined' ? globalThis : self);
