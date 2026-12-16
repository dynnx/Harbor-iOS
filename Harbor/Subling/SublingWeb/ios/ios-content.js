/* Subling for iPhone — the overlay on a phone. Runs in the content scripts' world right after
 * content/core.js, without changing the extension's own files:
 *
 *  - the lookup card opens as a bottom sheet (a side sheet in landscape);
 *  - bigger touch targets for the card's buttons, the bookmark button and the corner button;
 *  - subtitles stay readable on a small portrait player;
 *  - landscape "fullscreen": the page's player fills the screen inline, so Subling's subtitles
 *    stay on top (the system's fullscreen player would hide them).
 */
(function (g) {
  'use strict';
  const SL = g.SL;
  if (!SL || g.__slIOS) return;
  const shim = g.__slShim;

  // ---------------------------------------------------------------- inside the overlay (shadow root)
  const SHEET = `
@keyframes sl-ios-up{from{transform:translateY(24px);opacity:.4}to{transform:none;opacity:1}}
@keyframes sl-ios-side{from{transform:translateX(24px);opacity:.4}to{transform:none;opacity:1}}
@media (hover:none) and (pointer:coarse){
  /* lookup card: a bottom sheet */
  .sl-card:not(.editing){left:0 !important;right:0 !important;width:auto !important;top:auto !important;bottom:0 !important;max-height:min(64vh,560px) !important;border-radius:16px 16px 0 0 !important;border-left:0 !important;border-right:0 !important;border-bottom:0 !important;padding-bottom:env(safe-area-inset-bottom,0px);animation:sl-ios-up .24s cubic-bezier(.2,.9,.25,1) !important;box-shadow:0 -10px 30px rgba(0,0,0,.35) !important}
  .sl-card.editing{left:0 !important;right:0 !important;top:0 !important;bottom:0 !important;width:auto !important;max-height:none !important;border-radius:0 !important;padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px)}
  /* touch targets */
  .sl-card .ib{width:40px;height:40px;border-radius:10px}
  .sl-card .ib.sm{width:36px;height:36px}
  .sl-card .btn{height:40px;padding:0 14px;font-size:14px}
  .sl-card .btn.sm{height:36px;font-size:13.5px}
  .sl-card select{height:38px;font-size:15px}
  .sl-card input,.sl-card textarea{font-size:16px !important}
  .sl-corner{width:40px;height:40px;top:10px;right:10px}
  .bb{height:36px;min-width:36px}
  .sl-sheet{top:auto !important;left:0 !important;right:0 !important;bottom:0 !important;width:auto !important;max-height:72vh;border-radius:16px 16px 0 0 !important;padding-bottom:env(safe-area-inset-bottom,0px)}
  .sl-panel{width:100vw !important;border-left:0 !important}
  /* subtitles: never smaller than a phone can read */
  .sl-subs{font-size:max(var(--fs),17px);max-width:96%}
  .sl-secondary{font-size:max(14px,var(--fs2))}
  .w{padding:0 .02em}
  .w:hover{background:none}
  /* the line's buttons: one row above its right end, where none can fall off the screen's edge */
  .sl-subs>.sl-bm,.sl-subs>.sl-lp,.sl-subs>.sl-fx,.sl-subs>.sl-dt,.sl-subs>.sl-sh{left:auto;top:auto;bottom:100%;height:32px;padding:0 0 4px}
  .sl-subs>.sl-bm{right:0}
  .sl-subs>.sl-lp{right:36px}
  .sl-subs>.sl-fx{right:72px}
  .sl-subs>.sl-dt{right:108px}
  .sl-subs>.sl-sh{right:144px}
  .sl-subs>.sl-bm .c{width:28px;height:28px}
  /* correcting a line: at the top, above the keyboard */
  .sl-fix{top:6px;bottom:auto;padding:10px}
  .sl-fix input{font-size:16px}
  .sl-fix .fxw{margin-top:6px}
  .sl-fix .fxb{margin-top:6px}
}
@media (hover:none) and (pointer:coarse) and (orientation:landscape){
  .sl-card:not(.editing){left:auto !important;right:0 !important;top:0 !important;bottom:0 !important;width:min(400px,46vw) !important;max-height:none !important;border-radius:16px 0 0 16px !important;border-top:0 !important;padding-bottom:0;animation:sl-ios-side .22s cubic-bezier(.2,.9,.25,1) !important}
  .sl-subs{font-size:max(var(--fs),20px)}
  .sl-sheet{left:auto !important;top:0 !important;width:min(380px,50vw) !important;max-height:none;border-radius:16px 0 0 16px !important}
}
`;

  const done = new WeakSet();
  function addSheet(root) {
    if (!root || done.has(root)) return;
    done.add(root);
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
  const origRoot = SL.root;
  if (typeof origRoot === 'function') {
    SL.root = function () {
      const r = origRoot.apply(this, arguments);
      addSheet(r);
      return r;
    };
  }

  // ---------------------------------------------------------------- landscape: the player fills the screen
  // The app sets this when the phone is landscape on a page with a video (and the page asked for
  // fullscreen, or the person turned the phone). YouTube's mobile player resizes itself to its box.
  const PAGE_CSS = `
html.sl-ios-fs,html.sl-ios-fs body{overflow:hidden !important}
html.sl-ios-fs [data-sl-fs]{position:fixed !important;inset:0 !important;width:100vw !important;height:100vh !important;max-width:none !important;max-height:none !important;margin:0 !important;padding:0 !important;transform:none !important;z-index:2147483000 !important;background:#000 !important}
html.sl-ios-fs [data-sl-fs] video{width:100% !important;height:100% !important;left:0 !important;top:0 !important;object-fit:contain !important}
html.sl-ios-fs ytm-mobile-topbar-renderer,html.sl-ios-fs #header-bar,html.sl-ios-fs ytm-pivot-bar-renderer{display:none !important}
html.sl-ios-fs #player-container-id,html.sl-ios-fs .player-container{position:fixed !important;inset:0 !important;width:100vw !important;height:100vh !important;max-height:none !important;padding:0 !important;margin:0 !important;z-index:2147483000 !important;background:#000 !important;transform:none !important}
html.sl-ios-fs #player-container-id #player,html.sl-ios-fs #player-container-id .html5-video-player,html.sl-ios-fs .player-container #player{width:100% !important;height:100% !important;max-height:none !important;padding:0 !important}
html.sl-ios-fs #player-container-id .html5-video-container{position:absolute !important;inset:0 !important;width:100% !important;height:100% !important}
html.sl-ios-fs #player-container-id video{width:100% !important;height:100% !important;left:0 !important;top:0 !important;object-fit:contain !important}
`;
  function pageStyle() {
    if (document.getElementById('sl-ios-style')) return;
    const st = document.createElement('style');
    st.id = 'sl-ios-style';
    st.textContent = PAGE_CSS;
    (document.head || document.documentElement).appendChild(st);
  }

  function mainVideo() {
    if (SL.player && SL.player.video && SL.player.video.isConnected) return SL.player.video;
    let best = null;
    let area = 0;
    for (const v of document.querySelectorAll('video')) {
      const r = v.getBoundingClientRect();
      if (r.width * r.height > area) {
        area = r.width * r.height;
        best = v;
      }
    }
    return best;
  }

  /** The outermost box that is still "the player" around the video (same size, give or take). */
  function playerBox(v) {
    const vr = v.getBoundingClientRect();
    let box = v.parentElement || v;
    let el = box;
    for (let i = 0; i < 8 && el && el !== document.body && el !== document.documentElement; i++) {
      const r = el.getBoundingClientRect();
      if (r.width > vr.width * 1.15 + 4 || r.height > vr.height * 1.3 + 4) break;
      box = el;
      el = el.parentElement;
    }
    return box;
  }

  let fsOn = false;
  let fsTimer = 0;
  function setFullscreen(on) {
    on = !!on;
    if (on === fsOn) return fsOn;
    fsOn = on;
    pageStyle();
    for (const el of document.querySelectorAll('[data-sl-fs]')) el.removeAttribute('data-sl-fs');
    clearInterval(fsTimer);
    if (on && !/(^|\.)youtube\.com$/.test(location.hostname)) {
      markPlayer();
      // A page opened in landscape has no video yet, and some make a new player for the next one.
      fsTimer = setInterval(() => markPlayer() && resized(), 1000);
    }
    document.documentElement.classList.toggle('sl-ios-fs', on);
    resized();
    return fsOn;
  }

  /** The box that fills the screen, if none does yet. */
  function markPlayer() {
    const v = document.querySelector('[data-sl-fs]') ? null : mainVideo();
    if (!v || !v.clientWidth) return false;
    playerBox(v).setAttribute('data-sl-fs', '');
    return true;
  }

  // Players lay out on resize; Subling's stage follows the video.
  function resized() {
    setTimeout(() => window.dispatchEvent(new Event('resize')), 50);
    setTimeout(() => window.dispatchEvent(new Event('resize')), 400);
  }

  // The page world asked for the system's fullscreen player (ios-page.js): the app goes landscape.
  document.addEventListener('subling:ios', (e) => {
    let d = null;
    try {
      d = JSON.parse(e.detail);
    } catch {}
    if (!d || !shim) return;
    if (d.kind === 'fullscreen') shim.call('app.event', { name: 'fullscreen', on: !!d.on }).catch(() => {});
  });

  g.__slIOS = {
    setFullscreen,
    hasVideo: () => !!mainVideo(),
    state: () => ({ fullscreen: fsOn, video: !!mainVideo(), player: !!SL.player }),
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
