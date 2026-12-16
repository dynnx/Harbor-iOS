/* Subling for iPhone — drives the Shorts tab's YouTube player (IFrame API) in feed/player.html.
 * The app adds it to that page's top document (ShortsPlayer.swift) and calls window.feed. */
(function () {
  'use strict';
  const tell = (m) => { try { window.webkit.messageHandlers.feedHost.postMessage(m); } catch {} };
  const lang = document.documentElement.dataset.lang || 'en';
  let player = null;
  let ready = false;
  let want = null; // { id, start }
  let rate = 1;
  const go = () => {
    if (!ready || !want) return;
    player.loadVideoById({ videoId: want.id, startSeconds: want.start || 0 });
  };
  window.feed = {
    load(id, start) { want = { id, start }; go(); },
    play() { if (ready) player.playVideo(); },
    pause() { if (ready) player.pauseVideo(); },
    stop() { want = null; if (ready) player.stopVideo(); },
    seek(t) { if (ready) player.seekTo(t, true); },
    rate(r) { rate = r; if (ready) player.setPlaybackRate(r); },
  };
  window.onYouTubeIframeAPIReady = function () {
    player = new YT.Player('p', {
      width: '100%', height: '100%',
      playerVars: { playsinline: 1, controls: 0, rel: 0, fs: 0, disablekb: 1, iv_load_policy: 3, cc_load_policy: 1, cc_lang_pref: lang, origin: location.origin, widget_referrer: location.origin },
      events: {
        onReady() { ready = true; tell({ kind: 'ready' }); go(); },
        onStateChange(e) {
          if (e.data === 1 && rate !== 1) player.setPlaybackRate(rate);
          tell({ kind: 'state', state: e.data, id: want && want.id });
        },
        onError(e) { tell({ kind: 'error', code: e.data, id: want && want.id }); },
        onAutoplayBlocked() { tell({ kind: 'blocked' }); },
      },
    });
  };
  const s = document.createElement('script');
  s.src = 'https://www.youtube.com/iframe_api';
  s.onerror = () => tell({ kind: 'offline' });
  document.head.appendChild(s);
})();
