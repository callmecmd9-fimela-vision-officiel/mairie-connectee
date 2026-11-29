// node tests/sw-mise-a-jour.test.js : non-régression « page blanche / figée après actualisation » (audit P2, 28/11/2026)
// sw.js (cache versionné, purge, plafond, réponse redirigée, délai réseau, pas de skipWaiting forcé) + js/pwa-init.js (bandeau, un seul rechargement).
const assert = require("node:assert/strict"), fs = require("node:fs"), vm = require("node:vm"), path = require("node:path");
const R = path.join(__dirname, ".."), swCode = fs.readFileSync(path.join(R, "sw.js"), "utf8"), initCode = fs.readFileSync(path.join(R, "js/pwa-init.js"), "utf8");
let fails = 0; const tests = [];
const ok = (n, f) => tests.push([n, f]);

class FakeResponse { constructor(body, init = {}) { this.body = body; this.status = init.status || 200; this.ok = this.status < 400; this.redirected = false; this.type = "default"; this.headers = init.headers; } static error() { return "ERR"; } }
const abs = k => { const u = typeof k === "string" ? k : k.url; return u.startsWith("/") ? "https://x" + u : u; };
const resp = (o = {}) => { const r = Object.assign({ ok: true, type: "basic", redirected: false, status: 200, headers: { get: () => null } }, o);
  r.clone = () => Object.assign({}, r, { blob: async () => "BLOB", text: async () => o.text || "" }); r.text = async () => o.text || ""; return r; };
function mkSW(fetchImpl, opts = {}) {
  const stores = {}, ls = {}, log = { skip: 0, del: [], claim: 0, puts: [] };
  const mkCache = n => stores[n] || (stores[n] = { m: new Map(), put: async (k, v) => { const key = abs(k); log.puts.push([n, key, v]); stores[n].m.delete(key); stores[n].m.set(key, v); },
    keys: async () => [...stores[n].m.keys()].map(u => ({ url: u })), delete: async q => stores[n].m.delete(abs(q)) });
  const sc = { location: { origin: "https://x" }, URL, Response: FakeResponse, fetch: fetchImpl,
    caches: { open: async n => mkCache(n), keys: async () => Object.keys(stores), delete: async n => { log.del.push(n); return delete stores[n]; },
      match: async k => { const key = abs(k); for (const n of Object.keys(stores)) if (stores[n].m.has(key)) return stores[n].m.get(key); } },
    skipWaiting() { log.skip++; }, clients: { claim() { log.claim++; } }, addEventListener: (n, f) => ls[n] = f,
    setTimeout: opts.setTimeout || setTimeout, clearTimeout: opts.clearTimeout || clearTimeout };
  sc.self = sc; vm.runInNewContext(swCode, sc);
  const fire = (n, ev) => { let p; ls[n](Object.assign({ waitUntil: x => p = x }, ev)); return p; };
  const get = (url, mode = "no-cors", method = "GET") => { let out = "NONE"; ls.fetch({ request: { url, method, mode, headers: { get: () => null } }, respondWith: x => out = x }); return out; };
  return { stores, log, fire, get, mkCache };
}

