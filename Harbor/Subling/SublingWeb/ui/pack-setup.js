/* Subling — Chrome's own translator, for subtitles made from the sound: is the language's pack on
 * this computer, and a button to download it (bg/translate.js, offscreen/translate.js).
 * SL.packSetup(el) draws it and returns a function to call with the settings.
 * In the popup's settings and on the settings page.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  SL.packSetup = function (el) {
    el.innerHTML =
      '<div class="md-row"><span class="dot"></span><span class="md-l"><span class="md-t">Chrome’s own translator</span><span class="md-h" role="status">Checking…</span></span><button class="btn sm" hidden>Download</button></div>';
    const btn = el.querySelector('button');
    let key = '';
    let pair = null;
    const say = (ok, text, button) => {
      el.querySelector('.dot').className = 'dot' + (ok ? ' ok' : '');
      el.querySelector('.md-h').textContent = text;
      btn.hidden = !button;
    };
    const names = (s) => `${SL.langName(s.targetLang)} to ${SL.langName(s.nativeLang)}`;

    async function look(s) {
      const now = key;
      if (!('Translator' in g)) return say(false, 'Needs Chrome 138 or later on a computer.');
      if (SL.sameLang(s.targetLang, s.nativeLang)) return say(false, 'Nothing to translate: both languages are the same.');
      const r = await SL.send('pack', { sl: s.targetLang, tl: s.nativeLang }).catch(() => null);
      if (now !== key || !r) return;
      pair = { sourceLanguage: r.sl, targetLanguage: r.tl };
      if (r.ready) return say(true, `Ready: ${names(s)}, on this computer.`);
      const a = await g.Translator.availability(pair).catch(() => 'unavailable');
      if (now !== key) return;
      if (a === 'unavailable') say(false, `Doesn’t know ${names(s)}.`);
      else say(false, `Translates while a line is still being said, and when the online services are busy. ${names(s)}: about 80 MB, once.`, true);
    }

    btn.onclick = async () => {
      const now = key;
      const asked = cur;
      say(false, 'Downloading…');
      try {
        const t = await g.Translator.create(
          Object.assign({}, pair, {
            monitor: (m) => m.addEventListener('downloadprogress', (e) => now === key && e.loaded < 1 && say(false, `Downloading… ${Math.round(e.loaded * 100)}%`)),
          })
        );
        t.destroy();
        await SL.send('pack', { sl: asked.targetLang, tl: asked.nativeLang, got: true }).catch(() => {});
        if (now === key) await look(cur);
      } catch {
        if (now === key) say(false, 'The download didn’t work. Check the connection and try again.', true);
      }
    };

    let cur = null;
    return (s) => {
      const k = s.targetLang + '>' + s.nativeLang;
      if (k === key) return;
      key = k;
      cur = s;
      say(false, 'Checking…');
      look(s);
    };
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
