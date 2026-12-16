import Foundation

/// Harbor's own content script for Subling's overlay page, run after Subling's scripts (the vendored
/// `mac/mpv-glue.js` already makes the page's `<video>` follow mpv). It adds what a phone needs:
///
/// - a phone viewport for the overlay page (it was written for the Mac);
/// - where Subling's touchable parts are, so `SublingPassthroughView` lets every other touch
///   through to Harbor's own gestures and controls;
/// - room for Harbor's controls: the line moves above the bottom bar and Subling's bar sits under
///   the top bar while they show, and Subling's bar wakes and sleeps with them.
///
/// Page → app: `webkit.messageHandlers.harbor.postMessage({ op: 'hit' | 'langs', … })`.
/// App → page: `__slHarbor.chrome({ shown, top, bottom, locked })`, `__slHarbor.status()`.
enum SublingHarborScript {
    static let source = #"""
(function (g) {
  'use strict';
  const SL = g.SL;
  const H = g.webkit && g.webkit.messageHandlers && g.webkit.messageHandlers.harbor;
  if (!SL || !H || g.__slHarbor) return;
  const post = (op, data) => {
    try {
      H.postMessage(Object.assign({ op }, data || {}));
    } catch {}
  };

  // ---------------------------------------------------------------- a phone-sized page
  function viewport() {
    if (!document.head || document.querySelector('meta[name=viewport]')) return;
    const m = document.createElement('meta');
    m.name = 'viewport';
    m.content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
    document.head.appendChild(m);
    const st = document.createElement('style');
    st.textContent = 'html,body{-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;touch-action:manipulation}' +
      '#harbor-bottom{position:fixed;left:0;right:0;bottom:0;height:0;pointer-events:none;opacity:0}';
    document.head.appendChild(st);
  }

  // ---------------------------------------------------------------- Harbor's controls
  // An empty box where Harbor's bottom bar is: Subling measures it like any site's controls
  // (player.js siteBottom) and moves the line above it while it shows.
  let ctl = null;
  const chrome = { shown: false, top: 0, bottom: 0, locked: false };
  function ctlBox() {
    if (ctl && ctl.isConnected) return ctl;
    if (!document.body) return null;
    ctl = document.createElement('div');
    ctl.id = 'harbor-bottom';
    document.body.appendChild(ctl);
    return ctl;
  }
  const site = SL.sites && SL.sites.SITES && SL.sites.SITES.find((s) => s.id === 'mpv');
  if (site) site.bottom = ['#harbor-bottom'];

  const SHEET = '.sl-top{top:calc(10px + var(--harbor-top,0px)) !important;transition:top .2s ease-out}' +
    '.sl-corner{top:calc(10px + var(--harbor-top,0px)) !important}' +
    '@media (orientation:landscape){.sl-card:not(.editing),.sl-sheet,.sl-panel{padding-right:env(safe-area-inset-right,0px) !important}}';
  let sheetRoot = null;
  function addSheet() {
    const host = SL.hostEl && SL.hostEl();
    if (!host) return;
    const root = SL.root();
    if (!root || root === sheetRoot) return;
    sheetRoot = root;
    try {
      const s = new CSSStyleSheet();
      s.replaceSync(SHEET);
      root.adoptedStyleSheets = [...root.adoptedStyleSheets, s];
    } catch {
      const el = document.createElement('style');
      el.textContent = SHEET;
      root.appendChild(el);
    }
  }

  // Subling's bar hangs from the top of the picture: under Harbor's top bar while that shows.
  let lastTop = -1;
  function applyTop() {
    const host = SL.hostEl && SL.hostEl();
    const p = SL.player;
    if (!host || !p || !p.video) return;
    let top = 0;
    try {
      const r = p.video.getBoundingClientRect();
      top = Math.round(Math.max(0, (chrome.shown ? chrome.top : chrome.safeTop || 0) - r.top));
    } catch {}
    if (top === lastTop && host.style.getPropertyValue('--harbor-top')) return;
    lastTop = top;
    host.style.setProperty('--harbor-top', top + 'px');
  }

  function applyChrome() {
    const box = ctlBox();
    if (box) {
      box.style.height = Math.max(0, chrome.bottom) + 'px';
      box.style.opacity = chrome.shown ? '1' : '0';
    }
    const p = SL.player;
    applyTop();
    if (p) {
      const now = performance.now();
      if (chrome.shown) p.awakeUntil = Math.max(p.awakeUntil || 0, now + 700);
      else if (!wasShown) { /* nothing */ } else p.awakeUntil = Math.min(p.awakeUntil || 0, now + 200);
      p._sbAt = 0; // measure the controls again now
      try {
        p.updateChrome();
      } catch {}
    }
    wasShown = chrome.shown;
  }
  let wasShown = false;

  // ---------------------------------------------------------------- where Subling can be touched
  function modal() {
    const p = SL.player;
    try {
      if (SL.Card && SL.Card.isOpen && SL.Card.isOpen()) return true;
    } catch {}
    return !!(p && (p.pop || p.sheetOpen || p.panelOpen));
  }
  function rects() {
    const out = [];
    const host = SL.hostEl && SL.hostEl();
    if (!host) return out;
    const root = SL.root();
    const walk = (el, depth) => {
      if (el.nodeType !== 1 || el.tagName === 'STYLE' || el.hidden) return;
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden' || +cs.opacity < 0.05) return;
      if (cs.pointerEvents !== 'none') {
        const r = el.getBoundingClientRect();
        if (r.width > 1 && r.height > 1) out.push([Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)]);
        return;
      }
      if (depth < 8) for (const c of el.children) walk(c, depth + 1);
    };
    for (const c of root.children) walk(c, 0);
    return out;
  }
  let lastHit = '';
  function report() {
    let list = [];
    let m = false;
    try {
      list = chrome.locked ? [] : rects();
      m = !chrome.locked && modal();
    } catch {}
    const key = JSON.stringify(list) + m;
    if (key === lastHit) return;
    lastHit = key;
    post('hit', { rects: list, modal: m });
  }
  let lastLangs = '';
  function langs() {
    const S = SL.S;
    if (!S || !S.targetLang) return;
    const key = S.targetLang + '|' + (S.nativeLang || '');
    if (key === lastLangs) return;
    lastLangs = key;
    post('langs', { target: S.targetLang, native: S.nativeLang || '' });
  }

  function tick() {
    viewport();
    addSheet();
    applyTop();
    if (ctl === null && chrome.bottom) applyChrome();
    const p = SL.player;
    if (p && chrome.shown) p.awakeUntil = Math.max(p.awakeUntil || 0, performance.now() + 700);
    langs();
    report();
  }
  setInterval(tick, 160);
  for (const type of ['pointerup', 'click', 'touchend']) {
    g.addEventListener(type, () => {
      setTimeout(report, 0);
      setTimeout(report, 90);
    }, { capture: true, passive: true });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', tick, { once: true });
  else tick();

  Object.defineProperty(g, '__slHarbor', {
    value: {
      chrome(m) {
        Object.assign(chrome, m || {});
        applyChrome();
        report();
        return true;
      },
      /** What the overlay shows, for Harbor's debug driver. */
      status() {
        const p = SL.player;
        const text = (el) => (el ? (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim() : '');
        const pr = p && p.primary ? p.primary() : null;
        return {
          player: !!p,
          time: p && p.video ? +(+p.video.currentTime).toFixed(2) : null,
          paused: p && p.video ? p.video.paused : null,
          primary: p && p.subsEl ? text(p.subsEl.querySelector('.sl-primary')) : '',
          secondary: p && p.subsEl ? text(p.subsEl.querySelector('.sl-secondary')) : '',
          track: pr ? { id: pr.id, lang: pr.lang, label: pr.label, lines: pr.cues.length } : null,
          tracks: SL.Tracks ? SL.Tracks.list().map((t) => ({ id: t.id, lang: t.lang, label: t.label, lines: t.cues.length })) : [],
          target: SL.S && SL.S.targetLang,
          native: SL.S && SL.S.nativeLang,
          card: !!(SL.Card && SL.Card.isOpen && SL.Card.isOpen()),
          barOn: !!(p && p._barOn),
          rects: rects(),
          modal: modal(),
          view: [g.innerWidth, g.innerHeight],
        };
      },
      /** For Harbor's debug driver: a press on the n-th element matching `sel` inside Subling's
       *  overlay (or at a point, with sel "@x,y"), with the events a finger makes. Answers where it pressed. */
      press(sel, n) {
        const root = SL.root();
        let el = null;
        let x = 0;
        let y = 0;
        if (sel[0] === '@') {
          [x, y] = sel.slice(1).split(',').map(Number);
          el = root.elementFromPoint(x, y) || document.elementFromPoint(x, y);
        } else {
          el = root.querySelectorAll(sel)[n || 0];
          if (!el) return null;
          const r = el.getBoundingClientRect();
          x = r.left + r.width / 2;
          y = r.top + r.height / 2;
        }
        if (!el) return null;
        const o = { bubbles: true, composed: true, cancelable: true, clientX: x, clientY: y, button: 0, pointerId: 7, pointerType: 'touch', isPrimary: true };
        el.dispatchEvent(new PointerEvent('pointerdown', o));
        el.dispatchEvent(new MouseEvent('mousedown', o));
        el.dispatchEvent(new PointerEvent('pointerup', o));
        el.dispatchEvent(new MouseEvent('mouseup', o));
        el.dispatchEvent(new MouseEvent('click', o));
        return { x: Math.round(x), y: Math.round(y), el: (el.tagName || '') + '.' + (el.className || '') };
      },
    },
  });
  // ios/ios-ears.js asks the page's player for the address of its stream; Harbor reads the film's own sound instead
  // (SublingEars.swift), so any address will do.
  const real = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'currentSrc');
  Object.defineProperty(HTMLMediaElement.prototype, 'currentSrc', {
    configurable: true,
    get() {
      return this.id === 'mpv' ? 'https://harbor.invalid/film.m3u8' : real.get.call(this);
    },
  });
})(typeof globalThis !== 'undefined' ? globalThis : self);
"""#
}
