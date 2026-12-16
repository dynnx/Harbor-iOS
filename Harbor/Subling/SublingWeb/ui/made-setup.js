/* Subling — what can listen to a video on this computer, for “Subtitles made from the sound”: the
 * Subling app, Chrome's speech pack and the AI model, with their downloads (offscreen/ears.js).
 * SL.madeSetup(el) draws it and returns a function to call with the learning language.
 * In the popup's settings and on the settings page.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  SL.madeSetup = function (el) {
    const api = g.chrome;
    const R = g.SpeechRecognition || g.webkitSpeechRecognition;
    const line = (k, name, button) =>
      `<div class="md-row"><span class="dot" data-a="${k}Dot"></span><span class="md-l"><span class="md-t">${name}</span><span class="md-h" data-a="${k}" role="status">Checking…</span></span>${button ? `<button class="btn sm" data-a="${k}Btn" hidden></button>` : ''}</div>`;
    el.innerHTML = line('mac', 'The Subling app', true) + line('ai', 'AI model', true) + line('chrome', 'Chrome', true);
    const q = (k) => el.querySelector(`[data-a="${k}"]`);
    const say = (k, ok, text) => {
      q(k + 'Dot').className = 'dot ' + (ok ? 'ok' : '');
      if (q(k).textContent !== text) q(k).textContent = text;
    };
    let port = null;
    let lang = '';
    let last = {};
    let act = '';
    let armed = false;
    let pack = '';
    let opening = 0;
    let soon = 0;

    function ai(a) {
      Object.assign(last, a);
      const name = SL.langName(lang);
      const b = q('aiBtn');
      armed = false;
      b.classList.remove('danger');
      if (last.gpu === false) {
        say('ai', false, 'Needs a graphics card that Chrome can use (WebGPU).');
        act = last.downloaded ? 'ai.delete' : '';
      } else if (last.loading) {
        say('ai', false, last.downloaded ? 'Starting…' : `Downloading… ${Math.round((last.progress || 0) * 100)}% of 2.8 GB. You can close this page.`);
        act = last.downloaded ? '' : 'ai.cancel';
      } else if (last.downloaded) {
        say('ai', last.knows !== false, last.knows === false ? `Downloaded, but it doesn’t know ${name}.` : 'Ready. Takes 2.8 GB on this computer.');
        act = 'ai.delete';
      } else {
        say('ai', false, last.error || (last.knows === false ? `Doesn’t know ${name}.` : 'Not downloaded. 2.8 GB, once, from huggingface.co.'));
        act = last.knows === false ? '' : 'ai.download';
      }
      b.hidden = !act;
      b.textContent = { 'ai.delete': 'Delete', 'ai.cancel': 'Cancel', 'ai.download': last.error ? 'Try again' : 'Download' }[act] || '';
    }
    q('aiBtn').onclick = () => {
      if (act === 'ai.delete' && !armed) {
        armed = true;
        q('aiBtn').classList.add('danger');
        q('aiBtn').textContent = 'Press again to delete';
        return;
      }
      if (port) port.postMessage({ type: act });
    };

    function chromeRow(st) {
      const name = SL.langName(lang);
      const busy = st === 'downloading';
      say('chrome', st === 'available', st === 'unavailable' ? `Doesn’t know ${name} on this computer.` : st === 'available' ? `Ready for ${name}.` : busy ? `Downloading its ${name} speech pack…` : `Needs a small speech pack for ${name} first.`);
      q('chromeBtn').hidden = !(st === 'downloadable' && R && R.install);
      q('chromeBtn').textContent = 'Download';
    }
    // Chrome only downloads a pack from a click on a page of the extension's own.
    q('chromeBtn').onclick = async () => {
      const opts = { langs: [pack], processLocally: true };
      const now = lang;
      chromeRow('downloading');
      const ok = await R.install(opts).catch(() => false);
      if (now !== lang) return;
      chromeRow(ok ? 'available' : 'downloadable');
      if (!ok) q('chrome').textContent = 'The download didn’t work. Check the connection and try again.';
    };

    function macRow(mac) {
      const name = SL.langName(lang);
      say(
        'mac',
        mac.ok && mac.knows,
        !mac.open
          ? opening
            ? 'Opening…'
            : 'Not open. It’s a free app for the Mac (macOS 26 or later).'
          : mac.why === 'macos'
            ? 'Open, but it needs macOS 26 or later for this.'
            : mac.knows
              ? `Open, and it knows ${name}.`
              : `Open, but it doesn’t know ${name}.`
      );
      q('macBtn').hidden = mac.open || !mac.here;
      q('macBtn').textContent = 'Open';
      // Asked again while this page is there, so the row is right as soon as the app opens or closes.
      clearTimeout(soon);
      if (mac.here && el.isConnected) soon = setTimeout(() => port && port.postMessage({ type: 'mac', lang }), mac.open ? 15000 : opening ? 1000 : 4000);
    }
    // The app answers subling:// addresses. Opened through the tab in front: a link in the popup
    // would go nowhere, and the tab itself stays where it is.
    q('macBtn').onclick = async () => {
      clearTimeout(opening);
      opening = setTimeout(() => (opening = 0), 20000);
      q('mac').textContent = 'Opening…';
      try {
        await api.tabs.update({ url: 'subling://listen' });
      } catch {
        g.location.href = 'subling://listen';
      }
      if (port) port.postMessage({ type: 'mac', lang });
    };

    const ask = () => port && lang && port.postMessage({ type: 'status', lang });
    (async () => {
      try {
        const r = await SL.send('ears.open');
        if (!r || !r.ok) return;
        port = api.runtime.connect({ name: 'subling-ears' });
        port.onDisconnect.addListener(() => (port = null));
        port.onMessage.addListener((m) => {
          if (!el.isConnected) return port && port.disconnect();
          if (m.type === 'ai') return ai(m.ai);
          if (m.type === 'mac') return m.lang === lang && macRow(m.mac);
          if (m.type !== 'status' || m.lang !== lang) return;
          macRow(m.mac);
          pack = m.chromeLang;
          chromeRow(m.chrome);
          last = {};
          ai(m.ai);
        });
        ask();
      } catch {}
    })();
    return (l) => {
      if (l === lang) return;
      lang = l;
      ask();
    };
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
