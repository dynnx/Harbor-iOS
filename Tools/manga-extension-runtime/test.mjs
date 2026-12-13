// Runs the built bundle in a bare context, as JavaScriptCore does. `node test.mjs`
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import crypto from 'node:crypto';
import assert from 'node:assert';
const dir = new URL('../../Harbor/Resources/MangaExtensions/', import.meta.url);
const read = (f) => readFileSync(new URL(f, dir), 'utf8');
const c = vm.createContext({});
const calls = [];
Object.assign(c, {
  __harborLog: (l, m) => calls.push([l, m]), __harborTimer: (id, ms) => setTimeout(() => c.__harborFire(id), ms), __harborSleep: () => {},
  __harborRandom: (n) => crypto.randomBytes(n).toString('base64'), __harborCancel: () => {}, __harborBody: () => Buffer.from('{"a":1}').toString('base64'),
  __harborFetch: (id, j) => { calls.push(['fetch', JSON.parse(j)]); setTimeout(() => c.__harborFetched(id, null, JSON.stringify({ token: 1, status: 200, statusText: 'OK', method: 'GET', url: 'https://x/', redirected: false, headers: { 'Content-Type': 'application/json' }, cookies: {}, length: 7 }), '{"a":1}'), 5); },
});
vm.runInContext(read('runtime.js'), c);
vm.runInContext(read('typescript.js'), c);
const run = (s) => vm.runInContext(s, c);

run(`$ = LoadDoc('<ul id=l><li class="a" data-n="007">One</li><li>Two <b>x</b></li><li class="a">Three</li></ul>')`);
assert.equal(run(`$('li').length()`), 3);
assert.equal(run(`$('li').first().data('n')`), '007');
assert.equal(run(`$('li').map((i, e) => i + e.text()).join('|')`), '0One|1Two x|2Three');
assert.equal(run(`let t=''; $('li.a').each((i, e) => { t += e.text() }); t`), 'OneThree');
assert.equal(run(`$('b').parent().next().text() + $('b').closest('ul').attr('id') + $('li').filter((i,e)=>e.is('.a')).length()`), 'Threel2');
assert.equal(run(`$('zzz').attr('q')`), undefined);
assert.equal(run(`new Doc('<p>hi</p>').find('p').text()`), 'hi');
assert.equal(run(`new URL('/a?b=c d', 'https://h.io/x').href + new URLSearchParams({q:'a b'}).toString() + atob('aGk=')`), 'https://h.io/a?b=c%20dq=a+bhi');

const key = '0123456789abcdef0123456789abcdef', iv = 'fedcba9876543210';
const node = crypto.createCipheriv('aes-256-cbc', key, iv); const expected = node.update('héllo', 'utf8', 'base64') + node.final('base64');
assert.equal(run(`CryptoJS.AES.encrypt('héllo', '${key}', { iv: CryptoJS.enc.Utf8.parse('${iv}') }).toString()`), expected);
assert.equal(run(`CryptoJS.AES.decrypt('${expected}', CryptoJS.enc.Utf8.parse('${key}'), { iv: CryptoJS.enc.Utf8.parse('${iv}') }).toString(CryptoJS.enc.Utf8)`), 'héllo');
assert.equal(run(`CryptoJS.AES.decrypt(CryptoJS.AES.encrypt('abc', 'short'), 'short').toString(CryptoJS.enc.Utf8)`), 'abc');
// openssl enc -aes-256-cbc -md md5 -k pass
const salt = Buffer.from('12345678'); let d = Buffer.alloc(0), b = Buffer.alloc(0);
while (d.length < 48) { b = crypto.createHash('md5').update(Buffer.concat([b, Buffer.from('pass'), salt])).digest(); d = Buffer.concat([d, b]); }
const e2 = crypto.createCipheriv('aes-256-cbc', d.subarray(0, 32), d.subarray(32, 48));
const salted = Buffer.concat([Buffer.from('Salted__'), salt, e2.update('secret'), e2.final()]).toString('base64');
assert.equal(run(`CryptoJS.AES.decrypt('${salted}', 'pass').toString(CryptoJS.enc.Utf8)`), 'secret');
assert.equal(run(`CryptoJS.enc.Hex.stringify(CryptoJS.enc.Base64.parse('aGk='))`), '6869');

const ts = `interface R { a: number }
enum Mode { A = 1, B }
abstract class Base { protected abstract x(): number }
class Provider { private base: string = "https://x"; constructor(private readonly k?: string) {}
  async search(o: QueryOptions): Promise<any[]> { const r = await fetch(this.base + "/s", { method: "post", body: { q: o.query } as any }); const j = r.json() as R; await new Promise<void>(res => setTimeout(res, 2)); return [{ id: String(j!.a), title: o.query + Mode.B + r.headers.get("content-type") }] } }`;
run(`globalThis.js = __harborStripTypes(${JSON.stringify(ts)})`);
run(run('js')); run('globalThis.__harborProvider = () => new Provider()');
const done = await new Promise((r) => { c.__harborDone = (id, err, v) => r([id, err, v]); run(`__harborCall(7, 'search', '[{"query":"q"}]')`); });
assert.deepEqual(done, [7, null, '[{"id":"1","title":"q2application/json"}]']);
assert.equal(calls.find((x) => x[0] === 'fetch')[1].body, '{"q":"q"}');
const bad = await new Promise((r) => { c.__harborDone = (id, err) => r(err); run(`__harborCall(8, 'nope', '[]')`); });
assert.match(bad, /no nope/);
console.log('runtime ok');