ok("version de cache mc-v14 ; aucun skipWaiting à l'installation (mise à jour contrôlée)", async () => {
  assert.match(swCode, /const C="mc-v14"/);
  const w = mkSW(async u => resp({ text: "" })); await w.fire("install", {});
  assert.equal(w.log.skip, 0); assert.ok(w.stores["mc-v14"].m.has("https://x/js/guard.js"));
});
ok("skipWaiting uniquement sur message mc-skip-waiting", async () => {
  const w = mkSW(async () => resp()); w.fire("message", { data: { type: "autre" } }); assert.equal(w.log.skip, 0);
  w.fire("message", { data: { type: "mc-skip-waiting" } }); assert.equal(w.log.skip, 1);
});
ok("shell /mairie redirigé (/mairie.html → /mairie) : copie sans drapeau redirected", async () => {
  const w = mkSW(async u => u === "/mairie.html" ? resp({ redirected: true, text: '<script src="/js/core.js?v=1"></script><link href="/css/a.css?v=2">' }) : resp());
  await w.fire("install", {}); const s = w.stores["mc-v14"].m.get("https://x/mairie");
  assert.ok(s instanceof FakeResponse && s.status === 200 && !s.redirected, "réponse redirigée stockée telle quelle");
  assert.ok(w.stores["mc-v14"].m.has("https://x/js/core.js?v=1") && w.stores["mc-v14"].m.has("https://x/css/a.css?v=2"), "assets du shell avec ?v= exact");
});
ok("activation : purge des anciennes versions seulement, puis claim", async () => {
  const w = mkSW(async () => resp()); w.mkCache("mc-v13"); w.mkCache("mc-v12"); w.mkCache("mc-v14");
  await w.fire("activate", {}); assert.deepEqual(w.log.del.sort(), ["mc-v12", "mc-v13"]); assert.equal(w.log.claim, 1); assert.ok(w.stores["mc-v14"]);
});
ok("plafond : > 150 entrées → les plus anciennes supprimées, pages épinglées conservées", async () => {
  const w = mkSW(async () => resp()); const c = w.mkCache("mc-v14");
  await c.put("/mairie", 1); await c.put("/js/guard.js", 1); for (let i = 0; i < 160; i++) await c.put("/js/m" + i + ".js?v=1", 1);
  await w.get("https://x/js/neuf.js?v=1"); await new Promise(r => setTimeout(r, 20));
  assert.ok(c.m.size <= 150, "taille " + c.m.size); assert.ok(c.m.has("https://x/mairie") && c.m.has("https://x/js/guard.js")); assert.ok(!c.m.has("https://x/js/m0.js?v=1")); assert.ok(c.m.has("https://x/js/neuf.js?v=1"), "nouvelle entrée conservée");
});
ok("page (navigation) stockée sous son chemin seul : jamais la ?query (codes de suivi)", async () => {
  const w = mkSW(async () => resp()); await w.get("https://x/suivi?ref=SECRET123", "navigate"); await new Promise(r => setTimeout(r, 20));
  const keys = [...(w.stores["mc-v14"] ? w.stores["mc-v14"].m.keys() : [])]; assert.ok(keys.length && keys.every(k => !/SECRET123|\?/.test(k)), JSON.stringify(keys));
});
ok("réponse trop lourde (> 2 Mo) ou en erreur : non stockée", async () => {
  const w = mkSW(async u => /gros/.test(u.url || u) ? resp({ headers: { get: () => "9000000" } }) : resp({ ok: false, status: 500 }));
  await w.get("https://x/js/gros.js"); await w.get("https://x/js/err.js"); await new Promise(r => setTimeout(r, 20));
  assert.equal(w.log.puts.length, 0);
});
ok("réseau lent (> NET_MS) : la copie en cache est servie au lieu d'une page figée", async () => {
  let fire; const w = mkSW(() => new Promise(() => {}), { setTimeout: (f) => { fire = f; return 1; }, clearTimeout() {} });
  await w.mkCache("mc-v14").put("https://x/mairie", "COPIE"); const p = w.get("https://x/mairie", "navigate");
  await new Promise(r => setTimeout(r, 10)); fire(); assert.equal(await p, "COPIE");
});
ok("hors-ligne : copie en cache ; sans copie : repli /mairie ; jamais de page blanche", async () => {
  const w = mkSW(async () => { throw new TypeError("offline"); }); const c = w.mkCache("mc-v14");
  await c.put("/js/core.js?v=1", "JS"); await c.put("/mairie", "SHELL");
  assert.equal(await w.get("https://x/js/core.js?v=1"), "JS"); assert.equal(await w.get("https://x/mairie/rh", "navigate"), "SHELL"); assert.equal(await w.get("https://x/js/absent.js"), "ERR");
});
ok("non interceptés : Supabase, POST, /sw.js, requêtes non statiques", async () => {
  const w = mkSW(async () => resp());
  assert.equal(w.get("https://aiqegpijisspankpkwfj.supabase.co/rest/v1/x"), "NONE"); assert.equal(w.get("https://x/js/a.js", "no-cors", "POST"), "NONE");
  assert.equal(w.get("https://x/sw.js"), "NONE"); assert.equal(w.get("https://x/api/truc"), "NONE");
});
ok("push et background sync conservés", () => { assert.match(swCode, /addEventListener\("push"/); assert.match(swCode, /notificationclick/); assert.match(swCode, /mc-offline-queue/); });

// ---- pwa-init.js
function mkPage({ controller }) {
  const ev = {}, docEv = {}, nodes = [], el = t => ({ tag: t, style: {}, children: [], attrs: {}, setAttribute(k, v) { this.attrs[k] = v; }, appendChild(c) { this.children.push(c); nodes.push(c); }, remove() { this.removed = true; } });
  const body = el("body"), reloads = [], sent = [], swc = { controller: controller ? {} : null, addEventListener: (n, f) => ev[n] = f };
  let reg; const regP = new Promise(r => reg = r), listeners = {};
  const sc = { navigator: { serviceWorker: Object.assign(swc, { register: (u, o) => { sc.registered = [u, o]; return regP; } }) }, window: {}, Date, Object, Promise,
    document: { body, readyState: "complete", createElement: el, getElementById: id => nodes.find(n => n.id === id && !n.removed) || null, addEventListener: (n, f) => docEv[n] = f, visibilityState: "visible" },
    location: { reload: () => reloads.push(1) }, addEventListener: (n, f) => listeners[n] = f };
  sc.window = sc; vm.runInNewContext(initCode, sc);
  return { sc, ev, docEv, nodes, reloads, sent, body, listeners, reg: async r => { listeners.load(); reg(r); await new Promise(x => setTimeout(x, 5)); } };
}
const worker = () => { const sent = [], w = { sent, postMessage: m => sent.push(m), addEventListener: () => {} }; return w; };
ok("pwa-init : SW enregistré sans cache HTTP (updateViaCache none)", async () => {
  const p = mkPage({ controller: true }); await p.reg({ waiting: null, addEventListener() {}, update: async () => {} }); assert.deepEqual(JSON.parse(JSON.stringify(p.sc.registered)), ["/sw.js", { updateViaCache: "none" }]);
});
ok("pwa-init : SW en attente + page déjà contrôlée → bandeau ; clic = mc-skip-waiting, rechargement unique au controllerchange", async () => {
  const p = mkPage({ controller: true }), w = worker(); await p.reg({ waiting: w, addEventListener() {}, update: async () => {} });
  const b = p.nodes.find(n => n.id === "mc-maj"); assert.ok(b, "bandeau absent"); assert.equal(p.reloads.length, 0, "aucun rechargement sans clic");
  p.ev.controllerchange(); assert.equal(p.reloads.length, 0, "controllerchange sans demande ne recharge pas");
  b.children.find(c => c.textContent === "Actualiser").onclick(); assert.deepEqual(JSON.parse(JSON.stringify(w.sent)), [{ type: "mc-skip-waiting" }]);
  p.ev.controllerchange(); p.ev.controllerchange(); assert.equal(p.reloads.length, 1, "un seul rechargement");
});
ok("pwa-init : première installation (pas de contrôleur) → ni bandeau ni rechargement", async () => {
  const p = mkPage({ controller: false }); let sc; await p.reg({ waiting: null, addEventListener: (n, f) => { sc = f; }, update: async () => {} });
  p.ev.controllerchange(); assert.equal(p.reloads.length, 0); assert.ok(!p.nodes.some(n => n.id === "mc-maj"));
});
ok("pwa-init : mise à jour trouvée en cours de session → bandeau seulement à l'état installed", async () => {
  const p = mkPage({ controller: true }); let uf; const st = {}, n = { state: "installing", postMessage() {}, addEventListener: (e, f) => st[e] = f };
  await p.reg({ waiting: null, installing: n, addEventListener: (e, f) => { if (e === "updatefound") uf = f; }, update: async () => {} }); uf();
  assert.ok(!p.nodes.some(x => x.id === "mc-maj")); n.state = "installed"; st.statechange(); assert.ok(p.nodes.some(x => x.id === "mc-maj"));
});
ok("pwa-init : enhance.js et a11y.js toujours chargés après DOMContentLoaded", () => { assert.match(initCode, /\/js\/enhance\.js\?v=/); assert.match(initCode, /\/js\/a11y\.js\?v=/); assert.doesNotMatch(initCode, /skipWaiting\(\)|location\.reload\(\)\s*;?\s*\}\)\s*;?\s*$/m); });

(async () => { for (const [n, f] of tests) { try { await f(); console.log("OK  ", n); } catch (e) { fails++; console.log("FAIL", n, "\n   ", (e && e.message || e).toString().split("\n")[0]); } }
  console.log(fails ? "ECHECS: " + fails : "TOUS OK"); process.exit(fails ? 1 : 0); })();
