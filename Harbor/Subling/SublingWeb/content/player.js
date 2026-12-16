/* Subling — the video overlay: dual subtitles with clickable words, the corner button and
 * video settings sheet, play modes, the subtitle browser, keys, bookmarks, and
 * screenshot/audio capture for Anki cards.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const esc = SL.esc;

  function bsearch(cues, t) {
    // index of last cue with start <= t
    let lo = 0;
    let hi = cues.length - 1;
    let ans = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (cues[mid].start <= t) {
        ans = mid;
        lo = mid + 1;
      } else hi = mid - 1;
    }
    return ans;
  }

  function cuesAt(cues, t) {
    const i = bsearch(cues, t);
    const out = [];
    for (let j = i; j >= 0 && j > i - 6; j--) {
      const c = cues[j];
      if (c.start <= t && t < c.end) out.unshift(j);
    }
    return out;
  }

  // ---------------------------------------------------------------- play modes
  const MODES = [
    ['default', 'Normal', 'Subtitles play along with the video.'],
    ['primed', 'Translation first', 'Stops before each line showing only the translation, then plays it.'],
    ['reading', 'Read first', 'Stops before each line so you can read it, then plays it.'],
    ['listening', 'Listen first', 'Subtitles stay hidden while a line plays, then it stops and shows them.'],
    ['hybrid', 'Stop after lines', 'Stops after each line with the subtitles showing.'],
    ['newWords', 'Stop at new words', 'Plays on through lines you know; stops after a line with a new or learning word.'],
    ['showOnPause', 'Subtitles on pause', 'Subtitles show only while the video is paused.'],
    ['focus1t', 'One new word', 'Shows only lines with exactly one new word, and replays them once.'],
    ['custom', 'Custom', 'Pick each part yourself.'],
  ];
  const MODE_IDS = MODES.map((m) => m[0]);
  const CUSTOM_DEFAULT = { pauseBefore: false, beforeShow: 'target', pauseAfter: true, hidePlaying: false, showOnPause: false, onlyI1: false, onlyNew: false };

  /** What the current play mode does: { before: ''|'target'|'secondary', after, hidePlaying, showOnPause, onlyI1, onlyNew, rewind }.
   *  onlyNew: stop only at lines with a new or learning word (the others play through). */
  /** An element that shows now: not faded out or hidden, nor any of its nearest ancestors. */
  function shownEl(el) {
    for (let e = el, i = 0; e && e !== document.body && i < 8; e = e.parentElement, i++) {
      const cs = getComputedStyle(e);
      if (cs.display === 'none' || cs.visibility === 'hidden' || +cs.opacity < 0.05) return false;
    }
    return true;
  }

  function modeFlags(S) {
    const f = { before: '', after: false, hidePlaying: false, showOnPause: false, onlyI1: false, onlyNew: false, rewind: false };
    switch (S.playMode) {
      case 'primed':
        f.before = 'secondary';
        break;
      case 'reading':
        f.before = 'target';
        break;
      case 'listening':
        f.after = true;
        f.hidePlaying = true;
        break;
      case 'hybrid':
        f.after = true;
        break;
      case 'newWords':
        f.after = true;
        f.onlyNew = true;
        break;
      case 'showOnPause':
        f.showOnPause = true;
        break;
      case 'focus1t':
        f.after = true;
        f.onlyI1 = true;
        f.rewind = true;
        break;
      case 'custom': {
        const c = Object.assign({}, CUSTOM_DEFAULT, S.customMode || {});
        f.before = c.pauseBefore ? (c.beforeShow === 'secondary' ? 'secondary' : 'target') : '';
        f.after = !!c.pauseAfter;
        f.hidePlaying = !!c.hidePlaying;
        f.showOnPause = !!c.showOnPause;
        f.onlyI1 = !!c.onlyI1;
        f.onlyNew = !!c.onlyNew;
        break;
      }
      default:
        f.after = !!S.autoPause; // older settings: the auto-pause switch
    }
    return f;
  }
  SL.PLAY_MODES = MODES;
  SL.modeFlags = modeFlags;

  const SKIPS = [
    ['off', 'Off'],
    ['2', '2×'],
    ['4', '4×'],
    ['6', '6×'],
    ['8', '8×'],
    ['jump', 'Jump'],
  ];
  const GLOSSES = [
    ['none', 'Off'],
    ['unknown', 'New words'],
    ['all', 'All words'],
  ];

  const ROUGH = 2; // seconds a line's sound may start before its time while that is only rough (made.js)
  const ROWS = 240; // lines of the subtitle browser in the page at once, when there are very many
  const noteShown = new Set(); // videos the "no subtitles in your language" note was shown for

  // The bar over the video: 'top' (default), 'folded' (a small tab at the top) or 'hidden'.
  const barMode = (S) => (S.toolbar === 'hidden' ? 'hidden' : S.toolbar === 'folded' ? 'folded' : 'top');

  // Subling's on/off switch, in the top right corner of the picture. Not where the site's own
  // toolbar has it (SL.siteSwitch: YouTube, main.js), and only in the browser extension: the iPhone
  // and Mac apps run this file too (they set __SL_CTX) and have their own ways to turn it off.
  SL.HAS_POWER = !g.__SL_CTX;
  const powerPill = (on) => {
    const t = on ? 'Turn Subling off' : 'Turn Subling on';
    return `<div class="sl-pw">${on ? '' : '<span class="nm">Subling</span>'}<button class="pw" data-act="power" role="switch" aria-checked="${on}" aria-label="Subling" title="${t}"><span class="tg" aria-hidden="true"></span></button></div>`;
  };

  // The bar's menus and the button that opens each.
  const POP_BTN = { lang: '[data-act=lang]', bm: '[data-act=bmlist]', cc: '[data-act=cc]', pm: '[data-act=playmode]' };
  const POP_ACTS = { lang: 'lang', bmlist: 'bm', cc: 'cc', playmode: 'pm' };

  /** How hard the subtitles are, from the share of words already known. */
  const levelOf = (pct) => SL.levelOf(pct);

  // Gloss and gender answers, shared by every player in the page.
  const glossCache = new Map(); // `${sl}>${tl}|${word}` -> string ('' = none)
  const altCache = new Map(); // same keys -> [the word's other meanings] | null (asked)
  /** No other meanings came: the usual one stays, and they are asked again in five minutes. */
  function noAlts(key) {
    const none = [];
    altCache.set(key, none);
    setTimeout(() => altCache.get(key) === none && altCache.delete(key), 300000);
  }
  const genderCache = new Map(); // `${lang}|${word}` -> 'm' | 'f' | 'n' | ''
  let glossDown = 0; // the background has no glosses (yet): wait before asking again
  let genderDown = 0;

  class Player {
    constructor(video, site) {
      this.video = video;
      this.site = site;
      this.primaryId = null;
      this.secondaryId = null; // track id | 'machine' | 'off'
      this.machineBatched = new Set(); // cues waiting in a background translateBatch
      this.userPrimary = null;
      this.userSecondary = null;
      this.machine = new Map(); // cue -> translation
      this.said = new WeakMap(); // cue made from the sound -> the sentence it was last translated with
      this.drafts = []; // translations of the line still being said, and of the one before it (draftText)
      this.translit = new Map();
      this.curIdx = [];
      this.lastKey = '';
      this.lastAutoPause = -1;
      this.lastBefore = -1;
      this.hold = null; // { i, kind: 'before' | 'after', show } while a play mode holds the video
      this.hoverPaused = false;
      this.panelOpen = false;
      this.sheetOpen = false;
      this.subsHidden = false;
      this.destroyed = false;
      this.disposers = [];
      this.bookmarks = []; // this video's sentence bookmarks, newest first
      this.bmMemo = new WeakMap(); // cue -> bookmark | null
      this.bmKey = null; // video key the bookmarks were loaded for
      this.jumpAsked = null; // video key a pending jump (bookmarks.open) was asked for
      this.panelFilter = 'all'; // all | bm | i1
      this.skipping = null;
      this.glossWant = new Set();
      this.altWant = new Set();
      this.genderWant = new Set();
      this.build();
      this.bind();
      this.onTracks();
      this.loop = this.loop.bind(this);
      this.raf = requestAnimationFrame(this.loop);
    }

    // ---------------------------------------------------------------- UI
    build() {
      const root = SL.root();
      this.stage = document.createElement('div');
      this.stage.className = 'sl-stage';
      this.stage.innerHTML = `
        <div class="sl-subs" part="subs">
          <span class="sl-grip" title="Drag to move the subtitles · double-click to put them back" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i><i></i></span>
          <div class="sl-line sl-primary"></div>
          <div class="sl-line sl-roman"></div>
          <div class="sl-line sl-secondary"></div>
          <i class="sl-wait" aria-hidden="true" hidden></i>
          <button class="sl-bm" data-act="bookmark" aria-pressed="false"><span class="c">${SL.icon('bookmark', 15)}</span></button>
          <button class="sl-lp" data-act="loop" aria-pressed="false"><span class="c">${SL.icon('loop', 15)}<b class="n"></b></span></button>
          <button class="sl-rp" data-act="replay" aria-pressed="false"><span class="c">${SL.icon('replay', 15)}</span></button>
          <button class="sl-dt" data-act="dictate" title="Dictation: hear the line, type it" aria-label="Dictation: hear the line, type it"><span class="c">${SL.icon('keyboard', 15)}</span></button>
          <button class="sl-sh" data-act="shadow" title="Shadowing: hear the line, say it the same way, compare" aria-label="Shadowing: hear the line, say it, compare"><span class="c">${SL.icon('mic', 15)}</span></button>
          <button class="sl-fx" data-act="fix" title="A word is wrong? Correct it" aria-label="Correct this line"><span class="c">${SL.icon('pencil', 14)}</span></button>
          <div class="sl-dict" role="group" aria-label="Dictation" hidden></div>
        </div>
        <button class="sl-corner" data-act="sheet" aria-haspopup="dialog" aria-expanded="false">${SL.icon('mark', 18)}</button>
        <div class="sl-modechip" hidden></div>
        <div class="sl-hint" hidden></div>
        <div class="sl-note" role="status" hidden><span class="nt"></span><button class="nb" data-act="note-tr" hidden></button><button class="nx" data-act="note-x" aria-label="Dismiss">${SL.icon('close', 14)}</button></div>
        <div class="sl-drop" hidden>Drop a subtitle file (.srt, .vtt, .ass, .ttml)</div>
        <div class="sl-recap" role="dialog" aria-label="Video recap" hidden></div>`;
      root.appendChild(this.stage);
      this.recapEl = this.stage.querySelector('.sl-recap');
      this.dictEl = this.stage.querySelector('.sl-dict');
      this.dict = null; // { cue, start, end, at, playing, checked }: dictation (T)
      this.shadow = null; // { cue, start, end, at, phase, url }: shadowing (P)

      this.subsEl = this.stage.querySelector('.sl-subs');
      this.pEl = this.stage.querySelector('.sl-primary');
      this.rEl = this.stage.querySelector('.sl-roman');
      this.sEl = this.stage.querySelector('.sl-secondary');
      this.bar = null; // the bar at the top of the video (settings.toolbar 'top' | 'folded'): built unless 'hidden'
      this.barBm = null;
      this.barOff = [];
      this.corner = this.stage.querySelector('.sl-corner');
      this.modeChip = this.stage.querySelector('.sl-modechip');
      this.hint = this.stage.querySelector('.sl-hint');
      this.note = this.stage.querySelector('.sl-note');
      this.drop = this.stage.querySelector('.sl-drop');
      this.bmBtn = this.stage.querySelector('.sl-bm');
      this.loopBtn = this.stage.querySelector('.sl-lp');
      this.lineLoop = null; // { start, end, n }: the line playing again and again (O)
      this.slow = null; // { base, start, end }: the line replaying slower (Shift+S)
      this.again = null; // { cue, loop, slow, n }: a line of a live stream heard again, over it (replay.js)
      this.rpBtn = this.stage.querySelector('.sl-rp');

      // ---- subtitle browser (G) ----
      this.panel = document.createElement('div');
      this.panel.className = 'sl-panel';
      this.panel.hidden = true;
      this.panel.setAttribute('role', 'complementary');
      this.panel.setAttribute('aria-label', 'Subtitle browser');
      this.panel.innerHTML = `
        <div class="pgrip" title="Drag to resize" aria-hidden="true"></div>
        <div class="ph">
          <strong>Subtitles</strong>
          <span class="pstat"></span>
          <span class="sp"></span>
          <button class="ib" data-act="sheet" title="Video settings" aria-label="Video settings">${SL.icon('sliders', 17)}</button>
          <button class="ib" data-act="panel" aria-label="Close">${SL.icon('close')}</button>
        </div>
        <div class="ptools">
          <div class="search">${SL.icon('search', 14)}<input type="search" placeholder="Search lines and translations" aria-label="Search lines"></div>
          <div class="prow pfoot">
            <div class="chips" role="group" aria-label="Show">
              <button class="chip on" data-act="filter-all" aria-pressed="true">All</button>
              <button class="chip" data-act="filter-bm" aria-pressed="false">${SL.icon('bookmark', 12)}<span>Bookmarks</span><span class="n" data-n="bm"></span></button>
              <button class="chip" data-act="filter-i1" aria-pressed="false"><span>i+1</span><span class="n" data-n="i1"></span></button>
              <button class="chip" data-act="filter-words" aria-pressed="false" title="This video’s new words, most frequent first"><span>New words</span><span class="n" data-n="nw"></span></button>
            </div>
            <span class="sp"></span>
            <button class="ib sm" data-act="more" aria-haspopup="menu" aria-expanded="false" title="More" aria-label="More">${SL.icon('more', 16)}</button>
          </div>
          <div class="pmore" role="menu" hidden>
            <button class="mi" role="menuitem" data-act="load">${SL.icon('file', 15)}<span>Import subtitle file…</span></button>
            <button class="mi" role="menuitem" data-act="download">${SL.icon('download', 15)}<span>Save as .srt</span></button>
            <button class="mi" role="menuitem" data-act="download-txt">${SL.icon('download', 15)}<span>Save as .txt, with translations</span></button>
            <button class="mi" role="menuitem" data-act="download-vtt">${SL.icon('download', 15)}<span>Save as .vtt</span></button>
            <button class="mi" role="menuitem" data-act="copyall">${SL.icon('copy', 15)}<span>Copy all lines</span></button>
            <button class="mi" role="menuitem" data-act="addi1">${SL.icon('cards', 15)}<span>Add all i+1 lines as cards…</span></button>
            <button class="mi" role="menuitem" data-act="knownall">${SL.icon('check', 15)}<span>Mark every new word known…</span></button>
          </div>
        </div>
        <div class="plist" role="list"></div>
        <input type="file" accept=".srt,.vtt,.ass,.ssa,.ttml,.dfxp,.xml,.txt" hidden>`;
      this.pback = document.createElement('div');
      this.pback.className = 'sl-pback';
      this.pback.hidden = true;
      root.appendChild(this.pback);
      root.appendChild(this.panel);
      this.plist = this.panel.querySelector('.plist');
      this.fileInput = this.panel.querySelector('input[type=file]');
      this.searchInput = this.panel.querySelector('input[type=search]');
      this.pmore = this.panel.querySelector('.pmore');
      try {
        SL.api.storage.local.get('panelWidth').then((r) => r && r.panelWidth && this.setPanelWidth(r.panelWidth), () => {});
      } catch {}

      // ---- video settings sheet (corner button) ----
      this.sheet = document.createElement('div');
      this.sheet.className = 'sl-sheet';
      this.sheet.hidden = true;
      this.sheet.setAttribute('role', 'dialog');
      this.sheet.setAttribute('aria-label', 'Video settings');
      this.sheet.tabIndex = -1;
      this.sheet.innerHTML = this.sheetHtml();
      root.appendChild(this.sheet);
    }

    // ---------------------------------------------------------------- video settings sheet
    sheetHtml() {
      const sw = (key, label, desc, extra = '') =>
        `<label class="sw${extra}"><span class="sl"><span class="lb">${esc(label)}</span>${desc ? `<span class="ds">${esc(desc)}</span>` : ''}</span><input type="checkbox" data-set="${key}"><span class="tg" aria-hidden="true"></span></label>`;
      const swc = (key, label, desc) =>
        `<label class="sw sub"><span class="sl"><span class="lb">${esc(label)}</span>${desc ? `<span class="ds">${esc(desc)}</span>` : ''}</span><input type="checkbox" data-custom="${key}"><span class="tg" aria-hidden="true"></span></label>`;
      const seg = (key, opts, label) =>
        `<div class="seg" role="radiogroup" aria-label="${esc(label)}" data-seg="${key}">${opts.map(([v, l]) => `<button role="radio" data-v="${esc(v)}" aria-checked="false">${esc(l)}</button>`).join('')}</div>`;
      const step = (key, label) =>
        `<div class="stp"><span class="lb">${esc(label)}</span><button class="ib sm" data-step="${key}" data-d="-1" aria-label="${esc(label)}: less">${SL.icon('minus', 14)}</button><span class="sv" data-sv="${key}"></span><button class="ib sm" data-step="${key}" data-d="1" aria-label="${esc(label)}: more">${SL.icon('plus', 14)}</button></div>`;
      const modes = MODES.map(
        ([id, name, desc]) => `<button class="mode" data-mode="${id}" role="radio" aria-checked="false"><span class="mn">${esc(name)}</span><span class="md">${esc(desc)}</span></button>`
      ).join('');
      return `
        <div class="sh-h">
          <div class="sh-t"><strong>Video settings</strong><span class="sh-sub"></span></div>
          <button class="ib" data-act="sheet-close" aria-label="Close (Esc)" title="Close (Esc)">${SL.icon('close')}</button>
        </div>
        <div class="sh-body">
          <section>
            <h3>Play mode</h3>
            <div class="modes" role="radiogroup" aria-label="Play mode">${modes}</div>
            <div class="custom" hidden>
              ${swc('pauseBefore', 'Stop before each line')}
              <div class="seg sm" role="radiogroup" aria-label="Before the line, show" data-cseg="beforeShow"><button role="radio" data-v="target" aria-checked="false">Show the line</button><button role="radio" data-v="secondary" aria-checked="false">Show the translation</button></div>
              ${swc('pauseAfter', 'Stop after each line')}
              ${swc('hidePlaying', 'Hide subtitles while a line plays')}
              ${swc('showOnPause', 'Subtitles only while paused')}
              ${swc('onlyI1', 'Only lines with one new word')}
              ${swc('onlyNew', 'Stop only at lines with new words')}
            </div>
            <div class="row"><span class="lb">Carry on by itself after</span><select data-set="unpauseAfter" data-num aria-label="Carry on by itself after"><option value="0">Never</option><option value="1">1 s</option><option value="2">2 s</option><option value="3">3 s</option><option value="5">5 s</option><option value="8">8 s</option><option value="12">12 s</option></select></div>
          </section>
          <section>
            <h3>Parts with no dialogue</h3>
            ${seg('skipSilence', SKIPS, 'Speed through parts with no dialogue')}
            ${sw('stripBrackets', 'Remove bracketed text', '[music], (laughs), ♪ lyrics ♪ and speaker names')}
          </section>
          <section>
            <h3>Subtitles</h3>
            <div class="fld"><span class="lb">Learning language</span><div class="fr"><select data-sel="primary" aria-label="Learning-language subtitles"></select><button class="btn sm" data-act="load" data-for="primary">Import</button></div></div>
            <div class="fld"><span class="lb">Translation</span><div class="fr"><select data-sel="secondary" aria-label="Translation subtitles"></select><button class="btn sm" data-act="load" data-for="secondary">Import</button></div></div>
            ${sw('hideTarget', 'Hide the learning-language line', '')}
            ${sw('hideSecondary', 'Hide the translation', '')}
            <div class="row"><span class="lb">Translation</span>${seg('translationMode', [['show', 'Shown'], ['blur', 'Blurred'], ['hide', 'Hidden']], 'Translation')}</div>
            ${step('subtitleScale', 'Size')}
            ${step('secondaryScale', 'Translation size')}
            ${step('subtitleBottom', 'Height')}
            ${sw('subShade', 'Background shade', '')}
            <div class="row rng"><span class="lb">Shade</span><input type="range" min="0" max="1" step="0.02" data-set="subShadeOpacity" data-num aria-label="Background shade"><span class="sv" data-sv="subShadeOpacity"></span></div>
          </section>
          <section>
            <h3>Words</h3>
            <div class="row"><span class="lb">Word translations</span>${seg('wordGlosses', GLOSSES, 'Word translations')}</div>
            <div class="row"><span class="lb">Put them</span>${seg('glossPosition', [['below', 'Under the word'], ['above', 'Above']], 'Where word translations go')}</div>
            ${sw('colorWords', 'Learning status colours', 'New and learning words are marked')}
            ${sw('genderColors', 'Gender colours', 'Nouns: masculine blue, feminine rose')}
            ${sw('showReadings', 'Readings above words', 'Furigana and pinyin')}
          </section>
          <section>
            <h3>Looking up words</h3>
            ${sw('hoverLookup', 'Look up on hover', '')}
            ${sw('hoverLookupUnknownOnly', 'Only words you don’t know', '', ' sub')}
            ${sw('pauseOnLookup', 'Pause while looking up', '')}
            ${sw('resumeAfterLookup', 'Play again when the card closes', '', ' sub')}
            ${sw('autoLookupOnPause', 'Look up the first new word when paused', '')}
          </section>
          <section>
            <h3>Playback</h3>
            ${step('speed', 'Speed')}
            ${step('subtitleDelay', 'Subtitle timing')}
            ${step('secondaryDelay', 'Translation timing')}
            ${step('padStart', 'Card audio starts earlier')}
            ${step('padEnd', 'Card audio ends later')}
          </section>
          <section class="keys">
            <details><summary><h3>Keyboard shortcuts</h3></summary><div class="kgrid"></div></details>
          </section>
          <div class="links">
            <button class="btn sm" data-act="panel">${SL.icon('list', 14)}<span>Subtitle browser</span></button>
            <button class="btn sm" data-act="recap">${SL.icon('learn', 14)}<span>Recap</span></button>
            <button class="btn sm" data-act="library">${SL.icon('bookmark', 14)}<span>Bookmarks</span></button>
            <button class="btn sm" data-act="settings">${SL.icon('gear', 14)}<span>All settings</span></button>
            <button class="btn sm" data-act="dashboard">${SL.icon('open', 14)}<span>Open Subling</span></button>
          </div>
        </div>`;
    }

    toggleSheet(force) {
      const open = force != null ? !!force : !this.sheetOpen;
      if (open === this.sheetOpen) return;
      this.sheetOpen = open;
      this.sheet.hidden = !open;
      this.corner.setAttribute('aria-expanded', String(open));
      this.stage.classList.toggle('sheet-on', open);
      if (open) {
        this.closePop();
        if (this.panelOpen) this.togglePanel(false);
        this.syncSheet(true);
        // Focus moves into the sheet (Tab reaches its controls) without ringing one of them.
        try {
          this.sheet.focus({ preventScroll: true });
        } catch {}
      }
      this.updateChrome();
    }

    stepValue(key) {
      const S = SL.S;
      switch (key) {
        case 'speed':
          return (this.video.playbackRate || 1).toFixed(2).replace(/0$/, '') + '×';
        case 'subtitleScale':
          return Math.round((S.subtitleScale || 1) * 100) + '%';
        case 'secondaryScale':
          return Math.round((S.secondaryScale || 1) * 100) + '%';
        case 'subtitleBottom':
          return Math.round(this.linePos().b) + '%';
        case 'subtitleDelay':
        case 'secondaryDelay': {
          const d = +S[key] || 0;
          return (d > 0 ? '+' : d < 0 ? '−' : '') + Math.abs(d).toFixed(2) + ' s';
        }
        case 'padStart':
          return this.pads().s.toFixed(2) + ' s';
        case 'padEnd':
          return this.pads().e.toFixed(2) + ' s';
        case 'subShadeOpacity':
          return Math.round((S.subShadeOpacity != null ? S.subShadeOpacity : 0.74) * 100) + '%';
      }
      return '';
    }

    pads() {
      const S = SL.S;
      const d = +S.ankiAudioPad || 0;
      return { s: S.ankiAudioPadStart != null ? +S.ankiAudioPadStart : d, e: S.ankiAudioPadEnd != null ? +S.ankiAudioPadEnd : d };
    }

    doStep(key, dir) {
      const S = SL.S;
      const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
      const r2 = (v) => Math.round(v * 100) / 100;
      switch (key) {
        case 'speed': {
          const r = clamp(r2((this.video.playbackRate || 1) + dir * 0.1), 0.3, 3);
          this.endSkip();
          this.video.playbackRate = r;
          this.syncSheet();
          return;
        }
        case 'subtitleScale':
        case 'secondaryScale':
          return SL.setSettings({ [key]: clamp(Math.round(((+S[key] || 1) + dir * 0.1) * 10) / 10, 0.5, 2.5) });
        case 'subtitleBottom': {
          const L = this.linePos();
          return this.setLinePos(L.x, clamp(Math.round(L.b) + dir, 1, 90), L.mid);
        }
        case 'subtitleDelay':
        case 'secondaryDelay': {
          const d = clamp(r2((+S[key] || 0) + dir * 0.1), -30, 30);
          return SL.setSettings({ [key]: d });
        }
        case 'padStart':
        case 'padEnd': {
          const p = this.pads();
          const cur = key === 'padStart' ? p.s : p.e;
          return SL.setSettings({ [key === 'padStart' ? 'ankiAudioPadStart' : 'ankiAudioPadEnd']: clamp(r2(cur + dir * 0.05), 0, 2) });
        }
      }
    }

    /** Puts the current settings into the sheet's controls (cheap; runs on every settings change). */
    syncSheet(full) {
      if (!this.sheetOpen) return;
      const S = SL.S;
      const sh = this.sheet;
      if (full) {
        sh.querySelectorAll('select[data-sel]').forEach((s) => (s.innerHTML = this.trackOptions(s.dataset.sel)));
        this.renderKeys();
      }
      const p = this.primary();
      const sub = sh.querySelector('.sh-sub');
      const parts = [];
      if (p) {
        parts.push(SL.langName(p.lang) || 'Subtitles');
        if (!p.live) parts.push(`${p.cues.length} lines`);
        if (this.stats && S.showComprehension) parts.push(`${this.stats.pct}% known · ${this.stats.newWords} new`);
      } else parts.push('No subtitles yet');
      sub.textContent = parts.join(' · ');
      sh.querySelectorAll('.mode').forEach((b) => b.setAttribute('aria-checked', String(b.dataset.mode === (S.playMode || 'default'))));
      const custom = sh.querySelector('.custom');
      custom.hidden = S.playMode !== 'custom';
      const cm = Object.assign({}, CUSTOM_DEFAULT, S.customMode || {});
      sh.querySelectorAll('input[data-custom]').forEach((i) => (i.checked = !!cm[i.dataset.custom]));
      sh.querySelectorAll('[data-cseg] button').forEach((b) => b.setAttribute('aria-checked', String(b.dataset.v === cm[b.parentNode.dataset.cseg])));
      sh.querySelector('[data-cseg]').classList.toggle('dim', !cm.pauseBefore);
      sh.querySelectorAll('input[type=checkbox][data-set]').forEach((i) => {
        const k = i.dataset.set;
        i.checked = k === 'genderColors' ? S.genderColors === 'color' : !!S[k];
      });
      sh.querySelectorAll('select[data-set]').forEach((s) => (s.value = String(S[s.dataset.set] != null ? S[s.dataset.set] : '')));
      sh.querySelectorAll('input[type=range][data-set]').forEach((i) => {
        if (this.sheet.getRootNode().activeElement !== i) i.value = String(S[i.dataset.set] != null ? S[i.dataset.set] : 0.74);
      });
      sh.querySelectorAll('[data-seg] button').forEach((b) => b.setAttribute('aria-checked', String(b.dataset.v === String(S[b.parentNode.dataset.seg]))));
      sh.querySelectorAll('[data-sv]').forEach((e) => (e.textContent = this.stepValue(e.dataset.sv)));
      const dep = (key, on) => {
        const el = sh.querySelector(`input[data-set=${key}]`);
        if (el) el.closest('.sw').classList.toggle('dim', !on);
      };
      dep('hoverLookupUnknownOnly', S.hoverLookup || S.lookupTrigger === 'hover');
      dep('resumeAfterLookup', S.pauseOnLookup);
      sh.querySelector('.rng').classList.toggle('dim', !S.subShade);
    }

    keyList() {
      const S = SL.S;
      const arrows = S.arrowKeys !== false;
      const L = (k) => SL.keyLabel(k);
      const rows = [
        [L(S.keyPrev), 'Previous line'],
        [L(S.keyReplay), 'Replay the line'],
        [L(S.keySlow), 'Replay the line slower'],
        [L(S.keyLoop), 'Loop the line (again to stop)'],
        [L(S.keyDictate), 'Dictation: hear the line, type it'],
        [L(S.keyShadow), 'Shadowing: hear the line, say it, compare'],
        [L(S.keyNext), 'Next line'],
        [arrows ? '← ↓ →' : '', 'Previous · replay · next (arrow keys)'],
        [L(S.keySeek).replace('→', '← →'), 'Back or ahead 5 seconds'],
        [L(S.keyAddLine), 'Card for this line, in one key'],
        [L(S.keyCreator), 'Card editor'],
        [L(S.keyBookmark), 'Bookmark the line'],
        [L(S.keyCopy), 'Copy the line'],
        [L(S.keyNextUnknown), 'Look up the next new word'],
        [L(S.keyTarget) + (arrows ? '  ↑' : ''), 'Show or hide the learning-language line'],
        [L('Shift+' + (S.keyTarget || 'w')) + (arrows ? '  ⇧↑' : ''), 'Show or hide the translation'],
        [L(S.keyTranslation), 'Translation: shown, blurred, hidden'],
        [L(S.keySubs), 'Show or hide all Subling subtitles'],
        [L(S.keyTranscript), 'Subtitle browser'],
        [L(S.keyPlayMode), 'Next play mode'],
        [L(S.keyKnownLine), 'Every new word in the line known'],
        ['1–4', 'New · learning · known · ignored (hovered word)'],
        ['U T K I', 'The same, by letter (hovered word)'],
        ['Esc', 'Close'],
      ];
      return rows.filter((r) => r[0]);
    }

    renderKeys() {
      const el = this.sheet.querySelector('.kgrid');
      el.innerHTML = this.keyList()
        .map(([k, d]) => `<kbd>${esc(k)}</kbd><span>${esc(d)}</span>`)
        .join('');
    }

    onSheetClick(e) {
      e.stopPropagation();
      const t = e.target;
      const mode = t.closest('.mode');
      if (mode) return this.setMode(mode.dataset.mode, false);
      const sb = t.closest('[data-seg] button');
      if (sb) {
        const key = sb.parentNode.dataset.seg;
        SL.setSettings({ [key]: sb.dataset.v });
        return;
      }
      const cb = t.closest('[data-cseg] button');
      if (cb) {
        const cm = Object.assign({}, CUSTOM_DEFAULT, SL.S.customMode || {}, { [cb.parentNode.dataset.cseg]: cb.dataset.v });
        SL.setSettings({ customMode: cm });
        return;
      }
      const st = t.closest('[data-step]');
      if (st) return this.doStep(st.dataset.step, +st.dataset.d);
      const b = t.closest('[data-act]');
      if (!b) return;
      switch (b.dataset.act) {
        case 'sheet-close':
          return this.toggleSheet(false);
        case 'load':
          this.loadFor = b.dataset.for || '';
          this.fileInput.value = '';
          this.fileInput.click();
          return;
        case 'panel':
          this.toggleSheet(false);
          return this.togglePanel(true);
        case 'recap':
          return this.action('recap');
        case 'library':
          return this.openPage('library/library.html#bookmarks');
        case 'settings':
          return SL.send('openOptions', {}).catch((err) => SL.toast(String(err.message || err), 'error'));
        case 'dashboard':
          return this.openPage('home/home.html');
      }
    }

    onSheetChange(e) {
      const t = e.target;
      // A switch, slider or menu used with the pointer hands focus back to the sheet: while a form
      // control holds focus the keyboard hub stays out of the way, so D, A, S… and Esc would stop working.
      if (/^(INPUT|SELECT)$/.test(t.tagName) && t.type !== 'search' && !t.matches(':focus-visible')) {
        setTimeout(() => {
          if (this.sheetOpen && this.sheet.getRootNode().activeElement === t) {
            try {
              this.sheet.focus({ preventScroll: true });
            } catch {}
          }
        });
      }
      if (t.matches('select[data-sel]')) {
        if (t.dataset.sel === 'primary') this.userPrimary = t.value || null;
        else this.userSecondary = t.value || null;
        this.onTracks();
        return;
      }
      if (t.matches('input[data-custom]')) {
        const cm = Object.assign({}, CUSTOM_DEFAULT, SL.S.customMode || {}, { [t.dataset.custom]: t.checked });
        SL.setSettings({ customMode: cm });
        return;
      }
      const key = t.dataset.set;
      if (!key) return;
      let v;
      if (t.type === 'checkbox') v = key === 'genderColors' ? (t.checked ? 'color' : 'none') : t.checked;
      else if (t.hasAttribute('data-num')) v = +t.value;
      else v = t.value;
      const patch = { [key]: v };
      if (key === 'hoverLookup' && !v && SL.S.lookupTrigger === 'hover') patch.lookupTrigger = 'click';
      SL.setSettings(patch);
    }

    onSheetInput(e) {
      const t = e.target;
      if (t.type !== 'range' || !t.dataset.set) return;
      // Live preview while dragging; the setting is written on change.
      this.stage.style.setProperty('--shade', String(+t.value));
      const sv = this.sheet.querySelector(`[data-sv=${t.dataset.set}]`);
      if (sv) sv.textContent = Math.round(+t.value * 100) + '%';
    }

    openPage(path) {
      SL.send('openPage', { path }).catch(() => SL.send('openOptions', { hash: path.split('#')[1] || '' }).catch((e) => SL.toast(String(e.message || e), 'error')));
    }

    setMode(id, announce) {
      if (!MODE_IDS.includes(id)) id = 'default';
      const patch = { playMode: id };
      if (id !== 'default' && SL.S.autoPause) patch.autoPause = false;
      SL.setSettings(patch);
      this.releaseHold();
      if (announce) {
        const m = MODES.find((x) => x[0] === id);
        SL.toast(`${m[1]} — ${m[2]}`);
      }
    }

    /** V (or the bar's button): the next play mode, named on the picture for a moment. */
    cycleMode() {
      const i = MODE_IDS.indexOf(SL.S.playMode || 'default');
      const id = MODE_IDS[(i + 1) % MODE_IDS.length];
      this.setMode(id, false);
      this.showModeChip(id);
    }

    bind() {
      const on = (target, type, fn, opts) => {
        target.addEventListener(type, fn, opts);
        this.disposers.push(() => target.removeEventListener(type, fn, opts));
      };
      const v = this.video;
      on(v, 'seeked', () => {
        if (this.keepAP != null) {
          this.lastAutoPause = this.keepAP;
          this.keepAP = null;
        } else this.lastAutoPause = -1;
        this.lastBefore = -1;
        this.apPrev = null;
        if (this.hold && !this.holdSeek) this.releaseHold();
        this.holdSeek = false;
        this.render(true);
      });
      on(v, 'play', () => {
        this.releaseHold();
        // Watched again, or the next video in the same player: the recap of the last one goes.
        this.recapHide();
        this.updateChrome();
      });
      on(v, 'pause', () => {
        this.updateChrome();
        this.onPaused();
      });
      on(v, 'ratechange', () => this.sheetOpen && this.syncSheet());
      // A new source in this element (the next episode, an ad, another video in place).
      on(v, 'emptied', () => this.leaveVideo());

      // Activity for the home base: seconds actually played and lines shown, sent every 15 s.
      this.actWatch = 0;
      this.actLines = 0;
      this.actSeen = new WeakSet();
      this.actT = null;
      this.actKey = this.videoKey();
      this.goalLoad();
      this.sessReset();
      this.sessTap = (kind, d) => this.sessNote(kind, d);
      SL.sessionTap = this.sessTap;
      on(v, 'playing', () => {
        this.actKey = this.videoKey();
        this.tapeOn();
      });
      // An audio context starts once the page was clicked: the tape asks again then.
      on(document, 'pointerdown', () => this.tape && this.tape.wake(), true);
      on(document, 'keydown', () => this.tape && this.tape.wake(), true);
      on(v, 'timeupdate', () => this.actTime());
      on(v, 'seeking', () => (this.actT = null));
      on(v, 'pause', () => this.actFlush(true));
      on(v, 'ended', () => {
        this.actFlush(true);
        this.recapMaybe();
      });
      on(window, 'pagehide', () => this.actFlush(true));
      const actTimer = setInterval(() => !v.paused && this.actFlush(false), 15000);
      this.disposers.push(() => clearInterval(actTimer));
      const airTimer = setInterval(() => this.airTick(), 1000);
      this.disposers.push(() => clearInterval(airTimer));
      on(window, 'pagehide', () => this.scribe && this.scribe.save());

      // Subtitle words
      on(this.pEl, 'click', (e) => this.onWordClick(e));
      on(this.pEl, 'mouseover', (e) => this.onWordHover(e));
      on(this.subsEl, 'mouseenter', () => this.onSubsEnter());
      on(this.subsEl, 'mouseleave', () => this.onSubsLeave());
      on(this.subsEl, 'mousedown', (e) => e.stopPropagation());
      on(this.subsEl, 'dblclick', (e) => e.stopPropagation());
      // Drag the line anywhere on the picture (the grip, or the line itself once the pointer moves).
      on(this.subsEl, 'pointerdown', (e) => this.onSubsDrag(e));
      on(this.subsEl, 'dblclick', (e) => e.target.closest && e.target.closest('.sl-grip') && this.setLinePos());
      // The click that ends a drag is not a word click.
      on(this.subsEl, 'click', (e) => {
        if (this._dragEnd != null && performance.now() - this._dragEnd < 350) {
          e.stopPropagation();
          e.preventDefault();
        }
      }, true);
      on(this.bmBtn, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.toggleBookmark();
      });
      // A click must not leave focus on a button (Space would press it again).
      const noFocus = (e) => e.button === 0 && e.target.closest && e.target.closest('button') && e.preventDefault();
      on(this.bmBtn, 'mousedown', noFocus);
      on(this.loopBtn, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.toggleLoop();
      });
      on(this.loopBtn, 'mousedown', noFocus);
      const dt = this.stage.querySelector('.sl-dt');
      on(dt, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.toggleDictation();
      });
      on(dt, 'mousedown', noFocus);
      const sh = this.stage.querySelector('.sl-sh');
      on(sh, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.toggleShadow();
      });
      on(sh, 'mousedown', noFocus);
      on(this.rpBtn, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        if (this.again && !this.again.loop) this.stopAgain();
        else this.jump(0);
      });
      on(this.rpBtn, 'mousedown', noFocus);
      const fx = this.stage.querySelector('.sl-fx');
      on(fx, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.fixLine();
      });
      on(fx, 'mousedown', noFocus);
      this.showLoop();
      on(this.corner, 'mousedown', (e) => {
        e.stopPropagation();
        noFocus(e);
      });
      on(this.corner, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.toggleSheet();
      });
      on(this.corner, 'dblclick', (e) => e.stopPropagation());
      on(this.note, 'mousedown', (e) => {
        e.stopPropagation();
        noFocus(e);
      });
      on(this.note, 'dblclick', (e) => e.stopPropagation());
      on(this.note, 'click', (e) => {
        const b = e.target.closest && e.target.closest('button');
        if (!b) return;
        e.preventDefault();
        e.stopPropagation();
        this.note.hidden = true;
        if (b.dataset.act === 'note-tr' && this.noteTr) this.noteTr();
      });

      on(this.dictEl, 'mousedown', (e) => e.stopPropagation());
      on(this.dictEl, 'click', (e) => this.onDict(e));
      on(this.dictEl, 'keydown', (e) => this.onDictKey(e));
      on(this.recapEl, 'mousedown', (e) => e.stopPropagation());
      on(this.recapEl, 'dblclick', (e) => e.stopPropagation());
      on(this.recapEl, 'click', (e) => this.onRecap(e));
      on(this.recapEl, 'keydown', (e) => {
        if (e.key === 'Escape') {
          e.stopPropagation();
          this.recapHide();
        }
      });

      // Panel + sheet (the optional toolbar binds its own events in syncBar)
      this.syncBar();
      on(this.panel, 'click', (e) => this.onPanel(e));
      on(this.panel, 'mousedown', (e) => e.stopPropagation());
      on(this.panel, 'change', (e) => this.onPanelChange(e));
      on(this.panel, 'wheel', (e) => e.stopPropagation(), { passive: true });
      on(this.panel.querySelector('.pgrip'), 'pointerdown', (e) => this.onGrip(e));
      on(this.pback, 'mousedown', (e) => e.stopPropagation());
      on(this.pback, 'click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        this.togglePanel(false);
      });
      // The docked browser keeps its room through window resizes and fullscreen changes.
      const redock = () => this.panelOpen && this.dock();
      on(window, 'resize', (e) => e.isTrusted && redock());
      on(document, 'fullscreenchange', () => setTimeout(redock));
      on(document, 'webkitfullscreenchange', () => setTimeout(redock));
      on(this.searchInput, 'input', () => {
        this.rowsAt = null;
        this.renderPanel();
      });
      on(this.fileInput, 'change', () => this.loadFiles(this.fileInput.files));
      on(this.plist, 'scroll', () => this.onRowsScroll(), { passive: true });
      on(this.sheet, 'click', (e) => this.onSheetClick(e));
      on(this.sheet, 'change', (e) => this.onSheetChange(e));
      on(this.sheet, 'input', (e) => this.onSheetInput(e));
      on(this.sheet, 'mousedown', (e) => {
        e.stopPropagation();
        noFocus(e); // a clicked mode card or stepper must not keep focus (Space would press it again)
      });
      on(this.sheet, 'wheel', (e) => e.stopPropagation(), { passive: true });
      on(this.sheet, 'dblclick', (e) => e.stopPropagation());
      // Esc with a control inside the sheet focused (the hub leaves form fields alone): close it.
      on(this.sheet, 'keydown', (e) => {
        if (e.key !== 'Escape' || e.ctrlKey || e.metaKey || e.altKey || !this.sheetOpen) return;
        e.preventDefault();
        e.stopPropagation();
        this.toggleSheet(false);
      });

      // Pointer over the video wakes the bar (and the corner button): main.js listens on window
      // from page load, before the site's own scripts, and calls onMouseMove. A player that stops
      // mouse events in its own listeners (some streaming sites do) can't hide them from us there.

      // Drag and drop subtitle files onto the video.
      on(document, 'dragover', (e) => this.onDragOver(e), true);
      on(document, 'dragleave', (e) => {
        if (!e.relatedTarget) this.drop.hidden = true;
      }, true);
      on(document, 'drop', (e) => this.onDrop(e), true);

      // Keyboard: through the shared hub in core.js (runs before the site's own shortcuts).
      this.disposers.push(SL.keys.add((e) => this.onKey(e), 50));
      this.disposers.push(SL.keys.add((e) => this.onEscKey(e), 80));
      // Arrow keys move through an open bar menu (before ↓ = replay and the like); in the play
      // modes' radio group, every arrow (and Home, End) picks a mode, as radio buttons do.
      this.disposers.push(
        SL.keys.add((e) => {
          if (!this.pop || e.ctrlKey || e.metaKey || e.altKey) return false;
          const a = this.bar && this.bar.getRootNode().activeElement;
          if (!a || !a.closest || !a.closest('.tpop')) return false;
          if (a.dataset && a.dataset.pmode && /^(Arrow(Up|Down|Left|Right)|Home|End)$/.test(e.key)) return this.stepMode(a, e.key);
          if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return false;
          return this.movePop(e.key === 'ArrowDown' ? 1 : -1);
        }, 90)
      );

      this.disposers.push(SL.Tracks.on(() => this.onTracks()));
      this.disposers.push(SL.Words.on(() => this.onWords()));
      let prevMode = SL.S.renderMode;
      let prevDelay = SL.S.subtitleDelay;
      let prevStrip = !!SL.S.stripBrackets;
      let prevPlay = SL.S.playMode;
      const ws = () => {
        const S = SL.S;
        if (S.subtitleDelay !== prevDelay) {
          prevDelay = S.subtitleDelay;
          this.bmMemo = new WeakMap();
        }
        if (!!S.stripBrackets !== prevStrip) {
          prevStrip = !!S.stripBrackets;
          this.tokCache = new WeakMap();
          this.computeStats();
        }
        if (S.playMode !== prevPlay) {
          prevPlay = S.playMode;
          this.releaseHold(); // changes from the settings, the sheet or sync: no label on the picture
        }
        if (S.skipSilence === 'off' || !S.skipSilence) this.endSkip();
        this.syncBar();
        if (this.pop === 'pm') this.renderPop();
        this.applyStyle();
        this.lastKey = '';
        this.render(true);
        this.updateBar();
        if (S.renderMode !== prevMode) {
          // Light mode switched off: start the whole-track translation that light mode skips.
          prevMode = S.renderMode;
          if (S.renderMode !== 'light' && this.secondaryId === 'machine') {
            this._prefetching = null;
            this.prefetchMachine();
          }
        }
        if (this.panelOpen) this.renderPanel();
        this.syncSheet(true);
        if (this.tape || !this.video.paused) this.tapeOn();
      };
      this.disposers.push(SL.watchSettings(ws));
    }

    /** The sound and pictures of what just played, for cards (tape.js), when settings allow. */
    tapeOn() {
      const S = SL.S;
      const want = S.cardsNoRewind !== false && (S.ankiAudio || S.ankiScreenshot) && !!SL.LineTape;
      if (!want) {
        if (this.tape) this.tape.stop();
        this.tape = null;
        return;
      }
      if (!this.tape) this.tape = new SL.LineTape(this.video);
      if (S.ankiAudio) this.tape.start();
    }

    /** A picture of each line as it plays, past its middle (for a card made after it). */
    tapeSnap() {
      const t = this.tape;
      const v = this.video;
      if (!t || !SL.S.ankiScreenshot || v.paused || v.seeking || this.recording || !this.curIdx.length) return;
      const p = this.primary();
      if (!p || this.onAir()) return; // (live: its lines show after they were said; airTick takes the pictures)
      const now = this.time();
      for (const i of this.curIdx) {
        const c = p.cues[i];
        if (c && c.end !== Infinity && now >= (c.start + c.end) / 2) t.snap(c, SL.S.ankiImageWidth || 640);
      }
    }

    destroy() {
      if (this.tape) this.tape.stop();
      this.tape = null;
      this.stopAgain();
      if (this.scribe) this.scribe.save();
      this.actFlush(true);
      this.stopDictation();
      this.stopShadow();
      if (SL.sessionTap && this.sessTap === SL.sessionTap) SL.sessionTap = null;
      this.destroyed = true;
      cancelAnimationFrame(this.raf);
      clearTimeout(this.unpauseTimer);
      clearTimeout(this.loopTimer);
      this.endSkip();
      this.endSlow();
      this.disposers.forEach((d) => d());
      this.barOff.forEach((d) => d());
      setDock(0, null, this);
      this.stage.remove();
      this.pback.remove();
      this.panel.remove();
      this.sheet.remove();
      SL.Card.close();
      setHideStyle(null);
    }

    // ---------------------------------------------------------------- activity (home base)
    /** Media seconds played since the last timeupdate; seeks and jumps are not watching. */
    actTime() {
      const v = this.video;
      const t = v.currentTime;
      if (this.actT != null && !v.paused && !v.seeking && v.duration >= 60) {
        const d = t - this.actT;
        if (d > 0 && d <= 1.5 * Math.max(1, v.playbackRate || 1)) {
          this.actWatch += d;
          this.actPlayed = true;
        }
      }
      this.actT = t;
      // Some players move on before 'ended' (Netflix's next episode): the last seconds count as the end.
      const d = v.duration;
      if (!v.paused && isFinite(d) && d >= 60 && d - t < 1.5) this.recapMaybe();
    }

    /** Lines shown for the first time in this session. */
    actCount(p, idx) {
      if (!this.actSeen || !idx.length) return;
      for (const i of idx) {
        const c = p.cues[i];
        if (c && !c.draft && !this.actSeen.has(c)) {
          this.actSeen.add(c);
          this.actLines++;
          // Every word you meet, counted per language (the words page's "to learn next").
          if (!SL.sameLang(p.lang, SL.S.nativeLang)) {
            if (this.seenBuf && this.seenBuf.lang !== SL.normLang(p.lang)) this.seenFlush(); // it empties seenBuf
            this.seenBuf = this.seenBuf || { lang: SL.normLang(p.lang), map: new Map() };
            const line = this.cueText(c).replace(/\s*\n\s*/g, ' ').trim().slice(0, 200);
            for (const tk of this.tokens(c, p.lang)) {
              if (!tk.w || !tk.k || tk.k.length > 60) continue;
              const e = this.seenBuf.map.get(tk.k);
              if (e) {
                e[2]++;
                if (tk.t === tk.t.toLocaleLowerCase()) e[1] = tk.t;
              } else this.seenBuf.map.set(tk.k, [tk.k, tk.t, 1, line]);
            }
          }
        }
      }
    }

    /** No activity from private windows, when Subling is off here, or from short clips (ads). */
    // ---------------------------------------------------------------- daily goal
    // Minutes watched today (every language) against settings.goalMinutes; said once a day.
    goalLoad() {
      this.goalDay = SL.dayKey ? SL.dayKey() : new Date().toDateString();
      this.goalSec = null;
      SL.send('activity.get', { days: 1 })
        .then((a) => {
          if (this.destroyed) return;
          this.goalSec = (this.goalSec || 0) + ((a && a.today && +a.today.watch) || 0);
        })
        .catch(() => {});
    }

    goalAdd(sec) {
      const day = SL.dayKey ? SL.dayKey() : new Date().toDateString();
      if (day !== this.goalDay) {
        // Past midnight: today starts from zero.
        this.goalDay = day;
        this.goalSec = 0;
      }
      if (this.goalSec == null) return; // today's total not read yet: counted once it is
      const goal = Math.round(+SL.S.goalMinutes || 0) * 60;
      const before = this.goalSec;
      this.goalSec += sec;
      if (!goal || before >= goal || this.goalSec < goal) return;
      const st = SL.api.storage.local;
      st.get('goalDone')
        .then((r) => {
          if (r.goalDone === day) return;
          st.set({ goalDone: day }).catch(() => {});
          const m = Math.round(goal / 60);
          SL.toast(`Daily goal reached: ${m >= 60 && m % 60 === 0 ? m / 60 + (m === 60 ? ' hour' : ' hours') : m + ' minutes'} today`, 'ok');
        })
        .catch(() => {});
    }

    // ---------------------------------------------------------------- this video's recap
    // What happened while this video played: minutes, words looked up, words marked, cards made.
    // Shown once when it ends (settings.videoRecap), with the looked-up words to practise.
    sessReset() {
      this.sess = { key: this.videoKey(), watch: 0, looked: new Map(), known: new Set(), learning: new Set(), cards: 0, typed: { n: 0, right: 0, total: 0 }, shadowed: 0, missed: new Map(), shown: false };
    }
    sessCur() {
      if (!this.sess || this.sess.key !== this.videoKey()) this.sessReset();
      return this.sess;
    }
    sessAdd(sec) {
      this.sessCur().watch += sec;
    }
    sessNote(kind, d) {
      if (this.destroyed) return;
      this.markUsed(); // a lookup, a card, words marked, dictation or shadowing
      const s = this.sessCur();
      const lang = SL.normLang(this.lang());
      if (kind === 'card') s.cards++;
      if (kind === 'shadow') s.shadowed++;
      if (kind === 'dictation' && d) {
        s.typed.n++;
        s.typed.right += +d.right || 0;
        s.typed.total += +d.total || 0;
        // Words missed by ear join the words to practise.
        for (const w of d.missed || []) {
          const k = SL.normWord(w, lang);
          if (k && !s.looked.has(k) && !s.missed.has(k) && s.missed.size < 60) s.missed.set(k, { word: String(w), sentence: String(d.sentence || '').slice(0, 400) });
        }
        return;
      }
      if (!d || (d.lang && SL.normLang(d.lang) !== lang)) return;
      if (kind === 'lookup' && d.word) {
        const k = SL.normWord(d.word, lang);
        if (k && !s.looked.has(k) && s.looked.size < 60) s.looked.set(k, { word: String(d.word), sentence: String(d.sentence || '').slice(0, 400) });
      }
      if (kind === 'mark')
        for (const k of d.words || []) {
          s.known.delete(k);
          s.learning.delete(k);
          if (d.status === 2) s.known.add(k);
          else if (d.status === 1) s.learning.add(k);
        }
    }
    recapMaybe() {
      const s = this.sess;
      if (!s || s.shown || this.destroyed || SL.S.videoRecap === false || !this.recapEl) return;
      if (s.key !== this.videoKey() || !this.actAllowed()) return;
      const sec = s.watch + (this.actWatch || 0);
      const did = s.looked.size + s.known.size + s.learning.size + s.cards + s.typed.n + s.shadowed;
      if (sec < 60 || (sec < 180 && !did)) return;
      s.shown = true;
      this.recapShow(s, sec);
    }
    /** Asked for (subtitles menu, video settings): the recap so far. */
    recapNow() {
      const s = this.sessCur();
      this.recapShow(s, s.watch + (this.actWatch || 0));
    }
    /** The words of these subtitles said most often and not known yet. */
    recapTop(p, n) {
      if (!p || !p.cues.length || SL.sameLang(p.lang, SL.S.nativeLang)) return { list: [], nNew: 0 };
      const vw = this.videoWords(p);
      const list = vw.list
        .filter((e) => (e.s === 0 || e.s === 1) && e.n > 1 && !/^\p{N}+$/u.test(e.k))
        .sort((a, b) => b.n - a.n)
        .slice(0, n);
      return { list, nNew: vw.nNew };
    }
    recapShow(s, sec) {
      const min = Math.max(1, Math.round(sec / 60));
      const lang = SL.normLang(this.lang());
      const stat = (n, l) => `<div class="rn"><b>${n}</b><span>${l}</span></div>`;
      const words = [...s.looked.entries(), ...[...s.missed.entries()].filter(([k]) => !s.looked.has(k))];
      const cls = (k) => ['st-new', 'st-learning', 'st-known', 'st-ignored'][SL.Words.status(k) || 0];
      // Subtitles made from the sound (a stream, mostly): what was said most, and all of it to read.
      const p = this.primary();
      const made = !!(p && p.made);
      const top = made ? this.recapTop(p, 12) : { list: [], nNew: 0 };
      const nLooked = words.length;
      for (const e of top.list) if (!s.looked.has(e.k) && !s.missed.has(e.k)) words.push([e.k, { word: e.t, sentence: this.cueText(p.cues[e.c]).replace(/\s*\n\s*/g, ' ').trim().slice(0, 400), n: e.n }]);
      const chip = ([k, x], i) => `<button class="rwd ${cls(k)}" data-r="word" data-i="${i}">${esc(x.word)}${x.n ? `<i>${x.n}×</i>` : ''}</button>`;
      this.recapEl.innerHTML = `
        <div class="rh"><strong>${this.onAir() ? 'This stream' : 'This video'}</strong><button class="ib" data-r="close" aria-label="Close">${SL.icon('close', 15)}</button></div>
        <div class="rs">
          ${stat(min, min === 1 ? 'minute' : 'minutes')}
          ${made ? stat(top.nNew, top.nNew === 1 ? 'new word' : 'new words') : ''}
          ${stat(s.looked.size, 'looked up')}
          ${made ? '' : stat(s.known.size, 'now known')}
          ${s.learning.size && !made ? stat(s.learning.size, 'learning') : stat(s.cards, s.cards === 1 ? 'card' : 'cards')}
        </div>
        ${made && nLooked ? '<h5>You looked up</h5>' : ''}
        ${
          nLooked
            ? `<div class="rw" lang="${esc(lang)}">${words.slice(0, Math.min(30, nLooked)).map(chip).join('')}</div>`
            : words.length
              ? ''
              : `<p class="rp">Click a word on the subtitles to look it up; the words you look up, and the ones you miss in dictation, show here at the end.</p>`
        }
        ${words.length > nLooked ? `<h5>Said most, and not known yet</h5><div class="rw" lang="${esc(lang)}">${words.map((w, i) => (i < nLooked ? '' : chip(w, i))).join('')}</div>` : ''}
        ${s.typed.n ? `<p class="rk rt">Dictation: ${s.typed.n} ${s.typed.n === 1 ? 'line' : 'lines'}, <b>${s.typed.right}</b> of ${s.typed.total} words right</p>` : ''}
        ${s.shadowed ? `<p class="rk rt rsh">Shadowing: you said <b>${s.shadowed}</b> ${s.shadowed === 1 ? 'line' : 'lines'} after the video</p>` : ''}
        <p class="rk" hidden></p>
        <div class="ra">
          ${words.length ? `<button class="rb pri" data-r="practise">Practise ${words.length === 1 ? 'this word' : `these ${Math.min(words.length, 15)} words`}</button>` : ''}
          ${made && p.cues.length ? `<button class="rb" data-r="text">Transcript</button>` : ''}
          <button class="rb" data-r="home">Your progress</button>
        </div>`;
      this.recapWords = words.map(([, x]) => x);
      this.recapEl.hidden = false;
      // The language's whole count, with what this video added.
      Promise.resolve(SL.Words.knownIn ? SL.Words.knownIn(lang) : null)
        .then((n) => {
          const el = this.recapEl.querySelector('.rk:not(.rt)');
          if (!el || n == null || this.recapEl.hidden) return;
          const name = SL.langName(lang) || lang;
          el.innerHTML = `<b>${Number(n).toLocaleString()}</b> ${esc(name)} ${n === 1 ? 'word' : 'words'} known${s.known.size ? ` <span class="up">+${s.known.size} in this video</span>` : ''}`;
          el.hidden = false;
        })
        .catch(() => {});
      const first = this.recapEl.querySelector('.rb');
      try {
        first && first.focus({ preventScroll: true });
      } catch {}
    }
    recapHide() {
      if (this.recapEl) this.recapEl.hidden = true;
    }
    onRecap(e) {
      e.stopPropagation();
      const b = e.target.closest && e.target.closest('button[data-r]');
      if (!b) return;
      e.preventDefault();
      const r = b.dataset.r;
      if (r === 'close') return this.recapHide();
      if (r === 'text') {
        this.recapHide();
        return this.openTranscript();
      }
      if (r === 'home') {
        this.recapHide();
        return this.openPage('home/home.html');
      }
      if (r === 'word') {
        const x = (this.recapWords || [])[+b.dataset.i];
        if (x) SL.Card.open({ word: x.word, sentence: x.sentence, lang: SL.normLang(this.lang()), native: SL.S.nativeLang, title: this.title(), url: location.href, rect: b.getBoundingClientRect() });
        return;
      }
      if (r === 'practise') {
        const words = (this.recapWords || []).slice(0, 15);
        SL.api.storage.local
          .set({ practiceSet: { lang: SL.normLang(this.lang()), title: this.title(), words, at: Date.now() } })
          .then(() => this.openPage('home/home.html#practice'))
          .catch(() => {});
        this.recapHide();
      }
    }

    seenFlush() {
      const b = this.seenBuf;
      this.seenBuf = null;
      if (!b || !b.map.size || !this.actAllowed()) return;
      SL.send('seen.add', { lang: b.lang, words: [...b.map.values()] }).catch(() => {});
    }

    actAllowed() {
      const S = SL.S;
      try {
        if (SL.api.extension && SL.api.extension.inIncognitoContext) return false;
      } catch {}
      if (!S.enabled || (S.disabledSites || []).includes(location.hostname)) return false;
      const d = this.video.duration;
      return (isFinite(d) && d >= 60) || this.onAir();
    }

    actFlush(final) {
      if (this.destroyed || this.actWatch == null) return;
      const whole = Math.floor(this.actWatch);
      const watch = Math.min(20, whole);
      const lines = this.actLines;
      this.actWatch -= whole; // the fraction carries over; anything past the cap is dropped
      this.actLines = 0;
      const played = this.actPlayed;
      if (final) this.actPlayed = false;
      if (!this.actAllowed()) return;
      const lang = SL.normLang(SL.S.targetLang);
      if (watch > 0 || lines > 0) SL.send('activity.add', { lang, watch, lines }).catch(() => {});
      this.seenFlush();
      if (watch > 0) this.goalAdd(watch);
      if (whole > 0) this.sessAdd(whole); // this video's own minutes: real playback, without the per-send cap
      if (!(watch > 0 || (final && played))) return;
      // Play modes pause at every line: one entry update per few seconds is plenty.
      if (!watch && Date.now() - (this.actLast || 0) < 5000) return;
      this.sendRecent();
    }

    /** Continue watching lists a video once Subling was used on it (owner 2026-12-08: not every
     *  video watched): a word looked up or marked, a card, a bookmark, dictation or shadowing. */
    markUsed() {
      const key = this.videoKey();
      if (this.destroyed || this.usedKey === key || !this.actAllowed()) return;
      this.usedKey = key;
      this.sendRecent();
    }

    /** What to call this video: { title, site, thumb? }. */
    about() {
      let title = (document.title || '').replace(/^\(\d+\+?\)\s*/, '');
      const named = this.site && this.site.name && this.site.id !== 'generic';
      if (named) title = title.replace(new RegExp('\\s*[-|–·]\\s*' + this.site.name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\s*$'), '');
      const out = { title: title.trim() || location.hostname, site: named ? this.site.name : location.hostname.replace(/^www\./, '') };
      const key = this.videoKey();
      if (/^yt:[\w-]+$/.test(key)) out.thumb = `https://i.ytimg.com/vi/${key.slice(3)}/mqdefault.jpg`;
      return out;
    }

    /** A small picture of the moment on screen, or '' (a protected video, or one from another site). */
    shot(w = 208) {
      const v = this.video;
      if (!v || v.mediaKeys || v.readyState < 2 || !v.videoWidth) return '';
      try {
        const c = document.createElement('canvas');
        c.width = w;
        c.height = Math.round((w * 9) / 16);
        const k = Math.max(c.width / v.videoWidth, c.height / v.videoHeight);
        c.getContext('2d').drawImage(v, (c.width - v.videoWidth * k) / 2, (c.height - v.videoHeight * k) / 2, v.videoWidth * k, v.videoHeight * k);
        return c.toDataURL('image/jpeg', 0.75);
      } catch {
        return '';
      }
    }

    /** This video's Continue watching entry: where you are in it. The background keeps it only for a
     *  video Subling was used on (now or before). */
    sendRecent() {
      const v = this.video;
      const key = this.videoKey();
      if (!isFinite(v.duration)) return; // a live stream has no place to continue from
      if (key !== this.actKey) return; // the page moved on to another video (YouTube navigates in place)
      const lang = SL.normLang(SL.S.targetLang);
      this.actLast = Date.now();
      let url = location.href;
      try {
        const u = new URL(url);
        u.searchParams.delete('t');
        u.hash = u.hash.replace(/(^#|&)t=[^&]*/, '$1').replace(/^#&?$/, '');
        url = u.href;
      } catch {}
      const entry = {
        url,
        ...this.about(),
        lang,
        time: Math.floor(v.currentTime || 0),
        duration: Math.round(v.duration),
        used: this.usedKey === key,
      };
      // How much of it you know, for choosing what to watch next (the home page shows it).
      const p = this.primary();
      if (this.stats && p && !p.live && SL.sameLang(p.lang, lang)) entry.known = this.stats.pct;
      SL.send('recent.update', { entry }).catch(() => {});
    }

    // ---------------------------------------------------------------- tracks
    primary() {
      return this.primaryId ? SL.Tracks.get(this.primaryId) : null;
    }
    secondary() {
      return this.secondaryId && this.secondaryId !== 'machine' && this.secondaryId !== 'off' ? SL.Tracks.get(this.secondaryId) : null;
    }
    lang() {
      const p = this.primary();
      return (p && p.lang) || SL.S.targetLang;
    }

    /** A cue's text as shown: without [sounds] and speaker labels when that setting is on. */
    cueText(cue) {
      if (!cue) return '';
      if (!SL.S.stripBrackets) return cue.text;
      if (cue._sbSrc !== cue.text) {
        cue._sbSrc = cue.text;
        cue._sb = SL.parse.stripBrackets(cue.text);
      }
      return cue._sb;
    }

    onTracks() {
      const S = SL.S;
      const T = SL.Tracks;
      const list = T.list();
      // Another video in the same element (YouTube navigates in place): the old one's line goes.
      const vkey = this.videoKey();
      if (this.tracksKey != null && vkey !== this.tracksKey) this.leaveVideo();
      this.tracksKey = vkey;
      if (SL.Replay.page) SL.Replay.page(vkey);
      let p = this.userPrimary && T.get(this.userPrimary);
      if (!p) p = T.best(S.targetLang);
      if (!p) {
        // Nothing in the target language: use the best non-native track, or anything at all.
        const others = list.filter((t) => !SL.sameLang(t.lang, S.nativeLang) && !t.forced);
        p = others.sort((a, b) => b.cues.length - a.cues.length)[0] || null;
      }
      const prevPrimary = this.primaryId;
      this.primaryId = p ? p.id : null;

      let sec = null;
      if (this.userSecondary) sec = this.userSecondary;
      else if (S.translationSource === 'machine') sec = 'machine';
      else {
        const nat = p && !SL.sameLang(p.lang, S.nativeLang) ? T.best(S.nativeLang, p && p.id) : null;
        if (nat) sec = nat.id;
        else if (S.translationSource !== 'track' && p && !SL.sameLang(p.lang, S.nativeLang)) sec = 'machine';
        else sec = 'off';
      }
      this.secondaryId = sec;

      if (p) SL.Words.use(p.lang);
      if (prevPrimary !== this.primaryId) {
        this.machine.clear();
        this.said = new WeakMap();
        this.drafts = [];
        this.machineBatched.clear();
        this.translit.clear();
        this.lastKey = '';
        this.releaseHold();
      }
      // (the words of subtitles that are still being made are kept: cutting hours of lines again for
      // every new one would take longer each time)
      if (!this.tokCache || prevPrimary !== this.primaryId || !(p && p.made)) this.tokCache = new WeakMap();
      this.computeStats();
      this.applyStyle();
      this.updateBar();
      this.render(true);
      if (this.panelOpen) this.renderPanel();
      this.syncSheet(true);
      if (this.secondaryId === 'machine') this.prefetchMachine();
      this.updateHint();
      this.bmMemo = new WeakMap();
      const key = this.videoKey();
      if (key !== this.bmKey) this.loadBookmarks();
      else this.updateBookmarkUi();
      if (p && key !== this.jumpAsked) this.takeJump(key);
    }

    /**
     * The video changed under the player (another page in place, a new source): a loop, dictation,
     * shadowing, a slower replay or a play mode's stop belong to the line of the old one, and would
     * otherwise seek, pause or play the new one.
     */
    leaveVideo() {
      this.stopLoop();
      this.stopAgain();
      this.stopDictation();
      this.stopShadow();
      this.endSlow();
      this.endSkip();
      this.releaseHold();
      this.lastAutoPause = -1;
      this.lastBefore = -1;
      this.apPrev = null;
      this.keepAP = null;
      this.holdSeek = false;
    }

    // ---------------------------------------------------------------- bookmarks
    videoKey() {
      return SL.videoKey ? SL.videoKey(location.href) : location.origin + location.pathname;
    }

    async loadBookmarks() {
      const key = this.videoKey();
      this.bmKey = key;
      let list = [];
      try {
        list = (await SL.send('bookmarks.list', { key })) || [];
      } catch {
        list = [];
      }
      if (this.destroyed || key !== this.videoKey()) return;
      this.setBookmarks(list.filter((b) => b && !b.deleted && (!b.key || b.key === key)));
    }

    setBookmarks(list) {
      this.bookmarks = list;
      this.bmMemo = new WeakMap();
      this.updateBookmarkUi();
      if (this.panelOpen) this.renderPanel();
      this.updateBmCount();
      if (this.pop === 'bm') this.renderPop();
    }

    /** The bookmark on this line, if any (matched by video time, the text breaks near ties). */
    bmFor(cue) {
      if (!cue || !this.bookmarks.length) return null;
      let m = this.bmMemo.get(cue);
      if (m !== undefined) return m;
      const p = this.primary();
      const at = cue.start + (p && p.live ? 0 : SL.S.subtitleDelay || 0);
      const text = cue.text.replace(/\n/g, ' ');
      const shown = this.cueText(cue).replace(/\n/g, ' ');
      m = null;
      for (const b of this.bookmarks) {
        const dt = Math.abs((+b.time || 0) - at);
        if (dt < 0.15 || (dt < 0.75 && (b.text === text || b.text === shown))) {
          m = b;
          break;
        }
      }
      this.bmMemo.set(cue, m);
      return m;
    }

    curCue() {
      const p = this.primary();
      if (!p || !p.cues.length) return null;
      const i = this.curIdx.length ? this.curIdx[0] : bsearch(p.cues, this.time());
      const c = p.cues[i];
      // Still being written: the finished line before it.
      return (c && c.draft && p.cues[i - 1]) || c || null;
    }

    /** Bookmarks reopen a web address; a video file on the device has none. */
    canBookmark() {
      return /^https?:\/\//i.test(this.pageUrl() || '');
    }

    updateBookmarkUi() {
      if (!this.bmBtn) return;
      const can = this.canBookmark();
      if (can !== this._bmCan) {
        this._bmCan = can;
        this.stage.classList.toggle('no-bm', !can);
      }
      const p = this.primary();
      const cue = this.curIdx.length && p ? p.cues[this.curIdx[0]] : null;
      const on = !!(cue && this.bmFor(cue));
      const k = SL.keyLabel(SL.S.keyBookmark);
      const tip = (on ? 'Remove bookmark' : 'Bookmark this line') + (k ? ` (${k})` : '');
      if (this._bmOn !== on) {
        this._bmOn = on;
        this.bmBtn.querySelector('.c').innerHTML = SL.icon(on ? 'bookmarkOn' : 'bookmark', 15);
        if (this.barBm) this.barBm.innerHTML = SL.icon(on ? 'bookmarkOn' : 'bookmark', 16);
      }
      for (const b of [this.bmBtn, this.barBm]) {
        if (!b) continue;
        b.classList.toggle('on', on);
        b.setAttribute('aria-pressed', String(on));
        if (b.title !== tip) {
          b.title = tip;
          b.setAttribute('aria-label', tip);
        }
      }
    }

    /** Clean link to the video (YouTube: watch?v=… without the playlist / time noise). */
    pageUrl() {
      try {
        const u = new URL(location.href);
        if (this.site.id === 'youtube') {
          const key = this.videoKey();
          if (/^yt:/.test(key)) return 'https://www.youtube.com/watch?v=' + key.slice(3);
        }
        return u.href;
      } catch {
        return location.href;
      }
    }

    /** Small picture for the bookmark list: ≤192 px wide JPEG of the frame on screen. */
    thumb() {
      const v = this.video;
      if (!v.videoWidth || v.readyState < 2) return '';
      try {
        const w = Math.min(192, v.videoWidth);
        const h = Math.max(1, Math.round((w * v.videoHeight) / v.videoWidth));
        const c = document.createElement('canvas');
        c.width = w;
        c.height = h;
        const ctx = c.getContext('2d');
        ctx.drawImage(v, 0, 0, w, h);
        const px = ctx.getImageData(0, 0, w, h).data; // throws on a tainted (cross-origin) canvas
        let lum = 0;
        let n = 0;
        for (let i = 0; i < px.length; i += 4 * 37) {
          lum += px[i] + px[i + 1] + px[i + 2];
          n++;
        }
        if (!n || lum / n <= 6) return ''; // protected video draws black
        return c.toDataURL('image/jpeg', 0.72);
      } catch {
        return '';
      }
    }

    /** Bookmark the line (the one on screen by default); again on a bookmarked line removes it. */
    async toggleBookmark(cue) {
      const p = this.primary();
      if (!p) return SL.toast('No subtitles to bookmark', 'error');
      const onScreen = !cue;
      cue = cue || this.curCue();
      if (!cue) return SL.toast('No line here', 'error');
      const key = this.videoKey();
      if (key !== this.bmKey) await this.loadBookmarks();
      const have = this.bmFor(cue);
      if (have && !have.id) return; // still being saved
      if (have) {
        this.setBookmarks(this.bookmarks.filter((b) => b !== have));
        try {
          await SL.send('bookmarks.remove', { id: have.id });
          SL.toast('Bookmark removed');
        } catch (e) {
          this.setBookmarks([have].concat(this.bookmarks));
          SL.toast(String(e.message || e), 'error');
        }
        return;
      }
      this.markUsed();
      const d = p.live ? 0 : SL.S.subtitleDelay || 0;
      const time = Math.max(0, cue.start + d);
      const inCue = this.time() >= cue.start - 0.3 && (cue.end === Infinity || this.time() <= cue.end + 0.3);
      const bookmark = {
        url: this.pageUrl(),
        title: this.title(),
        site: this.site.id,
        time,
        end: cue.end === Infinity ? Math.max(time, this.video.currentTime) : cue.end + d,
        text: (this.cueText(cue) || cue.text).replace(/\n/g, ' '),
        translation: this.translationFor(cue) || '',
        lang: p.lang,
        thumb: inCue ? this.thumb() : '',
      };
      const temp = Object.assign({ id: '', key, ts: Date.now() }, bookmark);
      this.setBookmarks([temp].concat(this.bookmarks));
      try {
        const saved = await SL.send('bookmarks.add', { bookmark });
        const rest = this.bookmarks.filter((b) => b !== temp && !(saved && b.id === saved.id));
        this.setBookmarks(saved ? [saved].concat(rest) : rest);
        const k = SL.keyLabel(SL.S.keyBookmark);
        SL.toast(onScreen && k ? `Bookmarked · ${k} again to remove` : 'Bookmarked', 'ok');
      } catch (e) {
        this.setBookmarks(this.bookmarks.filter((b) => b !== temp));
        SL.toast(String(e.message || e), 'error');
      }
    }

    /** A bookmark opened in a new tab: the background hands over the time to jump to. */
    takeJump(key) {
      this.jumpAsked = key;
      SL.send('jump.take', { url: location.href })
        .then((r) => {
          // No pending jump answers null: never read that as "0 s" (that seek reset the video
          // under the e2e's playback and closed the tab).
          if (!r || r.time == null) return;
          const t = Number(r.time);
          if (!isFinite(t) || t < 0 || this.destroyed || this.videoKey() !== key) return;
          this.rawSeek(t, false);
        })
        .catch(() => {});
    }

    updateHint() {
      const p = this.primary();
      const S = SL.S;
      let msg = '';
      const offer = this.checkNoTarget();
      if (offer === 'wait') {
        // Subtitles came in, none in the learning language (yet): the note decides in a moment.
      } else if (SL.makeSubs && SL.makeSubs.message()) msg = SL.makeSubs.message();
      else if (!p && SL.siteHint && this.video.clientWidth >= 480) msg = SL.siteHint(S);
      // (A small video is a preview or an ad in a corner: no hint over it.)
      this.hint.textContent = msg;
      this.hint.hidden = !msg;
      clearTimeout(this.hintTimer);
      if (msg && !(SL.Made && SL.Made.state.on)) this.hintTimer = setTimeout(() => (this.hint.hidden = true), 7000);
    }

    /**
     * Subtitles but none in the learning language: one quiet note per video, with YouTube's
     * translation offered when it can make the learning language from another track.
     * Returns 'wait' while that is (or may soon be) the case, so the general hint stays away.
     */
    checkNoTarget() {
      const S = SL.S;
      const key = this.videoKey();
      const T = SL.Tracks;
      const loaded = T.list().filter((t) => t.lang && t.cues.length && t.source !== 'dom');
      const offer = SL.subsOffer ? SL.subsOffer() : null;
      const hasTarget = !!T.best(S.targetLang) || !!(offer && offer.hasTarget);
      // A note about the previous video (YouTube changes videos in place) goes with it.
      if (!this.note.hidden && this.noteKey !== key) this.note.hidden = true;
      if (hasTarget || (!loaded.length && !(offer && offer.langs.length))) {
        clearTimeout(this.noteTimer);
        if (!this.note.hidden && this.noteKey === key) this.note.hidden = true;
        return '';
      }
      if (noteShown.has(key)) return 'wait';
      // Other sites list their tracks one by one: give the learning language a moment to arrive.
      clearTimeout(this.noteTimer);
      this.noteTimer = setTimeout(() => this.showNoTarget(key), offer && !offer.partial ? 300 : 4000);
      return 'wait';
    }

    /** One quiet offer per video without any subtitles: write them from the sound (made.js). */
    offerMade(lang) {
      const key = this.videoKey();
      if (this.destroyed || noteShown.has(key)) return;
      if (this.saysLang === key && !this.note.hidden) return; // after what it says now (sayTabLang)
      noteShown.add(key);
      if (lang) {
        // The stream is in a language that isn't studied (yet).
        const name = SL.langName(lang);
        this.sayNote(`This stream is in ${name}. Subling can write ${name} subtitles from its sound.`, `Make ${name} subtitles`, () => SL.makeSubs.start(false, lang));
      } else this.sayNote(`No subtitles found on this video. Subling can write ${SL.langName(SL.S.targetLang)} ones from the sound.`, 'Make subtitles', () => SL.makeSubs.start());
      this.madeNote = setTimeout(() => this.noteKey === key && (this.note.hidden = true), 20000);
    }

    /** This tab went over to the stream's language (main.js): said the first time, with the way back. */
    sayTabLang(lang, back) {
      const key = this.videoKey();
      const name = SL.langName(lang);
      this.saysLang = key;
      this.sayNote(`This stream is in ${name}, so Subling uses ${name} in this tab.`, `Back to ${SL.langName(SL.savedLang())}`, back);
      this.madeNote = setTimeout(() => this.noteKey === key && (this.note.hidden = true), 12000);
    }

    sayNote(text, button, run) {
      clearTimeout(this.madeNote);
      this.noteKey = this.videoKey();
      this.note.querySelector('.nt').textContent = text;
      const btn = this.note.querySelector('.nb');
      btn.hidden = !button;
      btn.textContent = button || '';
      btn.title = '';
      this.noteTr = run || null;
      this.hint.hidden = true;
      this.note.hidden = false;
    }

    /**
     * Chrome's own translator translates lines at once and never refuses, but needs a download per
     * language, which Chrome only starts from a click: pressing “Make subtitles” is one.
     */
    async getPack() {
      const T = globalThis.Translator;
      const S = SL.S;
      if (!T || this.packAsked || S.hideSecondary || S.translationSource === 'track' || SL.sameLang(S.targetLang, S.nativeLang) || (navigator.connection && navigator.connection.saveData)) return;
      this.packAsked = true;
      const lang = S.targetLang;
      const r = await SL.send('pack', { sl: lang, tl: S.nativeLang }).catch(() => null);
      if (!r || r.ready || !(navigator.userActivation && navigator.userActivation.isActive)) return;
      let said = false;
      T.create({
        sourceLanguage: r.sl,
        targetLanguage: r.tl,
        monitor: (m) =>
          m.addEventListener('downloadprogress', (e) => {
            if (said || e.loaded >= 1) return;
            said = true;
            SL.toast(`Chrome is downloading its ${SL.langName(lang)} translator (about 80 MB, once).`);
          }),
      }).then(
        (t) => {
          t.destroy();
          SL.send('pack', { sl: lang, tl: S.nativeLang, got: true }).catch(() => {});
        },
        () => {}
      );
    }

    /** Subtitles made from the sound: something changed (made.js state). */
    onMade(st) {
      if (this.destroyed) return;
      if (st.on) this.getPack();
      if (st.phase === 'waiting' || (st.phase === 'error' && st.code === 'mac')) {
        // The Subling app does the listening and isn't open: the subtitles start when it answers.
        const wait = st.phase === 'waiting';
        if (!wait || this.madeWait !== SL.Made.run) this.sayNote(wait ? 'The Subling app is closed. The subtitles start as soon as it is open.' : st.error, 'Open Subling', () => SL.makeSubs.openApp());
        this.madeWait = SL.Made.run; // closed by hand: not again for this wait
      } else if (st.on && st.phase !== this.madePhase) this.note.hidden = true;
      this.madePhase = st.phase;
      if (st.switched && this.saidSwitch !== st.switched + st.engine) {
        this.saidSwitch = st.switched + st.engine;
        SL.toast(`The Subling app closed, so ${SL.Made.ENGINE_NAME[st.engine] || 'another engine'} goes on with the subtitles.`);
      }
      if (st.phase === 'error' && st.code !== 'mac') {
        if (st.code === 'setup') this.sayNote(st.error, 'Set it up', () => SL.send('openOptions', { hash: 'made' }).catch(() => {}));
        else this.sayNote(st.error, 'Try again', () => SL.makeSubs.start());
      }
      const msg = SL.makeSubs.message();
      this.hint.textContent = msg;
      this.hint.hidden = !msg;
      clearTimeout(this.hintTimer);
      if (st.behind && !this.saidBehind) {
        this.saidBehind = true;
        SL.toast('The AI model can’t keep up on this computer, so some lines are skipped. Another engine is in Subling’s settings.');
      }
      if (this.pop === 'cc') this.renderPop();
      if (this.panelOpen && !this.primary()) this.renderPanel();
    }

    /** New lines written from the sound: the transcript and the counts follow, a little later. */
    onMadeLine(track, n) {
      if (this.destroyed || this.primary() !== track) return;
      if (!this.hint.hidden) this.onMade(SL.Made.state);
      this.render(true);
      if (!n || this.madeTimer) return;
      this.madeTimer = setTimeout(() => {
        this.madeTimer = 0;
        if (this.destroyed || this.primary() !== track) return;
        this.computeStats();
        this.updateBar();
        if (this.panelOpen) this.renderPanel();
      }, 1200);
    }

    /** A line already written got another text (the second pass, a correction). */
    onMadeRewrite(track, cue) {
      if (this.destroyed) return;
      this.tokCache && this.tokCache.delete(cue);
      this.machine.delete(cue);
      this.machineBatched.delete(cue);
      this.translit.delete(cue);
      if (this.primary() !== track) return;
      this.render(true);
      if (this.panelOpen) this.renderPanel();
    }

    /** Is this line pointed at, or one of its words looked up? Its text must not change then. */
    looksAt(cue) {
      const p = this.primary();
      if (!p || this.destroyed) return false;
      if (this.subsEl.matches(':hover') && this.curIdx.some((i) => p.cues[i] === cue)) return true;
      const card = SL.Card && SL.Card.isOpen && SL.Card.isOpen() && SL.Card.current && SL.Card.current();
      return !!(card && card.cue === cue);
    }

    /** The pencil beside a line made from the sound: a word was heard wrong. */
    fixLine() {
      const p = this.primary();
      const i = p ? this.curIdx.find((x) => p.cues[x] && !p.cues[x].draft) : null;
      const cue = i != null ? p.cues[i] : p && [...p.cues].reverse().find((c) => !c.draft);
      if (cue) SL.Fixes.ask('', cue);
    }

    showNoTarget(key) {
      if (this.destroyed || key !== this.videoKey() || noteShown.has(key)) return;
      const S = SL.S;
      const T = SL.Tracks;
      const offer = SL.subsOffer ? SL.subsOffer() : null;
      if (T.best(S.targetLang) || (offer && offer.hasTarget)) return;
      const langs = new Set(offer ? offer.langs : []);
      T.list().forEach((t) => t.lang && t.cues.length && t.source !== 'dom' && t.source !== 'youtube-tr' && t.source !== 'machine' && langs.add(SL.normLang(t.lang)));
      const names = [...langs].map((l) => SL.langName(l)).filter(Boolean);
      if (!names.length) return;
      noteShown.add(key);
      this.noteKey = key;
      const list = names.length === 1 ? names[0] : names.slice(0, -1).join(', ') + ' and ' + names[names.length - 1];
      this.note.querySelector('.nt').textContent = `No ${SL.langName(S.targetLang)} subtitles on this video. Subtitles in ${list} are available.`;
      const tr = offer && offer.translate;
      const btn = this.note.querySelector('.nb');
      btn.hidden = !tr;
      this.noteTr = tr ? tr.run : null;
      if (tr) {
        btn.textContent = `Translate ${SL.langName(tr.from)} subtitles`;
        btn.title = tr.by === 'machine' ? `A machine translation into ${SL.langName(S.targetLang)}, made line by line; it can be wrong` : `YouTube translates them into ${SL.langName(S.targetLang)}`;
      }
      this.hint.hidden = true;
      this.note.hidden = false;
    }

    tokens(cue, lang) {
      let t = this.tokCache && this.tokCache.get(cue);
      if (!t || t.of !== cue.text) {
        t = SL.tokenize(this.cueText(cue), lang);
        t.of = cue.text; // a made line may be corrected later
        this.tokCache && this.tokCache.set(cue, t);
      }
      return t;
    }

    colorable() {
      const p = this.primary();
      return !!(p && SL.S.colorWords && !SL.sameLang(p.lang, SL.S.nativeLang));
    }

    computeStats() {
      const p = this.primary();
      this.stats = null;
      if (!p || !p.cues.length || SL.sameLang(p.lang, SL.S.nativeLang)) return;
      const W = SL.Words;
      let total = 0;
      let known = 0;
      let i1 = 0;
      const newSet = new Set();
      for (const c of p.cues) {
        const toks = this.tokens(c, p.lang);
        let n = 0;
        let lrn = 0;
        const seen = new Set();
        for (const t of toks) {
          if (!t.w) continue;
          total++;
          const s = W.status(t.k);
          if (s === W.KNOWN || s === W.IGNORED) known++;
          else if (s === W.LEARNING) lrn++;
          else if (s === W.NEW) {
            newSet.add(t.k);
            if (!seen.has(t.k)) {
              seen.add(t.k);
              n++;
            }
          }
        }
        c.newCount = n;
        c.learnCount = lrn;
        if (n === 1) i1++;
      }
      this.stats = { pct: total ? Math.round((known / total) * 100) : 0, newWords: newSet.size, total, i1 };
    }

    onWords() {
      clearTimeout(this.wordsTimer);
      this.wordsTimer = setTimeout(() => {
        this.computeStats();
        this.updateBar();
        this.lastKey = '';
        this.render(true);
        if (this.panelOpen) this.renderPanel();
        this.syncSheet();
      }, 120);
    }

    // ---------------------------------------------------------------- time loop
    time() {
      return this.video.currentTime - (SL.S.subtitleDelay || 0);
    }

    loop() {
      if (this.destroyed) return;
      this.raf = requestAnimationFrame(this.loop);
      if (!this.video.isConnected) return;
      this.position();
      const now = performance.now();
      if (now - (this._lastTick || 0) < 50) return;
      this._lastTick = now;
      this.render(false);
      this.tapeSnap();
      this.loopCheck();
      this.dictCheck();
      this.shadowCheck();
      this.modeCheck();
      this.skipCheck();
      this.updateChrome();
    }

    /** The part of the picture on screen: the video's box cut to the window, so the line stays in
     *  view when the site makes the video larger than the window (or it is partly scrolled away). */
    box() {
      const r = this.video.getBoundingClientRect();
      const vw = window.innerWidth || document.documentElement.clientWidth;
      const vh = window.innerHeight || document.documentElement.clientHeight;
      const left = Math.max(r.left, 0);
      const top = Math.max(r.top, 0);
      const right = Math.min(r.right, vw);
      const bottom = Math.min(r.bottom, vh);
      if (!vw || !vh || right - left < 120 || bottom - top < 90) return r;
      return { left, top, right, bottom, width: right - left, height: bottom - top };
    }

    position() {
      const r = this.box();
      const key = [r.left, r.top, r.width, r.height].map(Math.round).join(',');
      if (key === this._rectKey) return;
      this._rectKey = key;
      const s = this.stage.style;
      s.left = r.left + 'px';
      s.top = r.top + 'px';
      s.width = r.width + 'px';
      s.height = r.height + 'px';
      this.applyStyle();
    }

    /**
     * Where the line sits, in % of the picture: its centre from the left, its foot from the bottom
     * (`mid`: its middle). From the settings, or from the page itself where it has layouts of its
     * own (SL.linePos: the Mac app's lyrics window, so moving lyrics never moves film subtitles).
     */
    linePos() {
      const L = SL.linePos;
      if (L) return { x: L.x, b: L.b, mid: !!L.mid, maxW: L.maxW || 88, scale: L.scale || 1 };
      const S = SL.S;
      return { x: S.subtitleX != null ? S.subtitleX : 50, b: S.subtitleBottom || 9, mid: false, maxW: 88, scale: 1 };
    }

    /** Saves a new place for the line (no arguments: back to the usual one). */
    setLinePos(x, b, mid) {
      if (SL.linePos) return SL.linePos.set(x, b, !!mid);
      return SL.setSettings(x == null ? { subtitleBottom: 9, subtitleX: 50 } : { subtitleX: x, subtitleBottom: b });
    }

    applyStyle() {
      const r = this.video.getBoundingClientRect();
      const L = this.linePos();
      const S = SL.S;
      // Type size follows the picture: ~4.3 % of its height, 15–54 px, then the user's scale.
      const base = Math.max(15, Math.min(54, r.height * 0.043)) * (S.subtitleScale || 1) * L.scale;
      const st = this.stage.style;
      st.setProperty('--fs', base.toFixed(1) + 'px');
      st.setProperty('--fs2', (0.72 * (S.secondaryScale || 1)).toFixed(3) + 'em');
      if (!this._dragging) {
        st.setProperty('--bottom', L.b + '%');
        st.setProperty('--x', L.x + '%');
        st.setProperty('--mid', L.mid ? '50%' : '0%');
        st.setProperty('--maxw', L.maxW + '%');
      }
      st.setProperty('--shade', String(S.subShadeOpacity != null ? S.subShadeOpacity : 0.74));
      const c = this.stage.classList;
      c.toggle('tr-blur', S.translationMode === 'blur');
      c.toggle('tr-hide', S.translationMode === 'hide');
      c.toggle('p-blur', !!S.hideSubsUntilHover);
      c.toggle('hide-t', !!S.hideTarget);
      c.toggle('hide-s', !!S.hideSecondary);
      c.toggle('no-shade', S.subShade === false);
      c.toggle('gender', S.genderColors === 'color');
      ['underline', 'text', 'background'].forEach((h) => c.toggle('hl-' + h, h === (S.highlightStyle || 'underline')));
      c.toggle('off', this.subsHidden || !S.subsEnabled);
      c.toggle('small', r.width < 520);
      c.toggle('tiny', r.width < 380);
      this.fitBar();
      const tb = barMode(S);
      ['top', 'folded', 'hidden'].forEach((m) => c.toggle('tb-' + m, m === tb));
      c.toggle('no-corner', S.cornerButton === false);
      this.updateChrome();
      const p = this.primary();
      c.toggle('made', !!(p && p.made));
      c.toggle('made-live', !!(p && p.made && p.live));
      setHideStyle(p && S.hideNativeSubs && S.subsEnabled && !this.subsHidden ? this.site : null);
    }

    currentCues() {
      const p = this.primary();
      if (!p) return [];
      // Held by a play mode: the line it stopped for (before it starts, or rewound to its start).
      if (this.hold && p.cues[this.hold.i]) return [this.hold.i];
      if (this.again) {
        const i = p.cues.lastIndexOf(this.again.cue); // heard again over a live stream
        if (i >= 0) return [i];
      }
      const t = this.time();
      const made = p.live && p.made ? SL.Made.showing(p, this.video.currentTime) : null; // being written now (made.js)
      if (made) return made;
      if (p.live && !p.made) {
        const last = p.cues[p.cues.length - 1];
        return last && last.end === Infinity ? [p.cues.length - 1] : [];
      }
      let idx = cuesAt(p.cues, t);
      if (modeFlags(SL.S).onlyI1) idx = idx.filter((i) => p.cues[i].newCount === 1);
      return idx;
    }

    /** Which words get a small translation under (or above) them (settings.wordGlosses, glossPosition). */
    wantGloss(k) {
      const m = SL.S.wordGlosses;
      if (!m || m === 'none') return false;
      if (m === 'all') return true;
      const s = SL.Words.status(k);
      return s === SL.Words.NEW || s === SL.Words.LEARNING;
    }

    /** Words waiting to be asked belong to one language pair: a switch drops them. */
    syncWant() {
      const p = this.primary();
      const pair = (p ? p.lang : '') + '>' + SL.normLang(SL.S.nativeLang);
      if (pair === this.wantPair) return;
      this.wantPair = pair;
      this.glossWant.clear();
      this.altWant.clear();
    }

    /** Whether an expression gets its own translation. A verb pattern (“vuelven a invitar”, a new
     *  one for every verb) only while one of its words is still unknown, so the common
     *  “voy a …” does not stay translated once you know its words; set expressions by their own status. */
    phraseWants(x, toks) {
      if (!this.wantGloss(x.key)) return false;
      if (!x.inf) return true;
      for (let i = x.start; i <= x.end; i++) {
        const t = toks[i];
        if (t && t.w && this.wantGloss(t.k)) return true;
      }
      return false;
    }

    glossKey(k) {
      const p = this.primary();
      return (p ? p.lang : '') + '>' + SL.normLang(SL.S.nativeLang) + '|' + k;
    }

    /** Ask the background for word translations: the lines on screen and a few ahead, in one batch. */
    queueGlosses(idx) {
      this.syncWant();
      const p = this.primary();
      if (!p || SL.S.wordGlosses === 'none' || !SL.S.wordGlosses || Date.now() < glossDown) return;
      if (SL.sameLang(p.lang, SL.S.nativeLang)) return;
      const from = idx.length ? idx[0] : Math.max(0, bsearch(p.cues, this.time()));
      const want = this.glossWant;
      for (let i = from; i < Math.min(p.cues.length, from + 5); i++) {
        const toks = this.tokens(p.cues[i], p.lang);
        const ph = SL.phrases ? SL.phrases(toks, p.lang) : new Map();
        const ng = SL.negations ? SL.negations(toks, p.lang) : new Map();
        for (let ti = 0; ti < toks.length; ti++) {
          const x = ph.get(ti);
          // a negation in two parts (ne … pas): its meaning, once for both
          const nx = ng.get(ti);
          if (nx && nx.lead && (this.wantGloss(toks[ti].k) || (nx.partner >= 0 && this.wantGloss(toks[nx.partner].k))) && !glossCache.has(this.glossKey(nx.key))) want.add(nx.key);
          if (x) {
            // an expression: one translation for it (when any of its words wants one)
            // An empty answer for it: its words get their own (as render shows them).
            if (this.phraseWants(x, toks)) {
              const pg = glossCache.get(this.glossKey(x.key));
              if (pg === undefined) want.add(x.key);
              if (pg !== '') {
                ti = x.end;
                continue;
              }
            }
          }
          const t = toks[ti];
          if (t.w && this.wantGloss(t.k) && !glossCache.has(this.glossKey(t.k)) && !(t.part && SL.particleGloss && SL.particleGloss(p.lang, t.k, SL.S.nativeLang) !== null)) want.add(t.k);
        }
      }
      if (!want.size || this.glossTimer) return;
      this.glossTimer = setTimeout(() => {
        this.glossTimer = null;
        if (this.primary() !== p) return; // another track since: its words are asked for again
        const words = [...this.glossWant].slice(0, 60);
        words.forEach((w) => this.glossWant.delete(w));
        const sl = p.lang;
        const tl = SL.normLang(SL.S.nativeLang);
        words.forEach((w) => glossCache.set(sl + '>' + tl + '|' + w, null)); // asked
        SL.send('glosses', { words, sl, tl })
          .then((res) => {
            res = res || {};
            words.forEach((w) => glossCache.set(sl + '>' + tl + '|' + w, Object.prototype.hasOwnProperty.call(res, w) && typeof res[w] === 'string' ? res[w].trim() : ''));
            if (!this.destroyed) {
              this.lastKey = '';
              this.render(true);
            }
          })
          .catch(() => {
            words.forEach((w) => glossCache.delete(sl + '>' + tl + '|' + w));
            glossDown = Date.now() + 60000;
          });
      }, 40);
    }

    /** The word's translation that fits this line's translation (SL.pickGloss); a word whose usual
     *  one is not in the line has its other meanings asked once, then the line shows again. */
    fitGloss(k, gl, line) {
      this.syncWant();
      const key = this.glossKey(k);
      const alts = altCache.get(key);
      if (alts) return SL.pickGloss(gl, alts, line);
      if (alts === undefined && !SL.glossFits(line)(gl)) {
        // not in the line: ask for its other meanings
        this.altWant.add(k);
        if (!this.altTimer && Date.now() >= glossDown) {
          this.altTimer = setTimeout(() => {
            this.altTimer = null;
            const p = this.primary();
            if (!p) return;
            const sl = p.lang;
            const tl = SL.normLang(SL.S.nativeLang);
            const words = [...this.altWant].slice(0, 4);
            words.forEach((w) => {
              this.altWant.delete(w);
              altCache.set(sl + '>' + tl + '|' + w, null);
            });
            SL.send('glossAlts', { words, sl, tl })
              .then((res) => {
                res = res || {};
                let got = false;
                for (const w of words) {
                  if (Array.isArray(res[w])) {
                    altCache.set(sl + '>' + tl + '|' + w, res[w]);
                    got = true;
                  } else noAlts(sl + '>' + tl + '|' + w); // not answered: another time
                }
                if (got && !this.destroyed) {
                  this.lastKey = '';
                  this.render(true);
                }
              })
              .catch(() => words.forEach((w) => noAlts(sl + '>' + tl + '|' + w)));
          }, 300);
        }
      }
      return gl;
    }

    queueGender(idx) {
      const p = this.primary();
      if (!p || SL.S.genderColors !== 'color' || Date.now() < genderDown || !idx.length) return;
      const want = this.genderWant;
      for (const i of idx) for (const t of this.tokens(p.cues[i], p.lang)) if (t.w && !genderCache.has(p.lang + '|' + t.k)) want.add(t.k);
      if (!want.size || this.genderTimer) return;
      this.genderTimer = setTimeout(() => {
        this.genderTimer = null;
        const words = [...this.genderWant].slice(0, 60);
        words.forEach((w) => this.genderWant.delete(w));
        const lang = p.lang;
        words.forEach((w) => genderCache.set(lang + '|' + w, null));
        SL.send('gender', { words, lang })
          .then((res) => {
            res = res || {};
            words.forEach((w) => genderCache.set(lang + '|' + w, Object.prototype.hasOwnProperty.call(res, w) && /^[mfn]$/.test(res[w]) ? res[w] : ''));
            if (!this.destroyed) {
              this.lastKey = '';
              this.render(true);
            }
          })
          .catch(() => {
            words.forEach((w) => genderCache.delete(lang + '|' + w));
            genderDown = Date.now() + 60000;
          });
      }, 40);
    }

    render(force) {
      const p = this.primary();
      const idx = this.currentCues();
      const key = (p ? p.id + ':' + p.rev : '') + '|' + idx.join(',') + '|' + this.secondaryId + '|' + (this.hold ? this.hold.kind + this.hold.i : '');
      const t = this.time();
      // Secondary may change independently (separate timing), check it each tick.
      // One-new-word mode hides the other lines completely, their translation included.
      const secText = !idx.length && p && modeFlags(SL.S).onlyI1 ? '' : this.secondaryText(idx, t);
      if (!force && key === this.lastKey && secText === this._lastSec) return;
      this.lastKey = key;
      this._lastSec = secText;
      // The line in your language that word meanings are fitted to (not a track in another one).
      const sec2 = this.secondary();
      const fitText = secText && (this.secondaryId === 'machine' || (sec2 && SL.sameLang(sec2.lang, SL.S.nativeLang))) ? secText : '';
      this.curIdx = idx;

      if (!p) {
        this.pEl.innerHTML = '';
        this.rEl.innerHTML = '';
        this.sEl.textContent = '';
        this.subsEl.classList.add('empty');
        return;
      }
      this.actCount(p, idx);
      const lang = p.lang;
      const info = SL.langInfo(lang);
      this.pEl.dir = info.rtl ? 'rtl' : 'auto';
      this.pEl.lang = lang;
      const color = this.colorable();
      const S = SL.S;
      const glossOn = S.wordGlosses && S.wordGlosses !== 'none' && !SL.sameLang(lang, S.nativeLang);
      const genderOn = S.genderColors === 'color';
      if (glossOn) this.queueGlosses(idx);
      if (genderOn) this.queueGender(idx);
      let html = '';
      let anyGloss = false;
      idx.forEach((ci, n) => {
        const cue = p.cues[ci];
        if (n) html += '<br>';
        // still being heard: may change. Its room grows in steps, so the words already there stay put.
        if (cue.draft) html += `<span class="draft" style="--dw:${draftWidth(cue.text, lang)}em">`;
        if (cue.voice != null && S.madeVoices) html += voiceMark(cue.voice);
        const toks = this.tokens(cue, lang);
        const readings = this.wantReadings(lang) ? this.readingsFor(toks, lang, idx) : null;
        // Set expressions ("d'accord", "il y a"): one translation under the whole expression.
        const ph = glossOn && SL.phrases ? SL.phrases(toks, lang) : null;
        const ng = glossOn && SL.negations ? SL.negations(toks, lang) : null;
        const negDone = new Set(); // partners whose meaning shows under their lead (ne … pas)
        let phOpen = -1; // last token of the expression whose translation is open
        let phQuiet = -1; // last token of an expression: its words get no translation of their own
        toks.forEach((tk, ti) => {
          const x = ph && ph.get(ti);
          // An expression has a status of its own: its translation shows until it is known (you
          // can know il, y and a and not il y a). A click on the translation looks it up whole.
          if (x && this.phraseWants(x, toks)) {
            const pg = glossCache.get(this.glossKey(x.key));
            if (pg) {
              anyGloss = true;
              html += `<span class="xp has-gl" data-c="${ci}" data-t="${ti}" data-e="${x.end}"><span class="gl" title="Look up “${esc(x.key)}”">${esc(pg)}</span><span class="wt">`;
              phOpen = x.end;
            }
            // none for it ('') : its words get their own; still coming: they wait
            if (pg !== '') phQuiet = x.end;
          }
          const inPh = ti <= phQuiet;
          if (tk.w) {
            let cls = 'w';
            if (color) cls += ' ' + SL.statusClass(tk.k);
            if (genderOn) {
              const gnd = genderCache.get(lang + '|' + tk.k);
              if (gnd) cls += ' g-' + gnd;
            }
            const word = this.rubyHtml(tk.t, readings && readings.get(tk.t), lang);
            let gl = glossOn && !inPh && this.wantGloss(tk.k) ? glossCache.get(this.glossKey(tk.k)) : '';
            // a Korean particle (눈치가): its role (“subject”), not the word it looks like (가 “go”)
            const role = tk.part && glossOn && SL.particleGloss ? SL.particleGloss(lang, tk.k, SL.S.nativeLang) : null;
            if (role !== null) gl = !inPh && this.wantGloss(tk.k) ? role : '';
            const nx = ng && !inPh ? ng.get(ti) : null;
            if (nx && nx.lead) {
              // "ne" (or a "pas" on its own) carries the negation's meaning: “not”, “no longer”…
              const want = this.wantGloss(tk.k) || (nx.partner >= 0 && this.wantGloss(toks[nx.partner].k));
              const g = want ? glossCache.get(this.glossKey(nx.key)) : '';
              if (want && g !== '') {
                gl = g || ''; // still coming: nothing yet rather than the word's own
                if (nx.partner >= 0) negDone.add(nx.partner);
              }
            } else if (nx && negDone.has(ti)) gl = '';
            else if (nx && gl) gl = glossCache.get(this.glossKey(nx.key)) || gl;
            if (gl && fitText && !nx) gl = this.fitGloss(tk.k, gl, fitText);
            if (gl) {
              anyGloss = true;
              html += `<span class="${cls} has-gl" data-c="${ci}" data-t="${ti}"><span class="gl" aria-hidden="true">${esc(gl)}</span><span class="wt">${word}</span></span>`;
            } else html += `<span class="${cls}" data-c="${ci}" data-t="${ti}">${word}</span>`;
          } else html += esc(tk.t).replace(/\n/g, '<br>');
          if (phOpen === ti) {
            html += '</span></span>';
            phOpen = -1;
          }
        });
        if (cue.draft) html += '</span>';
      });
      this.pEl.innerHTML = html;
      this.pEl.classList.toggle('glossed', anyGloss);
      this.pEl.classList.toggle('gl-above', SL.S.glossPosition === 'above');
      this.subsEl.classList.toggle('empty', !idx.length && !secText);

      // Romanization line
      if (S.showRomanization && idx.length) {
        const cue = p.cues[idx[0]];
        const tr = this.translit.get(cue);
        this.rEl.textContent = tr || '';
        if (tr === undefined) {
          this.translit.set(cue, '');
          SL.send('translate', { text: this.cueText(cue), sl: lang, tl: S.nativeLang, translit: true })
            .then((r) => {
              this.translit.set(cue, r.translit || '');
              if (this.curIdx[0] === idx[0]) this.render(true);
            })
            .catch(() => {});
        }
      } else this.rEl.textContent = '';

      const dt = this._secDraft;
      if (dt && secText.endsWith(dt)) {
        const s = document.createElement('span');
        s.className = 'draft';
        s.textContent = dt;
        this.sEl.replaceChildren(secText.slice(0, -dt.length), s);
      } else this.sEl.textContent = secText;
      this.sEl.dir = 'auto';
      this.stage.classList.toggle('hold-sec', !!(this.hold && this.hold.kind === 'before' && this.hold.show === 'secondary'));
      this.updateBookmarkUi();
      if (this.panelOpen) this.markPanel();
    }

    // ---- readings above words (Japanese furigana, Chinese pinyin) ----
    wantReadings(lang) {
      return !!SL.S.showReadings && SL.S.renderMode !== 'light' && /^(ja|zh-CN|zh-TW|yue)$/.test(lang);
    }

    readingsFor(toks, lang, idx) {
      const cache = (SL.readingCache = SL.readingCache || new Map());
      const out = new Map();
      const missing = [];
      for (const t of toks) {
        if (!t.w || !/[㐀-鿿豈-﫿々]/.test(t.t)) continue;
        const key = lang + '|' + t.t;
        if (cache.has(key)) out.set(t.t, cache.get(key));
        else missing.push(t.t);
      }
      if (missing.length) {
        const uniq = [...new Set(missing)];
        uniq.forEach((w) => cache.set(lang + '|' + w, ''));
        SL.send('readings', { words: uniq, lang })
          .then((res) => {
            uniq.forEach((w, i) => {
              let r = res[i] || '';
              if (lang === 'ja') r = SL.kana.toHiragana(r) || '';
              else r = r.toLowerCase();
              cache.set(lang + '|' + w, r);
              // no answer (a dictionary that is refusing us, say): ask again in a while
              if (!r) setTimeout(() => cache.get(lang + '|' + w) === '' && cache.delete(lang + '|' + w), 60000);
            });
            if (this.curIdx.join(',') === idx.join(',')) this.render(true);
          })
          .catch(() => uniq.forEach((w) => cache.delete(lang + '|' + w)));
      }
      return out;
    }

    rubyHtml(text, reading, lang) {
      if (!reading) return esc(text);
      if (lang === 'ja') {
        return SL.kana
          .rubyParts(text, reading)
          .map((p) => (p.r && p.r !== p.t ? `<ruby>${esc(p.t)}<rt>${esc(p.r)}</rt></ruby>` : esc(p.t)))
          .join('');
      }
      return `<ruby>${esc(text)}<rt>${esc(reading)}</rt></ruby>`;
    }

    secondaryText(idx, t) {
      const p = this.primary();
      this._secDraft = ''; // the part of it that may still change
      if (!p || this.secondaryId === 'off' || !this.secondaryId) return '';
      if (this.secondaryId === 'machine') {
        if (!idx.length) return '';
        if (p.made) return this.madeText(p, idx);
        return idx
          .map((i) => {
            const cue = p.cues[i];
            const tr = this.machine.get(cue);
            // Not asked yet, or only waiting in a background batch (which can take long when the
            // services are busy): the line on screen gets its own request now.
            if (tr === undefined || (tr === '' && this.machineBatched.has(cue))) this.translateCue(cue, true);
            return tr || '';
          })
          .filter(Boolean)
          .join('\n');
      }
      const s = this.secondary();
      if (!s) return '';
      const sd = +SL.S.secondaryDelay || 0; // the translation's own timing, on top of the subtitle timing
      const strip = SL.S.stripBrackets;
      let ids;
      if (idx.length) {
        // Lines of the translation track that overlap the current primary line(s).
        const a = p.cues[idx[0]];
        const b = p.cues[idx[idx.length - 1]];
        const start = a.start;
        const end = b.end === Infinity ? t + 0.5 : b.end;
        ids = [];
        const j0 = Math.max(0, bsearch(s.cues, start - sd) - 3);
        for (let j = j0; j < s.cues.length && s.cues[j].start + sd < end; j++) {
          const c = s.cues[j];
          const overlap = Math.min(end, c.end + sd) - Math.max(start, c.start + sd);
          if (overlap > Math.min(0.3, (c.end - c.start) * 0.4)) ids.push(j);
        }
      } else ids = cuesAt(s.cues, t - sd);
      return ids
        .map((j) => (strip ? SL.parse.stripBrackets(s.cues[j].text) : s.cues[j].text))
        .filter(Boolean)
        .join('\n');
    }

    translationFor(cue) {
      if (this.secondaryId === 'machine') return this.machine.get(cue) || '';
      const s = this.secondary();
      if (!s) return this.machine.get(cue) || '';
      const sd = +SL.S.secondaryDelay || 0;
      const ids = [];
      for (const c of s.cues) {
        if (c.start + sd >= cue.end) break;
        const overlap = Math.min(cue.end, c.end + sd) - Math.max(cue.start, c.start + sd);
        if (overlap > 0.3) ids.push(SL.S.stripBrackets ? SL.parse.stripBrackets(c.text) : c.text);
      }
      return ids.filter(Boolean).join(' ');
    }

    translateCue(cue, overBatch) {
      if (this.machine.has(cue) && !(overBatch && this.machineBatched.has(cue))) return;
      this.machineBatched.delete(cue);
      const text = this.cueText(cue).replace(/\n/g, ' ');
      if (!text.trim()) return this.machine.set(cue, '');
      this.machine.set(cue, '');
      const p = this.primary();
      SL.send('translate', { text, sl: p.lang, tl: SL.S.nativeLang })
        .then((r) => {
          this.machine.set(cue, r.text);
          this.render(true);
          if (this.panelOpen) this.fillPanelTranslation(cue);
        })
        .catch(() => this.machine.delete(cue));
    }

    /**
     * Line i of a track made from the sound, translated with the rest of its sentence and the lines
     * before it; again when more of the sentence is there. The sentence after it too, if it's written.
     */
    translateMade(p, i, ahead) {
      const cues = p.cues;
      if (!cues[i] || cues[i].draft) return;
      let [a, b] = SL.sentenceLines(cues, i);
      if (cues[b].draft) b--;
      const part = cues.slice(a, b + 1);
      const lines = part.map((c) => this.cueText(c).replace(/\n/g, ' '));
      const key = lines.join('\n');
      const cue = cues[i];
      if (!ahead && b + 1 < cues.length && !this.said.has(cues[b + 1])) this.translateMade(p, b + 1, true);
      if (this.said.get(cue) === key) return;
      part.forEach((c) => this.said.set(c, key));
      if (!key.trim()) return;
      // A batch got it, and the sentence is just this line: nothing to add.
      if (part.length < 2 && this.machine.get(cue)) return;
      const before = cues.slice(Math.max(0, a - 2), a).map((c) => this.cueText(c).replace(/\n/g, ' '));
      const same = (x, y) => x.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '') === y.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '');
      SL.send('translate', { lines, before, sl: p.lang, tl: SL.S.nativeLang })
        .then((r) => {
          part.forEach((c, j) => {
            const old = this.machine.get(c);
            const now = (r.parts && r.parts[j]) || '';
            // (an answer that was overtaken only fills a gap; one that says the same changes nothing)
            if (!now || (old && (this.said.get(c) !== key || same(old, now)))) return;
            this.machine.set(c, now);
            this.machineBatched.delete(c);
            if (this.panelOpen) this.fillPanelTranslation(c);
          });
          if (!this.destroyed) this.render(true);
        })
        .catch(() => setTimeout(() => part.forEach((c) => this.said.get(c) === key && this.said.delete(c)), 5000));
    }

    /** The translation under lines made from the sound; this._secDraft: the end of it that may still change. */
    madeText(p, idx) {
      const out = []; // [text, may still change]
      for (const i of idx) {
        const cue = p.cues[i];
        if (cue.draft) {
          const d = this.draftText(p, i);
          if (!d || !d.text) continue;
          // (languages with another word order: it translates the sentence's finished line along)
          if (out.length && d.part.length > 1 && d.part.includes(p.cues[i - 1]) && d.parts.every((x) => x === d.text)) out.pop();
          out.push([d.text, true]);
          continue;
        }
        this.translateMade(p, i);
        const tr = this.machine.get(cue);
        // Until its own translation is there: the one from while it was being said.
        // (the draft of the line after it may have its part by now, cut where the line was)
        let text = tr;
        for (const d of tr ? [] : this.drafts) {
          if (d.track !== p || !d.text) continue;
          const k = d.part.indexOf(cue);
          text = k >= 0 ? d.parts[k] : SL.growsFrom(d.src, cue.text) ? d.text : '';
          if (text) break;
        }
        if (text) out.push([text, !tr]);
      }
      // A sentence whose parts can't be told apart stands under each of its lines: once is enough.
      const lines = out.filter((x, n) => !out[n + 1] || out[n + 1][0] !== x[0]);
      this._secDraft = lines.filter((x) => x[1]).map((x) => x[0]).join('\n');
      return lines.map((x) => x[0]).join('\n');
    }

    /**
     * The line still being said (i), translated as it grows: asked at most once a second and only for
     * a few more words, and what is there stays until the next one. Finished lines go their own way.
     */
    draftText(p, i) {
      if (SL.S.madeDraftTranslation === false) return null;
      const cue = p.cues[i];
      const text = this.cueText(cue).replace(/\n/g, ' ');
      const now = performance.now();
      let d = this.drafts[0];
      const mine = d && d.track === p;
      if (!mine || !SL.growsFrom(d.src, text)) {
        if (mine && Math.abs(cue.start - d.start) < 0.3) d.n = 0; // the same line, heard differently now
        else {
          d = { track: p, src: text, text: '', n: 0, at: d ? d.at : 0, wait: d ? d.wait : 0, part: [], parts: [] };
          this.drafts = [d, this.drafts[0]].filter(Boolean);
        }
      }
      d.start = cue.start;
      const n = SL.amountSaid(text);
      if (d.busy || n < d.n + 3 || now < d.at + 1000 || now < d.wait) return d;
      const part = p.cues.slice(SL.sentenceLines(p.cues, i)[0], i + 1);
      Object.assign(d, { busy: true, at: now, n, src: text });
      SL.send('translate', { lines: part.map((c) => this.cueText(c).replace(/\n/g, ' ')), sl: p.lang, tl: SL.S.nativeLang, draft: true })
        .then((r) => {
          d.busy = false;
          if (!r.parts) return void (d.wait = performance.now() + (r.wait || 5000));
          const t = r.parts[r.parts.length - 1];
          if (!t) return;
          Object.assign(d, { text: t, part, parts: r.parts });
          if (!this.destroyed) this.render(true);
        })
        .catch(() => {
          d.busy = false;
          d.wait = performance.now() + 10000;
        });
      return d;
    }

    async prefetchMachine() {
      const p = this.primary();
      // Light mode translates only the line on screen (translateCue), never the whole track.
      if (!p || p.live || SL.S.renderMode === 'light' || this._prefetching === p.id + p.rev) return;
      this._prefetching = p.id + p.rev;
      const cues = p.cues;
      const startIdx = Math.max(0, bsearch(cues, this.time()));
      const order = cues.slice(startIdx).concat(cues.slice(0, startIdx)).filter((c) => !this.machine.has(c));
      // The next few lines first, so the translation shows within seconds; then bigger batches.
      for (let i = 0, n = 8; i < order.length; i += n, n = Math.min(120, n * 4)) {
        if (this.destroyed || this.primary() !== p || this.secondaryId !== 'machine') return;
        if (SL.S.renderMode === 'light') {
          this._prefetching = null; // picked up again when light mode is switched off
          return;
        }
        const batch = order.slice(i, i + n).filter((c) => !this.machine.get(c));
        if (!batch.length) continue;
        batch.forEach((c) => {
          this.machine.set(c, '');
          this.machineBatched.add(c);
        });
        try {
          const res = await SL.send('translateBatch', { lines: batch.map((c) => c.text), sl: p.lang, tl: SL.S.nativeLang });
          batch.forEach((c, j) => {
            if (this.machineBatched.delete(c) || !this.machine.get(c)) this.machine.set(c, res[j] || '');
          });
          this.render(true);
          if (this.panelOpen) this.renderPanel();
        } catch {
          batch.forEach((c) => {
            if (this.machineBatched.delete(c)) this.machine.delete(c);
          });
          break;
        }
      }
    }

    // ---------------------------------------------------------------- play modes
    /** Is this line one the current mode shows (and so may stop on)? */
    cueCounts(c) {
      if (!this.cueText(c).trim()) return false;
      const f = modeFlags(SL.S);
      if (f.onlyI1 && c.newCount !== 1) return false;
      // Stop at new words: lines with nothing new or being learned play through.
      if (f.onlyNew && !(c.newCount > 0 || c.learnCount > 0)) return false;
      return true;
    }

    // ---------------------------------------------------------------- loop and slower replay
    /** The line now playing (or the one just passed), for loop and slow replay. */
    lineAt() {
      const p = this.primary();
      if (!p || this.stuck(p) || !p.cues.length) return null;
      const t = this.time();
      let i = bsearch(p.cues, t);
      if (i > 0 && p.cues[i].draft) i--;
      if (i < 0) i = 0;
      const c = p.cues[i];
      return c ? { start: c.start, end: c.end, text: c.text } : null;
    }

    /** L: the line plays again and again, with a short pause to say it back, until L again. */
    toggleLoop() {
      if (this.lineLoop) return this.stopLoop(true);
      if (this.again && this.again.loop) return this.stopAgain('Loop off');
      if (this.onAir()) return this.hear(this.airLine(), { loop: true });
      const c = this.lineAt();
      if (!c) return SL.toast('No line to loop here');
      this.endSkip();
      this.releaseHold();
      this.lineLoop = { start: c.start, end: c.end, n: 1, at: performance.now() };
      this.showLoop();
      this.seek(c.start - 0.05, true);
      SL.toast(`Looping this line${SL.S.keyLoop ? ` · ${SL.keyLabel(SL.S.keyLoop)} to stop` : ''}`);
    }

    stopLoop(say) {
      if (!this.lineLoop) return;
      clearTimeout(this.loopTimer);
      this.lineLoop = null;
      this.showLoop();
      this.endSlow();
      if (say) SL.toast('Loop off');
    }

    showLoop() {
      const lp = this.lineLoop || (this.again && this.again.loop ? this.again : null);
      const b = this.loopBtn;
      if (!b) return;
      b.classList.toggle('on', !!lp);
      b.setAttribute('aria-pressed', String(!!lp));
      b.querySelector('.n').textContent = lp && lp.n > 1 ? String(lp.n) : '';
      const k = SL.S.keyLoop ? ` (${SL.keyLabel(SL.S.keyLoop)})` : '';
      const label = lp ? `Stop looping${k}` : `Loop this line${k}`;
      b.title = label;
      b.setAttribute('aria-label', label);
      this.stage.classList.toggle('looping', !!lp);
    }

    // ---------------------------------------------------------------- dictation (T)
    // The line plays with its text hidden; you type what you hear and Enter checks it word by word.
    // Enter again goes on to the next line; Tab plays the line again; Esc stops.
    toggleDictation() {
      if (this.dict) return this.stopDictation();
      this.startDictation();
    }

    startDictation(cue) {
      const p = this.primary();
      if (!p || p.live || !p.cues.length) return SL.toast('No line to type here');
      if (!cue) {
        let i = bsearch(p.cues, this.time());
        if (i < 0) i = 0;
        cue = p.cues[i];
      }
      if (!cue || !this.cueText(cue).trim()) return SL.toast('No line to type here');
      this.stopShadow();
      this.stopLoop();
      this.endSkip();
      this.releaseHold();
      this.recapHide();
      if (this.rec) {
        try {
          this.rec.abort();
        } catch {}
        this.rec = null;
      }
      this.dict = { cue, start: cue.start, end: cue.end, at: performance.now(), playing: true, checked: false, tries: 0 };
      this.stage.classList.add('dictating');
      const k = SL.keyLabel(SL.S.keyDictate);
      this.dictEl.innerHTML = `
        <input class="din" type="text" autocomplete="off" autocorrect="off" spellcheck="false" lang="${esc(p.lang)}" ${SL.langInfo(p.lang).rtl ? 'dir="rtl"' : ''} placeholder="Type what you hear" aria-label="Type the line you hear">
        <div class="dres" aria-live="polite"></div>
        <div class="dbar">
          <span class="dhint">Enter to check · Tab to hear it again · Esc to stop</span>
          <span class="sp"></span>
          <button class="db" data-d="replay" title="Hear it again (Tab)">${SL.icon('replay', 14)}<span>Again</span></button>
          <button class="db" data-d="slow" title="Hear it slower">${SL.icon('loop', 14)}<span>Slower</span></button>
          ${this.speechCtor() ? `<button class="db" data-d="speak" title="Say the line instead of typing it. Uses your browser’s speech recognition (in Chrome the audio goes to Google); the site asks for the microphone the first time.">${SL.icon('mic', 14)}<span>Say it</span></button>` : ''}
          <button class="db" data-d="card" title="Make a card from this line" hidden>${SL.icon('plus', 14)}<span>Card</span></button>
          <button class="db pri" data-d="check">Check</button>
          <button class="db x" data-d="stop" title="Stop dictation${k ? ` (${k})` : ''}" aria-label="Stop dictation">${SL.icon('close', 14)}</button>
        </div>`;
      this.dictEl.hidden = false;
      this.seek(cue.start - 0.05, true);
      const v = this.video;
      if (v.paused) v.play().catch(() => {});
      setTimeout(() => this.dictFocus(), 60);
    }

    dictFocus() {
      const inp = this.dict && this.dictEl.querySelector('.din');
      try {
        inp && inp.focus({ preventScroll: true });
      } catch {}
    }

    /** The browser's speech recognition, if any (not inside the iPhone app, which has no microphone permission). */
    speechCtor() {
      const fake = document.documentElement && document.documentElement.dataset.slFakeSpeech;
      if (fake != null) {
        // Tests: the page sets data-sl-fake-speech="what was said".
        return class {
          start() {
            setTimeout(() => {
              this.onresult && this.onresult({ results: [Object.assign([{ transcript: fake }], { isFinal: true })] });
              this.onend && this.onend();
            }, 50);
          }
          stop() {}
          abort() {}
        };
      }
      if (globalThis.__SL_CTX) return null;
      return globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition || null;
    }

    /** Say it: what you say becomes the answer, checked like typing. */
    dictSpeak() {
      const d = this.dict;
      if (!d || d.checked) return;
      if (this.rec) {
        try {
          this.rec.stop();
        } catch {}
        return;
      }
      const R = this.speechCtor();
      if (!R) return SL.toast('Speech input isn’t available in this browser');
      const inp = this.dictEl.querySelector('.din');
      const btn = this.dictEl.querySelector('[data-d="speak"]');
      const p = this.primary();
      let rec;
      try {
        rec = new R();
      } catch {
        return SL.toast('Speech input isn’t available here');
      }
      rec.lang = (p && p.lang) || SL.S.targetLang;
      rec.interimResults = true;
      rec.maxAlternatives = 1;
      rec.continuous = false;
      this.rec = rec;
      if (!this.video.paused) this.video.pause();
      if (btn) {
        btn.classList.add('on');
        btn.querySelector('span').textContent = 'Listening…';
      }
      rec.onresult = (e) => {
        let t = '';
        for (const r of e.results) t += r[0].transcript;
        if (inp) inp.value = t;
      };
      rec.onerror = (e) => {
        const err = e && e.error;
        if (err === 'not-allowed' || err === 'service-not-allowed') SL.toast('The microphone isn’t allowed on this site', 'error');
        else if (err && err !== 'no-speech' && err !== 'aborted') SL.toast(`Couldn’t hear that (${err})`, 'error');
      };
      rec.onend = () => {
        if (this.rec !== rec) return;
        this.rec = null;
        if (btn && btn.isConnected) {
          btn.classList.remove('on');
          btn.querySelector('span').textContent = 'Say it';
        }
        if (this.dict === d && inp && inp.value.trim()) this.dictRun();
      };
      try {
        rec.start();
      } catch {
        this.rec = null;
      }
    }

    stopDictation() {
      if (this.rec) {
        try {
          this.rec.abort();
        } catch {}
        this.rec = null;
      }
      if (!this.dict) return;
      this.dict = null;
      this.endSlow();
      this.stage.classList.remove('dictating');
      this.dictEl.hidden = true;
      this.dictEl.innerHTML = '';
      this.render(true);
    }

    dictReplay(slow) {
      const d = this.dict;
      if (!d) return;
      d.playing = true;
      d.at = performance.now();
      if (slow) {
        const v = this.video;
        const base = this.slow ? this.slow.base : v.playbackRate || 1;
        const rate = Math.max(0.3, Math.min(1, +SL.S.slowRate || 0.7));
        this.slow = { base, start: d.start, end: d.end, rate, at: d.at };
        v.playbackRate = Math.min(base, rate);
      }
      this.seek(d.start - 0.05, true);
      if (this.video.paused) this.video.play().catch(() => {});
      this.dictFocus();
    }

    /** The video ended inside this line (the last line often runs past the end of the video). */
    endedIn(span) {
      const v = this.video;
      return !!(v.ended && span && this.time() >= span.start - 0.5);
    }

    /** In the time loop: stop at the end of the line, so you can type it. */
    dictCheck() {
      const d = this.dict;
      if (!d || !d.playing) return;
      if (performance.now() - d.at < 700) return;
      const t = this.time();
      if (t < d.start - 1.5 || t > d.end + 2.5) return this.stopDictation(); // moved elsewhere
      if (!this.endedIn(d) && (this.video.paused || t < d.end - 0.06)) return;
      this.video.pause();
      d.playing = false;
      this.endSlow();
    }

    /**
     * Word-by-word check of what was typed against the line. Words line up by their letters without
     * accents and case; a match spelled differently (accents) is "almost". Returns
     * { parts: [{ t, st: 'ok' | 'near' | 'miss' | 'extra' }], ok, near, total }.
     */
    dictCompare(line, typed, lang) {
      const base = (w) =>
        String(w)
          .toLocaleLowerCase()
          .normalize('NFD')
          .replace(/[\u0300-\u036f]/g, '')
          .replace(/[’']/g, "'");
      const exact = (w) => String(w).toLocaleLowerCase().replace(/[’']/g, "'");
      const T = SL.tokenize(line, lang).filter((x) => x.w).map((x) => x.t);
      const U = SL.tokenize(typed, lang).filter((x) => x.w).map((x) => x.t);
      const n = T.length;
      const m = U.length;
      const L = Array.from({ length: n + 1 }, () => new Array(m + 1).fill(0));
      for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) L[i][j] = base(T[i]) === base(U[j]) ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1]);
      const parts = [];
      let i = 0;
      let j = 0;
      let ok = 0;
      let near = 0;
      while (i < n || j < m) {
        if (i < n && j < m && base(T[i]) === base(U[j])) {
          const st = exact(T[i]) === exact(U[j]) ? 'ok' : 'near';
          if (st === 'ok') ok++;
          else near++;
          parts.push({ t: T[i], st, typed: U[j] });
          i++;
          j++;
        } else if (j < m && (i >= n || L[i][j + 1] >= L[i + 1][j])) parts.push({ t: U[j++], st: 'extra' });
        else parts.push({ t: T[i++], st: 'miss' });
      }
      // A missed word next to a typed one spelled almost the same ("cosina" for "cocina") is close.
      const lev = (a, b) => {
        if (Math.abs(a.length - b.length) > 2) return 9;
        let prev = Array.from({ length: b.length + 1 }, (_, k) => k);
        for (let x = 1; x <= a.length; x++) {
          const cur = [x];
          for (let y = 1; y <= b.length; y++) cur[y] = Math.min(prev[y] + 1, cur[y - 1] + 1, prev[y - 1] + (a[x - 1] === b[y - 1] ? 0 : 1));
          prev = cur;
        }
        return prev[b.length];
      };
      let close = 0;
      for (let k = 0; k + 1 < parts.length; k++) {
        const a = parts[k];
        const b = parts[k + 1];
        const pair = a.st === 'miss' && b.st === 'extra' ? [a, b] : a.st === 'extra' && b.st === 'miss' ? [b, a] : null;
        if (!pair) continue;
        const [want, got] = pair;
        const w = base(want.t);
        const dist = lev(w, base(got.t));
        if (w.length < 3 || dist > (w.length <= 5 ? 1 : 2)) continue;
        parts.splice(k, 2, { t: want.t, st: 'close', typed: got.t });
        close++;
      }
      return { parts, ok, near, close, total: n };
    }

    dictRun() {
      const d = this.dict;
      if (!d) return;
      const inp = this.dictEl.querySelector('.din');
      const typed = (inp && inp.value) || '';
      if (d.checked) return this.dictNext();
      if (!typed.trim()) return this.dictReplay();
      const p = this.primary();
      const lang = (p && p.lang) || SL.S.targetLang;
      const line = this.cueText(d.cue).replace(/\s*\n\s*/g, ' ');
      const r = this.dictCompare(line, typed, lang);
      d.checked = true;
      d.tries++;
      const word = (x) => `<span class="dw ${x.st}"${x.st === 'near' || x.st === 'close' ? ` title="You typed ${esc(x.typed)}"` : x.st === 'extra' ? ' title="Not in the line"' : x.st === 'miss' ? ' title="Missed"' : ''}>${esc(x.t)}</span>`;
      const right = r.ok + r.near;
      const all = right === r.total && !r.parts.some((x) => x.st === 'extra');
      const msg = all
        ? r.near
          ? 'All there; check the accents'
          : 'All right'
        : `${right} of ${r.total} words${r.close ? `, ${r.close} spelled almost right` : ''}`;
      this.dictEl.querySelector('.dres').innerHTML = `<div class="dline" lang="${esc(lang)}">${r.parts.map(word).join(' ')}</div><div class="dscore${all ? ' good' : ''}">${esc(msg)}</div>`;
      this.dictEl.querySelector('[data-d="check"]').textContent = 'Next line';
      this.dictEl.querySelector('.dhint').textContent = 'Enter for the next line · Tab to hear it again · Esc to stop';
      this.stage.classList.remove('dictating'); // the line shows again
      this.render(true);
      if (inp) inp.readOnly = true;
      const missed = r.parts.filter((x) => x.st === 'miss' || x.st === 'close').map((x) => x.t);
      if (SL.sessionTap) SL.sessionTap('dictation', { right, total: r.total, missed, sentence: line });
      const cardBtn = this.dictEl.querySelector('[data-d="card"]');
      if (cardBtn) cardBtn.hidden = false;
      const speakBtn = this.dictEl.querySelector('[data-d="speak"]');
      if (speakBtn) speakBtn.hidden = true;
    }

    dictNext() {
      const d = this.dict;
      const p = this.primary();
      if (!d || !p) return;
      let i = p.cues.indexOf(d.cue) + 1;
      while (i < p.cues.length && !this.cueText(p.cues[i]).trim()) i++;
      if (i >= p.cues.length) {
        this.stopDictation();
        return SL.toast('That was the last line');
      }
      this.startDictation(p.cues[i]);
    }

    onDict(e) {
      if (this.shadow) return this.onShadow(e);
      e.stopPropagation();
      const b = e.target.closest && e.target.closest('button[data-d]');
      if (!b) return;
      e.preventDefault();
      const a = b.dataset.d;
      if (a === 'stop') return this.stopDictation();
      if (a === 'replay') return this.dictReplay();
      if (a === 'slow') return this.dictReplay(true);
      if (a === 'check') return this.dictRun();
      if (a === 'speak') return this.dictSpeak();
      if (a === 'card' && this.dict) {
        const cue = this.dict.cue;
        if (SL.Card && SL.Card.quickAdd) SL.Card.quickAdd(this.lineCtx(cue));
        else this.addLine(cue);
        b.disabled = true;
      }
    }

    onDictKey(e) {
      if (e.isComposing || e.keyCode === 229) return;
      if (this.shadow) return this.onShadowKey(e);
      if (e.key === 'Enter') {
        e.preventDefault();
        return this.dictRun();
      }
      if (e.key === 'Tab' && !e.shiftKey) {
        e.preventDefault();
        return this.dictReplay();
      }
      if (e.key === 'Escape') {
        e.preventDefault();
        return this.stopDictation();
      }
    }

    // ---------------------------------------------------------------- shadowing
    /**
     * Shadowing (P): the line plays, then you say it the same way while Subling records you (the
     * microphone, asked for by the site the first time), then your take and the line play one
     * after the other (in the iPhone app too: iOS asks for the microphone once). Without a microphone you get your turn without the
     * recording, and the line again after it.
     */
    toggleShadow() {
      if (this.shadow) return this.stopShadow();
      this.startShadow();
    }

    startShadow(cue) {
      const p = this.primary();
      if (!p || p.live || !p.cues.length) return SL.toast('No line to say here');
      if (!cue) {
        let i = bsearch(p.cues, this.time());
        if (i < 0) i = 0;
        cue = p.cues[i];
      }
      if (!cue || !this.cueText(cue).trim()) return SL.toast('No line to say here');
      this.stopDictation();
      this.stopShadow();
      this.stopLoop();
      this.endSkip();
      this.releaseHold();
      this.recapHide();
      this.shadow = { cue, start: cue.start, end: cue.end, at: performance.now(), phase: 'listen', url: null, tries: 0 };
      this.stage.classList.add('shadowing');
      const k = SL.keyLabel(SL.S.keyShadow);
      this.dictEl.classList.add('shadow');
      this.dictEl.setAttribute('aria-label', 'Shadowing');
      this.dictEl.innerHTML = `
        <div class="shst" aria-live="polite"></div>
        <div class="shm" hidden><i></i></div>
        <div class="dbar">
          <span class="dhint">Enter: once more · Esc: stop</span>
          <span class="sp"></span>
          <button class="db" data-sh="replay" title="Hear the line, then say it (Enter)">${SL.icon('replay', 14)}<span>Once more</span></button>
          <button class="db" data-sh="mine" title="Play your take" hidden>${SL.icon('play', 14)}<span>Mine</span></button>
          <button class="db" data-sh="compare" title="Your take, then the line" hidden>${SL.icon('loop', 14)}<span>Compare</span></button>
          <button class="db pri" data-sh="next" title="The next line">Next line</button>
          <button class="db x" data-sh="stop" title="Stop shadowing${k ? ` (${k})` : ''}" aria-label="Stop shadowing">${SL.icon('close', 14)}</button>
        </div>`;
      this.dictEl.hidden = false;
      this.shadowStatus('Listen…');
      this.seek(cue.start - 0.05, true);
      if (this.video.paused) this.video.play().catch(() => {});
      setTimeout(() => {
        const b = this.shadow && this.dictEl.querySelector('[data-sh=replay]');
        try {
          b && b.focus({ preventScroll: true });
        } catch {}
      }, 60);
    }

    shadowStatus(text, live) {
      const el = this.dictEl.querySelector('.shst');
      if (!el) return;
      el.textContent = text;
      el.classList.toggle('rec', !!live);
    }

    /** In the time loop: stop at the end of the line, then it is your turn. */
    shadowCheck() {
      const d = this.shadow;
      if (!d || (d.phase !== 'listen' && d.phase !== 'orig')) return;
      if (performance.now() - d.at < 700) return;
      const t = this.time();
      if (t < d.start - 1.5 || t > d.end + 2.5) return this.stopShadow(); // moved elsewhere
      if (!this.endedIn(d) && (this.video.paused || t < d.end - 0.06)) return;
      this.video.pause();
      this.endSlow();
      if (d.phase === 'listen') this.shadowTurn();
      else {
        d.phase = 'done';
        this.shadowStatus(d.url ? 'Once more (Enter), or the next line' : 'Once more (Enter), or the next line');
      }
    }

    /** Can this page record? Not in the iPhone app (no microphone there) or without MediaRecorder. */
    shadowCanRecord() {
      // In the iPhone app only in Watch (the content scripts), where the app has the microphone.
      if (globalThis.__SL_CTX && globalThis.__SL_CTX.kind !== 'content') return false;
      return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia && globalThis.MediaRecorder);
    }

    /** Your turn: about as long as the line, plus a little. */
    async shadowTurn() {
      const d = this.shadow;
      if (!d) return;
      const ms = Math.round(Math.max(1800, Math.min(15000, (d.end - d.start) * 1300 + 900)));
      d.phase = 'turn';
      d.tries++;
      const meter = this.dictEl.querySelector('.shm');
      const runMeter = () => {
        if (!meter) return;
        meter.hidden = false;
        const bar = meter.querySelector('i');
        bar.style.transition = 'none';
        bar.style.width = '0%';
        void bar.offsetWidth;
        bar.style.transition = `width ${ms}ms linear`;
        bar.style.width = '100%';
      };
      let rec = null;
      if (this.shadowCanRecord()) {
        try {
          if (globalThis.__SL_CTX && globalThis.__slShim) await globalThis.__slShim.call('app.event', { name: 'mic' }).catch(() => {});
          const stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } });
          if (this.shadow !== d) return stream.getTracks().forEach((t) => t.stop());
          rec = new MediaRecorder(stream);
          const parts = [];
          rec.ondataavailable = (e) => e.data && e.data.size && parts.push(e.data);
          rec.onstop = () => {
            stream.getTracks().forEach((t) => t.stop());
            if (this.shadow !== d) return;
            if (d.url) URL.revokeObjectURL(d.url);
            d.url = parts.length ? URL.createObjectURL(new Blob(parts, { type: rec.mimeType || 'audio/webm' })) : null;
            this.shadowDone();
          };
          d.rec = rec;
          rec.start();
        } catch {
          rec = null;
          d.noMic = true;
        }
      }
      if (this.shadow !== d) return;
      this.shadowStatus(rec ? 'Your turn: say it the same way' : 'Your turn: say it aloud', !!rec);
      runMeter();
      clearTimeout(d.timer);
      d.timer = setTimeout(() => {
        if (this.shadow !== d) return;
        if (meter) meter.hidden = true;
        if (rec && rec.state !== 'inactive') rec.stop();
        else this.shadowDone();
      }, ms);
    }

    /** After your turn: your take, then the line, to hear the difference. */
    shadowDone() {
      const d = this.shadow;
      if (!d) return;
      d.rec = null;
      if (this.sessTap) this.sessTap('shadow', {});
      const mine = this.dictEl.querySelector('[data-sh=mine]');
      const cmp = this.dictEl.querySelector('[data-sh=compare]');
      if (mine) mine.hidden = !d.url;
      if (cmp) cmp.hidden = !d.url;
      this.shadowCompare();
    }

    shadowCompare() {
      const d = this.shadow;
      if (!d) return;
      const orig = () => {
        if (this.shadow !== d) return;
        d.phase = 'orig';
        d.at = performance.now();
        this.shadowStatus('The line…');
        this.seek(d.start - 0.05, true);
        if (this.video.paused) this.video.play().catch(() => {});
      };
      if (!d.url) return orig();
      d.phase = 'mine';
      this.shadowStatus('You…');
      this.shadowPlayMine(orig);
    }

    shadowPlayMine(then) {
      const d = this.shadow;
      if (!d || !d.url) return;
      this.video.pause();
      if (this.shadowAudio) this.shadowAudio.pause();
      const a = new Audio(d.url);
      this.shadowAudio = a;
      const next = () => {
        if (this.shadowAudio !== a) return;
        this.shadowAudio = null;
        if (then) then();
        else if (this.shadow === d) this.shadowStatus('Once more (Enter), or the next line');
      };
      a.onended = next;
      a.onerror = next;
      a.play().catch(next);
    }

    shadowAgain() {
      const d = this.shadow;
      if (!d) return;
      this.shadowHalt();
      d.phase = 'listen';
      d.at = performance.now();
      this.shadowStatus('Listen…');
      this.seek(d.start - 0.05, true);
      if (this.video.paused) this.video.play().catch(() => {});
    }

    shadowNext() {
      const d = this.shadow;
      const p = this.primary();
      if (!d || !p) return;
      const i = p.cues.indexOf(d.cue);
      const next = p.cues.slice(i + 1).find((c) => this.cueText(c).trim());
      if (!next) return SL.toast('That was the last line');
      this.startShadow(next);
    }

    /** Stops the recording, your take and the meter, but keeps shadowing on. */
    shadowHalt() {
      const d = this.shadow;
      if (!d) return;
      clearTimeout(d.timer);
      if (d.rec && d.rec.state !== 'inactive') {
        d.rec.onstop = null;
        try {
          d.rec.stop();
          d.rec.stream.getTracks().forEach((t) => t.stop());
        } catch {}
      }
      d.rec = null;
      if (this.shadowAudio) {
        this.shadowAudio.pause();
        this.shadowAudio = null;
      }
      const meter = this.dictEl.querySelector('.shm');
      if (meter) meter.hidden = true;
    }

    stopShadow() {
      if (!this.shadow) return;
      this.shadowHalt();
      if (this.shadow.url) URL.revokeObjectURL(this.shadow.url);
      this.shadow = null;
      this.endSlow();
      this.stage.classList.remove('shadowing');
      this.dictEl.classList.remove('shadow');
      this.dictEl.setAttribute('aria-label', 'Dictation');
      this.dictEl.hidden = true;
      this.dictEl.innerHTML = '';
      this.render(true);
    }

    onShadow(e) {
      e.stopPropagation();
      const b = e.target.closest && e.target.closest('button[data-sh]');
      if (!b) return;
      e.preventDefault();
      const a = b.dataset.sh;
      if (a === 'stop') return this.stopShadow();
      if (a === 'replay') return this.shadowAgain();
      if (a === 'next') return this.shadowNext();
      if (a === 'mine') {
        this.shadowHalt();
        return this.shadowPlayMine();
      }
      if (a === 'compare') {
        this.shadowHalt();
        return this.shadowCompare();
      }
    }

    onShadowKey(e) {
      if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        const b = e.target.closest && e.target.closest('button[data-sh]');
        if (b && b.dataset.sh !== 'replay') return b.click();
        return this.shadowAgain();
      }
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        return this.stopShadow();
      }
    }

    // ---------------------------------------------------------------- a live stream's lines
    // Subtitles made from a live stream's sound (made.js). There is nothing to wind back to, so
    // replay, slower, loop and cards take the line from memory (replay.js), the last 90 seconds.

    /** The subtitles made from this video's sound, if any. */
    madeTrack() {
      for (const t of SL.Tracks.map.values()) if (t.made) return t;
      return null;
    }

    /** Are the lines on screen a live stream's? */
    onAir() {
      const p = this.primary();
      if (!p || !p.live || !p.made) return false;
      if (!p.air && this.video.duration > 1e7) p.air = true; // it stays one when the stream ends
      return !!p.air;
    }

    /** Lines without times of their own to go to (read off the screen, or a live stream's). */
    stuck(p) {
      return p.live && !(p.made && !this.onAir());
    }

    /** What is streaming here: { name, title }. */
    stream() {
      if (!this.onAir()) return {};
      const i = (SL.Stream && SL.Stream.info()) || {};
      const text = (sel) => ((document.querySelector(sel) || {}).textContent || '').trim();
      const twitch = this.site.id === 'twitch';
      return {
        name: i.name || i.channel || (twitch ? document.title.replace(/^\(\d+\+?\)\s*/, '').replace(/\s*[-–]\s*Twitch\s*$/, '').trim() : ''),
        title: i.title || (twitch ? text('[data-a-target="stream-title"]') : ''),
      };
    }

    /** The line S means: the one heard again just now, else the last finished one. */
    airLine() {
      const p = this.primary();
      const was = this.again || (this.heard && performance.now() - this.heard.at < 4000 ? this.heard : null);
      if (was && p.cues.includes(was.cue)) return was.cue;
      for (let i = p.cues.length - 1; i >= 0; i--) if (!p.cues[i].draft) return p.cues[i];
      return null;
    }

    /** Previous line / this line / next line, on a live stream. */
    airJump(dir) {
      const p = this.primary();
      let c = this.airLine();
      if (dir && c) {
        c = p.cues[p.cues.lastIndexOf(c) + dir] || null;
        // After the last line: back to the stream.
        if (dir > 0 && (!c || c.draft || !(this.again || this.heard))) return this.stopAgain();
      }
      return this.hear(c, { slow: !!(dir && this.again && this.again.slow) });
    }

    /** Hear a line of a live stream again, over the stream. o: { slow, loop } */
    async hear(cue, o = {}) {
      const p = this.primary();
      const i = cue ? p.cues.lastIndexOf(cue) : -1;
      if (i < 0 || cue.draft) return SL.toast('No line to hear again yet');
      const me = (this.again = { cue, loop: !!o.loop, slow: !!o.slow, n: 1 });
      const rate = o.slow ? Math.max(0.3, Math.min(1, +SL.S.slowRate || 0.7)) : 1;
      clearTimeout(this.loopTimer);
      this.loopTimer = 0;
      // A little around it, but not the line before.
      const prev = p.cues[i - 1];
      const gap = prev && prev.end <= cue.start ? cue.start - prev.end : prev ? 0 : 1;
      const play = () =>
        SL.Replay.play(cue.start, cue.end, {
          video: this.video,
          speed: rate,
          before: cue.rough ? ROUGH : Math.min(0.35, 0.1 + gap),
          after: 0.3,
          hold: me.loop, // the stream stays low between two passes
          onEnd: () => {
            if (this.again !== me || this.destroyed) return;
            if (!me.loop) {
              this.heard = { cue, at: performance.now() };
              return this.airShow(null);
            }
            const wait = Math.max(0, Math.min(5, SL.S.loopGap != null ? +SL.S.loopGap : 1));
            this.loopTimer = setTimeout(async () => {
              this.loopTimer = 0;
              if (this.again !== me || this.destroyed) return;
              me.n++;
              this.showLoop();
              if (!(await play()) && this.again === me) this.stopAgain('The line is too long ago to hear again');
            }, wait * 1000);
          },
        });
      this.airShow(me);
      const ok = await play();
      if (this.again !== me) return false;
      if (!ok) {
        this.stopAgain();
        SL.toast(SL.Replay.has(cue.start, cue.end) ? 'This line can’t be played here' : 'Only the last minute and a half of a live stream can be heard again');
        return false;
      }
      if (o.loop) SL.toast(`Looping this line${SL.S.keyLoop ? ` · ${SL.keyLabel(SL.S.keyLoop)} to stop` : ''}`);
      else if (o.slow) SL.toast(`Slower: ${Math.round(rate * 100)} %`);
      return true;
    }

    stopAgain(say) {
      if (!this.again) return;
      clearTimeout(this.loopTimer);
      this.loopTimer = 0;
      SL.Replay.stop();
      this.airShow(null);
      if (say) SL.toast(say);
    }

    /** The line heard again is the one on screen, and its button is lit. */
    airShow(a) {
      this.again = a;
      const b = this.rpBtn;
      const k = SL.S.keyReplay ? ` (${SL.keyLabel(SL.S.keyReplay)})` : '';
      const label = `Hear the line again, over the stream${k}`;
      b.classList.toggle('on', !!a && !a.loop);
      b.setAttribute('aria-pressed', String(!!a && !a.loop));
      b.title = label;
      b.setAttribute('aria-label', label);
      this.showLoop();
      if (!this.destroyed) this.render(true);
    }

    /**
     * The finished line a half-written one became (a word was clicked in it): waits for it. Told by
     * its words, not its time, which is only rough until the line is finished. null: it never came,
     * or the engine heard something else after all.
     */
    async finished(cue, word) {
      if (!cue || !cue.draft) return cue;
      const w = String(word || '').toLocaleLowerCase();
      const was = this.cueText(cue);
      for (let t = 0; t < 60 && !this.destroyed; t++) {
        const p = this.primary();
        if (!p) return null;
        let best = null;
        let top = 0.5;
        for (const c of p.cues.slice(-12)) {
          if (c.draft || c.end < cue.start - 3) continue;
          const text = this.cueText(c);
          const like = SL.Replay.like(was, text) + (w && text.toLocaleLowerCase().includes(w) ? 0.3 : 0);
          if (like > top) [best, top] = [c, like];
        }
        if (best) return best;
        await new Promise((r) => setTimeout(r, 250));
      }
      return null;
    }

    /** Picture and sound of a live stream's line, from when it was said. The stream plays on. */
    async captureAir(cue, opts, padS, padE) {
      const out = {};
      const R = SL.Replay;
      const whole = await this.finished(cue);
      if (!whole) return { imageErr: opts.image ? 'the line was never finished' : undefined, audioErr: opts.audio ? 'the line was never finished' : undefined };
      cue = whole;
      // Its exact times come once the speaker stops for breath. Not yet: rather too much than half of it.
      for (let t = 0; t < 40 && cue.rough; t++) await new Promise((r) => setTimeout(r, 250));
      const early = cue.rough ? ROUGH : 0;
      const gone = 'only the last minute and a half of a live stream is kept';
      if (opts.image) {
        try {
          out.image = opts.now ? await this.screenshot(null) : await brightest(R.frames(cue.start - early, isFinite(cue.end) ? cue.end : cue.start + 2));
        } catch (e) {
          out.imageErr = String((e && e.message) || e);
        }
        if (!out.image) {
          delete out.image;
          out.imageErr = out.imageErr || gone;
        }
      }
      if (opts.audio) {
        const url = isFinite(cue.end) ? R.clip(cue.start, cue.end, padS + early, padE) : null;
        if (url) out.audio = { data: url.slice(url.indexOf(',') + 1), ext: 'wav' };
        else {
          const t = this.tape && isFinite(cue.end) ? this.tape.clip(cue.start - padS, cue.end + padE, [cue.start, cue.end]) : null;
          if (t) out.audio = t;
          else out.audioErr = gone;
        }
      }
      return out;
    }

    /** Every second: a picture for cards, the text to keep, and whether the stream is over. */
    airTick() {
      if (this.destroyed) return;
      const v = this.video;
      const t = this.madeTrack();
      const air = this.onAir();
      this.stage.classList.toggle('air', air);
      const playing = !v.paused && !v.seeking && v.readyState >= 3;
      if (t && t.live && playing && !document.hidden && SL.S.ankiScreenshot && SL.Replay.frame && SL.Made.run && !SL.Made.ad() && v.duration > 1e7) this.airFrame();
      if (this.scribe && this.scribe.track !== t) {
        this.scribe.save(); // the page moved on
        this.scribe = null;
      }
      if (t && t.cues.length && (this.scribe = this.scribeFor(t))) {
        this.scribe.see();
        this.scribeN = (this.scribeN || 0) + 1;
        if (this.scribeN % 20 === 4 || (v.paused && this.scribeN % 5 === 0)) this.scribe.save();
      }
      // The stream went offline: its player may only stop, without an 'ended'.
      if (air && !playing) {
        this.airOff = (this.airOff || 0) + 1;
        const i = SL.Stream && SL.Stream.info();
        if (this.airOff >= 20 && this.airOff % 10 === 0 && (v.ended || (i && i.live === false))) this.recapMaybe();
      } else this.airOff = 0;
    }

    airFrame() {
      const v = this.video;
      const w = Math.min(SL.S.ankiImageWidth || 640, v.videoWidth || 0);
      if (!w || this.airBusy) return;
      try {
        const c = (this.airCanvas = this.airCanvas || document.createElement('canvas'));
        const h = Math.round((w * v.videoHeight) / v.videoWidth);
        if (c.width !== w || c.height !== h) {
          c.width = w;
          c.height = h;
        }
        c.getContext('2d', { alpha: false }).drawImage(v, 0, 0, w, h);
        const at = v.currentTime;
        const n = v.played.length; // (the clock may start again before the picture is ready)
        this.airBusy = true;
        c.toBlob(
          (b) => {
            this.airBusy = false;
            if (b && !this.destroyed && v.played.length === n) SL.Replay.frame(at, b);
          },
          'image/jpeg',
          0.82
        );
      } catch {
        this.airBusy = false; // a page that doesn't let its picture be read: cards without one
      }
    }

    /** Writes the made lines down (shared/transcripts.js), or null when that is off here. */
    scribeFor(t) {
      let off = SL.S.madeTranscripts === false || (SL.S.disabledSites || []).includes(location.hostname) || !SL.Scribe;
      try {
        if (SL.api.extension && SL.api.extension.inIncognitoContext) off = true;
      } catch {}
      const key = this.videoKey();
      let m = null;
      const meta = () => {
        // Once the page has moved on, what it was before.
        if (m && (this.destroyed || this.videoKey() !== key || SL.Tracks.get(t.id) !== t)) return m;
        const st = this.stream();
        return (m = { key, lang: t.lang, native: SL.normLang(SL.S.nativeLang), url: this.shareUrl(null), name: st.name || '', title: st.title || (st.name ? '' : this.title()) });
      };
      const o = {
        live: t.live && this.video.duration > 1e7,
        time: () => this.video.currentTime,
        text: (c) => this.cueText(c),
        translation: (c) => (this.primary() === t ? this.translationFor(c) : this.machine.get(c)) || '',
        meta,
        // (kept only where that is wanted: the lines are still written down for saving to a file)
        send: (type, d) => (off ? Promise.reject(new Error('off')) : SL.send(type, d)),
      };
      if (!t.scribe) {
        if (!SL.Scribe) return null;
        if (t.live && !isFinite(this.video.currentTime)) return null;
        t.scribe = new SL.Scribe(t, o);
        t.scribeBy = this;
        meta();
      } else if (t.scribeBy !== this || t.scribeOff !== off) {
        delete o.live;
        Object.assign(t.scribe, o); // another player on the same page, or the setting changed
        t.scribeBy = this;
      }
      t.scribeOff = off;
      return t.scribe;
    }

    /** The whole text on its own page (Library → History), or in the subtitle browser when it isn't kept. */
    async openTranscript() {
      const t = this.madeTrack();
      const sc = t && this.scribeFor(t);
      if (sc && !t.scribeOff) {
        await sc.save();
        if (sc.saved) return this.openPage('library/library.html#history/streams/' + sc.id);
      }
      return this.togglePanel(true);
    }

    /** Shift+S: the line again, slower; normal speed comes back when it ends. */
    slowReplay() {
      if (this.onAir()) return this.hear(this.airLine(), { slow: true });
      const c = (this.lineLoop && { start: this.lineLoop.start, end: this.lineLoop.end }) || this.lineAt();
      if (!c) return;
      const v = this.video;
      this.endSkip();
      const base = this.slow ? this.slow.base : v.playbackRate || 1;
      const rate = Math.max(0.3, Math.min(1, +SL.S.slowRate || 0.7));
      this.slow = { base, start: c.start, end: c.end, rate, at: performance.now() };
      v.playbackRate = Math.min(base, rate);
      this.seek(c.start - 0.05, true);
      SL.toast(`Slower: ${Math.round(rate * 100)} %`);
    }

    endSlow() {
      const s = this.slow;
      if (!s) return;
      this.slow = null;
      if (Math.abs((this.video.playbackRate || 1) - Math.min(s.base, s.rate)) < 0.01) this.video.playbackRate = s.base;
    }

    loopCheck() {
      const lp = this.lineLoop;
      const s = this.slow;
      if (!lp && !s) return;
      const v = this.video;
      const t = this.time();
      const span = lp || s;
      // Just sent back to the start: some sites seek a moment later (Netflix), so wait for it.
      if (performance.now() - (span.at || 0) < 700) return;
      // Left the line (a seek, the previous/next line keys): a loop follows to that line; a slow
      // replay ends.
      if (t < span.start - 1.5 || t > span.end + 2.5) {
        if (s && (!lp || s.start !== lp.start)) this.endSlow();
        if (lp) {
          const c = this.lineAt();
          if (c && t >= c.start - 0.5 && t <= c.end + 0.5) {
            lp.start = c.start;
            lp.end = c.end;
            lp.n = 1;
            lp.at = performance.now();
            this.showLoop();
          } else this.stopLoop(true);
        }
        return;
      }
      // The last line may end after the video does: the end of the video is the end of the line.
      const ended = this.endedIn(span);
      if (v.paused && !(lp && ended)) return;
      if (lp) {
        // Stops a hair before the line ends, so it stays on screen while you say it back.
        if (t < lp.end - 0.06 && !ended) return;
        if (this.loopTimer) return;
        // A pause to say it back, then the line again.
        v.pause();
        // A late check (a busy page) went past the line's end: step back into it, so it stays on screen.
        if (t >= lp.end - 0.02 && !ended) this.seek(lp.end - 0.1, false);
        const gap = Math.max(0, Math.min(5, SL.S.loopGap != null ? +SL.S.loopGap : 1));
        this.loopTimer = setTimeout(() => {
          this.loopTimer = 0;
          if (this.lineLoop !== lp || this.destroyed) return;
          lp.n++;
          lp.at = performance.now();
          if (this.slow) this.slow.at = lp.at;
          this.showLoop();
          this.seek(lp.start - 0.05, true);
        }, gap * 1000);
        return;
      }
      if (t >= span.end + 0.08) this.endSlow();
    }

    modeCheck() {
      // Acts only when normal playback crosses a line edge (not right after a seek).
      if (this.lineLoop || this.dict || this.shadow) return; // a looped, dictated or shadowed line plays through; they stop it themselves
      const v = this.video;
      // Mid-seek: the time moved by a jump, not by playing (Netflix seeks a moment after it is
      // asked, so the seek can land between two checks and look like playback across a line's end).
      if (v.seeking) {
        this.apPrev = null;
        return;
      }
      const t = this.time();
      const prev = this.apPrev;
      this.apPrev = t;
      if (v.paused || this.recording || prev == null || t < prev || t - prev > 1.5) return;
      const p = this.primary();
      if (!p || p.live || !p.cues.length) return;
      const f = modeFlags(SL.S);
      if (f.after) {
        const i = bsearch(p.cues, t);
        const c = i >= 0 ? p.cues[i] : null;
        if (c && prev < c.end - 0.12 && t >= c.end - 0.12 && t < c.end + 0.6 && this.lastAutoPause !== i && this.cueCounts(c)) {
          this.lastAutoPause = i;
          if (f.rewind) {
            // Heard once: back to the start of the line, stopped, and the next pass plays through.
            this.autoPause(i, 'after');
            this.keepAP = i;
            this.holdSeek = true;
            this.seek(c.start - 0.05, false);
          } else this.autoPause(i, 'after');
          return;
        }
      }
      if (f.before) {
        const lead = 0.1 + 0.06 * (v.playbackRate || 1);
        const j = bsearch(p.cues, t + lead);
        const c = j >= 0 ? p.cues[j] : null;
        if (c && prev < c.start - lead && t >= c.start - lead && this.lastBefore !== j && this.cueCounts(c)) {
          this.lastBefore = j;
          this.autoPause(j, 'before', f.before);
        }
      }
    }

    autoPause(i, kind, show) {
      const v = this.video;
      this.selfPausedAt = performance.now();
      this.hold = { i, kind, show: show || '' };
      v.pause();
      this.lastKey = '';
      this.render(true);
      this.updateChrome();
      clearTimeout(this.unpauseTimer);
      const n = +SL.S.unpauseAfter || 0;
      if (n > 0) {
        const h = this.hold;
        this.showWait(n);
        this.unpauseTimer = setTimeout(() => {
          this.showWait(0);
          if (this.hold === h && v.paused && !SL.Card.isOpen() && !this.sheetOpen && !this.subsHovered()) v.play().catch(() => {});
        }, n * 1000);
      }
    }

    /** Play on after a stop (settings.unpauseAfter): a thin bar under the line runs out until the
     *  video plays on by itself, so the wait is seen. 0 takes it away. */
    showWait(sec) {
      const el = this.stage && this.stage.querySelector('.sl-wait');
      if (!el) return;
      el.hidden = !sec;
      el.style.animation = 'none';
      if (!sec) return;
      void el.offsetWidth; // from full again
      el.style.animation = `sl-wait ${sec}s linear forwards`;
    }

    releaseHold() {
      clearTimeout(this.unpauseTimer);
      this.showWait(0);
      if (!this.hold) return;
      this.hold = null;
      this.lastKey = '';
      if (this.stage) this.stage.classList.remove('hold-sec');
    }

    /** The user (or the page) paused: optionally open the first new word of the line. */
    onPaused() {
      const S = SL.S;
      if (!S.autoLookupOnPause || this.recording || this.lookupPaused || this.hoverPaused) return;
      if (this.hold && this.hold.show === 'secondary') return; // the line is hidden on purpose
      clearTimeout(this.autoLookTimer);
      this.autoLookTimer = setTimeout(() => {
        if (!this.video.paused || SL.Card.isOpen() || this.recording || this.destroyed) return;
        this.lookupNextUnknown(true);
      }, 160);
    }

    showModeChip(id) {
      const m = MODES.find((x) => x[0] === (id || SL.S.playMode || 'default')) || MODES[0];
      this.modeChip.innerHTML = `<b>${esc(m[1])}</b><span>${esc(m[2])}</span>`;
      this.modeChip.hidden = false;
      this.modeChip.classList.add('show');
      clearTimeout(this.chipTimer);
      this.chipTimer = setTimeout(() => {
        this.modeChip.classList.remove('show');
        this.chipTimer = setTimeout(() => (this.modeChip.hidden = true), 200);
      }, 2000);
    }

    // ---------------------------------------------------------------- parts with no dialogue
    skipCheck() {
      const S = SL.S;
      const mode = S.skipSilence;
      const v = this.video;
      const p = this.primary();
      if (!mode || mode === 'off' || v.paused || this.recording || this.hold || !p || p.live || !p.cues.length || SL.Card.isOpen()) return this.endSkip();
      const t = this.time();
      const active = cuesAt(p.cues, t).some((i) => this.cueText(p.cues[i]).trim());
      if (active) return this.endSkip();
      let j = bsearch(p.cues, t) + 1;
      while (j < p.cues.length && !this.cueText(p.cues[j]).trim()) j++;
      const next = p.cues[j];
      const gap = next ? next.start - t : (v.duration || 0) - v.currentTime;
      if (!isFinite(gap)) return;
      if (this.skipping) {
        if (gap < 0.35 + 0.07 * this.skipping.rate) this.endSkip();
        return;
      }
      if (gap <= 1.5) return;
      if (mode === 'jump') {
        // Sites that seek through the page (Netflix) land a moment later: ask once, not every frame.
        if (next && performance.now() > (this.skipJumpUntil || 0)) {
          this.skipJumpUntil = performance.now() + 800;
          this.seek(next.start - 0.3, false);
        }
        return;
      }
      const rate = Math.max(1, Math.min(16, +mode || 2));
      this.skipping = { base: v.playbackRate || 1, rate };
      v.playbackRate = rate;
      this.stage.classList.add('skipping');
    }

    endSkip() {
      const s = this.skipping;
      if (!s) return;
      this.skipping = null;
      // Leave a speed the user chose meanwhile alone.
      if (this.video.playbackRate === s.rate) this.video.playbackRate = s.base;
      if (this.stage) this.stage.classList.remove('skipping');
    }

    // ---------------------------------------------------------------- navigation
    seek(t, play) {
      this.rawSeek(t + (SL.S.subtitleDelay || 0), play);
    }

    rawSeek(t, play) {
      t = Math.max(0, t);
      if (!this.holdSeek) this.lastAutoPause = -1;
      this.apPrev = null;
      if (this.site.pageSeek) {
        SL.page.call('seek', { time: t }).then((ok) => {
          if (!ok) this.video.currentTime = t;
          if (play) this.video.play().catch(() => {});
        });
      } else {
        this.video.currentTime = t;
        if (play) this.video.play().catch(() => {});
      }
    }

    jump(dir) {
      const p = this.primary();
      if (this.onAir()) return this.airJump(dir);
      if (!p || !p.cues.length || this.stuck(p)) return;
      // Stopped before a line: "next" / "replay" play the line that is waiting.
      if (this.hold && this.hold.kind === 'before' && dir >= 0 && this.video.paused) {
        this.video.play().catch(() => {});
        return;
      }
      this.endSkip();
      const t = this.time();
      const ok = (i) => this.cueCounts(p.cues[i]);
      let i = bsearch(p.cues, t);
      if (i > 0 && p.cues[i].draft) i--; // (made from the sound: the line still being written)
      if (dir === 0) {
        if (i < 0) i = 0;
        this.seek(p.cues[i].start - 0.05, true);
        return;
      }
      if (dir < 0) {
        if (i >= 0 && t - p.cues[i].start > 1.2 && ok(i)) {
          this.seek(p.cues[i].start - 0.05, true);
          return;
        }
        let j = Math.max(0, i - 1);
        while (j > 0 && !ok(j)) j--;
        i = j;
      } else {
        let j = i + 1;
        while (j < p.cues.length - 1 && !ok(j)) j++;
        i = Math.min(p.cues.length - 1, j);
        if (p.cues[i].draft) return;
      }
      this.seek(p.cues[i].start - 0.05, true);
    }

    seekBy(sec) {
      const v = this.video;
      this.endSkip();
      this.rawSeek(Math.max(0, Math.min((v.duration || Infinity) - 0.1, v.currentTime + sec)), false);
    }

    // ---------------------------------------------------------------- words
    onWordClick(e) {
      // the translation under an expression: the expression, whole
      const xp = e.target.closest('.xp > .gl') && e.target.closest('.xp');
      if (xp) {
        e.preventDefault();
        e.stopPropagation();
        this.lookupAt(+xp.dataset.c, +xp.dataset.t, xp.getBoundingClientRect(), 'click', +xp.dataset.e);
        return;
      }
      const span = e.target.closest('.w');
      if (!span) return;
      e.preventDefault();
      e.stopPropagation();
      this.lookup(span, 'click');
    }

    hoverMode() {
      return !!(SL.S.hoverLookup || SL.S.lookupTrigger === 'hover');
    }

    onWordHover(e) {
      const span = e.target.closest('.w');
      clearTimeout(this.hoverTimer);
      if (!span || !this.hoverMode()) return;
      if (SL.S.hoverLookupUnknownOnly) {
        const p = this.primary();
        const tok = p && this.tokenAt(+span.dataset.c, +span.dataset.t);
        const s = tok ? SL.Words.status(tok.k) : 0;
        if (s === SL.Words.KNOWN || s === SL.Words.IGNORED) return;
      }
      const cur = SL.Card.isOpen() && SL.Card.current && SL.Card.current();
      if (cur && cur.cue && cur.player === this && cur.index === +span.dataset.t) return;
      this.hoverTimer = setTimeout(() => {
        if (span.isConnected && span.matches(':hover')) this.lookup(span, 'hover');
      }, 250);
    }

    tokenAt(ci, ti) {
      const p = this.primary();
      const cue = p && p.cues[ci];
      return cue ? this.tokens(cue, p.lang)[ti] : null;
    }

    /** The word under the pointer in the subtitles or the subtitle browser: { ci, ti, tok } or null. */
    hoveredWord() {
      const span = this.pEl.querySelector('.w:hover') || (this.panelOpen ? this.plist.querySelector('.w:hover') : null) || (SL.Flow ? SL.Flow.word() : null);
      if (!span) return null;
      const ci = +span.dataset.c;
      const ti = +span.dataset.t;
      const tok = this.tokenAt(ci, ti);
      return tok ? { ci, ti, tok } : null;
    }

    /** The line on screen: the player's own, or the Mac app's flowing lyrics' (mac/web/flow.js). */
    lineEl() {
      return (SL.Flow && SL.Flow.line()) || this.pEl;
    }

    subsHovered() {
      const f = SL.Flow && SL.Flow.line();
      return (f || this.subsEl).matches(':hover');
    }

    lookup(span, how) {
      const ci = +span.dataset.c;
      const ti = +span.dataset.t;
      this.lookupAt(ci, ti, span.getBoundingClientRect(), how);
    }

    /** Options for the lookup card about a line (word optional: the line itself). */
    lineCtx(cue, ti, end) {
      const p = this.primary();
      const toks = this.tokens(cue, p.lang);
      const ctx = {
        lang: p.lang,
        native: SL.S.nativeLang,
        sentence: this.cueText(cue).replace(/\s*\n\s*/g, ' ').trim(),
        tokens: toks,
        player: this,
        cue,
        title: this.title(),
        url: this.shareUrl(cue),
        sentenceTr: this.translationFor(cue) || '',
        live: this.onAir(), // there is no moment to go back to
      };
      if (ti != null && toks[ti]) {
        ctx.word = toks[ti].t;
        ctx.index = ti;
        if (end > ti && toks[end]) ctx.end = end; // a few words (an expression)
      } else ctx.word = '';
      return ctx;
    }

    lookupAt(ci, ti, rect, how, end) {
      const p = this.primary();
      if (!p) return;
      const cue = p.cues[ci];
      if (!cue || !this.tokens(cue, p.lang)[ti]) return;
      if (!rect) {
        const line = this.lineEl();
        const span = line.querySelector(`.w[data-c="${ci}"][data-t="${ti}"]`);
        rect = span ? span.getBoundingClientRect() : line.getBoundingClientRect();
      }
      let paused = false;
      if (how !== 'auto' && SL.S.pauseOnLookup && !this.video.paused) {
        this.selfPausedAt = performance.now();
        this.video.pause();
        paused = true;
      }
      // Hover-paused (pause on hover) counts as ours too: it resumes when the card closes.
      this.lookupPaused = paused || this.lookupPaused;
      SL.Card.open(
        Object.assign(this.lineCtx(cue, ti, end), {
          rect,
          onClose: () => {
            // Closed because this player went (Subling updated or turned off, another video): the video stays as it is.
            if (this.destroyed) return;
            const resume = this.lookupPaused && SL.S.resumeAfterLookup !== false && !this.subsHovered();
            this.lookupPaused = false;
            if (resume && this.video.paused) this.video.play().catch(() => {});
          },
        })
      );
    }

    /** N: the next new word after the open card's word (or the first one of the line). */
    lookupNextUnknown(auto, anyWord) {
      const p = this.primary();
      if (!p) return false;
      const idx = this.curIdx.length ? this.curIdx : [bsearch(p.cues, this.time())].filter((i) => i >= 0 && p.cues[i].end > this.time() - 1);
      if (!idx.length) {
        if (!auto) SL.toast('No line on screen');
        return false;
      }
      const cur = SL.Card.isOpen() && SL.Card.current ? SL.Card.current() : null;
      let fromC = idx[0];
      let fromT = -1;
      if (cur && cur.player === this && cur.cue && p.cues.indexOf(cur.cue) >= 0) {
        fromC = p.cues.indexOf(cur.cue);
        fromT = cur.b != null ? cur.b : cur.index != null ? cur.index : -1;
      }
      const list = [];
      for (const ci of idx) {
        const toks = this.tokens(p.cues[ci], p.lang);
        toks.forEach((t, ti) => t.w && list.push({ ci, ti, t }));
      }
      const pick = (x) => anyWord || SL.Words.status(x.t.k) === SL.Words.NEW;
      const after = list.filter((x) => x.ci > fromC || (x.ci === fromC && x.ti > fromT));
      const hit = after.find(pick) || (anyWord ? list.find(pick) : null);
      if (!hit) {
        if (!auto) SL.toast(anyWord ? 'No words in this line' : 'No more new words in this line');
        return false;
      }
      this.lookupAt(hit.ci, hit.ti, null, auto ? 'auto' : 'key');
      return true;
    }

    onSubsEnter() {
      if (SL.S.pauseOnHover && !this.video.paused && !this.recording && !this.dict && !this.shadow) {
        this.selfPausedAt = performance.now();
        this.video.pause();
        this.hoverPaused = true;
      }
    }

    onSubsLeave() {
      clearTimeout(this.hoverTimer);
      if (this.hoverPaused && !SL.Card.isOpen()) {
        this.video.play().catch(() => {});
      }
      if (!SL.Card.isOpen()) this.hoverPaused = false;
      else this.lookupPaused = this.lookupPaused || this.hoverPaused;
    }

    async setHoveredStatus(status) {
      const h = this.hoveredWord();
      if (!h) return false;
      const p = this.primary();
      await SL.Words.set(h.tok.t, status, p.lang);
      const names = ['New', 'Learning', 'Known', 'Ignored'];
      SL.toast(`${h.tok.t} · ${names[status]}`);
      return true;
    }

    examplesFor(word, exceptCue) {
      const p = this.primary();
      if (!p || !word) return [];
      const k = SL.normWord(word, p.lang);
      const out = [];
      for (const c of p.cues) {
        if (c === exceptCue) continue;
        if (this.cueText(c).toLocaleLowerCase().includes(k)) out.push(c);
        if (out.length >= 6) break;
      }
      return out;
    }

    title() {
      const st = this.stream();
      if (st.name) return st.title ? `${st.name}: ${st.title}` : st.name;
      let t = document.title.replace(/^\(\d+\)\s*/, '').replace(/\s*[-|–]\s*(YouTube|Netflix|Hulu|Disney\+|Prime Video|Max|Crunchyroll)\s*$/i, '');
      return t.trim() || location.hostname;
    }

    shareUrl(cue) {
      try {
        const u = new URL(location.href);
        if (this.site.id === 'youtube' && cue) {
          const v = u.searchParams.get('v');
          if (v) return `https://www.youtube.com/watch?v=${v}&t=${Math.floor(cue.start)}s`;
        }
        if (this.site.id === 'twitch' && this.onAir()) return u.origin + u.pathname;
        return u.href;
      } catch {
        return location.href;
      }
    }

    copyLine() {
      const cue = this.curCue();
      if (!cue) return SL.toast('No line here', 'error');
      const text = this.cueText(cue).replace(/\s*\n\s*/g, ' ').trim();
      this.copyText(text, 'Line copied');
    }

    copyText(text, done) {
      const ok = () => SL.toast(done, 'ok');
      const fallback = () => {
        try {
          const ta = document.createElement('textarea');
          ta.value = text;
          ta.style.cssText = 'position:fixed;left:-9999px;top:0';
          document.body.appendChild(ta);
          ta.select();
          document.execCommand('copy');
          ta.remove();
          ok();
        } catch {
          SL.toast('Could not copy', 'error');
        }
      };
      try {
        if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).then(ok, fallback);
        else fallback();
      } catch {
        fallback();
      }
    }

    // ---------------------------------------------------------------- corner button, toolbar
    onMouseMove(e, ms = 2500) {
      const r = this.video.getBoundingClientRect();
      const path = SL.evPath(e);
      const overUs = path.includes(this.bar) || path.includes(this.subsEl) || path.includes(this.corner);
      const inside = e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
      if (!inside && !overUs) return;
      this.awakeUntil = performance.now() + ms; // the site's own controls are probably showing now
      this.updateChrome();
    }

    // Height (px, from the video's bottom edge) taken by the site's control bar, and whether
    // the controls are showing (null when the site does not tell).
    siteControls(r) {
      const v = this.video;
      if (this.site.id === 'youtube') {
        const pl = v.closest('.html5-video-player');
        const cb = pl && pl.querySelector('.ytp-chrome-bottom');
        const b = cb && cb.getBoundingClientRect();
        if (b && b.height) {
          return {
            h: Math.max(0, Math.min(r.height * 0.4, r.bottom - b.top)),
            shown: v.paused || !pl.classList.contains('ytp-autohide'),
          };
        }
      }
      if (this.site.bottom) {
        const b = this.siteBottom(r);
        if (b) return b;
      }
      if (this.site.id === 'generic') return { h: v.controls ? 48 : Math.max(44, Math.min(96, r.height * 0.1)), shown: null };
      return { h: Math.max(48, Math.min(140, r.height * 0.14)), shown: null };
    }

    /** The site's bottom controls (sites.js `bottom`), measured: how far up from the bottom of the
     *  picture they reach and whether they show now, or null when the page has none of them. */
    siteBottom(r) {
      const now = performance.now();
      if (this._sbAt && now - this._sbAt < 250) return this._sb;
      this._sbAt = now;
      let top = Infinity;
      let seen = false;
      for (const sel of this.site.bottom) {
        for (const el of document.querySelectorAll(sel)) {
          const b = el.getBoundingClientRect();
          if (!b.width || !b.height || b.bottom < r.top + r.height / 2 || b.top > r.bottom + 4 || b.right < r.left || b.left > r.right) continue;
          seen = true;
          if (b.top < top && shownEl(el)) top = b.top;
        }
      }
      this._sb = seen ? { h: top === Infinity ? 0 : Math.max(0, Math.min(r.height * 0.45, Math.round(r.bottom - top))), shown: top !== Infinity } : null;
      return this._sb;
    }

    /**
     * Room for the site's own buttons in the top corners (Netflix's back arrow and report flag,
     * sites.js `top`): the bar starts after them and ends before them, so they stay pressable.
     */
    barRoom(r, now) {
      const sels = this.site.top;
      if (!sels || !sels.length || now < (this._roomAt || 0)) return;
      this._roomAt = now + 700;
      let l = 0;
      let rt = 0;
      for (const sel of sels) {
        for (const el of document.querySelectorAll(sel)) {
          const b = el.getBoundingClientRect();
          if (!b.width || !b.height || b.top > r.top + 90 || b.bottom < r.top || b.right < r.left || b.left > r.right) continue;
          if (b.left + b.width / 2 < r.left + r.width / 2) l = Math.max(l, b.right - r.left + 8);
          else rt = Math.max(rt, r.right - b.left + 8);
        }
      }
      // Never squeeze the bar below half the picture.
      const max = r.width / 4;
      const room = Math.round(Math.min(l, max)) + ',' + Math.round(Math.min(rt, max));
      if (room === this._room) return;
      this._room = room;
      const [a, z] = room.split(',');
      this.stage.style.setProperty('--tb-l', a + 'px');
      this.stage.style.setProperty('--tb-r', z + 'px');
      this.fitBar();
    }

    // Corner button and bar visibility, and room for the site's controls: subtitles move up above
    // them while they show, and back down when the picture is left alone.
    updateChrome() {
      if (this.destroyed || !this.corner) return;
      const S = SL.S;
      const v = this.video;
      const mode = this.bar ? barMode(S) : 'hidden';
      const now = performance.now();
      const r = this.box();
      const awake = now < (this.awakeUntil || 0);
      const barHover = !!this.bar && (this.bar.matches(':hover') || !!this.bar.querySelector(':focus-visible'));
      const paused = v.paused && !this.recording;
      const ctl = this.siteControls(r);
      const chrome = ctl.shown != null ? ctl.shown : paused || awake;
      // The bar (or its folded tab) shows like the site's own controls: while the pointer moves
      // over the picture, while paused, and while the sheet or the subtitle browser is open.
      const barOn = mode !== 'hidden' && (awake || paused || barHover || !!this.pop || this.sheetOpen || this.panelOpen || (mode === 'top' && !!S.toolbarPinned));

      // Corner button: only without the bar, while the pointer moves over the picture.
      const cornerOn = mode === 'hidden' && S.cornerButton !== false && (awake || this.sheetOpen || this.corner.matches(':hover') || this.corner.matches(':focus-visible'));
      if (cornerOn !== this._cornerOn) {
        this._cornerOn = cornerOn;
        this.stage.classList.toggle('corner-on', cornerOn);
      }
      const f = modeFlags(S);
      const hideSubs = (f.hidePlaying || f.showOnPause) && !v.paused && !this.recording;
      if (hideSubs !== this._hideSubs) {
        this._hideSubs = hideSubs;
        this.stage.classList.toggle('m-hide', hideSubs);
      }

      // The line moves up above the site's control bar while it shows.
      const need = chrome ? ctl.h + 8 : 0;
      let lift = Math.max(0, Math.round(need - (r.height * this.linePos().b) / 100));
      // Never move the line out from under the pointer.
      if (this._lift != null && this.subsEl.matches(':hover')) lift = this._lift;

      // The bar's buttons for the open panel and sheet read as pressed.
      const openKey = (this.panelOpen ? 'p' : '') + (this.sheetOpen ? 's' : '');
      if (this.bar && openKey !== this._openKey) {
        this._openKey = openKey;
        const pb = this.bar.querySelector('.tb .comp');
        const sb = this.bar.querySelector('.tb [data-act=sheet].ib');
        pb.classList.toggle('on', this.panelOpen);
        pb.setAttribute('aria-expanded', String(!!this.panelOpen));
        sb.classList.toggle('on', this.sheetOpen);
        sb.setAttribute('aria-expanded', String(!!this.sheetOpen));
      }
      const siteSw = !!(SL.siteSwitch && SL.siteSwitch());
      if (siteSw !== this._siteSw) {
        this._siteSw = siteSw;
        this.stage.classList.toggle('site-sw', siteSw);
      }
      if (barOn) this.barRoom(r, now);
      if (barOn !== this._barOn) {
        this._barOn = barOn;
        this.stage.classList.toggle('bar-on', barOn);
        if (this.bar) this.bar.setAttribute('aria-hidden', String(!barOn));
      }
      if (lift !== this._lift) {
        this._lift = lift;
        this.stage.style.setProperty('--lift', lift + 'px');
      }
      // Messages show just under the bar (or its folded tab) while it is up, not over it.
      let tt = 18;
      if (barOn) {
        const tb = this.bar.querySelector(mode === 'top' ? '.tb' : '.sl-tab').getBoundingClientRect();
        if (tb.bottom > 0 && tb.top < 120) tt = Math.round(tb.bottom + 8);
      }
      if (tt !== this._toastTop) {
        this._toastTop = tt;
        const host = SL.hostEl && SL.hostEl();
        if (host) host.style.setProperty('--toast-top', tt + 'px');
      }
    }

    updateBar() {
      const S = SL.S;
      const key = (k) => (k ? ` (${SL.keyLabel(k)})` : '');
      const tip = (el, text) => {
        if (!el) return null;
        el.title = text;
        el.setAttribute('aria-label', text);
        return el;
      };
      const p = this.primary();
      tip(this.corner, 'Video settings');
      this.corner.classList.toggle('warn', !p);
      this._bmOn = null;
      this.updateBookmarkUi();
      if (!this.bar) return;
      const q = (sel) => this.bar.querySelector(sel);
      // The flag is the language you learn; the stats are about the subtitles on screen.
      const lang = SL.normLang(S.targetLang) || this.lang();
      if (lang !== this._barLang) {
        this._barLang = lang;
        const flag = SL.flagHTML ? SL.flagHTML(lang) : '';
        this.bar.querySelectorAll('.fl').forEach((el) => (el.innerHTML = flag));
      }
      const name = (lang && SL.langName(lang)) || 'Subtitles';
      const other = p && !SL.sameLang(p.lang, lang) ? SL.langName(p.lang) || p.lang : '';
      const tabOnly = !!(SL.tabLang && SL.tabLang());
      q('.tb .lang').classList.toggle('tab', tabOnly);
      if (tabOnly) tip(q('.tb .lang'), `${name} in this tab, like the stream. You are learning ${SL.langName(SL.savedLang())}. Change language`);
      else tip(q('.tb .lang'), `Learning ${name}${!p ? ' (no subtitles found)' : other ? `. No ${name} subtitles here: these are ${other}` : ''}. Change language`);
      q('.tb .lang').classList.toggle('warn', !p || !!other);
      tip(q('.sl-tab'), `${name}: show the bar`);
      const kn = SL.Words.knownIn(lang);
      q('.known b').textContent = kn == null ? '–' : kn.toLocaleString();
      tip(q('.known'), kn == null ? `Your ${name} words` : `${kn.toLocaleString()} ${name} words known. Open your words`);
      // One button for the subtitle browser: it also says how much of these subtitles you understand.
      const comp = q('.comp');
      const showLevel = !!this.stats && S.showComprehension !== false;
      q('.lvl').hidden = q('.pct').hidden = !showLevel;
      comp.classList.toggle('lv', showLevel);
      if (showLevel) {
        const st = this.stats;
        const [lv, lvName] = levelOf(st.pct);
        q('.lvl').textContent = lvName;
        q('.lvl').dataset.lv = lv;
        q('.pct b').textContent = st.pct + '%';
        q('.i1n b').textContent = st.i1.toLocaleString();
        q('.i1n').hidden = !st.i1;
        tip(comp, `${st.pct}% of the words in these subtitles are known, ${st.newWords} new. Open the subtitle browser` + key(S.keyTranscript));
        tip(q('.i1n'), `${st.i1} line${st.i1 === 1 ? ' has' : 's have'} exactly one new word (i+1): the best lines to learn from. Show them`);
      } else {
        tip(comp, 'Subtitle browser: every line of this video' + key(S.keyTranscript));
        q('.i1n').hidden = true;
      }
      q('.kdiv').hidden = false;
      const subsOn = !this.subsHidden && S.subsEnabled !== false;
      const sb = tip(q('[data-act=subs]'), subsOn ? 'Hide Subling subtitles' : 'Show Subling subtitles');
      if (sb.dataset.on !== String(subsOn)) {
        sb.dataset.on = String(subsOn);
        sb.innerHTML = SL.icon(subsOn ? 'eye' : 'eyeOff', 17);
      }
      const m = MODES.find((x) => x[0] === (S.playMode || 'default')) || MODES[0];
      const pm = tip(q('[data-act=playmode]'), `Play mode: ${m[1]}${key(S.keyPlayMode)}`);
      pm.classList.toggle('on', m[0] !== 'default' || !!S.autoPause);
      tip(q('[data-act=addline]'), 'Card for this line' + key(S.keyAddLine));
      tip(q('.tb [data-act=sheet].ib'), 'Video settings and keyboard shortcuts');
      tip(q('[data-act=dashboard]'), 'Open Subling');
      tip(q('[data-act=fold]'), 'Fold the bar into a tab');
      tip(q('[data-act=cc]'), 'Subtitles and translation' + key(S.keyTranslation));
      const pin = !!S.toolbarPinned;
      const pb = tip(q('[data-act=pin]'), pin ? 'The bar stays on screen. Let it fade while playing' : 'Keep the bar on screen');
      if (pb.dataset.on !== String(pin)) {
        pb.dataset.on = String(pin);
        pb.innerHTML = SL.icon(pin ? 'lock' : 'lockOpen', 17);
        pb.classList.toggle('on', pin);
        pb.setAttribute('aria-pressed', String(pin));
      }
      this.updateBmCount();
    }

    /** The bar's bookmark count (opens this video's bookmarks). */
    updateBmCount() {
      const bmc = this.bar && this.bar.querySelector('.bmc');
      if (!bmc) return;
      const nb = this.bookmarks.filter((b) => b.id).length;
      bmc.hidden = !nb;
      bmc.querySelector('.n').textContent = nb;
      bmc.title = `${nb} bookmark${nb === 1 ? '' : 's'} in this video: go back to one`;
      bmc.setAttribute('aria-label', bmc.title);
      this.fitBar();
    }

    /** The bar fits the room it has: what matters least goes first (the i+1 count, then how much
     *  you understand, then the buttons the sheet also has, then the word count), never a cut-off
     *  row of buttons. Measured again when the room or the bar's text changes. */
    fitBar() {
      const top = this.bar;
      const tb = top && top.querySelector('.tb');
      if (!tb || !tb.getClientRects().length) return;
      const sig = top.clientWidth + '|' + tb.textContent + '|' + tb.querySelectorAll('[hidden]').length + '|' + this.stage.className.replace(/\bfit\d\b/g, '');
      if (sig === this._fitSig) return;
      this._fitSig = sig;
      const c = this.stage.classList;
      for (let i = 1; i <= 4; i++) c.remove('fit' + i);
      for (let i = 1; i <= 4 && tb.scrollWidth > tb.clientWidth + 1; i++) c.add('fit' + i);
    }

    /**
     * The bar at the top of the video (settings.toolbar): the language, words known, how hard these
     * subtitles are, the video's switches, every setting and a way to Subling's own pages. 'folded'
     * keeps only a small tab at the top; 'hidden' leaves the corner button (the keys still work).
     */
    syncBar() {
      const want = barMode(SL.S) !== 'hidden';
      if (want === !!this.bar) return;
      this.barOff.forEach((d) => d());
      this.barOff = [];
      if (!want) {
        this.bar.remove();
        this.bar = null;
        this.barBm = null;
        this.pop = null;
        this._openKey = null;
        this._barOn = null;
        this._barLang = null;
        this.stage.classList.remove('bar-on');
        return;
      }
      const ib = (act, icon, extra = '') => `<button class="tbb ib" data-act="${act}"${extra}>${SL.icon(icon, 17)}</button>`;
      const bar = document.createElement('div');
      bar.className = 'sl-top';
      bar.innerHTML = `
          <div class="tb" role="toolbar" aria-label="Subling">
            <button class="tbb lang" data-act="lang" aria-haspopup="dialog" aria-expanded="false"><span class="fl"></span>${SL.icon('chevDown', 12)}</button>
            <button class="tbb tstat known" data-act="words"><b>0</b> known</button>
            <span class="tdiv kdiv" hidden></span>
            <button class="tbb comp" data-act="panel" aria-expanded="false">${SL.icon('list', 16)}<span class="lvl" hidden></span><span class="tstat pct" hidden><b></b> understood</span></button>
            <button class="tbb tstat i1n" data-act="i1" hidden><b></b> i+1 lines</button>
            <span class="sp"></span>
            ${ib('subs', 'eye')}
            ${ib('cc', 'subs', ' aria-haspopup="dialog" aria-expanded="false"')}
            ${ib('playmode', 'autopause', ' aria-haspopup="dialog" aria-expanded="false"')}
            ${ib('addline', 'cards')}
            <span class="bmgrp">${ib('bookmark', 'bookmark', ' aria-pressed="false"')}<button class="tbb bmc" data-act="bmlist" aria-haspopup="dialog" aria-expanded="false" hidden><span class="n"></span>${SL.icon('chevDown', 12)}</button></span>
            ${ib('sheet', 'sliders', ' aria-haspopup="dialog"')}
            ${ib('dashboard', 'open')}
            ${ib('pin', 'lockOpen', ' aria-pressed="false"')}
            <span class="tdiv"></span>
            ${ib('fold', 'chevUp')}
          </div>
          ${SL.HAS_POWER ? powerPill(true) : ''}
          <div class="tpop" role="dialog" hidden></div>
          <button class="sl-tab" data-act="unfold"><span class="fl"></span>${SL.icon('chevDown', 14)}</button>`;
      this.stage.insertBefore(bar, this.hint);
      this.bar = bar;
      this.barBm = bar.querySelector('[data-act=bookmark]');
      // a new width (the window, the site's buttons beside it): fit the bar again
      if (typeof ResizeObserver === 'function') {
        const ro = new ResizeObserver(() => this.fitBar());
        ro.observe(bar);
        this.barOff.push(() => ro.disconnect());
      }
      this._barOn = null;
      this._barLang = null;
      this._openKey = null;
      const on = (type, fn) => {
        bar.addEventListener(type, fn);
        this.barOff.push(() => bar.removeEventListener(type, fn));
      };
      on('click', (e) => this.onBar(e));
      on('mousedown', (e) => {
        e.stopPropagation();
        if (e.button === 0 && e.target.closest && e.target.closest('button')) e.preventDefault();
      });
      on('dblclick', (e) => e.stopPropagation());
      on('wheel', (e) => e.stopPropagation());
      on('input', (e) => e.target.matches('.tpop input[type=search]') && this.renderPop());
      // The play-mode menu's switches.
      on('change', (e) => {
        const t = e.target;
        if (t.matches && t.matches('.tpop input[data-pset]')) SL.setSettings({ [t.dataset.pset]: t.checked });
      });
      on('keydown', (e) => {
        if (e.key === 'Escape' && this.pop) {
          e.preventDefault();
          e.stopPropagation();
          this.closePop(true);
        } else if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && e.target.matches('.tpop input')) {
          e.preventDefault();
          this.movePop(e.key === 'ArrowDown' ? 1 : -1);
        } else if (e.key === 'Enter' && e.target.matches('.tpop input')) {
          e.preventDefault(); // focus goes back to the flag: Enter must not press it too
          const first = this.bar.querySelector('.tpop [data-code]');
          if (first) this.pickLang(first.dataset.code, true);
        }
      });
      // A press anywhere else closes the open menu.
      const away = (e) => {
        if (!this.pop) return;
        const path = SL.evPath(e);
        if (!path.includes(this.bar.querySelector('.tpop')) && !path.some((el) => el && el.classList && el.classList.contains('tbb') && POP_ACTS[el.dataset.act])) this.closePop();
      };
      document.addEventListener('pointerdown', away, true);
      this.barOff.push(() => document.removeEventListener('pointerdown', away, true));
      on('focusin', () => this.updateChrome());
      on('focusout', () => setTimeout(() => this.updateChrome()));
      this.updateBar();
    }

    onBar(e) {
      // A press in a menu (a switch's label too) stays out of the page: the site's player must not pause or play.
      if (e.target.closest('.tpop')) e.stopPropagation();
      const b = e.target.closest('[data-act],[data-code],[data-bm],[data-trk],[data-cc],[data-pmode],[data-pun],[data-pm]');
      if (!b) return;
      e.stopPropagation();
      e.preventDefault();
      if (b.dataset.code) return this.pickLang(b.dataset.code, e.detail === 0); // detail 0: Enter or Space
      if (b.dataset.trk) {
        if (b.dataset.trk === 'primary') this.userPrimary = b.dataset.id || null;
        else this.userSecondary = b.dataset.id || null;
        this.onTracks();
        this.closePop(e.detail === 0);
        return;
      }
      if (b.dataset.cc === 'load') {
        this.closePop();
        this.loadFor = '';
        this.fileInput.value = '';
        return this.fileInput.click();
      }
      if (b.dataset.cc && b.dataset.cc.startsWith('tr-')) {
        const mode = b.dataset.cc.slice(3);
        SL.setSettings({ translationMode: mode, hideSecondary: false }).then(() => this.pop === 'cc' && this.renderPop());
        return;
      }
      if (b.dataset.cc === 'sheet') {
        this.closePop();
        return this.toggleSheet(true);
      }
      if (b.dataset.cc === 'made-start') {
        this.closePop(e.detail === 0);
        return SL.makeSubs.start();
      }
      if (b.dataset.cc === 'recap') {
        this.closePop();
        return this.recapNow();
      }
      if (b.dataset.cc === 'made-stop') return SL.makeSubs.stop();
      if (b.dataset.cc === 'made-auto') {
        const list = (SL.S.madeSites || []).filter((x) => x !== location.hostname);
        if (list.length === (SL.S.madeSites || []).length) list.push(location.hostname);
        SL.setSettings({ madeSites: list }).then(() => this.pop === 'cc' && this.renderPop());
        return;
      }
      if (b.dataset.cc === 'made-delay') {
        SL.Delay.choose(SL.Delay.seconds() ? 0 : 5).then(() => this.pop === 'cc' && this.renderPop());
        return;
      }
      if (b.dataset.bm) return this.onBmPop(b.dataset.bm, +b.dataset.i);
      if (b.dataset.pmode) return this.setMode(b.dataset.pmode, false); // the menu stays open and shows the choice
      if (b.dataset.pun) return SL.setSettings({ unpauseAfter: +b.dataset.pun });
      if (b.dataset.pm === 'sheet') {
        this.closePop();
        return this.toggleSheet(true);
      }
      this.action(b.dataset.act, b);
    }

    // ---------------------------------------------------------------- bar menus
    /** Opens (or closes, when it is already open) one of the bar's menus: 'lang' or 'bm'. */
    togglePop(kind) {
      if (!this.bar) return;
      if (this.pop === kind) return this.closePop(true);
      if (this.sheetOpen) this.toggleSheet(false);
      this.pop = kind;
      this.popQuery = '';
      this.popLangs = null;
      const el = this.bar.querySelector('.tpop');
      el.hidden = false;
      el.dataset.kind = kind;
      el.setAttribute('aria-label', { lang: 'Learning language', bm: 'Bookmarks in this video', cc: 'Subtitle tracks', pm: 'Play mode' }[kind]);
      this.bar.querySelectorAll('[data-act=lang],[data-act=bmlist],[data-act=cc],[data-act=playmode]').forEach((b) => b.setAttribute('aria-expanded', String(POP_ACTS[b.dataset.act] === kind)));
      this.renderPop(true);
      this.placePop();
      if (kind === 'lang') {
        // The languages you have words in (their word lists are "w:<lang>").
        const st = SL.api.storage.local;
        const got = st.getKeys ? st.getKeys() : st.get(null).then((o) => Object.keys(o));
        Promise.resolve(got)
          .then((keys) => {
            if (this.pop !== 'lang') return;
            this.popLangs = keys.filter((k) => k.startsWith('w:')).map((k) => k.slice(2));
            this.renderPop();
          })
          .catch(() => {});
      }
      this.updateChrome();
    }

    /** An arrow key on a play mode: the next (or first, last) mode is picked and takes the focus. */
    stepMode(from, key) {
      const radios = [...from.closest('[role=radiogroup]').querySelectorAll('[data-pmode]')];
      const i = radios.indexOf(from);
      const n = radios.length;
      const rtl = getComputedStyle(from).direction === 'rtl';
      const back = key === 'ArrowUp' || key === (rtl ? 'ArrowRight' : 'ArrowLeft');
      const next = key === 'Home' ? radios[0] : key === 'End' ? radios[n - 1] : radios[(i + (back ? n - 1 : 1)) % n];
      radios.forEach((r) => (r.tabIndex = r === next ? 0 : -1));
      try {
        next.focus({ preventScroll: false });
      } catch {}
      this.setMode(next.dataset.pmode, false); // the menu draws again with the focus kept on it
      return true;
    }

    /** ↑ ↓ through the open menu's search field, rows and links (a radio group is one stop: its choice). */
    movePop(dir) {
      const el = this.bar && this.bar.querySelector('.tpop');
      if (!el || el.hidden) return false;
      const items = [...el.querySelectorAll('input, .pi, .bgo, .plink')].filter((x) => x.offsetParent && (x.getAttribute('role') !== 'radio' || x.tabIndex === 0));
      if (!items.length) return false;
      const i = items.indexOf(this.bar.getRootNode().activeElement);
      const next = items[i < 0 ? (dir > 0 ? 0 : items.length - 1) : Math.max(0, Math.min(items.length - 1, i + dir))];
      try {
        next.focus({ preventScroll: false });
      } catch {}
      return true;
    }

    closePop(refocus) {
      if (!this.pop || !this.bar) return;
      const kind = this.pop;
      this.pop = null;
      const el = this.bar.querySelector('.tpop');
      el.hidden = true;
      el.innerHTML = '';
      this.bar.querySelectorAll('[data-act=lang],[data-act=bmlist],[data-act=cc],[data-act=playmode]').forEach((b) => b.setAttribute('aria-expanded', 'false'));
      if (refocus) {
        const b = this.bar.querySelector(POP_BTN[kind]);
        try {
          if (b && !b.hidden) b.focus({ preventScroll: true });
        } catch {}
      }
      this.updateChrome();
    }

    placePop() {
      const el = this.bar.querySelector('.tpop');
      const btn = this.bar.querySelector(POP_BTN[this.pop]);
      if (!btn || btn.hidden) {
        el.style.left = el.style.right = '';
        return;
      }
      const top = this.bar.getBoundingClientRect();
      const r = btn.getBoundingClientRect();
      const w = el.offsetWidth || 320;
      const left = Math.max(0, Math.min(top.width - w, r.left - top.left - 4));
      el.style.left = left + 'px';
      // Down to the bottom of the window (a phone's video is short; the menu may go past it).
      const below = window.innerHeight - (top.top + 44) - 12;
      el.style.maxHeight = Math.max(160, Math.min(520, below)) + 'px';
    }

    renderPop(first) {
      if (!this.pop || !this.bar) return;
      const el = this.bar.querySelector('.tpop');
      if (this.pop === 'lang') return this.renderLangPop(el, first);
      if (this.pop === 'cc') return this.renderCcPop(el);
      if (this.pop === 'pm') return this.renderPmPop(el);
      this.renderBmPop(el);
    }

    renderLangPop(el, first) {
      const S = SL.S;
      const cur = SL.normLang(S.targetLang);
      const input = el.querySelector('input');
      const query = input ? input.value.trim().toLocaleLowerCase() : '';
      const row = (code, note) => {
        const info = SL.langInfo(code);
        const on = SL.normLang(code) === cur;
        return `<button class="pi${on ? ' on' : ''}" data-code="${esc(code)}" role="option" aria-selected="${on}">${SL.flagHTML(code)}<span class="nm">${esc(info.name)}${
          info.native && info.native !== info.name ? `<small>${esc(info.native)}</small>` : ''
        }</span>${note ? `<span class="note">${esc(note)}</span>` : ''}${on ? `<span class="ck">${SL.icon('check', 14)}</span>` : ''}</button>`;
      };
      const known = (c) => SL.LANGS.some((l) => l.code === c);
      let html = '';
      if (query) {
        const all = SL.LANGS.filter((l) => l.name.toLocaleLowerCase().includes(query) || (l.native || '').toLocaleLowerCase().includes(query) || l.code.toLowerCase() === query);
        html = all.length ? all.map((l) => row(l.code)).join('') : '<p class="empty">No language by that name</p>';
      } else {
        const seen = new Set();
        const take = (list) => list.map((c) => SL.normLang(c)).filter((c) => c && known(c) && !seen.has(c) && seen.add(c));
        // Subtitles this video has (not your own language): one tap learns from them.
        // The stream's language, in this tab only: the way back first.
        if (SL.tabLang && SL.tabLang()) {
          const back = SL.savedLang();
          html += `<button class="pi back" data-code="${esc(back)}">${SL.flagHTML(back)}<span class="nm">Back to ${esc(SL.langName(back))}<small>${esc(SL.langName(cur))} is only for this stream</small></span></button>`;
        }
        const onVideo = take(
          SL.Tracks.list()
            .filter((t) => !t.forced && !SL.sameLang(t.lang, S.nativeLang))
            .map((t) => t.lang)
        );
        const mine = take([cur].concat(this.popLangs || []));
        const popular = take(['es', 'fr', 'de', 'it', 'pt', 'ja', 'ko', 'zh-CN', 'ru', 'ar', 'hi', 'tr', 'nl', 'en']);
        if (onVideo.length) html += `<h4>Subtitles on this video</h4>` + onVideo.map((c) => row(c)).join('');
        if (mine.length) html += `<h4>Your languages</h4>` + mine.map((c) => row(c, SL.Words.knownIn(c) ? SL.Words.knownIn(c).toLocaleString() + ' known' : '')).join('');
        html += `<h4>${onVideo.length || mine.length ? 'More' : 'Languages'}</h4>` + popular.map((c) => row(c)).join('');
      }
      if (first || !input) {
        el.innerHTML = `<div class="phead"><input type="search" placeholder="Find a language" aria-label="Find a language" spellcheck="false" autocomplete="off"></div><div class="plist" role="listbox" aria-label="Learning language"></div>
          <div class="pfoot"><span>You speak ${esc(SL.langName(S.nativeLang) || S.nativeLang)}</span><button class="plink" data-act="settings">Change</button></div>`;
        // Ready to type with a keyboard; on touch screens no keyboard pops up over the list.
        const touch = window.matchMedia && window.matchMedia('(hover: none)').matches;
        if (!touch) {
          try {
            el.querySelector('input').focus({ preventScroll: true });
          } catch {}
        }
      }
      el.querySelector('.plist').innerHTML = html;
    }

    /** In the subtitles menu: write them from the video's sound (made.js). */
    madeRows() {
      const M = SL.makeSubs;
      if (!M || !M.can()) return '';
      const st = SL.Made.state;
      const lang = SL.langName(SL.S.targetLang) || SL.S.targetLang;
      const auto = (SL.S.madeSites || []).includes(location.hostname);
      const by = st.engine ? `by ${SL.Made.ENGINE_NAME[st.engine]}` : '';
      const doing = !st.on ? '' : M.message() || (st.ahead ? `Written ahead of the video ${by}` : st.phase === 'done' ? `Written to the end ${by}` : `Listening, ${by}`);
      return `<button class="pi mk" data-cc="${st.on ? 'made-stop' : 'made-start'}"><span class="mi">${SL.icon(st.on ? 'stop' : 'wave', 16)}</span><span class="nm">${st.on ? 'Stop making subtitles' : `Make ${esc(lang)} subtitles from the sound`}</span></button>
        ${doing || st.error ? `<p class="mks${st.error ? ' bad' : ''}">${esc(doing || st.error)}</p>` : ''}
        <button class="pi mk" data-cc="made-auto" role="switch" aria-checked="${auto}"><span class="mi"></span><span class="nm">Always, when a ${esc(lang)} video on ${esc(location.hostname.replace(/^www\./, ''))} has none</span><span class="note">${auto ? 'On' : 'Off'}</span></button>${this.delayRow(st.on)}`;
    }
    /** … and hold a live stream back, so they are ready when they are said (delay.js). */
    delayRow(making) {
      const D = SL.Delay;
      if (!D || !D.supported() || isFinite(this.video.duration)) return '';
      const n = D.seconds();
      const said = making && n ? D.said() : '';
      return `<button class="pi mk" data-cc="made-delay" role="switch" aria-checked="${!!n}"><span class="mi"></span><span class="nm">Hold the stream back ${n || 5} seconds, so subtitles are on time</span><span class="note">${n ? 'On' : 'Off'}</span></button>${
        said ? `<p class="mks">${esc(said)}</p>` : ''
      }`;
    }

    /** CC: which subtitles to learn from and which to read as the translation. */
    renderCcPop(el) {
      const list = SL.Tracks.list();
      const row = (kind, id, label, sub, on) =>
        `<button class="pi${on ? ' on' : ''}" data-trk="${kind}" data-id="${esc(id)}" role="option" aria-selected="${on}">${
          id === 'off' || id === 'machine' ? '' : SL.flagHTML(list.find((t) => t.id === id)?.lang || '')
        }<span class="nm">${esc(label)}${sub ? `<small>${esc(sub)}</small>` : ''}</span>${on ? `<span class="ck">${SL.icon('check', 14)}</span>` : ''}</button>`;
      const name = (t) => {
        const n = SL.langName(t.lang) || 'Unknown language';
        return t.label && t.label !== n && !t.label.startsWith(n) ? `${n} — ${t.label}` : n;
      };
      // Where a track came from, said only when two tracks would otherwise look the same.
      const FROM = { network: 'loaded by the player', track: 'from the page', dom: 'read from the screen', file: 'your file', machine: 'machine', youtube: 'YouTube', 'youtube-asr': 'auto-generated', 'youtube-tr': 'auto-translated', netflix: 'Netflix', tubi: 'Tubi', made: 'from the sound' };
      const twin = (t) => list.some((o) => o !== t && name(o) === name(t));
      const sub = (t) =>
        (t.live ? 'live' : `${t.cues.length} lines`) + (t.forced ? ' · forced' : '') + (twin(t) && FROM[t.source] ? ` · ${FROM[t.source]}` : '');
      let h = '<h4>Learn from</h4>';
      h += list.length ? list.map((t) => row('primary', t.id, name(t), sub(t), t.id === this.primaryId)).join('') : '<p class="empty">No subtitles found on this video yet.</p>';
      h += this.madeRows();
      const mt = this.madeTrack();
      if (mt && mt.cues.length) h += `<button class="pi mk" data-cc="recap"><span class="mi">${SL.icon('learn', 16)}</span><span class="nm">Recap and transcript so far</span></button>`;
      const tm = SL.S.hideSecondary ? 'hide' : SL.S.translationMode || 'show';
      const seg = [
        ['show', 'Shown'],
        ['blur', 'Blurred'],
        ['hide', 'Hidden'],
      ]
        .map(([v, n]) => `<button class="${tm === v ? 'on' : ''}" data-cc="tr-${v}" aria-pressed="${tm === v}">${n}</button>`)
        .join('');
      h += `<div class="ph4"><h4>Translation</h4><span class="pseg" role="group" aria-label="Show the translation">${seg}</span></div>`;
      h += row('secondary', 'off', 'None', '', this.secondaryId === 'off');
      h += row('secondary', 'machine', 'Machine translation', SL.langName(SL.S.nativeLang) || SL.S.nativeLang, this.secondaryId === 'machine');
      h += list.filter((t) => t.id !== this.primaryId).map((t) => row('secondary', t.id, name(t), sub(t), t.id === this.secondaryId)).join('');
      el.innerHTML = `<div class="phead"><b>Subtitles</b></div><div class="plist" role="listbox" aria-label="Subtitle tracks">${h}</div>
        <div class="pfoot"><button class="plink" data-cc="load">Open a subtitle file…</button><button class="plink" data-cc="sheet">More settings</button></div>`;
    }

    /** The play-mode button: the modes, how long a stop lasts, and the pausing switches. */
    renderPmPop(el) {
      const S = SL.S;
      const cur = MODE_IDS.includes(S.playMode) ? S.playMode : 'default';
      const desc = (MODES.find((m) => m[0] === cur) || MODES[0])[2];
      // Keep the keyboard where it was when a setting change draws the menu again.
      const a = this.bar.getRootNode().activeElement;
      let keep = '';
      if (a && el.contains(a)) {
        for (const k of ['pmode', 'pset', 'pun', 'pm']) if (a.dataset[k] != null) keep = `[data-${k}="${a.dataset[k]}"]`;
      }
      // A radio group inside the menu's dialog: one Tab stop (the mode in use), arrows pick the next mode.
      const rows =
        '<div class="pmodes" role="radiogroup" aria-label="Play mode">' +
        MODES.map(
          ([id, name, d]) =>
            `<button class="pi${id === cur ? ' on' : ''}" data-pmode="${id}" role="radio" aria-checked="${id === cur}" tabindex="${id === cur ? 0 : -1}" title="${esc(d)}"><span class="nm">${esc(name)}</span>${
              id === cur ? `<span class="ck">${SL.icon('check', 14)}</span>` : ''
            }</button>`
        ).join('') +
        '</div>';
      const sw = (key, label, sub) =>
        `<label class="sw psw${sub ? ' sub' : ''}"><span class="sl"><span class="lb">${esc(label)}</span></span><input type="checkbox" data-pset="${key}"${S[key] ? ' checked' : ''}><span class="tg" aria-hidden="true"></span></label>`;
      const f = modeFlags(S);
      let h = `<p class="pdesc">${esc(desc)}</p>${rows}`;
      // How long a stop lasts: only for the modes that stop.
      if (f.before || f.after) {
        const un = +S.unpauseAfter || 0;
        const opts = [0, 2, 3, 5, 8];
        if (!opts.includes(un)) opts.push(un), opts.sort((x, y) => x - y);
        const seg = opts.map((n) => `<button class="${n === un ? 'on' : ''}" data-pun="${n}" aria-pressed="${n === un}">${n ? n + ' s' : 'Never'}</button>`).join('');
        h += `<div class="ph4"><h4>Play on after</h4><span class="pseg" role="group" aria-label="After a stop, play on by itself after">${seg}</span></div>`;
      }
      h += `<h4>While you watch</h4>${sw('pauseOnLookup', 'Pause when I look up a word')}${S.pauseOnLookup ? sw('resumeAfterLookup', 'Play again when I close the card', true) : ''}${sw(
        'pauseOnHover',
        'Pause while the pointer is on the subtitles'
      )}${sw('autoLookupOnPause', 'Open the first new word when I pause')}`;
      const k = SL.keyLabel(S.keyPlayMode);
      el.innerHTML = `<div class="phead"><b>Play mode</b>${k ? `<span class="cnt">${esc(k)} to switch</span>` : ''}</div><div class="plist">${h}</div>
        <div class="pfoot"><span></span><button class="plink" data-pm="sheet">${cur === 'custom' ? 'Pick each part' : 'More settings'}</button></div>`;
      if (keep) {
        const n = el.querySelector(keep);
        try {
          if (n) n.focus({ preventScroll: true });
        } catch {}
      }
    }

    renderBmPop(el) {
      const list = this.bookmarks
        .filter((b) => b.id || b.time != null)
        .slice()
        .sort((a, b) => (+a.time || 0) - (+b.time || 0));
      this._popBms = list;
      const cue = this.curCue();
      const here = !!(cue && this.bmFor(cue));
      const rows = list
        .map(
          (b, i) => `<div class="bi"><button class="bgo" data-bm="go" data-i="${i}" title="Play from this line"><span class="bt">${SL.fmtTime(+b.time || 0)}</span><span class="bx">${esc(b.text || '')}${
            b.translation ? `<small>${esc(b.translation)}</small>` : ''
          }</span></button><button class="bdel" data-bm="del" data-i="${i}" title="Remove bookmark" aria-label="Remove bookmark">${SL.icon('close', 13)}</button></div>`
        )
        .join('');
      const k = SL.keyLabel(SL.S.keyBookmark);
      el.innerHTML = `<div class="phead"><b>Bookmarks in this video</b><span class="cnt">${list.length || ''}</span></div>
        <div class="plist">${rows || `<p class="empty">No bookmarks here yet. Bookmark a line to come back to it${k ? ` (${esc(k)})` : ''}.</p>`}</div>
        <div class="pfoot"><button class="plink" data-bm="here">${here ? 'Remove this line' : 'Bookmark this line'}</button><button class="plink" data-bm="all">All bookmarks</button></div>`;
    }

    onBmPop(act, i) {
      const b = this._popBms && this._popBms[i];
      if (act === 'go' && b) {
        // A little before the line, so it is heard from its start.
        this.seek(Math.max(0, (+b.time || 0) - (SL.S.subtitleDelay || 0) - 0.05), true);
        return this.closePop();
      }
      if (act === 'del' && b && b.id) {
        this.setBookmarks(this.bookmarks.filter((x) => x !== b));
        SL.send('bookmarks.remove', { id: b.id })
          .then(() => SL.toast('Bookmark removed'))
          .catch((e) => {
            this.setBookmarks([b].concat(this.bookmarks));
            SL.toast(String(e.message || e), 'error');
          });
        return;
      }
      if (act === 'here') return this.toggleBookmark();
      if (act === 'all') {
        this.closePop();
        return this.openPage('library/library.html#bookmarks');
      }
    }

    /** The flag menu: learn another language; subtitles in it are picked again. */
    async pickLang(code, byKey) {
      const S = SL.S;
      // Back to the flag only from the keyboard: after a click the bar must be free to fade.
      this.closePop(!!byKey);
      if (SL.normLang(code) === SL.normLang(S.targetLang)) return;
      const learning = SL.savedLang ? SL.savedLang() : S.targetLang;
      const patch = { targetLang: code };
      // Learning the language you speak: the two swap.
      if (SL.sameLang(code, S.nativeLang)) patch.nativeLang = learning;
      this.userPrimary = null;
      this.userSecondary = null;
      if (SL.tabByHand) SL.tabByHand(); // this stream no longer picks the tab's language (main.js)
      if (SL.normLang(code) !== SL.normLang(learning)) await SL.setSettings(patch);
      this.onTracks();
      const name = SL.langName(code) || code;
      SL.toast(SL.Tracks.best(code) ? `Learning ${name}` : `Learning ${name} · no ${name} subtitles on this video`, 'ok');
    }

    action(act) {
      const S = SL.S;
      switch (act) {
        case 'prev':
          return this.jump(-1);
        case 'next':
          return this.jump(1);
        case 'replay':
          return this.jump(0);
        case 'playmode':
          // The bar's button opens the play-mode menu; the V key still cycles the modes.
          return this.togglePop('pm');
        case 'autopause':
          // Older shortcut setting: toggles stopping after each line.
          return this.setMode(S.playMode === 'hybrid' ? 'default' : 'hybrid', true);
        case 'trmode': {
          const order = ['show', 'blur', 'hide'];
          const next = order[(order.indexOf(S.translationMode) + 1) % 3];
          SL.setSettings({ translationMode: next });
          SL.toast({ show: 'Translation shown', blur: 'Translation blurred (hover to read)', hide: 'Translation hidden' }[next]);
          return;
        }
        case 'panel':
          return this.togglePanel();
        case 'sheet':
          return this.toggleSheet();
        case 'recap':
          this.toggleSheet(false);
          return this.recapNow();
        case 'addline':
          return this.oneKeyCard();
        case 'bookmark':
          return this.toggleBookmark();
        case 'loop':
          return this.toggleLoop();
        case 'dictate':
          return this.toggleDictation();
        case 'shadow':
          return this.toggleShadow();
        case 'settings':
          return SL.send('openOptions', {});
        case 'dashboard':
          return this.openPage('home/home.html');
        case 'keys': {
          // The sheet, opened at its keyboard shortcuts.
          this.toggleSheet(true);
          const d = this.sheet.querySelector('.keys details');
          if (d) {
            d.open = true;
            d.scrollIntoView({ block: 'start' });
          }
          return;
        }
        case 'lang':
          return this.togglePop('lang');
        case 'words':
          return this.openPage('library/library.html#words/' + encodeURIComponent(SL.normLang(this.lang())));
        case 'i1':
          // The subtitle browser with only the lines that have one new word.
          this.panelFilter = 'i1';
          this.userScrolled = 0;
          if (this.panelOpen) return this.renderPanel();
          return this.togglePanel(true);
        case 'bmlist':
          return this.togglePop('bm');
        case 'cc':
          return this.togglePop('cc');
        case 'pin': {
          const pin = !S.toolbarPinned;
          SL.setSettings({ toolbarPinned: pin });
          SL.toast(pin ? 'The bar stays on screen' : 'The bar fades while the video plays');
          return;
        }
        case 'fold':
          this.closePop();
          return SL.setSettings({ toolbar: 'folded' });
        case 'unfold':
          return SL.setSettings({ toolbar: 'top' });
        case 'power':
          // main.js takes the player off the video and leaves OffTab there.
          return SL.setSettings({ enabled: false });
        case 'subs':
          this.subsHidden = !this.subsHidden;
          this.applyStyle();
          this.updateBar();
          SL.toast(this.subsHidden ? 'Subling subtitles hidden' : 'Subling subtitles shown');
          return;
        case 'target':
          SL.setSettings({ hideTarget: !S.hideTarget });
          SL.toast(S.hideTarget ? 'Learning-language line shown' : 'Learning-language line hidden');
          return;
        case 'secondary':
          SL.setSettings({ hideSecondary: !S.hideSecondary });
          SL.toast(S.hideSecondary ? 'Translation shown' : 'Translation hidden');
          return;
      }
    }

    /** Q: a card for the line on screen in one key (the card lane's quick add, else the line add). */
    oneKeyCard() {
      const cue = this.curCue();
      if (!cue) return SL.toast('No line here', 'error');
      if (SL.Card && SL.Card.quickAdd) {
        const ctx = this.lineCtx(cue);
        // The line's only new word makes the card about that word (i+1).
        const toks = ctx.tokens;
        const fresh = toks.map((t, i) => (t.w && SL.Words.status(t.k) === SL.Words.NEW ? i : -1)).filter((i) => i >= 0);
        if (fresh.length === 1) {
          ctx.word = toks[fresh[0]].t;
          ctx.index = fresh[0];
        }
        return SL.Card.quickAdd(ctx);
      }
      return this.addLine(cue);
    }

    /** E: the card editor for the line on screen. */
    openCreator() {
      const cue = this.curCue();
      if (!cue) return SL.toast('No line here', 'error');
      if (SL.Card && SL.Card.openCreator) {
        const ctx = this.lineCtx(cue);
        const span = this.pEl.querySelector('.w') || this.pEl;
        ctx.rect = span.getBoundingClientRect();
        if (!this.video.paused) {
          this.selfPausedAt = performance.now();
          this.video.pause();
          this.lookupPaused = true;
          ctx.onClose = () => {
            if (this.destroyed) return;
            const resume = this.lookupPaused && SL.S.resumeAfterLookup !== false;
            this.lookupPaused = false;
            if (resume && this.video.paused) this.video.play().catch(() => {});
          };
        }
        return SL.Card.openCreator(ctx);
      }
      return this.addLine(cue);
    }

    trackOptions(kind) {
      const list = SL.Tracks.list();
      const cur = kind === 'primary' ? this.primaryId : this.secondaryId;
      const opt = (id, label) => `<option value="${esc(id)}" ${id === cur ? 'selected' : ''}>${esc(label)}</option>`;
      let h = '';
      if (kind === 'secondary') {
        h += opt('off', 'None');
        h += opt('machine', `Machine translation (${SL.langName(SL.S.nativeLang) || SL.S.nativeLang})`);
      }
      for (const t of list) {
        const name = SL.langName(t.lang) || 'Unknown language';
        const base = t.label && t.label.startsWith(name) ? t.label : t.label ? `${name} — ${t.label}` : name;
        const lab = `${base}${t.forced ? ' (forced)' : ''}${t.live ? ' (live)' : ` · ${t.cues.length} lines`}`;
        h += opt(t.id, lab);
      }
      if (kind === 'primary' && !list.length) h += `<option value="">No subtitles yet</option>`;
      return h;
    }

    // ---------------------------------------------------------------- subtitle browser
    togglePanel(force) {
      const open = force != null ? !!force : !this.panelOpen;
      this.panelOpen = open;
      this.panel.hidden = !open;
      this.pmore.hidden = true;
      if (open) {
        this.closePop();
        if (this.sheetOpen) this.toggleSheet(false);
        this.userScrolled = 0;
        this._panelKey = null;
        this.rowsAt = null;
        this.renderPanel();
      }
      this.dock();
      this.updateChrome();
    }

    setPanelWidth(w) {
      w = Math.round(Math.max(300, Math.min(Math.max(320, window.innerWidth * 0.45), +w || 380)));
      this.panelWidth = w;
      this.panel.style.width = w + 'px';
      this.dock();
    }

    /**
     * The subtitle browser docks at the right like a side panel: the page is pushed left so the
     * whole video stays visible beside the list. In fullscreen (or a window too narrow to share)
     * it lies over the picture instead.
     */
    dock() {
      if (this.destroyed) return;
      const fs = !!(document.fullscreenElement || document.webkitFullscreenElement);
      const w = this.panelWidth || Math.min(380, window.innerWidth * 0.92);
      // Below ~1000 px there is no room for a useful video beside the list: it lies over the page.
      // A page made for Subling (the Mac app's lyrics window) may dock in a smaller window (SL.dock).
      const room = (SL.dock && SL.dock.room) || 520;
      const push = this.panelOpen && !fs && window.innerWidth >= ((SL.dock && SL.dock.min) || DOCK_MIN) && window.innerWidth - w >= room;
      this.panel.classList.toggle('docked', push);
      this.panel.classList.toggle('over', this.panelOpen && !push);
      // A narrow window gets a backdrop (click it to close); fullscreen keeps the picture clear.
      this.pback.hidden = !(this.panelOpen && !push && !fs);
      setDock(push ? w : 0, this.site, this);
    }

    /** Moves the subtitles with the pointer: from the grip at once, from the line after a few px
     *  (so a word click stays a click). Saved as subtitleX / subtitleBottom, % of the picture. */
    onSubsDrag(e) {
      if (e.button !== 0 || this.subsEl.classList.contains('empty')) return;
      const t = e.target;
      const grip = t.closest && t.closest('.sl-grip');
      if (!grip && t.closest && t.closest('button, input, textarea, select, a, .sl-dict')) return;
      if (grip) e.preventDefault();
      const el = this.subsEl;
      const sx = e.clientX;
      const sy = e.clientY;
      const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
      const s0 = el.getBoundingClientRect();
      const L = this.linePos();
      const x0 = L.x;
      // A line placed by its middle is dragged by its foot, like any other.
      const h0 = this.box().height;
      const b0 = L.mid && h0 ? L.b - (s0.height / 2 / h0) * 100 : L.b;
      const id = e.pointerId;
      let moving = false;
      let x = x0;
      let b = b0;
      const start = () => {
        moving = true;
        this._dragging = true;
        el.classList.add('dragging');
        try {
          el.setPointerCapture(id);
        } catch {}
        try {
          window.getSelection().removeAllRanges();
        } catch {}
      };
      // The top bar, while it shows, lies over the top of the picture: the line stays below it.
      const tb = this.bar && barMode(SL.S) === 'top' ? this.bar.querySelector('.tb') : null;
      const topRoom = tb ? tb.offsetHeight + 16 : 0;
      const move = (ev) => {
        if (ev.pointerId !== id) return;
        const dx = ev.clientX - sx;
        const dy = ev.clientY - sy;
        if (!moving) {
          if (Math.hypot(dx, dy) < (grip ? 2 : 6)) return;
          start();
        }
        ev.preventDefault();
        const r = this.box();
        if (!r.width || !r.height) return;
        // Keep the whole line on the picture.
        const half = Math.min(50, (s0.width / 2 / r.width) * 100);
        x = clamp(x0 + (dx / r.width) * 100, half, 100 - half);
        const lift = this._lift || 0;
        const maxB = Math.max(1, 100 - ((s0.height + lift + topRoom) / r.height) * 100);
        b = clamp(b0 - (dy / r.height) * 100, 1, maxB);
        x = Math.round(x * 10) / 10;
        b = Math.round(b * 10) / 10;
        this.stage.style.setProperty('--mid', '0%');
        this.stage.style.setProperty('--x', x + '%');
        this.stage.style.setProperty('--bottom', b + '%');
      };
      const up = (ev) => {
        if (ev.pointerId !== id) return;
        document.removeEventListener('pointermove', move, true);
        document.removeEventListener('pointerup', up, true);
        document.removeEventListener('pointercancel', up, true);
        if (!moving) return;
        this._dragging = false;
        this._dragEnd = performance.now();
        el.classList.remove('dragging');
        try {
          el.releasePointerCapture(id);
        } catch {}
        if (x !== x0 || b !== b0) this.setLinePos(x, b);
      };
      document.addEventListener('pointermove', move, true);
      document.addEventListener('pointerup', up, true);
      document.addEventListener('pointercancel', up, true);
    }

    onGrip(e) {
      if (e.button !== 0) return;
      e.preventDefault();
      const grip = e.currentTarget;
      const startX = e.clientX;
      const startW = this.panel.getBoundingClientRect().width;
      try {
        grip.setPointerCapture(e.pointerId);
      } catch {}
      this.panel.classList.add('resizing');
      const move = (ev) => this.setPanelWidth(startW + (startX - ev.clientX));
      const up = () => {
        grip.removeEventListener('pointermove', move);
        grip.removeEventListener('pointerup', up);
        grip.removeEventListener('pointercancel', up);
        this.panel.classList.remove('resizing');
        try {
          SL.api.storage.local.set({ panelWidth: this.panelWidth });
        } catch {}
      };
      grip.addEventListener('pointermove', move);
      grip.addEventListener('pointerup', up);
      grip.addEventListener('pointercancel', up);
    }

    renderPanel() {
      if (!this.panelOpen) return;
      const p = this.primary();
      const stat = this.panel.querySelector('.pstat');
      stat.textContent = this.stats ? `${this.stats.pct}% known · ${this.stats.newWords} new` : p ? `${p.cues.length} lines` : '';
      stat.title = this.stats && p ? `${this.stats.pct}% of the words are known · ${this.stats.newWords} new words · ${p.cues.length} lines` : '';
      const filter = this.panelFilter;
      this.panel.querySelectorAll('.chip').forEach((c) => {
        const on = c.dataset.act === 'filter-' + filter;
        c.classList.toggle('on', on);
        c.setAttribute('aria-pressed', String(on));
      });
      const nBmEl = this.panel.querySelector('[data-n=bm]');
      const nI1El = this.panel.querySelector('[data-n=i1]');
      if (!p) {
        nBmEl.textContent = '';
        nI1El.textContent = '';
        this.plist.innerHTML = `<div class="empty">${esc(SL.siteHint ? SL.siteHint(SL.S) : 'No subtitles yet.')}</div>`;
        return;
      }
      const q = this.searchInput.value.trim().toLocaleLowerCase();
      const rtl = SL.langInfo(p.lang).rtl;
      const k = SL.keyLabel(SL.S.keyBookmark);
      const vw = this.videoWords(p);
      this.panel.querySelector('[data-n=nw]').textContent = vw.nNew ? String(vw.nNew) : '';
      if (filter === 'words') return this.renderWords(p, vw, q, rtl);
      const rows = [];
      let nBm = 0;
      let nI1 = 0;
      p.cues.forEach((c, i) => {
        const bm = this.bmFor(c);
        if (bm) nBm++;
        if (c.newCount === 1) nI1++;
        if (filter === 'bm' && !bm) return;
        if (filter === 'i1' && c.newCount !== 1) return;
        const text = this.cueText(c);
        if (!text.trim()) return;
        if (q && !text.toLocaleLowerCase().includes(q) && !(this.translationFor(c) || '').toLocaleLowerCase().includes(q)) return;
        rows.push(i);
      });
      nBmEl.textContent = nBm ? String(nBm) : '';
      nI1El.textContent = nI1 ? String(nI1) : '';
      const none =
        filter === 'bm'
          ? q
            ? 'No bookmarked lines match.'
            : `No bookmarks in this video yet. Press ${esc(k || 'the bookmark button')} on a line to keep it.`
          : filter === 'i1'
            ? 'No lines with exactly one new word.'
            : 'No lines match.';
      this.rows = rows;
      if (!rows.length) {
        this.plist.innerHTML = `<div class="empty">${none}</div>`;
        return;
      }
      // A live stream's list follows the new lines while its end is in view, and otherwise stays put.
      const air = this.onAir();
      if (air && this.scribe) this.scribe.see(); // (when each line was said)
      const at = this.rowsAt;
      if (air && (!at || at.end)) {
        this.drawRows(rows.length - 1);
        this.plist.scrollTop = this.plist.scrollHeight;
        this.rowsAt = { end: true };
        this.markPanel(true);
      } else if (at && (air || (this.rowsCut() && this.userScrolled))) {
        this.drawRows(this.rowPos(at.cue ? p.cues.lastIndexOf(at.cue) : at.i));
        this.holdRow(at);
        this.markPanel(true);
      } else {
        this.drawRows(this.rowPos(this.panelCur()[0] || 0));
        this.markPanel(true);
      }
    }

    rowHtml(p, i) {
      const c = p.cues[i];
      const bm = this.bmFor(c);
      const color = this.colorable();
      const air = this.onAir();
      let line = '';
      this.tokens(c, p.lang).forEach((tk, ti) => {
        line += tk.w ? `<span class="w ${color ? SL.statusClass(tk.k) : ''}" data-c="${i}" data-t="${ti}">${esc(tk.t)}</span>` : esc(tk.t).replace(/\n/g, ' ');
      });
      const iplus1 = c.newCount === 1 ? '<span class="i1" title="One new word (i+1)">i+1</span>' : '';
      const bmTip = bm ? 'Remove bookmark' : 'Bookmark this line';
      // A live stream has no times to go to: when it was said, by the clock on the wall.
      const said = air && this.scribe && this.scribe.said(c);
      const time = said ? new Date(said).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' }).replace(/\s*[AP]M$/i, '') : p.live && this.stuck(p) ? (air ? SL.icon('replay', 12) : '') : SL.fmtTime(c.start);
      return `<div class="row${bm ? ' bm' : ''}" role="listitem" data-i="${i}">
          <button class="t" data-act="seek" data-i="${i}" title="${air ? 'Hear it again' : 'Play from here'}">${time}${bm ? `<span class="bmi" aria-label="Bookmarked">${SL.icon('bookmarkOn', 11)}</span>` : ''}</button>
          <div class="tx"><div class="p" ${SL.langInfo(p.lang).rtl ? 'dir="rtl"' : ''}>${line}${iplus1}</div><div class="s">${esc(this.translationFor(c))}</div></div>
          <div class="acts">
            <button class="ib xs add" data-act="addcue" data-i="${i}" title="Card for this line" aria-label="Card for this line">${SL.icon('plus', 14)}</button>
            <button class="ib xs bmk" data-act="bmcue" data-i="${i}" title="${bmTip}" aria-label="${bmTip}" aria-pressed="${bm ? 'true' : 'false'}">${SL.icon(bm ? 'bookmarkOn' : 'bookmark', 14)}</button>
          </div>
        </div>`;
    }

    // Hours of lines: only those around the ones in view are in the page, with the room the others
    // would take above and below. A film's lines are all there; lines made from the sound are drawn
    // again for every new one, so fewer are already many.
    rowsCut() {
      const p = this.primary();
      return this.rows.length > (p && p.made ? ROWS : 2500);
    }

    /** Where the line with this number (or the one before it) is in the list. */
    rowPos(i) {
      const r = this.rows;
      let lo = 0;
      let hi = r.length - 1;
      while (lo < hi) {
        const m = (lo + hi + 1) >> 1;
        if (r[m] <= i) lo = m;
        else hi = m - 1;
      }
      return lo;
    }

    /** Puts the rows around position k of the list into the page. */
    drawRows(k) {
      const p = this.primary();
      const n = this.rows.length;
      const all = !this.rowsCut();
      const from = all ? 0 : Math.max(0, Math.min(n - ROWS, k - (ROWS >> 1)));
      const to = all ? n : Math.min(n, from + ROWS);
      const size = this.rowH || 52;
      let h = from ? `<div style="height:${from * size}px"></div>` : '';
      for (let x = from; x < to; x++) h += this.rowHtml(p, this.rows[x]);
      if (to < n) h += `<div style="height:${(n - to) * size}px"></div>`;
      this.plist.innerHTML = h;
      this.rowWin = { from, to };
      if (!all && !this.rowH) {
        const a = this.plist.querySelector('.row');
        const z = this.plist.querySelectorAll('.row')[to - from - 1];
        const full = a && z ? z.getBoundingClientRect().bottom - a.getBoundingClientRect().top : 0;
        if (full > 0) {
          this.rowH = full / (to - from);
          this.drawRows(k); // once more, with the right room around them
        }
      }
    }

    /** The first row in view and how far down it is: { i, cue, dy, end: the list's end is in view }. */
    rowInView() {
      const box = this.plist.getBoundingClientRect();
      const end = this.plist.scrollTop + this.plist.clientHeight >= this.plist.scrollHeight - 40;
      for (const r of this.plist.querySelectorAll('.row')) {
        const b = r.getBoundingClientRect();
        if (b.bottom > box.top + 1 && b.top < box.bottom) {
          const i = +r.dataset.i;
          const p = this.primary();
          return { i, cue: p && p.cues[i], dy: b.top - box.top, end };
        }
      }
      return null;
    }

    /** Scrolls so that this row is where it was. */
    holdRow(at) {
      const p = this.primary();
      const i = at.cue ? p.cues.lastIndexOf(at.cue) : at.i;
      const r = this.plist.querySelector(`.row[data-i="${this.rows[this.rowPos(i)]}"]`);
      if (r) this.plist.scrollTop += r.getBoundingClientRect().top - this.plist.getBoundingClientRect().top - (at.dy || 0);
    }

    onRowsScroll() {
      this.userScrolled = Date.now();
      if (this.rowsT || this.panelFilter === 'words') return;
      this.rowsT = requestAnimationFrame(() => {
        this.rowsT = 0;
        if (!this.panelOpen || this.destroyed || !this.rows || !this.rows.length || !this.primary()) return;
        const { from, to } = this.rowWin || {};
        const n = this.rows.length;
        const size = this.rowH || 52;
        let at = this.rowInView();
        if (!at) {
          // Thrown far along the list: the rows that belong there.
          const k = Math.max(0, Math.min(n - 1, Math.floor(this.plist.scrollTop / size)));
          at = { i: this.rows[k], cue: this.primary().cues[this.rows[k]], dy: 0, end: false };
        } else {
          const k = this.rowPos(at.i);
          if (!((from > 0 && k - from < 40) || (to < n && to - k < 60))) {
            this.rowsAt = at;
            return;
          }
        }
        this.rowsAt = at;
        this.drawRows(this.rowPos(at.i));
        this.holdRow(at);
        this._panelKey = null;
        this.markPanel();
      });
    }

    /** The lines marked in the list: on screen now, or the last one before now. */
    panelCur() {
      const p = this.primary();
      if (this.curIdx.length || !p || this.stuck(p)) return this.curIdx;
      const i = bsearch(p.cues, this.time());
      return i >= 0 ? [i] : [];
    }

    /** Every word of the video's subtitles: how often it comes and where first, new and learning words. */
    videoWords(p) {
      const sig = p.cues.length + ':' + p.lang;
      if (this._vw && this._vw.track === p && this._vw.sig === sig) {
        // Statuses change as words are marked: re-read them, the counts stay.
        for (const e of this._vw.list) e.s = SL.Words.status(e.k) || 0;
        this._vw.nNew = this._vw.list.filter((e) => e.s === 0).length;
        return this._vw;
      }
      const map = new Map();
      p.cues.forEach((c, i) => {
        this.tokens(c, p.lang).forEach((tk, ti) => {
          if (!tk.w || !tk.k) return;
          const e = map.get(tk.k);
          if (e) {
            e.n++;
            // "El" at the start of a line is "el": show the lower-case spelling when the video has it.
            if (e.t !== tk.t && tk.t === tk.t.toLocaleLowerCase()) e.t = tk.t;
          } else map.set(tk.k, { k: tk.k, t: tk.t, n: 1, c: i, ti });
        });
      });
      const list = [...map.values()];
      for (const e of list) e.s = SL.Words.status(e.k) || 0;
      const nNew = list.filter((e) => e.s === 0).length;
      this._vw = { track: p, sig, list, nNew };
      return this._vw;
    }

    renderWords(p, vw, q, rtl) {
      const rows = vw.list
        .filter((e) => (e.s === 0 || e.s === 1) && (!q || e.t.toLocaleLowerCase().includes(q)))
        .sort((a, b) => b.n - a.n || a.c - b.c)
        .slice(0, 400);
      const nNew = vw.nNew;
      const total = vw.list.reduce((a, e) => a + (e.s === 3 ? 0 : e.n), 0);
      const sb = (e, st, icon, label) =>
        `<button class="ib xs ws${e.s === st ? ' on' : ''}" data-act="wset" data-k="${esc(e.k)}" data-s="${st}" title="${label}" aria-label="${label}: ${esc(e.t)}" aria-pressed="${e.s === st}">${SL.icon(icon, 14)}</button>`;
      const h = rows
        .map((e) => {
          const share = total ? Math.round((e.n / total) * 1000) / 10 : 0;
          return `<div class="wrw" role="listitem">
          <div class="wx" ${rtl ? 'dir="rtl"' : ''}><span class="w ${e.s === 1 ? 'st-learning' : 'st-new'}" data-c="${e.c}" data-t="${e.ti}">${esc(e.t)}</span></div>
          <span class="wn" title="${e.n} times in this video (${share}% of its words)">${e.n}×</span>
          <button class="ib xs" data-act="seek" data-i="${e.c}" title="Play its first line" aria-label="Play the first line with ${esc(e.t)}">${SL.icon('play', 13)}</button>
          ${sb(e, 1, 'learn', 'Learning')}${sb(e, 2, 'check', 'Known')}${sb(e, 3, 'ignore', 'Ignore')}
        </div>`;
        })
        .join('');
      const head = rows.length
        ? `<div class="whd">${nNew} new ${nNew === 1 ? 'word' : 'words'}, most frequent first. Learning the top ones helps most; click one to look it up.</div>`
        : '';
      this.plist.innerHTML = head + h || `<div class="empty">${q ? 'No new words match.' : 'No new words in this video. Every word here is known or ignored.'}</div>`;
    }

    fillPanelTranslation(cue) {
      const p = this.primary();
      if (!p) return;
      const i = p.cues.indexOf(cue);
      const row = this.plist.querySelector(`.row[data-i="${i}"] .s`);
      if (row) row.textContent = this.translationFor(cue);
    }

    markPanel(force) {
      // While nothing is on screen, the last line before now stays marked.
      const cur = this.panelCur();
      const key = cur.join(',');
      if (!force && key === this._panelKey) return;
      this._panelKey = key;
      this.plist.querySelectorAll('.row.cur').forEach((r) => r.classList.remove('cur'));
      let first = null;
      const follow = !this.userScrolled || Date.now() - this.userScrolled > 4000;
      if (follow && cur.length && !this.onAir() && this.rows && this.rowsCut() && this.panelFilter !== 'words') {
        const k = this.rowPos(cur[0]);
        const w = this.rowWin;
        if (this.rows[k] === cur[0] && w && (k < w.from + 20 * (w.from > 0) || k >= w.to - 20 * (w.to < this.rows.length))) this.drawRows(k);
      }
      for (const i of cur) {
        const r = this.plist.querySelector(`.row[data-i="${i}"]`);
        if (r) {
          r.classList.add('cur');
          first = first || r;
        }
      }
      if (first && follow && !this.onAir()) {
        const top = first.offsetTop - this.plist.clientHeight / 3;
        this.plist.scrollTo({ top, behavior: force ? 'auto' : 'smooth' });
        setTimeout(() => (this.userScrolled = 0), 50);
      }
    }

    onPanel(e) {
      const span = e.target.closest('.w');
      if (span) {
        e.stopPropagation();
        return this.lookup(span, 'click');
      }
      const b = e.target.closest('[data-act]');
      if (!b) {
        if (!e.target.closest('.pmore')) this.closeMore();
        return;
      }
      e.stopPropagation();
      if (b.dataset.act !== 'more') this.closeMore();
      this.panelAction(b.dataset.act, b);
    }

    closeMore() {
      if (this.pmore.hidden) return;
      this.pmore.hidden = true;
      this.panel.querySelector('[data-act=more]').setAttribute('aria-expanded', 'false');
    }

    panelAction(act, b) {
      const p = this.primary();
      switch (act) {
        case 'panel':
          return this.togglePanel(false);
        case 'sheet':
          return this.toggleSheet(true);
        case 'more': {
          const open = this.pmore.hidden;
          this.pmore.hidden = !open;
          b.setAttribute('aria-expanded', String(open));
          return;
        }
        case 'seek':
          if (p && this.onAir()) return this.hear(p.cues[+b.dataset.i]);
          // Live (on-screen) cues carry raw video times: no subtitle delay.
          if (p) this[p.live ? 'rawSeek' : 'seek'](p.cues[+b.dataset.i].start - 0.05, true);
          return;
        case 'addcue':
          if (p) {
            const cue = p.cues[+b.dataset.i];
            if (SL.Card && SL.Card.quickAdd) SL.Card.quickAdd(this.lineCtx(cue));
            else this.addLine(cue);
          }
          return;
        case 'bmcue':
          if (p) this.toggleBookmark(p.cues[+b.dataset.i]);
          return;
        case 'wset': {
          const st = +b.dataset.s;
          const cur = SL.Words.status(b.dataset.k) || 0;
          SL.Words.set(b.dataset.k, cur === st ? 0 : st, p ? p.lang : undefined).catch(() => {});
          return;
        }
        case 'filter-all':
        case 'filter-bm':
        case 'filter-i1':
        case 'filter-words':
          this.panelFilter = act.slice(7);
          this.userScrolled = 0;
          this.rowsAt = null;
          this.renderPanel();
          return;
        case 'load':
          this.loadFor = '';
          this.fileInput.value = '';
          this.fileInput.click();
          return;
        case 'download':
          return this.saveLines('srt');
        case 'download-txt':
          return this.saveLines('txt');
        case 'download-vtt':
          return this.saveLines('vtt');
        case 'copyall':
          if (p) this.copyText(p.cues.map((c) => this.cueText(c).replace(/\s*\n\s*/g, ' ').trim()).filter(Boolean).join('\n'), 'All lines copied');
          return;
        case 'addi1':
          return this.addAllI1();
        case 'knownall':
          return this.markAllKnown();
      }
    }

    onPanelChange() {}

    async loadFiles(files) {
      const want = this.loadFor || '';
      this.loadFor = '';
      for (const f of files || []) {
        try {
          const text = await f.text();
          const t = await SL.trackFromFile(f.name, text);
          if (want === 'secondary' || (!want && SL.sameLang(t.lang, SL.S.nativeLang) && this.primary())) this.userSecondary = t.id;
          else this.userPrimary = t.id;
          SL.toast(`Loaded ${t.cues.length} lines (${SL.langName(t.lang) || 'unknown language'})`, 'ok');
          this.onTracks();
        } catch (err) {
          SL.toast(String(err.message || err), 'error');
        }
      }
    }

    onDragOver(e) {
      if (!e.dataTransfer || ![...(e.dataTransfer.types || [])].includes('Files')) return;
      const r = this.video.getBoundingClientRect();
      if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) return;
      e.preventDefault();
      this.drop.hidden = false;
    }

    onDrop(e) {
      this.drop.hidden = true;
      if (!e.dataTransfer || !e.dataTransfer.files.length) return;
      const r = this.video.getBoundingClientRect();
      if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) return;
      const files = [...e.dataTransfer.files].filter((f) => /\.(srt|vtt|ass|ssa|ttml|dfxp|xml|txt)$/i.test(f.name));
      if (!files.length) return;
      e.preventDefault();
      e.stopPropagation();
      this.loadFor = '';
      this.loadFiles(files);
    }

    /** The lines as a file: .srt, .vtt or .txt. Lines made from the sound go with their translations. */
    saveLines(format) {
      const p = this.primary();
      if (!p) return;
      let text;
      if (format === 'srt' && !p.made) text = SL.parse.toSRT(p.cues.filter((c) => c.end !== Infinity).map((c) => ({ start: c.start, end: c.end, text: this.cueText(c) })).filter((c) => c.text.trim()));
      else {
        const sc = p.made && this.scribeFor(p);
        const lines = sc ? sc.lines() : p.cues.filter((c) => c.end !== Infinity).map((c) => [c.start, c.end - c.start, this.cueText(c), this.translationFor(c)]);
        text = SL.Transcripts.file(lines, format, p.made || format === 'txt');
      }
      const blob = new Blob([text], { type: 'text/plain' });
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = SL.Transcripts.fileName(this.title(), p.lang, format);
      SL.root().appendChild(a);
      a.click();
      setTimeout(() => {
        URL.revokeObjectURL(a.href);
        a.remove();
      }, 1000);
    }

    async markAllKnown() {
      const p = this.primary();
      if (!p) return;
      const set = new Set();
      for (const c of p.cues) for (const t of this.tokens(c, p.lang)) if (t.w && SL.Words.status(t.k) === SL.Words.NEW) set.add(t.k);
      if (!set.size) return SL.toast('No new words here');
      if (!confirm(`Mark ${set.size} new words in these subtitles as known?`)) return;
      await SL.Words.set([...set], SL.Words.KNOWN, p.lang);
      SL.toast(`${set.size} words marked known`, 'ok');
    }

    /** Every line with exactly one new word becomes a card about that word. */
    async addAllI1() {
      const p = this.primary();
      if (!p || !SL.Card || !SL.Card.quickAdd) return;
      const lines = p.cues.filter((c) => c.newCount === 1 && c.end !== Infinity);
      if (!lines.length) return SL.toast('No lines with exactly one new word');
      if (!confirm(`Make ${lines.length} card${lines.length > 1 ? 's' : ''}, one for each line with a single new word? Each card records its line, so this takes a while.`)) return;
      let done = 0;
      for (const cue of lines) {
        if (this.destroyed || this.primary() !== p) return;
        const ctx = this.lineCtx(cue);
        const ti = ctx.tokens.findIndex((t) => t.w && SL.Words.status(t.k) === SL.Words.NEW);
        if (ti >= 0) {
          ctx.word = ctx.tokens[ti].t;
          ctx.index = ti;
        }
        try {
          await SL.Card.quickAdd(ctx);
          done++;
        } catch {}
      }
      SL.toast(`${done} card${done === 1 ? '' : 's'} made`, 'ok');
    }

    async markLineKnown() {
      const p = this.primary();
      if (!p || !this.curIdx.length) return;
      const words = [];
      for (const i of this.curIdx) for (const t of this.tokens(p.cues[i], p.lang)) if (t.w && SL.Words.status(t.k) === SL.Words.NEW) words.push(t.k);
      if (!words.length) return SL.toast('No new words in this line');
      await SL.Words.set(words, SL.Words.KNOWN, p.lang);
      SL.toast(`${words.length} word${words.length > 1 ? 's' : ''} marked known`, 'ok');
    }

    // ---------------------------------------------------------------- Anki
    async addLine(cue) {
      const p = this.primary();
      if (!p) return SL.toast('No subtitles to add', 'error');
      if (!cue) {
        cue = this.curCue();
      }
      if (!cue) return SL.toast('No line here', 'error');
      SL.toast('Adding the line as a card…');
      try {
        const text = this.cueText(cue).replace(/\n/g, ' ');
        let tr = this.translationFor(cue);
        if (!tr) tr = (await SL.send('translate', { text, sl: p.lang, tl: SL.S.nativeLang })).text;
        const media = await this.mediaFor(cue);
        const res = await SL.send('anki.add', {
          note: Object.assign(
            {
              word: '',
              sentence: text,
              sentenceTranslation: tr,
              lang: p.lang,
              deck: SL.deckFor ? SL.deckFor(SL.S, p.lang) : SL.S.ankiDeck,
              title: this.title(),
              url: this.shareUrl(cue),
              time: this.onAir() ? null : cue.start,
              end: isFinite(cue.end) && !this.onAir() ? cue.end : null,
            },
            media
          ),
        });
        if (SL.sessionTap) SL.sessionTap('card');
        const msg = SL.cardSavedText(res);
        SL.toast(msg.text, msg.kind);
      } catch (e) {
        SL.toast(String(e.message || e), 'error');
      }
    }

    // One capture at a time: a second card waits for the first to finish and restore the video.
    mediaFor(cue) {
      return this.capture(cue, { image: !!SL.S.ankiScreenshot, audio: !!SL.S.ankiAudio, quiet: false });
    }

    /**
     * Picture and/or audio of a line for a card: { image?, audio?, imageErr?, audioErr? }.
     * opts: { image, audio, padStart, padEnd, padsFromSettings, now } — now: the frame on screen,
     * not the line's middle. padsFromSettings (or no padStart / padEnd) takes the padding from the
     * video settings (ankiAudioPadStart / End, else ankiAudioPad); given values are used as they are.
     */
    capture(cue, opts) {
      opts = opts || {};
      const run = (this.mediaChain || Promise.resolve()).then(() => this.captureNow(cue, opts));
      this.mediaChain = run.catch(() => {});
      return run;
    }

    async captureNow(cue, opts) {
      const out = {};
      const v = this.video;
      const oldT = v.currentTime;
      const wasPaused = v.paused;
      const pads = this.pads();
      // opts.padsFromSettings: the video settings' padding (start / end) whatever else is passed;
      // otherwise a given padStart / padEnd is taken literally (the card editor's own values).
      const lit = (v, d) => (!opts.padsFromSettings && v != null && v !== '' && isFinite(+v) ? Math.max(0, +v) : d);
      const padS = lit(opts.padStart, pads.s);
      const padE = lit(opts.padEnd, pads.e);
      if (this.onAir()) return this.captureAir(cue, opts, padS, padE);
      this.recording = true;
      this.capMoved = false;
      this.endSkip();
      // What just played, when the tape has it: the video stays where it is.
      const tape = this.tape;
      if (tape && !opts.now) {
        if (opts.image) {
          const f = tape.frame(cue);
          if (f) {
            out.image = f;
            opts = Object.assign({}, opts, { image: false });
          }
        }
        if (opts.audio && cue.end !== Infinity) {
          const d = SL.S.subtitleDelay || 0;
          const b = cue.end + padE + d;
          // Still playing its last moments: wait for them (up to 2 s) rather than go back.
          const left = b - tape.heard();
          if (!v.paused && tape.heard() >= cue.start + d && left > 0 && left < 2) await new Promise((r) => setTimeout(r, (left / (v.playbackRate || 1)) * 1000 + 200));
          let a = null;
          try {
            // (play modes stop a little before a line's end: up to 0.2 s of it may be missing)
            a = tape.clip(Math.max(0, cue.start - padS) + d, b, [cue.start + d + 0.1, cue.end + d - 0.2]);
          } catch {}
          if (a) {
            out.audio = a;
            opts = Object.assign({}, opts, { audio: false });
          }
        }
      }
      try {
        if (opts.image) {
          try {
            out.image = await this.screenshot(opts.now ? null : cue);
          } catch (e) {
            console.warn('[Subling] screenshot', e);
            out.imageErr = String((e && e.message) || e);
          }
        }
        if (opts.audio && cue.end !== Infinity) {
          try {
            out.audio = await this.recordAudio(cue, { padStart: padS, padEnd: padE });
          } catch (e) {
            console.warn('[Subling] audio', e);
            out.audioErr = String((e && e.message) || e);
            if (opts.quiet === false) SL.toast('Could not record audio here: ' + (e.message || e), 'warn');
          }
        }
      } finally {
        // Put the video back where it was, in the same play state.
        try {
          if (this.capMoved) {
            v.pause();
            await this.waitSeek(oldT);
          }
        } finally {
          this.recording = false;
          if (!wasPaused && v.paused) v.play().catch(() => {});
        }
      }
      return out;
    }

    waitSeek(t) {
      return new Promise((resolve) => {
        const v = this.video;
        let done = false;
        const fin = () => {
          if (done) return;
          done = true;
          v.removeEventListener('seeked', fin);
          setTimeout(resolve, 120);
        };
        v.addEventListener('seeked', fin);
        setTimeout(fin, 3000);
        this.rawSeek(t, false);
      });
    }

    async screenshot(cue) {
      const v = this.video;
      const t = this.time();
      // A player outside the page (Subling for the Mac: mpv) cuts the frame from the file itself.
      const outside = SL.mediaHost;
      if (outside && outside.frame) {
        const d = SL.S.subtitleDelay || 0;
        const at = cue && cue.end !== Infinity && (t < cue.start - 0.3 || t > cue.end + 0.3) ? (cue.start + cue.end) / 2 + d : v.currentTime;
        return outside.frame(at, SL.S.ankiImageWidth || 640);
      }
      if (cue && (t < cue.start - 0.3 || t > cue.end + 0.3) && cue.end !== Infinity) {
        if (!v.paused) v.pause();
        this.capMoved = true;
        await this.waitSeek((cue.start + cue.end) / 2 + (SL.S.subtitleDelay || 0));
      }
      // 1) Draw the frame straight from the video (clean, no player controls).
      try {
        const maxW = SL.S.ankiImageWidth || 640;
        const w = Math.min(maxW, v.videoWidth || maxW);
        const h = Math.round((w * (v.videoHeight || 9)) / (v.videoWidth || 16));
        const c = document.createElement('canvas');
        c.width = w;
        c.height = h;
        const ctx = c.getContext('2d');
        ctx.drawImage(v, 0, 0, w, h);
        const px = ctx.getImageData(0, 0, w, h).data;
        let lum = 0;
        let n = 0;
        for (let i = 0; i < px.length; i += 4 * 97) {
          lum += px[i] + px[i + 1] + px[i + 2];
          n++;
        }
        if (lum / n > 6) return c.toDataURL('image/jpeg', 0.85).split(',')[1];
      } catch {}
      // 2) Protected video: capture the visible tab and crop to the video.
      // Only in the top frame: inside an iframe the rect would not match the tab image.
      // Subling's own overlay and the player's controls are hidden for the capture, so the
      // card gets the picture only, like the canvas path above.
      if (window.top !== window) throw new Error('no frame capture inside an iframe');
      // (opacity, not only visibility: a child set to visibility:visible would still show)
      const host = SL.hostEl();
      const prev = host ? [host.style.visibility, host.style.opacity] : null;
      if (host) {
        host.style.visibility = 'hidden';
        host.style.opacity = '0';
      }
      const restorePage = hidePlayerChrome(v);
      try {
        await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
        const r = v.getBoundingClientRect();
        return await SL.send('capture', { rect: { x: r.left, y: r.top, w: r.width, h: r.height }, vw: window.innerWidth, maxW: SL.S.ankiImageWidth || 640 });
      } finally {
        restorePage();
        if (host) [host.style.visibility, host.style.opacity] = prev;
      }
    }

    /** Audio of a line; opts.padStart / padEnd in seconds (default: settings.ankiAudioPad both ends). */
    async recordAudio(cue, opts) {
      const v = this.video;
      const S = SL.S;
      const def = S.ankiAudioPad || 0;
      const padS = opts && opts.padStart != null ? +opts.padStart : def;
      const padE = opts && opts.padEnd != null ? +opts.padEnd : def;
      const start = Math.max(0, cue.start - padS);
      const end = cue.end + padE;
      // A player outside the page (Subling for the Mac: mpv) cuts the sound from the file itself.
      if (SL.mediaHost && SL.mediaHost.audio) {
        const d = S.subtitleDelay || 0;
        return SL.mediaHost.audio(start + d, end + d);
      }
      // Position and play state are restored by the caller.
      const restore = () => v.pause();

      const playThrough = () =>
        new Promise((resolve) => {
          const limit = ((end - start) / (v.playbackRate || 1)) * 1000 + 2500;
          const t0 = performance.now();
          const tick = () => {
            if (this.time() >= end || performance.now() - t0 > limit || v.ended) return resolve();
            setTimeout(tick, 30);
          };
          v.play().then(tick, () => resolve());
        });

      // 1) Record from the video element itself.
      let stream = null;
      try {
        stream = v.captureStream ? v.captureStream() : v.mozCaptureStream ? v.mozCaptureStream() : null;
      } catch (e) {
        stream = null;
      }
      const audioTracks = stream ? stream.getAudioTracks() : [];
      let blob = null;
      let mime = '';
      let ctx = null;
      let rec = null;
      try {
        if (audioTracks.length && typeof MediaRecorder !== 'undefined') {
          if (!v.captureStream && v.mozCaptureStream) {
            // Firefox mutes the element while capturing: play the captured audio back.
            try {
              ctx = new AudioContext();
              ctx.createMediaStreamSource(stream).connect(ctx.destination);
            } catch {}
          }
          this.capMoved = true;
          await this.waitSeek(start + (SL.S.subtitleDelay || 0));
          mime = ['audio/webm;codecs=opus', 'audio/ogg;codecs=opus', 'audio/webm'].find((m) => MediaRecorder.isTypeSupported(m)) || '';
          rec = new MediaRecorder(new MediaStream(audioTracks), mime ? { mimeType: mime } : {});
          const chunks = [];
          rec.ondataavailable = (e) => e.data && e.data.size && chunks.push(e.data);
          rec.start(200);
          await playThrough();
          await new Promise((r) => {
            rec.onstop = r;
            rec.stop();
          });
          blob = new Blob(chunks, { type: mime || 'audio/webm' });
          restore();
        }
      } finally {
        if (rec && rec.state !== 'inactive') try { rec.stop(); } catch {}
        // End the capture (Firefox routes the element's audio back to the speakers), then drop the playback graph.
        if (stream) stream.getTracks().forEach((t) => t.stop());
        if (ctx) ctx.close().catch(() => {});
      }
      if (blob && blob.size > 3000) {
        return { data: await blobToB64(blob), ext: /ogg/.test(mime) ? 'ogg' : 'webm' };
      }

      // 2) Protected video (Netflix, Disney+…): record the tab's audio instead (Chrome).
      if (S.ankiTabAudio) {
        this.capMoved = true;
        await this.waitSeek(start + (SL.S.subtitleDelay || 0));
        try {
          await SL.send('tabAudio.start', {});
        } catch (e) {
          const msg = String((e && e.message) || e);
          if (/not available|unsupported/i.test(msg)) throw e;
          // Chrome lets an extension record a tab only after the user allows it on that tab.
          const mac = /Mac|iPhone|iPad/i.test(navigator.platform || navigator.userAgent || '');
          throw new Error(`allow it once on this tab: turn on “Allow capture” in the Subling popup, or press ${mac ? '⌥R' : 'Alt+R'}`);
        }
        try {
          await playThrough();
        } catch (e) {
          await SL.send('tabAudio.stop', {}).catch(() => {}); // a failed card must not leave the tab being recorded
          throw e;
        }
        const data = await SL.send('tabAudio.stop', {});
        restore();
        return { data, ext: 'webm' };
      }
      throw new Error('this video does not allow recording');
    }

    // ---------------------------------------------------------------- keys
    /**
     * Player keys (hub priority 50; the open card at 100 goes first). Returns true when used:
     * the hub then keeps the key from the site, so YouTube never also acts on it. Without
     * subtitles nothing is claimed, and the site's own keys (K, J, L, F, M, Space…) keep working.
     */
    onKey(e) {
      if (e.ctrlKey || e.metaKey) return false;
      const p = this.primary();
      if (!p || !p.cues.length || this.destroyed) return false;
      const S = SL.S;
      const M = (spec) => !!spec && SL.keyMatch(e, spec);
      const key = e.key;

      // Alt+← / Alt+→ (settings.keySeek and its mirror): 5 s back / ahead.
      const seek = S.keySeek || 'Alt+ArrowRight';
      const mirror = seek.replace(/ArrowRight$/, '\u0000').replace(/ArrowLeft$/, 'ArrowRight').replace('\u0000', 'ArrowLeft');
      if (M(seek)) return this.seekBy(/ArrowLeft$/.test(seek) ? -5 : 5), true;
      if (mirror !== seek && M(mirror)) return this.seekBy(/ArrowLeft$/.test(mirror) ? -5 : 5), true;
      if (e.altKey) {
        // Alt+N: the next word of the line, new or not.
        if (M('Alt+' + (S.keyNextUnknown || 'n'))) return this.lookupNextUnknown(false, true), true;
        return false;
      }

      // Word status on the hovered word (the open card handles these itself).
      const digit = /^(?:Digit|Numpad)([1-4])$/.exec(e.code || '') || (/^[1-4]$/.test(key) ? [0, key] : null);
      if (digit && !e.shiftKey) {
        // 1–4 always stay with Subling while subtitles show: YouTube would jump to 10–40 %.
        this.setHoveredStatus(+digit[1] - 1).then((ok) => ok || SL.toast('Point at a word, then press 1–4 (new, learning, known, ignored)'));
        return true;
      }
      const letter = SL.keyChar(e);
      const LETTERS = { u: 0, t: 1, k: 2, i: 3 };
      if (!e.shiftKey && letter in LETTERS && this.hoveredWord()) {
        // Only over a word: K is the site's play / pause otherwise.
        this.setHoveredStatus(LETTERS[letter]);
        return true;
      }

      const map = [
        [S.keyKnownLine, () => this.markLineKnown()],
        ['Shift+' + (S.keyTarget || 'w'), () => this.action('secondary')],
        [S.keyPrev, () => this.jump(-1)],
        [S.keyReplay, () => this.jump(0)],
        [S.keySlow, () => this.slowReplay()],
        [S.keyLoop, () => this.toggleLoop()],
        [S.keyDictate, () => this.toggleDictation()],
        [S.keyShadow, () => this.toggleShadow()],
        [S.keyNext, () => this.jump(1)],
        [S.keyAddLine, () => this.oneKeyCard()],
        [S.keyCreator, () => this.openCreator()],
        [S.keyBookmark, () => this.toggleBookmark()],
        [S.keySubs, () => this.action('subs')],
        [S.keyTarget, () => this.action('target')],
        [S.keyTranscript, () => this.togglePanel()],
        [S.keyCopy, () => this.copyLine()],
        [S.keyNextUnknown, () => this.lookupNextUnknown(false)],
        [S.keyTranslation, () => this.action('trmode')],
        [S.keyPlayMode, () => this.cycleMode()],
        [S.keyAutoPause, () => this.action('autopause')],
      ];
      for (const [spec, fn] of map) {
        if (M(spec)) {
          fn();
          return true;
        }
      }
      if (S.arrowKeys !== false && !e.altKey) {
        if (key === 'ArrowLeft' && !e.shiftKey) return this.jump(-1), true;
        if (key === 'ArrowRight' && !e.shiftKey) return this.jump(1), true;
        if (key === 'ArrowDown' && !e.shiftKey) return this.jump(0), true;
        if (key === 'ArrowUp') return this.action(e.shiftKey ? 'secondary' : 'target'), true;
      }
      return false;
    }

    // Escape closes the "more" menu, the video settings, then the subtitle browser.
    onEscKey(e) {
      if (e.key !== 'Escape' || e.ctrlKey || e.metaKey || e.altKey || SL.Card.isOpen()) return false;
      if (this.pop) {
        this.closePop(true);
        return true;
      }
      if (this.panelOpen && !this.pmore.hidden) {
        this.closeMore();
        return true;
      }
      if (this.again) {
        this.stopAgain();
        return true;
      }
      if (this.sheetOpen) {
        this.toggleSheet(false);
        return true;
      }
      if (this.panelOpen) {
        this.togglePanel(false);
        return true;
      }
      return false;
    }

    state() {
      return {
        tracks: SL.Tracks.list().map((t) => ({ id: t.id, lang: t.lang, label: t.label, source: t.source, cues: t.cues.length, forced: t.forced })),
        primary: this.primaryId,
        secondary: this.secondaryId,
        stats: this.stats,
        site: this.site.name,
        videoKey: this.videoKey(),
        bookmarks: this.bookmarks.filter((b) => b.id).length,
        playMode: SL.S.playMode || 'default',
        video: {
          ...this.about(),
          time: Math.floor(this.video.currentTime || 0),
          duration: isFinite(this.video.duration) ? Math.round(this.video.duration) : 0,
          live: this.video.duration === Infinity,
          locked: !!this.video.mediaKeys,
        },
      };
    }
  }

  /** The first of these pictures that isn't black (a scene change, a loading screen), as base64, or ''. */
  async function brightest(blobs) {
    for (const b of blobs.slice(0, 4)) {
      const bmp = await createImageBitmap(b);
      const c = document.createElement('canvas');
      c.width = 64;
      c.height = 36;
      const x = c.getContext('2d');
      x.drawImage(bmp, 0, 0, 64, 36);
      bmp.close();
      const px = x.getImageData(0, 0, 64, 36).data;
      let lum = 0;
      for (let i = 0; i < px.length; i += 4) lum += px[i] + px[i + 1] + px[i + 2];
      if (lum / (px.length / 4) > 6) return blobToB64(b);
    }
    return '';
  }

  /** Room for a line still being said, in ems: a third of a full line at a time. */
  function draftWidth(text, lang) {
    const dense = /^(ja|zh|yue|ko|th)/.test(lang);
    const step = dense ? 9 : 22; // characters
    return Math.round(Math.ceil((text.length + 1) / step) * step * (dense ? 1.05 : 0.5));
  }
  /** Who speaks (settings.madeVoices): a small mark with a shape and a colour of its own. */
  const VOICE = ['M6 1a5 5 0 1 0 0 10A5 5 0 0 0 6 1z', 'M6 .8 11.5 11H.5z', 'M1.5 1.5h9v9h-9z', 'M6 .3 11.7 6 6 11.7.3 6z'];
  const voiceMark = (id) => `<svg class="vo v${id % 4}" viewBox="0 0 12 12" role="img" aria-label="Voice ${id + 1}"><title>Voice ${id + 1}</title><path d="${VOICE[id % 4]}"/></svg>`;

  async function blobToB64(blob) {
    const buf = new Uint8Array(await blob.arrayBuffer());
    let s = '';
    for (let i = 0; i < buf.length; i += 0x8000) s += String.fromCharCode.apply(null, buf.subarray(i, i + 0x8000));
    return btoa(s);
  }

  // For a tab capture: hide everything drawn over the video inside its player box (play
  // buttons, control bars, title overlays), keeping the video and the boxes that hold it.
  function hidePlayerChrome(v) {
    const vr = v.getBoundingClientRect();
    const area = vr.width * vr.height;
    let box = null;
    for (let el = v.parentElement; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
      const r = el.getBoundingClientRect();
      if (r.width * r.height > area * 1.6) break;
      box = el;
    }
    if (!box || !area) return () => {};
    const keep = [v];
    for (let el = v.parentElement; el && el !== box; el = el.parentElement) keep.push(el);
    keep.forEach((el) => el.setAttribute('data-subling-keep', ''));
    box.setAttribute('data-subling-capture', '');
    const st = document.createElement('style');
    st.textContent = '[data-subling-capture] :not([data-subling-keep]){visibility:hidden !important;transition:none !important}';
    (document.head || document.documentElement).appendChild(st);
    return () => {
      st.remove();
      keep.forEach((el) => el.removeAttribute('data-subling-keep'));
      box.removeAttribute('data-subling-capture');
    };
  }

  // Hide the site's own subtitles while ours are showing (opacity keeps them readable for DOM capture).
  // Common players' caption layers (video.js, JW, Plyr, Shaka…) count on every site: ARTE has its own
  // entry but draws its subtitles with video.js.
  let hideEl = null;
  function setHideStyle(site) {
    const css = site
      ? `${[...new Set((site.hide || []).concat(SL.sites.GENERIC.hide, ['video::cue']))].join(',')}{opacity:0 !important}`
      : '';
    if (!css) {
      if (hideEl) hideEl.textContent = '';
      return;
    }
    if (!hideEl || !hideEl.isConnected) {
      hideEl = document.createElement('style');
      hideEl.id = 'subling-hide-native';
      (document.head || document.documentElement).appendChild(hideEl);
    }
    if (hideEl.textContent !== css) hideEl.textContent = css;
  }

  /**
   * Room for the docked subtitle browser: the page gets a right margin of `w` px (0 = none), so the
   * video sits beside the list instead of under it. YouTube's top bar is fixed: it is narrowed too.
   * The page is told it was resized, so players that size themselves in script (YouTube) follow.
   */
  const DOCK_MIN = 1000; // narrowest window that docks the subtitle browser beside the video
  let dockEl = null;
  let dockW = 0;
  let dockOwner = null; // the player whose browser holds the room (pages can have several players)
  function setDock(w, site, owner) {
    w = Math.max(0, Math.round(w || 0));
    if (!w && owner && dockOwner && owner !== dockOwner) return; // another player's browser is open
    dockOwner = w ? owner || null : null;
    if (w === dockW) return;
    dockW = w;
    if (!dockEl || !dockEl.isConnected) {
      dockEl = document.createElement('style');
      dockEl.id = 'subling-dock';
      (document.head || document.documentElement).appendChild(dockEl);
    }
    let css = '';
    if (w) {
      css = `html{margin-right:${w}px !important;width:auto !important;min-width:0 !important}`;
      if (site && site.id === 'youtube') {
        css +=
          // ytd-app is absolutely placed against the window, so the html margin alone does not narrow it.
          `ytd-app{width:calc(100% - ${w}px) !important;right:auto !important;min-width:0 !important}` +
          `ytd-app #masthead-container,#masthead-container.ytd-app{right:${w}px !important;width:auto !important;left:0 !important}` +
          // The related-videos column gives up its room, so the video keeps its size beside the list.
          `ytd-watch-flexy:not([fullscreen]) #columns>#secondary{display:none !important}` +
          // YouTube sizes the columns from the window width (min-widths of the player plus the
          // related column), so on its own the player would stay as wide as before and run under
          // the list. Let the columns and the player follow the narrowed page instead.
          `ytd-watch-flexy:not([fullscreen]) #columns{min-width:0 !important;max-width:100% !important;box-sizing:border-box !important}` +
          `ytd-watch-flexy:not([fullscreen]) #columns>#primary{min-width:0 !important;max-width:var(--ytd-watch-flexy-max-player-width) !important;flex:1 1 auto !important;width:auto !important}` +
          `ytd-watch-flexy:not([fullscreen]) #primary #player-container-outer{min-width:0 !important}` +
          `ytd-watch-flexy:not([fullscreen]) #full-bleed-container{max-width:100% !important;min-width:0 !important}`;
      }
    }
    dockEl.textContent = css;
    // Let the page lay itself out again for its new width.
    requestAnimationFrame(() => {
      try {
        window.dispatchEvent(new Event('resize'));
      } catch {}
    });
  }

  /**
   * What stays on the video while Subling is off (settings.enabled): its name and the switch, in the
   * same corner, so it can be turned on again right there. It shows only while the pointer moves
   * over the picture, and does nothing else.
   */
  class OffTab {
    constructor(video, site) {
      this.video = video;
      this.site = site;
      this.stage = document.createElement('div');
      this.stage.className = 'sl-stage';
      this.stage.innerHTML = `<div class="sl-top">${powerPill(false)}</div>`;
      this.bar = this.stage.firstElementChild;
      SL.root().appendChild(this.stage);
      const own = (e) => {
        e.stopPropagation(); // the site's player must not pause or play
        if (e.type === 'mousedown') e.preventDefault();
        if (e.type === 'click' && e.target.closest('[data-act=power]')) SL.setSettings({ enabled: true });
      };
      ['click', 'mousedown', 'dblclick'].forEach((t) => this.bar.addEventListener(t, own));
      this.timer = setInterval(() => this.update(), 250);
      this.wake(3500); // just turned off: here is how to turn it on again
    }

    /** Is this a video to offer the switch on (not a preview, nor a page's moving background)? */
    static wants(video, S) {
      return SL.HAS_POWER && barMode(S) !== 'hidden' && !(video.loop && video.muted) && !(SL.siteSwitch && SL.siteSwitch());
    }

    onMouseMove(e, ms = 2500) {
      const r = this.video.getBoundingClientRect();
      const inside = e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
      if (inside || SL.evPath(e).includes(this.bar)) this.wake(ms);
    }

    wake(ms) {
      this.awakeUntil = performance.now() + ms;
      this.update();
    }

    update() {
      const now = performance.now();
      const r = this.box();
      const s = this.stage.style;
      for (const k of ['left', 'top', 'width', 'height']) s[k] = r[k] + 'px';
      const on = now < this.awakeUntil || this.bar.matches(':hover') || !!this.bar.querySelector(':focus-visible');
      if (on) this.barRoom(r, now);
      this.stage.classList.toggle('bar-on', on);
      this.bar.setAttribute('aria-hidden', String(!on));
    }

    fitBar() {}

    destroy() {
      clearInterval(this.timer);
      this.stage.remove();
    }
  }
  OffTab.prototype.box = Player.prototype.box;
  OffTab.prototype.barRoom = Player.prototype.barRoom;

  SL.Player = Player;
  SL.OffTab = OffTab;
  SL.cuesAt = cuesAt;
  SL.bsearch = bsearch;
})(typeof globalThis !== 'undefined' ? globalThis : self);
