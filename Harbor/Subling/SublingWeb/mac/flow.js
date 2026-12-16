/*
 * Subling for the Mac: flowing lyrics. The whole song in big type, the line being sung bright, the
 * ones before it above and the next ones below, each with its translation; they move up as the song
 * goes. The lyrics window's usual look (mpv-glue.js, LAYOUTS.flow).
 *
 * The player (src/content/player.js) still does the work: which line is on, its words, colours and
 * translations, lookups and pausing. This draws its lines in its stage, in place of the single one,
 * and passes clicks and hovering on to it.
 */
(function (g) {
  'use strict';
  const SL = g.SL;
  if (!SL || !SL.Player || SL.Flow) return;

  const CSS = `
.fl-box{position:absolute;inset:0 4% var(--fl-b,0px) auto;width:var(--fl-w,92%);overflow:hidden;pointer-events:none;font-size:var(--fl-fs,34px);line-height:1.22;color:#fff;-webkit-mask-image:linear-gradient(to bottom,transparent 0,#000 11%,#000 78%,transparent 100%);mask-image:linear-gradient(to bottom,transparent 0,#000 11%,#000 78%,transparent 100%)}
.fl-box[hidden]{display:none}
.fl-in{position:absolute;left:0;right:0;top:0;transition:transform .55s cubic-bezier(.25,.8,.25,1)}
.fl-box.free .fl-in,.fl-box.jump .fl-in{transition:none}
.fl-row{padding:.42em .3em;opacity:.42;filter:blur(calc(var(--far,0) * .022em));transform-origin:left center;transform:scale(.94);transition:opacity .35s ease-out,filter .35s ease-out,transform .45s cubic-bezier(.25,.8,.25,1)}
.fl-row.r{text-align:right;transform-origin:right center}
.fl-box.two .fl-tx{max-width:84%}
.fl-row.cur{opacity:1;filter:none;transform:none}
.fl-box.free .fl-row,.fl-row:hover{filter:none}
.fl-row:not(.cur):hover,.fl-box.free .fl-row:not(.cur){opacity:.72}
.fl-tx{display:inline-block;max-width:100%;pointer-events:auto;cursor:pointer;text-align:inherit}
.fl-p{font-weight:750;letter-spacing:-.012em;overflow-wrap:break-word;text-wrap:pretty}
.fl-r{font-size:.5em;font-weight:550;margin-top:.2em;opacity:.8}
.fl-s{font-size:max(13px,.56em);line-height:1.3;font-weight:650;margin-top:.28em;opacity:.86}
.fl-r:empty,.fl-s:empty{display:none}
.fl-p:has(rt){line-height:1.7}
.fl-p rt{font-size:.4em;font-weight:500;user-select:none}
.fl-p .gl{max-width:9em}
.hide-t .fl-p,.hide-t .fl-r,.fl-box.no-tr .fl-s{display:none}
.fl-row:not(.cur) :is(.w,.wt){text-decoration-line:none!important;background:none!important}
.fl-row.cur .w,.fl-row.cur .wt{text-decoration-thickness:3px;text-underline-offset:.14em}
.tr-blur .fl-s{filter:blur(.3em);transition:filter .15s}
.tr-blur .fl-tx:hover .fl-s{filter:none}
.p-blur .fl-row.cur .fl-p{filter:blur(.28em);transition:filter .15s}
.p-blur .fl-row.cur .fl-tx:hover .fl-p{filter:none}
.sl-stage.off .fl-box,.m-hide .fl-box{display:none}
.sl-stage.flowing .sl-subs{visibility:hidden;pointer-events:none}
@media (prefers-reduced-motion:reduce){.fl-in,.fl-row{transition:none}.fl-row{transform:none}}
`;
  // In the lyrics window the folded bar's tab has no picture edge to hang from: a pill under the title bar.
  SL.CSS = (SL.CSS || '') + `
.in-window .sl-tab{top:-4px;height:30px;padding:0 9px 0 6px;border:1px solid rgba(255,255,255,.1);border-radius:999px}
.tb-folded.in-window .sl-note{top:46px}
`;
  const FREE_MS = 3500; // after scrolling by hand, back to the song
  const AT = 0.45; // where the line being sung sits: its middle, from the top

  const esc = (s) => String(s || '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

  let on = false;
  let box = null; // .fl-box
  let inner = null;
  let owner = null; // the player it is drawn in
  let rows = []; // [{ el, p, r, s, i, html, tr }]
  let trackKey = '';
  let at = -2; // the line it stands at
  let offset = 0;
  let freeUntil = 0;
  let freeTimer = null;

  /** The line to stand at: the one being sung, the last one in a pause, -1 before the first. */
  function standing(cues, cur, t) {
    if (cur.length) return cur[0];
    let k = -1;
    for (let i = 0; i < cues.length && cues[i].start <= t; i++) k = i;
    return k;
  }

  function build(player) {
    if (box && owner === player && box.isConnected) return;
    if (box) box.remove();
    owner = player;
    box = document.createElement('div');
    box.className = 'fl-box'; // not 'fl': that is the flag's place on the player's bar, in this same shadow root
    box.setAttribute('role', 'list');
    box.setAttribute('aria-label', 'Lyrics');
    const css = document.createElement('style');
    css.textContent = CSS;
    inner = document.createElement('div');
    inner.className = 'fl-in';
    box.append(css, inner);
    player.stage.insertBefore(box, player.stage.firstChild);
    if (typeof ResizeObserver === 'function') new ResizeObserver(() => place(true)).observe(box);
    trackKey = '';
    const rowOf = (e) => {
      const el = e.target.closest && e.target.closest('.fl-row');
      return el ? rows[+el.dataset.n] : null;
    };
    inner.addEventListener('mousedown', (e) => e.stopPropagation());
    inner.addEventListener('click', (e) => {
      const r = rowOf(e);
      if (!r || !e.target.closest('.fl-tx')) return;
      e.stopPropagation();
      // A word of the line being sung: look it up. Any other line: go there in the song.
      if (r.el.classList.contains('cur')) return player.onWordClick(e);
      free(0);
      player.panelAction('seek', { dataset: { i: String(r.i) } });
    });
    // Hovering the line being sung is hovering the subtitles: lookups, and the pause if it is on.
    let over = null;
    inner.addEventListener('mouseover', (e) => {
      const r = rowOf(e);
      const tx = r && r.el.classList.contains('cur') ? e.target.closest('.fl-tx') : null;
      if (tx && over !== tx) {
        over = tx;
        player.onSubsEnter();
      } else if (!tx && over) leave();
      if (tx) player.onWordHover(e);
    });
    const leave = () => {
      if (!over) return;
      over = null;
      player.onSubsLeave();
    };
    inner.addEventListener('mouseout', (e) => {
      const to = e.relatedTarget;
      if (over && !(to && over.contains(to))) leave();
    });
  }

  function fill(player, p) {
    const key = p ? p.id + ':' + p.rev + ':' + p.cues.length : '';
    if (key === trackKey) return;
    trackKey = key;
    at = -2;
    offset = 0;
    free(0);
    inner.textContent = '';
    rows = [];
    if (!p) return;
    const rtl = SL.langInfo(p.lang).rtl;
    p.cues.forEach((c, i) => {
      if (!player.cueText(c).trim()) return;
      const el = document.createElement('div');
      el.className = 'fl-row' + (c.side === 'r' ? ' r' : '');
      el.dataset.n = rows.length;
      el.setAttribute('role', 'listitem');
      el.innerHTML = `<div class="fl-tx"><div class="fl-p" dir="${rtl ? 'rtl' : 'auto'}" lang="${esc(p.lang)}"></div><div class="fl-r"></div><div class="fl-s"></div></div>`;
      inner.appendChild(el);
      rows.push({ el, i, p: el.querySelector('.fl-p'), r: el.querySelector('.fl-r'), s: el.querySelector('.fl-s'), html: null, tr: null });
    });
    box.classList.toggle('two', p.cues.some((c) => c.side === 'r'));
  }

  // Words of every line (with their colours); the line being sung as the player draws it, with
  // readings, word translations and the rest.
  function words(player, p, cur) {
    const color = player.colorable();
    const alone = cur.length === 1 ? cur[0] : -1;
    for (const r of rows) {
      const cue = p.cues[r.i];
      if (!cue) continue;
      let html = '';
      if (r.i === alone) html = player.pEl.innerHTML;
      if (!html) {
        player.tokens(cue, p.lang).forEach((tk, ti) => {
          html += tk.w ? `<span class="w ${color ? SL.statusClass(tk.k) : ''}" data-c="${r.i}" data-t="${ti}">${esc(tk.t)}</span>` : esc(tk.t).replace(/\n/g, ' ');
        });
      }
      if (html !== r.html) r.p.innerHTML = r.html = html;
      const tr = player.translationFor(cue) || (r.i === alone ? player.sEl.textContent : '');
      if (tr !== r.tr) r.s.textContent = r.tr = tr;
      const ro = r.i === alone ? player.rEl.textContent : '';
      if (r.r.textContent !== ro) r.r.textContent = ro;
    }
  }

  function stand(player, p, jump) {
    const cur = player.curIdx;
    const k = standing(p.cues, cur, player.time());
    const now = cur.length ? cur : k >= 0 ? [k] : [];
    let n = rows.findIndex((r) => r.i >= k);
    if (n < 0) n = rows.length - 1;
    rows.forEach((r, m) => {
      r.el.classList.toggle('cur', now.includes(r.i));
      r.el.style.setProperty('--far', String(Math.min(4, Math.abs(m - n))));
    });
    const moved = k !== at;
    at = k;
    if (!rows[n] || (freeUntil && !jump)) return;
    if (moved || jump) scrollTo(target(n), jump);
  }

  function target(n) {
    const el = rows[n].el;
    return box.clientHeight * AT - (el.offsetTop + el.offsetHeight / 2);
  }

  function scrollTo(y, jump) {
    offset = y;
    jump = jump || document.visibilityState === 'hidden'; // a covered window's rides stand still
    box.classList.toggle('jump', !!jump);
    inner.style.transform = `translateY(${Math.round(y)}px)`;
    if (jump) {
      void inner.offsetHeight; // placed, without a ride through the song
      box.classList.remove('jump');
    }
  }

  // Scrolled by hand: the lines are all clear, and go back to the song after a while.
  function free(ms) {
    clearTimeout(freeTimer);
    freeUntil = ms ? performance.now() + ms : 0;
    if (box) box.classList.toggle('free', !!ms);
    if (ms) {
      freeTimer = setTimeout(() => {
        free(0);
        place();
      }, ms);
    }
  }

  /** The line back in its place (the window changed size, the type did, a scroll ended). */
  function place(jump) {
    const p = owner && owner.primary();
    if (!on || !box || box.hidden || !p || !rows.length) return;
    const n = rows.findIndex((r) => r.i >= at);
    if (!freeUntil) scrollTo(target(n < 0 ? rows.length - 1 : n), jump);
  }

  function sync(player, force) {
    if (!on) return;
    build(player);
    // Dictation and shadowing work on the single line, with their own fields under it.
    const busy = !!(player.dict || player.shadow);
    const p = player.primary();
    const show = !busy && !!p && !p.live;
    player.stage.classList.toggle('flowing', show);
    box.hidden = !show;
    if (!show) return;
    const fresh = trackKey;
    fill(player, p);
    const jump = fresh !== trackKey;
    const key = player.curIdx.join(',') + '|' + standing(p.cues, player.curIdx, player.time());
    if (!force && !jump && key === box._key) return;
    box._key = key;
    const h = inner.offsetHeight;
    const k = at;
    words(player, p, player.curIdx);
    stand(player, p, jump);
    if (!jump && inner.offsetHeight !== h && k === at) place(true); // translations came in above: hold the line
  }

  const render = SL.Player.prototype.render;
  SL.Player.prototype.render = function (force) {
    const before = this.lastKey + '|' + this._lastSec;
    const r = render.call(this, force);
    if (this === SL.player || !SL.player) {
      try {
        sync(this, force || before !== this.lastKey + '|' + this._lastSec);
      } catch (e) {
        console.error('Subling flow', e);
      }
    }
    return r;
  };

  document.addEventListener(
    'wheel',
    (e) => {
      if (!on || !box || box.hidden || !rows.length) return;
      const b = box.getBoundingClientRect();
      if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom) return;
      // Not over Subling's card, menus or lists.
      const path = e.composedPath ? e.composedPath() : [];
      const top = SL.root().elementFromPoint ? SL.root().elementFromPoint(e.clientX, e.clientY) : path[0];
      if (top && SL.isOurs(top) && top !== SL.hostEl() && !box.contains(top)) return;
      free(FREE_MS);
      const max = target(0);
      const min = target(rows.length - 1);
      offset = Math.max(min, Math.min(max, offset - e.deltaY * (e.deltaMode ? 30 : 1)));
      inner.style.transform = `translateY(${Math.round(offset)}px)`;
    },
    { passive: true, capture: true }
  );

  document.addEventListener('visibilitychange', () => owner && !owner.destroyed && (sync(owner, true), place(true)));

  SL.Flow = {
    /** Turns the view on (w: its width, fs: its type size) or off. */
    set(o) {
      const was = on;
      on = !!o;
      const pl = SL.player;
      if (!on) {
        if (box) box.hidden = true;
        if (owner && owner.stage) owner.stage.classList.remove('flowing');
        return;
      }
      if (!pl) return;
      build(pl);
      box.style.setProperty('--fl-w', o.w);
      box.style.setProperty('--fl-b', (o.bottom || 0) + 'px');
      box.style.setProperty('--fl-fs', o.fs.toFixed(1) + 'px');
      box.classList.toggle('no-tr', o.tr === false); // its own choice, apart from film subtitles
      if (!was) box._key = null;
      sync(pl, true);
      place(true);
    },
    /** The line being sung, as drawn here (null when the player's own line shows). */
    line: () => (on && box && !box.hidden ? box.querySelector('.fl-row.cur .fl-tx') : null),
    /** The word under the pointer. */
    word: () => (on && box && !box.hidden ? box.querySelector('.w:hover') : null),
    _standing: standing, // for tests
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
