/* Subling for iPhone — the engine's extra messages for the app's native screens.
 * Loaded after bg/background.js in the engine. Everything else the app asks goes through the
 * background's own router (words.set, bookmarks.remove, bookmarks.open, sync.*, …).
 *
 *   { type: 'app.settings.set', patch }  → SL.setSettings(patch)   (only these keys change)
 *   { type: 'app.settings.get' }         → the full settings, defaults included
 *   { type: 'app.ping' }                 → true
 */
(function (g) {
  const SL = g.SL;
  const api = SL.api;
  const handlers = {
    async 'app.settings.set'(m) {
      const patch = m.patch && typeof m.patch === 'object' ? m.patch : {};
      await SL.setSettings(patch);
      return true;
    },
    async 'app.settings.get'() {
      return SL.getSettings();
    },
    async 'app.ping'() {
      return true;
    },
  };
  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    const h = msg && handlers[msg.type];
    if (!h) return false;
    Promise.resolve()
      .then(() => h(msg))
      .then((data) => sendResponse({ ok: true, data }), (e) => sendResponse({ ok: false, error: String((e && e.message) || e) }));
    return true;
  });

  // The app has no install event: start like a browser does (sync on start, Anki queue retry).
  setTimeout(() => {
    if (g.__slShim) g.__slShim.fire('runtime.onStartup');
    if (g.__slShim) g.__slShim.call('engine.ready', { ua: navigator.userAgent }).catch(() => {});
  }, 0);
})(typeof globalThis !== 'undefined' ? globalThis : self);
