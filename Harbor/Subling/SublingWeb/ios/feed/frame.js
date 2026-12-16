/* Subling for iPhone — inside YouTube's player frame on the Shorts tab, in Subling's own world.
 * content/inject.js (page world) reports the subtitle file the player loads, as on youtube.com;
 * this passes it to the app with the tracks on offer and the player's clock. Nothing is drawn. */
(function (g) {
  'use strict';
  if (g.__slFeed || !/(^|\.)youtube(-nocookie)?\.com$/.test(location.hostname)) return;
  const tell = (m) => {
    try {
      g.webkit.messageHandlers.feed.postMessage(m);
    } catch {}
  };
  const base = (l) => String(l || '').toLowerCase().split('-')[0];
  let got = ''; // the video and language of the last subtitle file
  const waiting = new Map();
  let n = 0;
  const ask = (cmd, data) =>
    new Promise((resolve) => {
      const id = 'f' + ++n;
      waiting.set(id, resolve);
      setTimeout(() => waiting.delete(id) && resolve(null), 1500);
      document.dispatchEvent(new CustomEvent('subling:cmd', { detail: JSON.stringify(Object.assign({ id, cmd }, data)) }));
    });

  document.addEventListener('subling:page', (e) => {
    let m = null;
    try {
      m = JSON.parse(e.detail);
    } catch {}
    if (!m) return;
    if (m.kind === 'reply') {
      const r = waiting.get(m.id);
      if (r) {
        waiting.delete(m.id);
        r(m.data);
      }
    } else if (m.kind === 'subs' && /\/api\/timedtext/.test(m.url)) {
      try {
        const q = new URL(m.url, location.href).searchParams;
        if (!q.get('tlang')) got = q.get('v') + ' ' + base(q.get('lang'));
        tell({ kind: 'subs', id: q.get('v') || '', lang: q.get('lang') || '', asr: q.get('kind') === 'asr', translated: !!q.get('tlang'), text: m.text });
      } catch {}
    }
  });

  // The tracks on offer, once per video.
  let told = '';
  async function info() {
    const i = await ask('yt-info');
    if (!i || !i.videoId || i.videoId === told) return;
    told = i.videoId;
    tell({ kind: 'info', id: i.videoId, title: i.title, tracks: i.tracks.map((t) => ({ lang: t.lang, asr: t.kind === 'asr' })) });
  }
  setInterval(info, 350);

  // The player's clock, while it moves.
  let last = -1;
  setInterval(() => {
    const v = document.querySelector('video');
    if (!v || v.currentTime === last) return;
    last = v.currentTime;
    tell({ kind: 'time', t: v.currentTime, d: isFinite(v.duration) ? v.duration : 0, v: told });
  }, 80);

  // The line is shown under the video, with words to tap: not a second time on the picture.
  const css = document.createElement('style');
  css.textContent = '.ytp-caption-window-container,.caption-window{display:none !important}';
  const add = () => (document.head || document.documentElement || document).appendChild(css);
  if (document.documentElement) add();
  else document.addEventListener('DOMContentLoaded', add);

  // On videos YouTube has dubbed, the player puts its own choice of subtitles (the dub's language)
  // back after ours while it starts: ask again until the file for this one is in.
  async function captions(lang, kind) {
    const id = told;
    for (let i = 0; i < 8 && told === id && got !== id + ' ' + base(lang); i++) {
      await ask('yt-enable', { lang, kind });
      await new Promise((r) => setTimeout(r, 1200));
    }
    return got === id + ' ' + base(lang);
  }
  g.__slFeed = { captions };
  tell({ kind: 'frame' });
})(typeof globalThis !== 'undefined' ? globalThis : self);
