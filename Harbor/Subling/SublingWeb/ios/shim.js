/* Subling for iPhone — the extension APIs (chrome.* / browser.*) inside the app.
 *
 * The app runs the extension's own JavaScript unchanged: the background scripts in a hidden web
 * view (the "engine"), the content scripts in an isolated content world of the Watch browser, and
 * the extension pages (Reader, Settings, Library) in their own web views. This file gives each of
 * them the small part of the WebExtension API Subling uses, backed by the app (Swift):
 *
 *   storage.local / sync / session   one store in the app, saved to a file; onChanged everywhere
 *   runtime.sendMessage / onMessage   routed by the app (content script ↔ engine ↔ pages)
 *   tabs.*                            the Watch browser is the one tab (id 1)
 *   alarms                            timers while the app runs
 *   i18n.detectLanguage               Apple's language recognizer
 *   fetch (engine and pages)          other sites are fetched by the app, like an extension may
 *
 * The app adds `globalThis.__SL_CTX = { kind, platform, manifest }` before this file.
 * kind: 'engine' | 'page' | 'content'. platform: 'ios' | 'mac' (Subling for the Mac runs this file too).
 */
(function () {
  'use strict';
  const G = globalThis;
  if (G.__slShim) return;
  const CTX = G.__SL_CTX || { kind: 'page' };
  const KIND = CTX.kind || 'page';
  const H = G.webkit && G.webkit.messageHandlers && G.webkit.messageHandlers.sl;
  if (!H) return;

  // ------------------------------------------------------------------ transport
  function call(op, data) {
    let body;
    try {
      body = JSON.stringify(Object.assign({ op }, data || {}));
    } catch (e) {
      return Promise.reject(e);
    }
    return H.postMessage(body).then((r) => (r == null || r === '' ? undefined : JSON.parse(r)));
  }

  // Callback style (chrome.*) and promise style (browser.*) both work.
  function cbify(p, cb) {
    if (typeof cb !== 'function') return p;
    p.then(
      (v) => {
        try {
          cb(v);
        } catch (e) {
          console.error(e);
        }
      },
      (e) => {
        api.runtime.lastError = { message: String((e && e.message) || e) };
        try {
          cb(undefined);
        } catch (err) {
          console.error(err);
        }
        api.runtime.lastError = undefined;
      }
    );
    return undefined;
  }

  function event() {
    const ls = new Set();
    return {
      addListener(f) {
        if (typeof f === 'function') ls.add(f);
      },
      removeListener(f) {
        ls.delete(f);
      },
      hasListener(f) {
        return ls.has(f);
      },
      hasListeners() {
        return ls.size > 0;
      },
      _fire(...args) {
        for (const f of [...ls]) {
          try {
            f(...args);
          } catch (e) {
            console.error('[Subling]', e);
          }
        }
      },
      _ls: ls,
    };
  }

  // ------------------------------------------------------------------ storage
  const storageChanged = event();

  function area(name) {
    const onChanged = event();
    return {
      onChanged,
      QUOTA_BYTES: 1e9,
      get(keys, cb) {
        let list = null;
        let defaults = null;
        if (keys == null) list = null;
        else if (typeof keys === 'string') list = [keys];
        else if (Array.isArray(keys)) list = keys.map(String);
        else if (typeof keys === 'object') {
          defaults = keys;
          list = Object.keys(keys);
        }
        const p =
          list && !list.length
            ? Promise.resolve({})
            : call('storage.get', { area: name, keys: list }).then((res) => {
                res = res || {};
                if (!defaults) return res;
                const out = {};
                for (const k of Object.keys(defaults)) out[k] = Object.prototype.hasOwnProperty.call(res, k) ? res[k] : defaults[k];
                return out;
              });
        return cbify(p, cb);
      },
      set(items, cb) {
        const enc = {};
        for (const k of Object.keys(items || {})) {
          const v = items[k];
          if (v === undefined) continue;
          enc[k] = JSON.stringify(v);
        }
        return cbify(call('storage.set', { area: name, items: enc }).then(() => undefined), cb);
      },
      remove(keys, cb) {
        const list = (Array.isArray(keys) ? keys : [keys]).map(String);
        return cbify(call('storage.remove', { area: name, keys: list }).then(() => undefined), cb);
      },
      clear(cb) {
        return cbify(call('storage.clear', { area: name }).then(() => undefined), cb);
      },
      getKeys(cb) {
        return cbify(call('storage.keys', { area: name }).then((r) => r || []), cb);
      },
      getBytesInUse(keys, cb) {
        if (typeof keys === 'function') {
          cb = keys;
          keys = null;
        }
        const p = this.get(keys == null ? null : keys).then((r) => {
          try {
            return JSON.stringify(r).length;
          } catch {
            return 0;
          }
        });
        return cbify(p, cb);
      },
      setAccessLevel() {
        return Promise.resolve();
      },
    };
  }

  const storage = {
    local: area('local'),
    sync: area('sync'),
    session: area('session'),
    managed: undefined,
    onChanged: storageChanged,
  };

  // ------------------------------------------------------------------ runtime
  const onMessage = event();
  const runtime = {
    id: 'io.github.dynnx.subling.app',
    lastError: undefined,
    onMessage,
    onInstalled: event(),
    onStartup: event(),
    onSuspend: event(),
    onConnect: event(),
    getURL(path) {
      return 'subling://app/' + String(path || '').replace(/^\/+/, '');
    },
    getManifest() {
      return CTX.manifest || { manifest_version: 3, name: 'Subling', version: '1.0.0' };
    },
    getPlatformInfo(cb) {
      return cbify(Promise.resolve({ os: 'ios', arch: 'arm', nacl_arch: 'arm' }), cb);
    },
    sendMessage(...args) {
      // sendMessage([extensionId,] message [, options] [, callback])
      let cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
      if (args.length >= 2 && typeof args[0] === 'string' && args[1] !== undefined && typeof args[1] === 'object') args.shift();
      const msg = args[0];
      let text;
      try {
        text = JSON.stringify(msg === undefined ? null : msg);
      } catch (e) {
        return cbify(Promise.reject(e), cb);
      }
      const p = call('runtime.sendMessage', { msg: text }).then((r) => (r && r.has ? r.value : undefined));
      return cbify(p, cb);
    },
    openOptionsPage(cb) {
      return cbify(tabs.create({ url: runtime.getURL('options/options.html') }).then(() => undefined), cb);
    },
    reload() {},
    setUninstallURL() {
      return Promise.resolve();
    },
  };

  /** A message from elsewhere (the app calls this): answers like chrome.runtime.onMessage does. */
  function dispatch(msgText, senderText) {
    let msg;
    let sender;
    try {
      msg = JSON.parse(msgText);
      sender = senderText ? JSON.parse(senderText) : {};
    } catch {
      return Promise.resolve(JSON.stringify({ has: false }));
    }
    return new Promise((resolve) => {
      let done = false;
      let waiting = false;
      let timer = null;
      const finish = (has, value) => {
        if (done) return;
        done = true;
        if (timer) clearTimeout(timer);
        let out;
        try {
          out = JSON.stringify({ has, value: value === undefined ? null : value });
        } catch {
          out = JSON.stringify({ has, value: null });
        }
        resolve(out);
      };
      for (const f of [...onMessage._ls]) {
        let r;
        try {
          r = f(msg, sender, (v) => finish(true, v));
        } catch (e) {
          console.error('[Subling]', e);
          continue;
        }
        if (done) return;
        if (r === true) waiting = true;
        else if (r && typeof r.then === 'function') {
          waiting = true;
          r.then((v) => finish(true, v), (e) => finish(true, { ok: false, error: String((e && e.message) || e) }));
        }
      }
      if (!waiting) return finish(false);
      // A listener kept the channel open; never wait forever.
      timer = setTimeout(() => finish(false), 180000);
    });
  }

  // ------------------------------------------------------------------ tabs (the Watch browser)
  const tabs = {
    TAB_ID_NONE: -1,
    onUpdated: event(),
    onRemoved: event(),
    onActivated: event(),
    onCreated: event(),
    query(q, cb) {
      return cbify(call('tabs.query', { q: q || {} }).then((r) => r || []), cb);
    },
    get(id, cb) {
      return cbify(
        call('tabs.get', { tabId: id }).then((t) => {
          if (!t) throw new Error('No tab with id: ' + id + '.');
          return t;
        }),
        cb
      );
    },
    getCurrent(cb) {
      return cbify(Promise.resolve(undefined), cb);
    },
    create(props, cb) {
      return cbify(call('tabs.create', { props: props || {} }), cb);
    },
    update(id, props, cb) {
      if (typeof id === 'object' && id !== null) {
        cb = props;
        props = id;
        id = null;
      }
      return cbify(call('tabs.update', { tabId: id, props: props || {} }), cb);
    },
    reload(id, _p, cb) {
      return cbify(call('tabs.reload', { tabId: id }).then(() => undefined), cb);
    },
    remove(_id, cb) {
      return cbify(Promise.resolve(), cb);
    },
    sendMessage(tabId, msg, opts, cb) {
      if (typeof opts === 'function') {
        cb = opts;
        opts = null;
      }
      let text;
      try {
        text = JSON.stringify(msg === undefined ? null : msg);
      } catch (e) {
        return cbify(Promise.reject(e), cb);
      }
      const p = call('tabs.sendMessage', { tabId, msg: text, frameId: opts && opts.frameId != null ? opts.frameId : null }).then((r) => {
        if (!r || !r.has) throw new Error('Could not establish connection. Receiving end does not exist.');
        return r.value;
      });
      return cbify(p, cb);
    },
    captureVisibleTab(_win, opts, cb) {
      if (typeof _win === 'object' && _win !== null) {
        cb = opts;
        opts = _win;
      }
      if (typeof opts === 'function') {
        cb = opts;
        opts = {};
      }
      opts = opts || {};
      return cbify(call('tabs.capture', { format: opts.format || 'jpeg', quality: opts.quality == null ? 92 : opts.quality }), cb);
    },
  };

  // ------------------------------------------------------------------ alarms (timers while the app runs)
  const alarmsMap = new Map(); // name -> { alarm, timer }
  const onAlarm = event();
  function schedule(name) {
    const a = alarmsMap.get(name);
    if (!a) return;
    clearTimeout(a.timer);
    const wait = Math.max(0, a.alarm.scheduledTime - Date.now());
    a.timer = setTimeout(() => {
      const cur = alarmsMap.get(name);
      if (!cur || cur !== a) return;
      const fired = Object.assign({}, a.alarm);
      if (a.alarm.periodInMinutes) {
        a.alarm.scheduledTime = Date.now() + a.alarm.periodInMinutes * 60000;
        schedule(name);
      } else alarmsMap.delete(name);
      onAlarm._fire(fired);
    }, Math.min(wait, 2147483000));
  }
  const alarms = {
    onAlarm,
    create(name, info, cb) {
      if (typeof name === 'object' && name !== null) {
        cb = info;
        info = name;
        name = '';
      }
      info = info || {};
      name = String(name || '');
      const prev = alarmsMap.get(name);
      if (prev) clearTimeout(prev.timer);
      const period = info.periodInMinutes != null ? Math.max(0.5, +info.periodInMinutes) : undefined;
      const when = info.when != null ? +info.when : Date.now() + (info.delayInMinutes != null ? +info.delayInMinutes : period || 0) * 60000;
      alarmsMap.set(name, { alarm: { name, scheduledTime: when, periodInMinutes: period }, timer: null });
      schedule(name);
      return cbify(Promise.resolve(), cb);
    },
    get(name, cb) {
      if (typeof name === 'function') {
        cb = name;
        name = '';
      }
      const a = alarmsMap.get(String(name || ''));
      return cbify(Promise.resolve(a ? Object.assign({}, a.alarm) : undefined), cb);
    },
    getAll(cb) {
      return cbify(Promise.resolve([...alarmsMap.values()].map((a) => Object.assign({}, a.alarm))), cb);
    },
    clear(name, cb) {
      if (typeof name === 'function') {
        cb = name;
        name = '';
      }
      const a = alarmsMap.get(String(name || ''));
      if (a) clearTimeout(a.timer);
      return cbify(Promise.resolve(alarmsMap.delete(String(name || ''))), cb);
    },
    clearAll(cb) {
      for (const a of alarmsMap.values()) clearTimeout(a.timer);
      alarmsMap.clear();
      return cbify(Promise.resolve(true), cb);
    },
  };

  // ------------------------------------------------------------------ i18n
  const i18n = {
    getUILanguage() {
      return (navigator.language || 'en').replace('_', '-');
    },
    getAcceptLanguages(cb) {
      return cbify(Promise.resolve(navigator.languages ? [...navigator.languages] : [i18n.getUILanguage()]), cb);
    },
    getMessage() {
      return '';
    },
    detectLanguage(text, cb) {
      const p = call('i18n.detect', { text: String(text || '').slice(0, 4000) }).then((r) => r || { isReliable: false, languages: [] }, () => ({ isReliable: false, languages: [] }));
      return cbify(p, cb);
    },
  };

  const noop = () => Promise.resolve();
  const api = {
    storage,
    runtime,
    tabs,
    alarms,
    i18n,
    // The toolbar badge has no place in the app; the Anki queue shows in Settings.
    action: { setBadgeText: noop, setBadgeBackgroundColor: noop, setTitle: noop, setIcon: noop, onClicked: event() },
    commands: { getAll: () => Promise.resolve([]), onCommand: event() },
    permissions: {
      contains: () => Promise.resolve(true),
      request: () => Promise.resolve(true),
      getAll: () => Promise.resolve({ permissions: [], origins: ['<all_urls>'] }),
      onAdded: event(),
      onRemoved: event(),
    },
    // Not in the app: contextMenus, offscreen, tabCapture, windows, scripting (the code checks for them).
  };

  // ------------------------------------------------------------------ fetch for the engine and pages
  // An extension may read other sites (host_permissions <all_urls>); a web page may not. In the
  // engine and the extension pages, requests to http(s) go through the app (URLSession), which
  // answers with status, headers, the final address after redirects and the body.
  const b64ToBytes = (s) => {
    const bin = atob(s);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  };
  const bytesToB64 = (buf) => {
    const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
    let s = '';
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(s);
  };

  if (KIND !== 'content' && typeof G.fetch === 'function') {
    const nativeFetch = G.fetch.bind(G);
    let seq = 0;
    const abortError = () => {
      try {
        return new DOMException('The operation was aborted.', 'AbortError');
      } catch {
        const e = new Error('The operation was aborted.');
        e.name = 'AbortError';
        return e;
      }
    };
    G.fetch = async function (input, init) {
      init = init || {};
      let url;
      let method = 'GET';
      const headers = {};
      let body = null;
      let signal = init.signal || null;
      let redirect = init.redirect || 'follow';
      if (typeof Request !== 'undefined' && input instanceof Request) {
        url = input.url;
        method = input.method;
        input.headers.forEach((v, k) => (headers[k] = v));
        if (init.body == null && method !== 'GET' && method !== 'HEAD') body = await input.clone().arrayBuffer();
        signal = signal || input.signal;
        if (!init.redirect) redirect = input.redirect;
      } else url = String(input && input.href ? input.href : input);
      let abs;
      try {
        abs = new URL(url, location.href);
      } catch {
        return nativeFetch(input, init);
      }
      if (abs.protocol !== 'http:' && abs.protocol !== 'https:') return nativeFetch(input, init);
      if (init.method) method = String(init.method).toUpperCase();
      if (init.headers) new Headers(init.headers).forEach((v, k) => (headers[k] = v));
      if (init.body != null) body = init.body;
      let bodyB64 = null;
      if (body != null) {
        let bytes;
        let type = '';
        if (typeof body === 'string') {
          bytes = new TextEncoder().encode(body);
          type = 'text/plain;charset=UTF-8';
        } else if (typeof URLSearchParams !== 'undefined' && body instanceof URLSearchParams) {
          bytes = new TextEncoder().encode(body.toString());
          type = 'application/x-www-form-urlencoded;charset=UTF-8';
        } else if (typeof FormData !== 'undefined' && body instanceof FormData) {
          const r = new Request('https://subling.invalid/', { method: 'POST', body });
          type = r.headers.get('content-type') || '';
          bytes = new Uint8Array(await r.arrayBuffer());
        } else if (typeof Blob !== 'undefined' && body instanceof Blob) {
          type = body.type || '';
          bytes = new Uint8Array(await body.arrayBuffer());
        } else if (body instanceof ArrayBuffer) bytes = new Uint8Array(body);
        else if (ArrayBuffer.isView(body)) bytes = new Uint8Array(body.buffer, body.byteOffset, body.byteLength);
        else {
          bytes = new TextEncoder().encode(String(body));
          type = 'text/plain;charset=UTF-8';
        }
        if (type && !headers['content-type']) headers['content-type'] = type;
        bodyB64 = bytesToB64(bytes);
      }
      if (signal && signal.aborted) throw abortError();
      const id = 'f' + ++seq + '-' + Date.now().toString(36);
      const req = call('fetch', { id, url: abs.href, method, headers, body: bodyB64, redirect, credentials: init.credentials || 'same-origin' });
      let onAbort = null;
      const stop = new Promise((_, reject) => {
        if (!signal) return;
        onAbort = () => {
          call('fetch.abort', { id }).catch(() => {});
          reject(abortError());
        };
        signal.addEventListener('abort', onAbort, { once: true });
      });
      try {
        const r = await Promise.race([req, stop]);
        if (!r || r.error) throw new TypeError((r && r.error) || 'Load failed');
        const nullBody = r.status === 204 || r.status === 205 || r.status === 304 || method === 'HEAD';
        const h = new Headers();
        for (const [k, v] of r.headers || []) {
          try {
            h.append(k, v);
          } catch {}
        }
        const res = new Response(nullBody ? null : b64ToBytes(r.body || ''), {
          status: r.status >= 200 && r.status <= 599 ? r.status : 200,
          statusText: r.statusText || '',
          headers: h,
        });
        try {
          Object.defineProperty(res, 'url', { value: r.url || abs.href });
          Object.defineProperty(res, 'redirected', { value: !!r.redirected });
        } catch {}
        return res;
      } finally {
        if (signal && onAbort) signal.removeEventListener('abort', onAbort);
      }
    };
  }

  // ------------------------------------------------------------------ hooks for the app
  G.__slShim = {
    kind: KIND,
    /** The Mac app: ordinary windows with the sidebar, not the iPhone's tab bar. */
    mac: CTX.platform === 'mac',
    call,
    dispatch,
    /** Storage changed somewhere in the app: { key: { oldValue, newValue } }. */
    changed(areaName, changes) {
      const a = storage[areaName];
      if (a && a.onChanged) a.onChanged._fire(changes);
      storageChanged._fire(changes, areaName);
    },
    fire(name, ...args) {
      const path = String(name).split('.');
      let o = api;
      for (const p of path) o = o && o[p];
      if (o && o._fire) o._fire(...args);
    },
  };

  G.chrome = api;
  G.browser = api;
  if (KIND === 'content') call('hello', { url: location.href, top: G.top === G }).catch(() => {});
})();
