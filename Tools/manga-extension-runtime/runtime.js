import './polyfills.js';
import { load } from 'cheerio';
import CryptoLib from 'crypto-js';

// The environment a Seanime manga provider expects: fetch, LoadDoc/Doc, CryptoJS, FormData, $store, $getUserPreference…
// Written from the published type definitions and observed behaviour; `__harbor*` functions come from Swift.
const g = globalThis;
const Buffer = g.Buffer;

// --- console and timers

const show = (v) => {
  if (typeof v === 'string') return v;
  if (v instanceof Error) return v.stack ? `${v.message}\n${v.stack}` : v.message;
  try { return JSON.stringify(v); } catch { return String(v); }
};
g.console = {};
for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
  g.console[level] = (...args) => g.__harborLog(level, args.map(show).join(' '));
}

let timerId = 0;
const timers = new Map();
g.setTimeout = (fn, ms = 0, ...args) => {
  const id = ++timerId;
  timers.set(id, () => { timers.delete(id); fn(...args); });
  g.__harborTimer(id, Number(ms) || 0);
  return id;
};
g.setInterval = (fn, ms = 0, ...args) => {
  const id = ++timerId;
  timers.set(id, () => { fn(...args); if (timers.has(id)) g.__harborTimer(id, Math.max(10, Number(ms) || 0)); });
  g.__harborTimer(id, Math.max(10, Number(ms) || 0));
  return id;
};
g.clearTimeout = g.clearInterval = (id) => { timers.delete(id); };
g.__harborFire = (id) => { timers.get(id)?.(); };
g.queueMicrotask ??= (fn) => { Promise.resolve().then(fn); };
g.structuredClone ??= (v) => JSON.parse(JSON.stringify(v));

// --- FormData

