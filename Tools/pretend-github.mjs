// A pretend GitHub on this Mac, for testing Harbor's account sync without the real one.
//   node Tools/pretend-github.mjs [port]      (default 8787)
// Apps: iPhone/Apple TV launch argument `-debugGitHub http://127.0.0.1:8787`; desktop (dev build only):
// localStorage "harbor.debug.github" = "http://127.0.0.1:8787".
// Signing in always gives the account "sam". Test hooks: POST /_reset, POST /_control {signin, polls, fail, failTimes,
// retryAfter, revoke, damage: file name, put: {file, content}, truncate: longest content shown inline},
// GET /_state (every gist with its files, read as JSON where they are), GET /_log {leaks: token sent to a raw link, or a write
// holding the word SECRET}.
import { createServer } from "node:http";

const port = Number(process.argv[2] ?? 8787);
let gists, control, codes, writes, leaks;
function reset() {
  gists = new Map();
  control = { signin: "ok", polls: 1, fail: 0, failTimes: 0, retryAfter: null, revoke: false, truncate: 1_000_000 };
  codes = new Map();
  writes = [];
  leaks = [];
}
const newest = () => gists.get(writes[writes.length - 1]) ?? [...gists.values()].pop();
function noteWrite(gist) {
  writes.push(gist.id);
  for (const [name, content] of Object.entries(gist.files)) if (content.includes("SECRET")) leaks.push(`${name} holds SECRET`);
}
reset();

const token = "pretend-token-sam";
const user = { login: "sam", name: "Sam", avatar_url: "https://avatars.githubusercontent.com/u/1" };
let next = 1;
const now = () => new Date().toISOString();

function view(gist, base, short = false) {
  const files = {};
  for (const [name, content] of Object.entries(gist.files))
  {
    const cut = content.length > control.truncate;
    files[name] = { filename: name, raw_url: `${base}/raw/${gist.id}/${encodeURIComponent(name)}`, truncated: cut,
                    ...(short ? {} : { content: cut ? content.slice(0, control.truncate) : content }) };
  }
  return { id: gist.id, description: gist.description, public: false, created_at: gist.created_at, files };
}

const server = createServer(async (req, res) => {
  const base = `http://${req.headers.host}`;
  const url = new URL(req.url, base);
  let body = "";
  for await (const chunk of req) body += chunk;
  const send = (status, data, type = "application/json", extra = {}) => {
    res.writeHead(status, { ...extra, "Content-Type": type, "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*",
                            "Access-Control-Allow-Methods": "GET,POST,PATCH,OPTIONS" });
    res.end(typeof data === "string" ? data : JSON.stringify(data));
  };
  if (req.method === "OPTIONS") return send(204, "");
  const json = () => { try { return JSON.parse(body || "{}"); } catch { return {}; } };
  const form = () => Object.fromEntries(new URLSearchParams(body));
  const path = url.pathname;

  if (path === "/_reset") { reset(); return send(200, {}); }
  if (path === "/_control") {
    const given = json();
    if (given.damage) { const gist = newest(); if (gist?.files[given.damage] !== undefined) gist.files[given.damage] = "{\"format\":\"harbor-sync\",\"v\":1,\"items\":"; delete given.damage; }
    if (given.put) {
      const gist = newest(), { file, content } = given.put;
      if (gist) gist.files[file] = typeof content === "string" ? content : JSON.stringify(content);
      delete given.put;
    }
    for (const [k, v] of Object.entries(given)) control[k] = v ?? (k === "fail" || k === "failTimes" ? 0 : null);
    return send(200, control);
  }
  if (path === "/_log") return send(200, { leaks, writes });
  const parsed = (text) => { try { return JSON.parse(text); } catch { return text; } };
  if (path === "/_state") return send(200, [...gists.values()].map((g) => ({ id: g.id, files: Object.fromEntries(Object.entries(g.files).map(([n, t]) => [n, parsed(t)])) })));

  if (control.fail && control.failTimes > 0 && !path.startsWith("/login")) {
    control.failTimes -= 1;
    return send(control.fail, { message: "pretend failure" }, "application/json",
                control.retryAfter ? { "Retry-After": String(control.retryAfter) } : {});
  }

  if (path === "/login/device/code" && req.method === "POST") {
    const device = `dev${next++}`;
    codes.set(device, control.polls);
    return send(200, { device_code: device, user_code: "ABCD-1234", verification_uri: "https://github.com/login/device", interval: 1, expires_in: 900 });
  }
  if (path === "/login/oauth/access_token" && req.method === "POST") {
    const device = (req.headers["content-type"] ?? "").includes("json") ? json().device_code : form().device_code;
    if (!codes.has(device)) return send(200, { error: "incorrect_device_code" });
    if (control.signin === "denied") return send(200, { error: "access_denied" });
    const left = codes.get(device) - 1;
    codes.set(device, left);
    return send(200, left > 0 ? { error: "authorization_pending" } : { access_token: token, token_type: "bearer", scope: "gist" });
  }
  if (path.startsWith("/raw/")) {
    if (req.headers.authorization) leaks.push(`token sent to ${path}`);
    const [, , id, name] = path.split("/");
    const content = gists.get(id)?.files[decodeURIComponent(name)];
    return content === undefined ? send(404, "Not Found", "text/plain") : send(200, content, "text/plain");
  }

  if (control.revoke || (req.headers.authorization ?? "") !== `Bearer ${token}`) return send(401, { message: "Bad credentials" });
  if (path === "/user") return send(200, user);
  if (path === "/gists" && req.method === "GET") {
    const page = Number(url.searchParams.get("page") ?? 1), per = Number(url.searchParams.get("per_page") ?? 30);
    return send(200, [...gists.values()].reverse().slice((page - 1) * per, page * per).map((g) => view(g, base, true)));
  }
  if (path === "/gists" && req.method === "POST") {
    const given = json();
    const gist = { id: `g${next++}abc`, description: given.description ?? "", created_at: now(), files: {} };
    for (const [name, file] of Object.entries(given.files ?? {})) if (file?.content) gist.files[name] = file.content;
    gists.set(gist.id, gist);
    noteWrite(gist);
    return send(201, view(gist, base));
  }
  const match = path.match(/^\/gists\/([A-Za-z0-9]+)$/);
  if (match) {
    const gist = gists.get(match[1]);
    if (!gist) return send(404, { message: "Not Found" });
    if (req.method === "PATCH") {
      for (const [name, file] of Object.entries(json().files ?? {})) {
        if (file === null || file?.content === "") delete gist.files[name];
        else if (typeof file?.content === "string") gist.files[name] = file.content;
      }
      noteWrite(gist);
    }
    return send(200, view(gist, base));
  }
  send(404, { message: "Not Found" });
});
server.listen(port, "127.0.0.1", () => console.log(`pretend GitHub on http://127.0.0.1:${port}`));
