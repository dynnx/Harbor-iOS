// JavaScriptCore on its own has no web APIs. These must exist before cheerio and friends load.
import 'core-js/actual/url/index.js';
import 'core-js/actual/url-search-params/index.js';
import 'core-js/actual/atob.js';
import 'core-js/actual/btoa.js';
import { Buffer } from 'buffer/index.js';

const g = globalThis;
g.Buffer = Buffer;
if (!g.TextEncoder) g.TextEncoder = class { encode(s = '') { return new Uint8Array(Buffer.from(String(s), 'utf8')); } };
if (!g.TextDecoder) {
  g.TextDecoder = class {
    constructor(label = 'utf-8') { this.encoding = String(label).toLowerCase(); }
    decode(v) {
      if (!v) return '';
      const b = v instanceof ArrayBuffer ? Buffer.from(v) : Buffer.from(v.buffer, v.byteOffset, v.byteLength);
      return b.toString(/utf-?16/.test(this.encoding) ? 'utf16le' : /latin|8859|ascii|1252/.test(this.encoding) ? 'latin1' : 'utf8');
    }
  };
}
// Secure random numbers come from the system, through Swift. Set before crypto-js looks for them.
g.crypto ??= {
  getRandomValues(view) {
    const bytes = Buffer.from(g.__harborRandom(view.byteLength), 'base64');
    new Uint8Array(view.buffer, view.byteOffset, view.byteLength).set(bytes);
    return view;
  },
  randomUUID() {
    const b = Buffer.from(g.__harborRandom(16), 'base64');
    b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
    return b.toString('hex').replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');
  },
};
