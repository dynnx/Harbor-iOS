/* Subling — Anki through the AnkiConnect add-on (code 2055492159).
 * Cards that can't be sent (Anki closed) wait in a local queue and go out later.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const api = SL.api;
  const BUILTIN = 'Subling Sentence';

  class AnkiOffline extends Error {}
  class AnkiForbidden extends Error {}

  async function call(action, params = {}, settings) {
    const s = settings || (await SL.getSettings());
    const body = { action, version: 6, params };
    if (s.ankiKey) body.key = s.ankiKey;
    let res;
    try {
      res = await SL.net.fetchT(s.ankiUrl || 'http://127.0.0.1:8765', { method: 'POST', body: JSON.stringify(body) }, action === 'requestPermission' ? 60000 : 20000);
    } catch (e) {
      throw new AnkiOffline('Anki is not running, or AnkiConnect is not installed.');
    }
    if (res.status === 403) throw new AnkiForbidden('Anki has not allowed Subling yet. Look for the AnkiConnect dialog in Anki and choose Yes.');
    let j;
    try {
      j = await res.json();
    } catch {
      throw new Error('AnkiConnect sent an unreadable reply.');
    }
    if (j && typeof j === 'object' && 'error' in j) {
      if (j.error) {
        if (/permission|not allowed|origin|valid api key/i.test(String(j.error)) && action !== 'requestPermission') throw new AnkiForbidden(String(j.error));
        throw new Error(String(j.error));
      }
      return j.result;
    }
    return j;
  }

  async function connect() {
    const p = await call('requestPermission');
    if (p && p.permission === 'denied') throw new Error('Anki denied access. Allow Subling in the AnkiConnect dialog.');
    const version = await call('version');
    const decks = await call('deckNames');
    const models = await call('modelNames');
    return { version, decks, models, requireApiKey: !!(p && p.requireApikey) };
  }

  // ---------- the built-in note type ----------
  // Bump TPL_VERSION whenever CSS or templates change, and add the old version's fingerprints to
  // SHIPPED (node test prints them when they are missing). Untouched copies of a shipped version
  // are upgraded in ensureModel; a note type the user edited in any way is left alone.
  const TPL_VERSION = 3;
  const MARK = 'subling-template v';
  const BASE_FIELDS = ['Sentence', 'SentenceTranslation', 'Word', 'Reading', 'Definition', 'Image', 'SentenceAudio', 'WordAudio', 'Source', 'Notes'];
  const WORD_FIELD = 'WordCard';

  const CSS = `/* ${MARK}${TPL_VERSION}. Subling updates this note type while it is unchanged. Once you edit it, your version is kept. */