g.FormData = class FormData {
  #rows = [];
  #boundary = '----harbor' + Math.random().toString(36).slice(2);
  append(k, v) { this.#rows.push([String(k), String(v)]); }
  set(k, v) { this.delete(k); this.append(k, v); }
  delete(k) { this.#rows = this.#rows.filter(([n]) => n !== String(k)); }
  get(k) { return this.#rows.find(([n]) => n === String(k))?.[1] ?? null; }
  getAll(k) { return this.#rows.filter(([n]) => n === String(k)).map(([, v]) => v); }
  has(k) { return this.#rows.some(([n]) => n === String(k)); }
  keys() { return this.#rows.map(([k]) => k); }
  values() { return this.#rows.map(([, v]) => v); }
  entries() { return this.#rows.map((r) => [...r]); }
  [Symbol.iterator]() { return this.entries()[Symbol.iterator](); }
  getContentType() { return `multipart/form-data; boundary=${this.#boundary}`; }
  getBuffer() {
    const q = (s) => s.replace(/"/g, '%22').replace(/\r?\n/g, '%0D%0A');
    return this.#rows.map(([k, v]) => `--${this.#boundary}\r\nContent-Disposition: form-data; name="${q(k)}"\r\n\r\n${v}\r\n`).join('')
      + `--${this.#boundary}--\r\n`;
  }
};

// --- AbortController (Seanime also calls it AbortContext)

class AbortSignal {
  aborted = false;
  reason;
  #listeners = new Set();
  addEventListener(_, fn) { this.#listeners.add(fn); }
  removeEventListener(_, fn) { this.#listeners.delete(fn); }
  throwIfAborted() { if (this.aborted) throw this.reason; }
  _fire(reason) {
    if (this.aborted) return;
    this.aborted = true;
    this.reason = reason ?? new Error('signal is aborted');
    for (const fn of this.#listeners) fn({ type: 'abort' });
  }
}
g.AbortController = g.AbortContext = class { signal = new AbortSignal(); abort(reason) { this.signal._fire(reason); } };

// --- fetch

let fetchId = 0;
const waiting = new Map();

const headerObject = (h) => {
  const out = {};
  if (!h) return out;
  const pairs = Array.isArray(h) ? h : typeof h.entries === 'function' ? [...h.entries()] : Object.entries(h);
  for (const [k, v] of pairs) if (v !== undefined && v !== null) out[k] = String(v);
  return out;
};
g.Headers ??= class Headers {
  #m = new Map();
  constructor(init) { for (const [k, v] of Object.entries(headerObject(init))) this.set(k, v); }
  set(k, v) { this.#m.set(String(k).toLowerCase(), String(v)); }
  append(k, v) { const n = String(k).toLowerCase(); this.#m.set(n, this.#m.has(n) ? `${this.#m.get(n)}, ${v}` : String(v)); }
  get(k) { return this.#m.get(String(k).toLowerCase()) ?? null; }
  has(k) { return this.#m.has(String(k).toLowerCase()); }
  delete(k) { this.#m.delete(String(k).toLowerCase()); }
  entries() { return this.#m.entries(); }
  forEach(fn) { this.#m.forEach((v, k) => fn(v, k, this)); }
  [Symbol.iterator]() { return this.entries(); }
};

g.fetch = (input, opts = {}) => new Promise((resolve, reject) => {
  const url = typeof input === 'string' ? input : String(input?.url ?? input);
  opts ??= {};
  const headers = headerObject(opts.headers);
  let body = opts.body, type = null, base64 = false;
  if (body instanceof g.FormData) { type = body.getContentType(); body = body.getBuffer(); }
  else if (body instanceof g.URLSearchParams) { type = 'application/x-www-form-urlencoded;charset=UTF-8'; body = body.toString(); }
  else if (body instanceof ArrayBuffer || ArrayBuffer.isView(body)) {
    body = Buffer.from(body.buffer ?? body, body.byteOffset ?? 0, body.byteLength).toString('base64'); base64 = true;
  } else if (body && typeof body === 'object') { type = 'application/json'; body = JSON.stringify(body); }
  if (type && !Object.keys(headers).some((k) => k.toLowerCase() === 'content-type')) headers['Content-Type'] = type;
  if (opts.signal?.aborted) { reject(opts.signal.reason); return; }
  const id = ++fetchId;
  waiting.set(id, { resolve, reject });
  opts.signal?.addEventListener?.('abort', () => {
    if (waiting.delete(id)) { g.__harborCancel(id); reject(opts.signal.reason ?? new Error('aborted')); }
  });
  g.__harborFetch(id, JSON.stringify({
    url, method: String(opts.method ?? 'GET').toUpperCase(), headers, body: body == null ? null : String(body), base64,
    timeout: Number(opts.timeout) || 35, redirect: opts.redirect ?? 'follow',
  }));
});

// `text` arrives decoded; the raw bytes are only fetched from Swift when a script asks for them.
g.__harborFetched = (id, error, metaJSON, text) => {
  const w = waiting.get(id);
  if (!w) return;
  waiting.delete(id);
  if (error) { w.reject(new Error(error)); return; }
  const meta = JSON.parse(metaJSON);
  const headers = meta.headers;
  // Seanime's headers are a plain object; `get` is added for scripts written against the web's fetch.
  Object.defineProperty(headers, 'get', { enumerable: false, value: (k) => {
    const n = String(k).toLowerCase();
    const hit = Object.keys(headers).find((h) => h.toLowerCase() === n);
    return hit === undefined ? null : headers[hit];
  } });
  const bytes = () => new Uint8Array(Buffer.from(g.__harborBody(meta.token) ?? '', 'base64'));
  const response = {
    status: meta.status, statusText: meta.statusText, ok: meta.status >= 200 && meta.status < 300, method: meta.method,
    url: meta.url, redirected: meta.redirected, headers, cookies: meta.cookies, contentType: headers.get('content-type') ?? '',
    rawHeaders: Object.fromEntries(Object.entries(headers).map(([k, v]) => [k, [v]])), contentLength: meta.length,
    // Values rather than promises, as Seanime returns them. `await` works on both.
    text: () => text,
    json: () => { try { return JSON.parse(text); } catch { return undefined; } },
    arrayBuffer: () => bytes().buffer,
    bytes,
    clone: () => response,
  };
  Object.defineProperty(response, 'body', { get: bytes });
  w.resolve(response);
};

// --- LoadDoc / Doc: a goquery-style selection over cheerio, where `length` is a function and callbacks get selections

class Selection {
  #s; #$; #prev;
  constructor($, s, prev = null) { this.#$ = $; this.#s = s; this.#prev = prev; }
  #wrap(s) { return new Selection(this.#$, s, this); }
  #test(arg) {
    return typeof arg === 'function' ? (i, el) => arg(i, this.#wrap(this.#$(el))) : arg instanceof Selection ? arg.#s : arg;
  }
  length() { return this.#s.length; }
  size() { return this.#s.length; }
  find(q) { return this.#wrap(this.#s.find(q)); }
  html() { return this.#s.html(); }
  text() { return this.#s.text(); }
  attr(name) { return this.#s.attr(name); }
  attrs() { return { ...(this.#s.get(0)?.attribs ?? {}) }; }
  data(name) {
    const a = this.#s.get(0)?.attribs;
    if (!a) return undefined;
    if (name !== undefined) return a['data-' + name];
    return Object.fromEntries(Object.entries(a).filter(([k]) => k.startsWith('data-')).map(([k, v]) => [k.slice(5), v]));
  }
  each(fn) { this.#s.each((i, el) => { fn(i, this.#wrap(this.#$(el))); }); return this; }
  map(fn) { return this.#s.toArray().map((el, i) => fn(i, this.#wrap(this.#$(el)))); }
  toArray() { return this.map((_, s) => s); }
  filter(q) { return this.#wrap(this.#s.filter(this.#test(q))); }
  not(q) { return this.#wrap(this.#s.not(this.#test(q))); }
  is(q) { return this.#s.is(this.#test(q)); }
  has(q) { return this.#wrap(this.#s.has(this.#test(q))); }
  first() { return this.#wrap(this.#s.first()); }
  last() { return this.#wrap(this.#s.last()); }
  eq(i) { return this.#wrap(this.#s.eq(i)); }
  contents() { return this.#wrap(this.#s.contents()); }
  contentsFiltered(q) { return q ? this.children(q) : this.contents(); }
  closest(q) { return this.#wrap(this.#s.closest(q ?? '')); }
  parentsUntil(q, until) { return this.#wrap(until === undefined ? this.#s.parentsUntil(q) : this.#s.parentsUntil(until, q)); }
  nextUntil(q, until) { return this.#wrap(until === undefined ? this.#s.nextUntil(q) : this.#s.nextUntil(until, q)); }
  prevUntil(q, until) { return this.#wrap(until === undefined ? this.#s.prevUntil(q) : this.#s.prevUntil(until, q)); }
  children(q) { return this.#wrap(this.#s.children(q)); }
  parent(q) { return this.#wrap(this.#s.parent(q)); }
  parents(q) { return this.#wrap(this.#s.parents(q)); }
  next(q) { return this.#wrap(this.#s.next(q)); }
  nextAll(q) { return this.#wrap(this.#s.nextAll(q)); }
  prev(q) { return this.#wrap(this.#s.prev(q)); }
  prevAll(q) { return this.#wrap(this.#s.prevAll(q)); }
  siblings(q) { return this.#wrap(this.#s.siblings(q)); }
  end() { return this.#prev ?? this.#wrap(this.#$([])); }
}
g.LoadDoc = (html) => {
  const $ = load(String(html));
  const root = new Selection($, $.root());
  return (q) => (q instanceof Selection ? q : root.find(q));
};
g.Doc = function Doc(html) { const $ = load(String(html)); return new Selection($, $.root()); };

// --- CryptoJS: Seanime's own variant (byte arrays, AES-CBC, keys used as raw bytes), not the npm library's defaults

const words = (u8) => CryptoLib.lib.WordArray.create(u8);
const fromWords = (w) => new Uint8Array(Buffer.from(w.toString(CryptoLib.enc.Hex), 'hex'));
const asBytes = (v) => {
  if (typeof v === 'string') return new Uint8Array(Buffer.from(v, 'utf8'));
  if (v instanceof ArrayBuffer) return new Uint8Array(v);
  if (ArrayBuffer.isView(v)) return new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
  if (Array.isArray(v)) return Uint8Array.from(v);
  throw new TypeError('expected a string or bytes');
};
/** Bytes that print as base64, or through an encoder: `x.toString(CryptoJS.enc.Utf8)`. */
const byteString = (u8, iv) => {
  Object.defineProperty(u8, 'toString', { value: (enc) => (enc?.stringify ?? base64.stringify)(u8) });
  if (iv) Object.defineProperty(u8, 'iv', { value: iv });
  return u8;
};
const encoder = (name, swap = false) => ({
  parse: (s) => { const b = Buffer.from(String(s), name); if (swap) b.swap16(); return byteString(new Uint8Array(b)); },
  stringify: (v) => { const b = Buffer.from(asBytes(v)); if (swap) b.swap16(); return b.toString(name); },
});
const base64 = encoder('base64');
const aesKey = (k) => { const b = asBytes(k); return [16, 24, 32].includes(b.length) ? b : fromWords(CryptoLib.SHA256(words(b))); };
const aesOptions = (iv) => ({ iv: words(iv), mode: CryptoLib.mode.CBC, padding: CryptoLib.pad.Pkcs7 });
const checkedIV = (cfg) => {
  if (cfg?.iv === undefined) return null;
  const iv = asBytes(cfg.iv);
  if (iv.length !== 16) throw new TypeError('IV length must be 16 bytes');
  return iv;
};
const joined = (a, b) => { const out = new Uint8Array(a.length + b.length); out.set(a); out.set(b, a.length); return out; };
g.CryptoJS = {
  AES: {
    encrypt(message, key, cfg) {
      const given = checkedIV(cfg);
      const iv = given ?? fromWords(CryptoLib.lib.WordArray.random(16));
      const out = fromWords(CryptoLib.AES.encrypt(words(asBytes(String(message))), words(aesKey(key)), aesOptions(iv)).ciphertext);
      return byteString(given ? out : joined(iv, out), iv);
    },
    decrypt(message, key, cfg) {
      let data = new Uint8Array(Buffer.from(String(message), 'base64'));
      let iv = checkedIV(cfg), k;
      if (!iv && Buffer.from(data.subarray(0, 8)).toString('latin1') === 'Salted__') {
        const salt = data.slice(8, 16);
        data = data.slice(16);
        let block = new Uint8Array(0), all = new Uint8Array(0);
        while (all.length < 48) {
          block = fromWords(CryptoLib.MD5(words(joined(joined(block, asBytes(key)), salt))));
          all = joined(all, block);
        }
        k = all.slice(0, 32); iv = all.slice(32, 48);
      } else {
        k = aesKey(key);
        if (!iv) { iv = data.slice(0, 16); data = data.slice(16); }
      }
      return byteString(fromWords(CryptoLib.AES.decrypt({ ciphertext: words(data) }, words(k), aesOptions(iv))), iv);
    },
  },
  enc: { Utf8: encoder('utf8'), Base64: base64, Hex: encoder('hex'), Latin1: encoder('latin1'), Utf16: encoder('utf16le', true), Utf16LE: encoder('utf16le') },
};

// --- Seanime helpers

const store = new Map();
g.$store = {
  get: (k) => store.get(k), getUnsafe: (k) => store.get(k), set: (k, v) => { store.set(k, v); }, has: (k) => store.has(k),
  length: () => store.size, remove: (k) => { store.delete(k); }, removeAll: () => store.clear(), reset: () => store.clear(),
  getAll: () => Object.fromEntries(store), values: () => [...store.values()],
  getOrSet: (k, fn) => { if (!store.has(k)) store.set(k, fn()); return store.get(k); },
};
g.$getUserPreference = (key) => g.__harborPreferences?.[key];
g.$sleep = (ms) => g.__harborSleep(Number(ms) || 0);
g.$toString = (v) => (typeof v === 'string' ? v : v instanceof ArrayBuffer || ArrayBuffer.isView(v) ? Buffer.from(asBytes(v)).toString('utf8') : JSON.stringify(v));
g.$toBytes = (v) => asBytes(typeof v === 'string' || ArrayBuffer.isView(v) || v instanceof ArrayBuffer ? v : JSON.stringify(v));
g.$toError = (v) => (v instanceof Error ? v : new Error(String(v)));
g.$isOffline = () => false;
const needsBrowser = () => { throw new Error("This extension drives a desktop Chrome browser, which an iPhone can't do."); };
g.ChromeDP = { newBrowser: needsBrowser, scrape: needsBrowser, screenshot: needsBrowser, evaluate: needsBrowser };

// --- Called from Swift

g.__harborCall = (id, method, argsJSON) => {
  const fail = (e) => g.__harborDone(id, String(e?.message ?? e ?? 'unknown error'), null);
  try {
    const provider = g.__harborProvider();
    if (typeof provider[method] !== 'function') { fail(`the extension has no ${method}()`); return; }
    Promise.resolve(provider[method](...JSON.parse(argsJSON))).then((v) => g.__harborDone(id, null, JSON.stringify(v ?? null)), fail);
  } catch (e) { fail(e); }
};
