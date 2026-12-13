/* Subling for iPhone — runs in the page's own world of the Watch browser (after content/inject.js).
 *
 * iPhone plays fullscreen video in the system player, which covers everything a page draws, so
 * Subling's subtitles would disappear there. When a page asks for that player (YouTube's
 * fullscreen button does), the app turns the phone's picture landscape instead and lets the page's
 * player fill the screen inline, with Subling's subtitles on top. */
(function () {
  'use strict';
  if (window.__slIOSPage) return;
  window.__slIOSPage = true;
  const tell = (data) => {
    try {
      document.dispatchEvent(new CustomEvent('subling:ios', { detail: JSON.stringify(data) }));
    } catch {}
  };
  try {
    const P = HTMLVideoElement.prototype;
    for (const name of ['webkitEnterFullscreen', 'webkitEnterFullScreen']) {
      if (typeof P[name] === 'function') {
        Object.defineProperty(P, name, {
          configurable: true,
          writable: true,
          value: function () {
            tell({ kind: 'fullscreen', on: true });
          },
        });
      }
    }
  } catch {}
})();