.card{--sl-fg:#1d1d1f;--sl-fg2:#6e6e73;--sl-fg3:#8e8e93;--sl-bg:#fff;--sl-line:rgba(60,60,67,.14);--sl-fill:#f2f2f7;--sl-pill:rgba(118,118,128,.14);--sl-accent:#0a7cf0;
font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"Helvetica Neue","Hiragino Sans","Hiragino Kaku Gothic ProN","Yu Gothic UI","Meiryo","PingFang SC","PingFang TC","Microsoft YaHei","Apple SD Gothic Neo","Malgun Gothic","Noto Sans","Noto Sans CJK JP",sans-serif;
font-size:20px;line-height:1.5;color:var(--sl-fg);background:var(--sl-bg);text-align:center;margin:0;padding:36px 22px 48px;-webkit-text-size-adjust:100%;text-size-adjust:100%}
.card.nightMode,.card.night_mode,.nightMode .card,.night_mode .card{--sl-fg:#f2f2f7;--sl-fg2:#aeaeb2;--sl-fg3:#8e8e93;--sl-bg:#1c1c1e;--sl-line:rgba(255,255,255,.13);--sl-fill:#2c2c2e;--sl-pill:rgba(118,118,128,.3);--sl-accent:#4aa3ff}
.sl{max-width:680px;margin:0 auto}
.sl-sentence{font-size:30px;line-height:1.45;font-weight:500;letter-spacing:-.01em;overflow-wrap:anywhere;text-wrap:balance}
.sl-sentence b,.sl-sentence strong{color:var(--sl-accent);font-weight:700}
.sl-img{margin:24px auto 0}
.sl-img img{display:block;margin:0 auto;max-width:100%;max-height:min(40vh,380px);width:auto;height:auto;border-radius:12px;outline:1px solid var(--sl-line);outline-offset:-1px;object-fit:contain}
#answer{border:0;height:1px;background:var(--sl-line);max-width:680px;margin:28px auto}
.sl-line{font-size:20px;line-height:1.45;text-wrap:balance}
.sl-line:empty{display:none}
.sl-line .replay-button{margin:0 8px 0 0;vertical-align:-7px}
.sl-trans{display:inline;color:var(--sl-fg2);overflow-wrap:anywhere}
.sl-entry{margin:24px auto 0;max-width:560px;text-align:left;background:var(--sl-fill);border-radius:14px;padding:14px 18px 16px}
.sl-head{display:flex;align-items:center;flex-wrap:wrap;gap:2px 10px}
.sl-w{font-size:26px;font-weight:700;line-height:1.3;letter-spacing:-.01em}
.sl-r{font-size:17px;color:var(--sl-fg2)}
.sl-head:has(.sl-r ruby) .sl-w,.sl-big:has(.sl-r ruby) .sl-w{display:none}
.sl-head:has(.sl-r ruby) .sl-r{font-size:26px;font-weight:700;color:var(--sl-fg);line-height:1.55;letter-spacing:-.01em}
ruby rt{font-size:.5em;font-weight:500;color:var(--sl-fg2);letter-spacing:0}
.sl-head .replay-button{margin-left:2px}
.sl-def{font-size:17px;line-height:1.5;margin-top:4px;overflow-wrap:anywhere}
.sl-def i,.sl-def em{font-style:normal;font-size:12.5px;font-weight:600;color:var(--sl-fg2);background:var(--sl-pill);border-radius:6px;padding:2px 7px;margin-right:6px;vertical-align:2px}
.sl-def ol,.sl-def ul{margin:6px 0 0;padding-left:1.4em}
.sl-def li{margin:3px 0;padding-left:2px}
.sl-def li::marker{color:var(--sl-fg3);font-variant-numeric:tabular-nums}
.sl-notes{margin:18px auto 0;max-width:560px;font-size:16px;line-height:1.5;color:var(--sl-fg2);overflow-wrap:anywhere}
.sl-src{margin:28px auto 0;max-width:560px;font-size:13px;line-height:1.4;color:var(--sl-fg3);overflow-wrap:anywhere}
.sl-src a{color:inherit;text-decoration:none;border-bottom:1px solid var(--sl-line)}
.sl-big{display:flex;flex-direction:column;align-items:center;gap:6px}
.sl-big .sl-w{font-size:48px;line-height:1.2;font-weight:700;letter-spacing:-.02em}
.sl-big .sl-r{font-size:20px}
.sl-big:has(.sl-r ruby) .sl-r{font-size:48px;font-weight:700;color:var(--sl-fg);line-height:1.6;letter-spacing:-.02em}
.sl-q .sl-r:not(:has(ruby)){display:none}
.sl-q rt{visibility:hidden}
.sl-ctx{margin:28px auto 0;max-width:620px}
.sl-ctx .sl-sentence{font-size:21px;font-weight:400}
.sl-ctx .sl-line{margin-top:8px;font-size:17px}
.sl-ctx .sl-line .replay-button{vertical-align:-9px}
.sl-ctx .sl-img img{max-height:min(28vh,240px)}
.replay-button{display:inline-flex;vertical-align:middle;margin:0;text-decoration:none;border-radius:50%}
.replay-button svg{width:32px;height:32px}
.replay-button svg circle{fill:var(--sl-pill)!important;stroke:none!important}
.replay-button svg path{fill:var(--sl-accent)!important;transform-box:fill-box;transform-origin:50% 50%;transform:scale(.4)}
.sl-head .replay-button svg{width:28px;height:28px}
@media (max-width:480px){.card{font-size:18px;padding:22px 16px 34px}.sl-sentence{font-size:24px}.sl-img{margin-top:18px}.sl-line{font-size:18px}.sl-entry{padding:12px 14px 14px;border-radius:12px;margin-top:20px}.sl-w,.sl-head:has(.sl-r ruby) .sl-r{font-size:23px}.sl-def{font-size:16px}.sl-big .sl-w,.sl-big:has(.sl-r ruby) .sl-r{font-size:40px}.sl-ctx .sl-sentence{font-size:19px}#answer{margin:22px auto}}`;

  const FRONT = `<div class="sl sl-q">
<div class="sl-sentence" dir="auto">{{Sentence}}</div>
{{#Image}}<div class="sl-img">{{Image}}</div>{{/Image}}
</div>`;

  // .sl-line stays empty (and hidden) when there is neither audio nor a translation.
  const LINE = `<div class="sl-line">{{SentenceAudio}}{{#SentenceTranslation}}<div class="sl-trans" dir="auto">{{SentenceTranslation}}</div>{{/SentenceTranslation}}</div>`;

  const ENTRY = `{{#Word}}<div class="sl-entry">
<div class="sl-head"><span class="sl-w" dir="auto">{{Word}}</span>{{#Reading}}<span class="sl-r">{{furigana:Reading}}</span>{{/Reading}}{{WordAudio}}</div>
{{#Definition}}<div class="sl-def">{{Definition}}</div>{{/Definition}}
</div>{{/Word}}`;

  const FOOT = `{{#Notes}}<div class="sl-notes" dir="auto">{{Notes}}</div>{{/Notes}}
{{#Source}}<div class="sl-src">{{Source}}</div>{{/Source}}`;

  const BACK = `{{FrontSide}}
<hr id="answer">
<div class="sl">
${LINE}
${ENTRY}
${FOOT}
</div>`;

  // Anki makes the Word card only when its front renders something, so it exists only on notes with WordCard filled.
  // The front carries the reading too, hidden, so the word does not move when the answer shows.
  const WORD_FRONT = `{{#${WORD_FIELD}}}{{#Word}}<div class="sl sl-q"><div class="sl-big"><span class="sl-w" dir="auto">{{Word}}</span>{{#Reading}}<span class="sl-r">{{furigana:Reading}}</span>{{/Reading}}</div></div>{{/Word}}{{/${WORD_FIELD}}}`;

  const WORD_BACK = `<div class="sl">
<div class="sl-big"><span class="sl-w" dir="auto">{{Word}}</span>{{#Reading}}<span class="sl-r">{{furigana:Reading}}</span>{{/Reading}}{{WordAudio}}</div>
</div>
<hr id="answer">
<div class="sl">
{{#Definition}}<div class="sl-entry"><div class="sl-def">{{Definition}}</div></div>{{/Definition}}
<div class="sl-ctx">
<div class="sl-sentence" dir="auto">{{Sentence}}</div>
${LINE}
{{#Image}}<div class="sl-img">{{Image}}</div>{{/Image}}
</div>
${FOOT}
</div>`;

  const TEMPLATES = { Sentence: { Front: FRONT, Back: BACK }, Word: { Front: WORD_FRONT, Back: WORD_BACK } };

  // Version 1 (Subling 1.0.0) carried no version mark; it is recognised by its exact templates.
  const V1_FRONT = `<div class="sl-sentence">{{Sentence}}</div>`;
  const V1_BACK = `{{FrontSide}}
<hr id="answer">
{{SentenceAudio}}
<div class="sl-trans">{{SentenceTranslation}}</div>
{{#Word}}<div class="sl-word">{{Word}}<span class="sl-reading">{{Reading}}</span> {{WordAudio}}</div>{{/Word}}
<div class="sl-def">{{Definition}}</div>
{{#Image}}<div class="sl-img">{{Image}}</div>{{/Image}}
{{#Notes}}<div class="sl-notes">{{Notes}}</div>{{/Notes}}
<div class="sl-src">{{Source}}</div>`;

  const squash = (t) => String(t || '').replace(/\s+/g, ' ').trim();
  /** Whitespace-insensitive fingerprint of a stylesheet or template. */
  const fp = (t) => {
    const x = squash(t);
    return SL.hash(x) + SL.hash(x + '#');
  };
  // Fingerprints of every version Subling has shipped: { css, <template name>: [front, back] }.
  const SHIPPED = {
    1: { css: '1q634y81bnmop5', Sentence: [fp(V1_FRONT), fp(V1_BACK)] },
    2: { css: '1l2w977128lzww', Sentence: ['1oaeo451ifnkoy', 'c1et3skb6ext'], Word: ['y4bawgsuagq1', '1rbqprl7l55ee'] },
  };
  function fingerprint() {
    const out = { css: fp(CSS) };
    for (const [name, t] of Object.entries(TEMPLATES)) out[name] = [fp(t.Front), fp(t.Back)];
    return out;
  }
  function templateVersion(css) {
    const m = new RegExp(MARK.replace(/ /g, '\\s*') + '(\\d+)').exec(String(css || ''));
    return m ? +m[1] : 0;
  }
  /** Which shipped version this note type is an untouched copy of (0 = edited by the user, or unknown). */
  function shippedVersion(css, templates) {
    const names = Object.keys(templates || {});
    if (!names.length) return 0;
    const v = templateVersion(css) || 1;
    const known = v === TPL_VERSION ? fingerprint() : SHIPPED[v];
    if (!known || fp(css) !== known.css) return 0;
    for (const n of names) {
      const k = known[n];
      const t = templates[n] || {};
      if (!k || fp(t.Front) !== k[0] || fp(t.Back) !== k[1]) return 0;
    }
    return v;
  }

  // Remembered per service-worker life so most cards cost no extra AnkiConnect calls.
  // The model check is kept as a promise, so two cards made at once (or a card during a flush) share
  // one check instead of both trying createModel / modelFieldAdd.
  let modelCache = null; // { key, p: Promise<fields> }
  let deckCache = null; // { key, decks:Set }

  /** Create or upgrade the built-in note type. Resolves to its field names. Never touches other note types. */
  function ensureModel(s) {
    const key = (s.ankiUrl || '') + '|' + (s.ankiWordCard ? 1 : 0);
    if (modelCache && modelCache.key === key) return modelCache.p;
    const entry = { key, p: null };
    entry.p = checkModel(s).catch((e) => {
      if (modelCache === entry) modelCache = null;
      throw e;
    });
    modelCache = entry;
    return entry.p;
  }

  async function checkModel(s) {
    const wantWord = !!s.ankiWordCard;
    const models = (await call('modelNames', {}, s)) || [];
    if (!models.includes(BUILTIN)) {
      const fields = BASE_FIELDS.concat(WORD_FIELD);
      await call(
        'createModel',
        {
          modelName: BUILTIN,
          inOrderFields: fields,
          css: CSS,
          isCloze: false,
          cardTemplates: Object.entries(TEMPLATES).map(([Name, t]) => ({ Name, Front: t.Front, Back: t.Back })),
        },
        s
      );
      return fields;
    }

    // Existing note type. Adding a field or card type makes Anki ask for a one-way sync once, so the
    // WordCard field and the Word card type are added only when the user turns word cards on.
    // Fields the user removed stay removed: cards just leave them out.
    const fields = ((await call('modelFieldNames', { modelName: BUILTIN }, s)) || []).slice();
    try {
      const st = await call('modelStyling', { modelName: BUILTIN }, s);
      const css = (st && st.css) || '';
      const templates = await call('modelTemplates', { modelName: BUILTIN }, s);
      if (templates && typeof templates === 'object') {
        const ver = shippedVersion(css, templates);
        if (wantWord && !fields.includes(WORD_FIELD)) {
          await call('modelFieldAdd', { modelName: BUILTIN, fieldName: WORD_FIELD, index: fields.length }, s);
          fields.push(WORD_FIELD);
        }
        if (wantWord && fields.includes(WORD_FIELD) && !templates.Word) {
          await call('modelTemplateAdd', { modelName: BUILTIN, template: { Name: 'Word', Front: WORD_FRONT, Back: WORD_BACK } }, s);
          templates.Word = TEMPLATES.Word;
        }
        if (ver && ver < TPL_VERSION) {
          const next = {};
          for (const name of Object.keys(TEMPLATES)) if (templates[name]) next[name] = TEMPLATES[name];
          await call('updateModelTemplates', { model: { name: BUILTIN, templates: next } }, s);
          await call('updateModelStyling', { model: { name: BUILTIN, css: CSS } }, s);
        }
      }
    } catch (e) {
      // A failed upgrade must not cost the card; it is tried again next time the background starts.
      if (e instanceof AnkiOffline || e instanceof AnkiForbidden) throw e;
    }
    return fields;
  }

  // ---------- rendering the templates locally (settings preview, tests) ----------
  const PLAY_SVG =
    '<svg class="playImage" viewBox="0 0 64 64" version="1.1"><circle cx="32" cy="32" r="29"></circle><path d="M56.502,32.301l-37.502,20.101l0.329,-40.804l37.173,20.703Z"></path></svg>';
  const fieldEmpty = (v) => !String(v || '').replace(/<br\s*\/?>|<\/?div>|&nbsp;/gi, '').trim();
  function furiganaHtml(v) {
    return String(v || '').replace(/ ?([^ >]+?)\[(.+?)\]/g, '<ruby>$1<rt>$2</rt></ruby>');
  }
  /** A small Anki template renderer: {{Field}}, {{#F}}…{{/F}}, {{^F}}…{{/F}}, {{FrontSide}}, {{furigana:F}}, {{text:F}}, [sound:…]. */
  function renderTemplate(tpl, fields, frontSide = '') {
    let out = String(tpl);
    const sec = /\{\{([#^])\s*([^}]+?)\s*\}\}([\s\S]*?)\{\{\/\s*\2\s*\}\}/;
    for (let i = 0, m; i < 200 && (m = sec.exec(out)); i++) {
      const filled = !fieldEmpty(fields[m[2]]);
      out = out.slice(0, m.index) + ((m[1] === '#') === filled ? m[3] : '') + out.slice(m.index + m[0].length);
    }
    out = out.replace(/\{\{\s*([^}]+?)\s*\}\}/g, (_, name) => {
      if (name === 'FrontSide') return frontSide;
      const parts = name.split(':');
      const f = parts.pop();
      let v = fields[f] == null ? '' : String(fields[f]);
      for (const filter of parts.reverse()) {
        if (filter === 'furigana') v = furiganaHtml(v);
        else if (filter === 'kana') v = v.replace(/ ?([^ >]+?)\[(.+?)\]/g, '$2');
        else if (filter === 'kanji') v = v.replace(/ ?([^ >]+?)\[(.+?)\]/g, '$1');
        else if (filter === 'text') v = v.replace(/<[^>]*>/g, '');
      }
      return v;
    });
    return out.replace(/\[sound:[^\]]+\]/g, `<a class="replay-button soundLink" href="#" onclick="return false">${PLAY_SVG}</a>`);
  }
  function renderCard(name, fields) {
    const t = TEMPLATES[name];
    const front = renderTemplate(t.Front, fields);
    return { front, back: renderTemplate(t.Back, fields, front) };
  }

  // ---------- turning a payload into field values ----------
  const HAN = /\p{Script=Han}/u;
  const KANA = /^[\p{Script=Hiragana}\p{Script=Katakana}ー・\s]+$/u;
  const toHira = (t) => t.replace(/[ァ-ヶ]/g, (c) => String.fromCharCode(c.charCodeAt(0) - 0x60));
  /** Reading in Anki's furigana format, so {{furigana:Reading}} puts it above the word: 食べる + たべる → 食[た]べる. */
  function furiganaReading(word, reading, lang) {
    word = String(word || '').trim();
    reading = String(reading || '').trim();
    // A reading that only repeats the word (パン → ぱん) would show the word twice on the card.
    if (word && toHira(word).toLowerCase() === toHira(reading).toLowerCase()) return '';
    if (!word || !reading || !HAN.test(word) || /[\s[\]]/.test(word)) return reading;
    const l = SL.normLang ? SL.normLang(lang || '') : String(lang || '');
    if (l === 'ja' || (!l && KANA.test(reading))) {
      if (!KANA.test(reading)) return reading;
      const w = [...word];
      const r = [...reading];
      let a = 0;
      while (a < w.length - 1 && a < r.length - 1 && !HAN.test(w[a]) && toHira(w[a]) === toHira(r[a])) a++;
      let b = 0;
      while (b < w.length - a - 1 && b < r.length - a - 1 && !HAN.test(w[w.length - 1 - b]) && toHira(w[w.length - 1 - b]) === toHira(r[r.length - 1 - b])) b++;
      const pre = w.slice(0, a).join('');
      const base = w.slice(a, w.length - b).join('');
      const rt = r.slice(a, r.length - b).join('');
      const post = w.slice(w.length - b).join('');
      return (pre ? pre + ' ' : '') + base + '[' + rt + ']' + post;
    }
    if (/^(zh|yue)/.test(l) && !HAN.test(reading)) return word + '[' + reading + ']';
    return reading;
  }

  // Definitions arrive as HTML (built by the content script, the iPhone app or a synced device).
  // Anki runs scripts on cards, so only a small set of formatting tags survives, rebuilt from scratch:
  // no attributes except class/lang/dir and http(s) links; everything else becomes text.
  const KEEP_TAGS = new Set('b i em strong u s small sub sup br div span p ol ul li ruby rt rp a hr'.split(' '));
  const VOID_TAGS = new Set(['br', 'hr']);
  const DROP_TAGS = 'script|style|iframe|object|embed|template|noscript|textarea|title|svg|math|select|xmp|noembed|noframes|plaintext';
  function safeAttrs(tag, raw) {
    const out = [];
    const re = /([^\s"'<>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
    for (let m; (m = re.exec(raw)); ) {
      const name = m[1].toLowerCase();
      const val = decode(m[2] ?? m[3] ?? m[4] ?? '');
      if (name === 'class' && /^[\w\s-]{0,80}$/.test(val)) out.push(` class="${val.trim()}"`);
      else if ((name === 'lang' && /^[\w-]{1,20}$/.test(val)) || (name === 'dir' && /^(ltr|rtl|auto)$/i.test(val))) out.push(` ${name}="${val}"`);
      else if (tag === 'a' && name === 'href' && /^https?:\/\//i.test(val.trim())) out.push(` href="${SL.esc(val.trim())}"`);
    }
    return out.join('');
  }
  function decode(t) {
    return String(t)
      .replace(/&#x([0-9a-f]+);?/gi, (_, h) => String.fromCodePoint(parseInt(h, 16) || 32))
      .replace(/&#(\d+);?/g, (_, d) => String.fromCodePoint(+d || 32))
      .replace(/&(quot|apos|lt|gt|nbsp|amp);/g, (_, n) => ({ quot: '"', apos: "'", lt: '<', gt: '>', nbsp: '\u00a0', amp: '&' })[n]);
  }
  function safeHtml(h) {
    const src = String(h || '')
      .replace(/<!--[\s\S]*?(-->|$)/g, '')
      .replace(new RegExp(`<(${DROP_TAGS})\\b[\\s\\S]*?(<\\/\\1\\s*>|$)`, 'gi'), '');
    const open = [];
    let out = '';
    let last = 0;
    const tagRe = /<(\/?)([a-zA-Z][a-zA-Z0-9-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>/g;
    const text = (t) => t.replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/&(?!#?\w+;)/g, '&amp;');
    for (let m; (m = tagRe.exec(src)); ) {
      out += text(src.slice(last, m.index));
      last = tagRe.lastIndex;
      const tag = m[2].toLowerCase();
      if (!KEEP_TAGS.has(tag)) continue;
      if (VOID_TAGS.has(tag)) {
        if (!m[1]) out += `<${tag}>`;
      } else if (m[1]) {
        const at = open.lastIndexOf(tag);
        if (at < 0) continue;
        while (open.length > at) out += `</${open.pop()}>`;
      } else {
        out += `<${tag}${safeAttrs(tag, m[3])}>`;
        open.push(tag);
      }
    }
    out += text(src.slice(last));
    while (open.length) out += `</${open.pop()}>`;
    return out;
  }

  /** Link back to the moment in the video (YouTube understands t=). */
  function sourceUrl(url, time) {
    if (!url || time == null || !isFinite(time)) return url || '';
    try {
      const u = new URL(url);
      if (/(^|\.)youtube\.com$/.test(u.hostname) && u.pathname === '/watch') u.searchParams.set('t', Math.floor(time) + 's');
      else if (u.hostname === 'youtu.be') u.searchParams.set('t', String(Math.floor(time)));
      else return url;
      return u.toString();
    } catch {
      return url;
    }
  }

  async function ensureDeck(s, deck) {
    const key = s.ankiUrl || '';
    if (deckCache && deckCache.key === key && deckCache.decks.has(deck)) return;
    const decks = (await call('deckNames', {}, s)) || [];
    if (!decks.includes(deck)) await call('createDeck', { deck }, s);
    deckCache = { key, decks: new Set(decks.concat(deck)) };
  }

  function esc(t) {
    return SL.esc(t).replace(/\n/g, '<br>');
  }

  /** Where the word sits in the raw sentence: [start, end] or null. A whole-word match wins over one inside
   * a longer word ("el" in "Del cielo el …"); scripts without spaces fall back to the first occurrence. */
  function findWord(sentence, word) {
    word = String(word || '').trim();
    if (!word || !sentence) return null;
    const quote = word.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    try {
      const m = new RegExp(`(?<![\\p{L}\\p{M}\\p{N}])${quote}(?![\\p{L}\\p{M}\\p{N}])`, 'iu').exec(sentence);
      if (m) return [m.index, m.index + m[0].length];
      const n = new RegExp(quote, 'iu').exec(sentence);
      if (n) return [n.index, n.index + n[0].length];
    } catch {}
    const i = sentence.indexOf(word);
    return i < 0 ? null : [i, i + word.length];
  }

  function boldWord(sentence, word) {
    sentence = String(sentence || '');
    const at = findWord(sentence, word);
    if (!at) return esc(sentence);
    return esc(sentence.slice(0, at[0])) + '<b>' + esc(sentence.slice(at[0], at[1])) + '</b>' + esc(sentence.slice(at[1]));
  }

  function cloze(sentence, word) {
    sentence = String(sentence || '');
    const c = (t) => '{{c1::' + esc(t).replace(/\}\}/g, '} }').replace(/::/g, ': :') + '}}';
    if (!word) return c(sentence);
    const at = findWord(sentence, word);
    if (!at) return esc(sentence) + ' ' + c(word);
    return esc(sentence.slice(0, at[0])) + c(sentence.slice(at[0], at[1])) + esc(sentence.slice(at[1]));
  }

  const isMissingModel = (e) => /model (was )?not found|deck was not found/i.test(String((e && e.message) || e));

  /** Build a note and send it. payload comes from the content script (or a synced device). */
  const EXT = { 'audio/mpeg': 'mp3', 'audio/wav': 'wav', 'audio/ogg': 'ogg', 'audio/flac': 'flac' };
  /** The first native speaker's recording of a word: { data, ext }, or null (none, or it failed). */
  async function wordRecording(word, lang) {
    if (!SL.dict.nativeAudio || !SL.dict.nativeAudioData) return null;
    try {
      const list = await SL.dict.nativeAudio(word, lang);
      if (!list || !list.length) return null;
      const a = await SL.dict.nativeAudioData(list[0].file);
      return { data: a.data, ext: EXT[a.mime] || 'mp3' };
    } catch {
      return null;
    }
  }

  async function addNote(payload, opts = {}) {
    try {
      return await addNoteOnce(payload, opts);
    } catch (e) {
      // The note type or deck was deleted in Anki since we last checked: check again once.
      if (!(modelCache || deckCache) || !isMissingModel(e)) throw e;
      modelCache = null;
      deckCache = null;
      return addNoteOnce(payload, opts);
    }
  }

  async function addNoteOnce(payload, opts) {
    const s = await SL.getSettings();
    const builtin = !s.ankiFieldMap || s.ankiModel === BUILTIN;
    const modelName = builtin ? BUILTIN : s.ankiModel;
    const deckName = String(payload.deck || '').trim() || deckForLang(s, payload.lang);
    const map = builtin ? Object.fromEntries(SL.ANKI_SOURCES) : s.ankiFieldMap;
    const used = new Set(Object.values(map));

    const modelFields = builtin ? await ensureModel(s) : null;
    await ensureDeck(s, deckName);

    // A card that went through add() carries a mark of its own: its media keep the same names on a
    // retry, and the note carries the mark (see markNote) so a retry can find it instead of adding it again.
    const mark = validMark(payload.ankiMark);
    const id = mark || SL.hash([payload.word, payload.sentence, payload.url, Date.now()].join('|'));
    const media = {};
    if (payload.image && used.has('image')) {
      const filename = `subling_${id}.jpg`;
      await call('storeMediaFile', { filename, data: String(payload.image).replace(/^data:[^,]*,/, '') }, s);
      media.image = `<img src="${filename}">`;
    }
    if (payload.audio && payload.audio.data && used.has('sentenceAudio')) {
      const ext = /^[a-z0-9]{1,5}$/i.test(payload.audio.ext || '') ? payload.audio.ext : 'webm';
      const filename = `subling_${id}.${ext}`;
      await call('storeMediaFile', { filename, data: String(payload.audio.data).replace(/^data:[^,]*,/, '') }, s);
      media.sentenceAudio = `[sound:${filename}]`;
    }
    if (payload.word && s.ankiWordAudio && payload.wordAudio !== false && used.has('wordAudio')) {
      // A native speaker's recording when Wiktionary has one (its MP3 copy), else the computer voice.
      let sound = await wordRecording(payload.word, payload.lang);
      if (!sound) {
        try {
          sound = { data: await SL.dict.ttsAudio(payload.word, payload.lang), ext: 'mp3' };
        } catch {}
      }
      if (sound) {
        const filename = `subling_${id}_word.${sound.ext}`;
        await call('storeMediaFile', { filename, data: sound.data }, s);
        media.wordAudio = `[sound:${filename}]`;
      }
    }

    const href = sourceUrl(payload.url, payload.time);
    const link = href ? `<a href="${SL.esc(href)}">${SL.esc(payload.title || payload.url)}</a>` : SL.esc(payload.title || '');
    const values = {
      word: SL.esc(payload.word || ''),
      lemma: SL.esc(payload.lemma || payload.word || ''),
      reading: SL.esc(payload.reading || ''),
      readingFurigana: SL.esc(furiganaReading(payload.word, payload.reading, payload.lang)),
      sentence: esc(payload.sentence || ''),
      sentenceHtml: boldWord(payload.sentence || '', payload.word),
      sentenceCloze: cloze(payload.sentence || '', payload.word),
      sentenceTranslation: esc(payload.sentenceTranslation || ''),
      definition: payload.definitionHtml ? safeHtml(payload.definitionHtml) : esc(payload.definition || ''),
      wordTranslation: esc(payload.wordTranslation || ''),
      wordAudio: media.wordAudio || '',
      sentenceAudio: media.sentenceAudio || '',
      image: media.image || '',
      source: link + (payload.time != null && isFinite(payload.time) ? ` · ${SL.fmtTime(payload.time)}` : ''),
      url: SL.esc(payload.url || ''),
      notes: esc(payload.notes || ''),
      wordCard: s.ankiWordCard && payload.word ? '1' : '',
    };
    const fields = {};
    for (const [field, src] of Object.entries(map)) {
      if (modelFields && !modelFields.includes(field)) continue;
      fields[field] = src ? values[src] || '' : '';
    }
    const first = Object.keys(fields)[0];
    if (first && !fields[first]) fields[first] = values.sentenceHtml || values.word || ' ';
    if (mark) markNote(fields, map, first, mark);

    // payload.tags (the card editor's tag field) replaces the default tags for this note;
    // the per-language tag is always added.
    const tagSrc = typeof payload.tags === 'string' ? payload.tags : Array.isArray(payload.tags) ? payload.tags.join(' ') : s.ankiTags;
    const langTag = payload.lang ? 'subling::' + SL.normLang(payload.lang) : '';
    const tags = [...new Set(
      String(tagSrc || '')
        .split(/[\s,]+/)
        .filter(Boolean)
        .concat(langTag ? [langTag] : [])
    )];
    const note = {
      deckName,
      modelName,
      fields,
      tags,
      options: { allowDuplicate: !!s.ankiAllowDuplicates, duplicateScope: 'deck' },
    };
    const noteId = await call('addNote', { note }, s);
    if (opts.browse) call('guiBrowse', { query: 'nid:' + noteId }, s).catch(() => {});
    return { noteId, deck: deckName };
  }

  function deckForLang(s, lang) {
    if (SL.deckFor) return SL.deckFor(s, lang);
    return String(s.ankiDeck || '').trim() || 'Subling';
  }

  // ---------- one note per card, however often it is retried ----------
  // A request that times out may still have reached Anki, and with duplicates allowed Anki would
  // take the retry as a second note. So add() gives each card a mark (kept in the queue and in the
  // gist), the note carries it as an HTML comment (not shown, and not part of Anki's duplicate
  // check), and a card that was tried before is looked for in Anki before it is added again.
  const validMark = (m) => (typeof m === 'string' && /^sl[a-z0-9]{8,40}$/.test(m) ? m : null);
  function newMark() {
    let r = '';
    try {
      r = Array.from(crypto.getRandomValues(new Uint32Array(3)), (x) => x.toString(36)).join('');
    } catch {
      r = Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2);
    }
    return ('sl' + Date.now().toString(36) + r).slice(0, 32);
  }
  /** Where the mark goes: the field with the source link, else the address, else the first field. */
  function markNote(fields, map, first, mark) {
    const bySource = (src) => Object.keys(fields).find((f) => map[f] === src && String(fields[f] || '').trim());
    const target = bySource('source') || bySource('url') || first;
    if (target) fields[target] = (fields[target] || '') + `<!--subling ${mark}-->`;
  }
  /** The note id of a card already in Anki with this mark, or null. Anki matches the stored field text. */
  async function markedNote(mark, s) {
    if (!validMark(mark)) return null;
    const ids = await call('findNotes', { query: `"${mark}"` }, s);
    return Array.isArray(ids) && ids.length ? ids[0] : null;
  }
  /** Add a card that may have reached Anki before (a retry): the note already there, else a new one. */
  async function addOnce(payload, opts) {
    if (payload.ankiMark) {
      const s = await SL.getSettings();
      const noteId = await markedNote(payload.ankiMark, s);
      if (noteId) return { noteId, deck: String(payload.deck || '').trim() || deckForLang(s, payload.lang), already: true };
    }
    return addNote(payload, opts);
  }

  // ---------- offline queue ----------
  // No card is dropped to make room. The first QUEUE_MEDIA cards keep their picture and sound in the
  // queue; later ones made in Subling keep only their card's id (mediaFrom) and take the media from
  // Subling's copy when they go out, so a long time with Anki closed doesn't fill storage.local.
  // Past QUEUE_MAX, or when storage is full, the card isn't queued and add() says so (AnkiQueueFull).
  const QUEUE_MEDIA = 300;
  const QUEUE_MAX = 20000;
  class AnkiQueueFull extends Error {}
  async function queue() {
    return (await api.storage.local.get('ankiQueue')).ankiQueue || [];
  }
  /** A queued card with its picture and sound back from Subling's copy when it was queued without them. */
  async function withMedia(p) {
    if (!p.mediaFrom || !SL.cards || !SL.cards.getMedia) return p;
    const m = await SL.cards.getMedia(String(p.mediaFrom)).catch(() => null);
    const out = Object.assign({}, p);
    delete out.mediaFrom;
    if (m && m.image && !out.image) out.image = m.image;
    if (m && m.audio && m.audio.data && !out.audio) out.audio = m.audio;
    return out;
  }
  const light = (item, cardId) => {
    const out = Object.assign({}, item, { mediaFrom: cardId });
    delete out.image;
    delete out.audio;
    return out;
  };
  const hasMedia = (p) => !!(p.image || (p.audio && p.audio.data));

  // Every queue change runs here one at a time, so adds, flushes and clears never overwrite each other.
  let qChain = Promise.resolve();
  function serial(fn) {
    const p = qChain.then(fn, fn);
    qChain = p.catch(() => {});
    return p;
  }

  const isDuplicate = (e) => /cannot create note because it is a duplicate/i.test(String((e && e.message) || e));

  // First card ever: Anki has to approve this browser once. Ask, then retry.
  async function addNoteWithPermission(payload, tried) {
    const send = () => (tried ? addOnce(payload) : addNote(payload));
    try {
      return await send();
    } catch (e) {
      if (!(e instanceof AnkiForbidden)) throw e;
      const p = await call('requestPermission');
      if (!p || p.permission !== 'granted') throw new Error('Anki did not allow Subling. Open Subling settings → Anki → Connect.');
      return send();
    }
  }

  const FULL_TEXT = 'Anki isn’t open, and there is no room to keep more cards waiting for it. Send this one from Cards (Send to Anki) once Anki is open.';

  /** opts.noQueue: when Anki is closed, say so ({ offline: true }) instead of queueing the card.
   *  opts.cardId: the card's id in Subling, whose media a long queue can take back later.
   *  Throws AnkiQueueFull when Anki is closed and the card can't be queued. */
  async function add(payload, opts = {}) {
    // A card with a mark was tried before (a phone's queue through the gist): look for it in Anki first.
    const tried = !!validMark(payload && payload.ankiMark);
    payload = Object.assign({}, payload, { ankiMark: validMark(payload && payload.ankiMark) || newMark() });
    try {
      return await addNoteWithPermission(payload, tried);
    } catch (e) {
      if (e instanceof AnkiOffline && opts.noQueue) return { offline: true };
      if (e instanceof AnkiOffline) {
        return serial(async () => {
          const q = await queue();
          if (q.length >= QUEUE_MAX) throw new AnkiQueueFull(FULL_TEXT);
          let item = Object.assign({ queuedAt: Date.now() }, payload);
          const cardId = opts.cardId ? String(opts.cardId) : '';
          if (cardId && q.length >= QUEUE_MEDIA && hasMedia(item)) item = light(item, cardId);
          try {
            await api.storage.local.set({ ankiQueue: q.concat([item]) });
          } catch (err) {
            // Storage full: try once more without the media (Subling has them), else say so.
            if (!cardId || !hasMedia(item)) throw new AnkiQueueFull(FULL_TEXT);
            item = light(item, cardId);
            try {
              await api.storage.local.set({ ankiQueue: q.concat([item]) });
            } catch {
              throw new AnkiQueueFull(FULL_TEXT);
            }
          }
          return { queued: true, pending: q.length + 1 };
        });
      }
      throw e;
    }
  }

  // Never asks Anki for permission (it may run from an alarm with nobody watching).
  // Cards stay queued on any error except a definite duplicate.
  function flush() {
    return serial(async () => {
      const q = await queue();
      if (!q.length) return { sent: 0, failed: 0, errors: [], pending: 0 };
      let sent = 0;
      const keep = [];
      const errors = [];
      for (let i = 0; i < q.length; i++) {
        try {
          // A queued card may have reached Anki already (its first try timed out, or a flush was cut short).
          await addOnce(await withMedia(q[i]));
          sent++;
        } catch (e) {
          if (e instanceof AnkiOffline || e instanceof AnkiForbidden) {
            if (e instanceof AnkiForbidden) errors.push(String(e.message || e));
            keep.push(...q.slice(i));
            break;
          }
          errors.push(String(e.message || e));
          if (!isDuplicate(e)) keep.push(q[i]);
        }
      }
      await api.storage.local.set({ ankiQueue: keep });
      return { sent, failed: errors.length, errors: errors.slice(0, 5), pending: keep.length };
    });
  }

  function clearQueue() {
    return serial(() => api.storage.local.set({ ankiQueue: [] }));
  }

  /** Same id the sync spec gives a queued card (bg/sync.js cardId). */
  function queueId(p) {
    const x = [p.word, p.sentence, p.url, p.time, p.queuedAt].join('|');
    return (SL.hash(x) + SL.hash(x + '#') + (Number(p.queuedAt) || 0).toString(36)).slice(0, 24);
  }

  /**
   * Take exactly these cards out of the queue, inside the queue's serial chain (so a card queued
   * meanwhile stays). ids: array or Set of card ids; idOf(item) -> id (default: the sync card id).
   * Resolves to the removed items, in queue order.
   */
  function takeQueue(ids, idOf = queueId) {
    const want = ids instanceof Set ? ids : new Set(ids || []);
    return serial(async () => {
      const q = await queue();
      const taken = [];
      const keep = [];
      for (const p of q) (want.has(idOf(p)) ? taken : keep).push(p);
      if (taken.length) await api.storage.local.set({ ankiQueue: keep });
      return taken;
    });
  }

  async function exportQueueTSV() {
    const q = await queue();
    const rows = q.map((p) =>
      [p.sentence, p.sentenceTranslation, p.word, p.reading, p.definition, p.title, p.url]
        .map((v) => String(v || '').replace(/[\t\n\r]+/g, ' '))
        .join('\t')
    );
    return '#separator:tab\n#html:false\n#columns:Sentence\tSentenceTranslation\tWord\tReading\tDefinition\tSource\tURL\n' + rows.join('\n');
  }

  /** A word from an Anki field: no HTML, sounds or furigana (食[た]べる → 食べる). */
  function fieldWord(value, lang) {
    let t = SL.net.stripHtml(value).replace(/\[sound:[^\]]*\]/g, '');
    if (/[^\s[]\[[^\]]+\]/.test(t)) {
      t = t.replace(/\[[^\]]*\]/g, '');
      if (/^(ja|zh|yue)/.test(SL.normLang(lang || ''))) t = t.replace(/\s+/g, '');
    }
    return t.replace(/\s+/g, ' ').trim();
  }

  /** Read words from an existing Anki deck to mark them known/learning. With a field name, notes
   *  without that field are skipped (not read from their first field); none having it is an error. */
  async function importKnown({ query, field, lang }) {
    const s = await SL.getSettings();
    const q = query && query.trim() ? query.trim() : '*';
    const name = String(field || '').trim();
    const mature = new Set(await call('findNotes', { query: `(${q}) prop:ivl>=21` }, s));
    const all = await call('findNotes', { query: q }, s);
    const known = [];
    const learning = [];
    let withField = 0;
    for (let i = 0; i < all.length; i += 500) {
      const infos = await call('notesInfo', { notes: all.slice(i, i + 500) }, s);
      for (const n of infos) {
        const fields = (n && n.fields) || {};
        const f = name ? fields[name] : Object.values(fields).sort((a, b) => (a.order || 0) - (b.order || 0))[0];
        if (!f) continue;
        withField++;
        const text = fieldWord(f.value, lang);
        if (!text || text.length > 40) continue;
        const w = SL.normWord(text, lang);
        if (!w) continue;
        (mature.has(n.noteId) ? known : learning).push(w);
      }
    }
    if (name && all.length && !withField) throw new Error(`None of these ${all.length} notes has a field called “${name}”.`);
    return { known, learning, notes: all.length };
  }

  SL.anki = {
    call,
    connect,
    add,
    addNote,
    ensureModel,
    flush,
    clearQueue,
    queue,
    exportQueueTSV,
    importKnown,
    fieldWord,
    renderTemplate,
    renderCard,
    furiganaReading,
    sourceUrl,
    BUILTIN,
    AnkiOffline,
    AnkiQueueFull,
    withMedia,
    QUEUE_MEDIA,
    QUEUE_MAX,
    TEMPLATE: { version: TPL_VERSION, css: CSS, templates: TEMPLATES, fields: BASE_FIELDS.concat(WORD_FIELD) },
    fingerprint,
    takeQueue,
    queueId,
    _safeHtml: safeHtml,
    _boldWord: boldWord,
    _cloze: cloze,
    _resetCache: () => {
      modelCache = null;
      deckCache = null;
    },
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
