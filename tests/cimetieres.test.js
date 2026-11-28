// Module Cimetières : concession expirée signalée, états dérivés, lecture seule hors maire / secrétariat. node tests/cimetieres.test.js
const assert = require("node:assert/strict"),
  vm = require("node:vm"),
  fs = require("node:fs"),
  path = require("node:path");
const R = path.join(__dirname, "..");
const chain = () =>
  new Proxy(function () {}, { get: (t, p) => (p === "then" ? res => res({ data: [], error: null }) : chain()), apply: () => chain() });
const el = () =>
  new Proxy(
    { innerHTML: "", value: "", dataset: {}, style: {}, classList: { add() {}, remove() {} }, addEventListener() {} },
    { get: (t, p) => (p in t ? t[p] : () => el()) }
  );
function ctx() {
  const s = {
    console,
    setTimeout: () => 0,
    setInterval: () => 0,
    clearTimeout() {},
    localStorage: { getItem: () => null, setItem() {}, removeItem() {} },
    sessionStorage: { getItem: () => null, setItem() {} },
    navigator: { onLine: true },
    matchMedia: () => ({ matches: false }),
    performance: { now: () => 0 },
    location: { search: "", pathname: "/", origin: "https://x", reload() {} },
    history: { replaceState() {} },
    confirm: () => true,
    scrollTo() {},
    print() {},
    crypto: { randomUUID: () => "u", getRandomValues: a => a }
  };
  s.document = {
    querySelector: () => el(),
    getElementById: () => el(),
    createElement: () => el(),
    addEventListener() {},
    body: el(),
    hidden: false,
    documentElement: el()
  };
  s.supabase = { createClient: () => chain() };
  s.window = s;
  s.self = s;
  s.addEventListener = () => {};
  s.removeEventListener = () => {};
  s.Promise = Promise;
  s.Date = Date;
  s.Math = Math;
  return vm.createContext(s);
}
const c = ctx();
for (const f of ["core", "core-ui", "regles-municipales", "adjoints", "secretariat", "superadmin", "maire", "cimetieres"])
  vm.runInContext(fs.readFileSync(path.join(R, "js", f + ".js"), "utf8"), c, { filename: f });

// 1) États dérivés (date de référence fixe)
const etat = c.cimetieres_etat,
  auj = "2026-11-28";
assert.equal(etat({ statut: "active", type: "temporaire", date_fin: "2026-11-27" }, auj), "expiree");
assert.equal(etat({ statut: "renouvelee", type: "trentenaire", date_fin: "2020-01-01" }, auj), "expiree");
assert.equal(etat({ statut: "active", type: "temporaire", date_fin: auj }, auj), "bientot", "expire aujourd'hui : pas encore expirée");
assert.equal(etat({ statut: "active", type: "temporaire", date_fin: "2027-02-26" }, auj), "bientot", "90 jours");
assert.equal(etat({ statut: "active", type: "temporaire", date_fin: "2027-02-27" }, auj), "active");
assert.equal(etat({ statut: "active", type: "perpetuelle", date_fin: null }, auj), "active");
assert.equal(etat({ statut: "resiliee", type: "temporaire", date_fin: "2020-01-01" }, auj), "resiliee", "résiliée jamais signalée expirée");

// 2) Écran : alerte pour une concession expirée, boutons selon le rôle
const rendu = (role, concessions) =>
  vm.runInContext(
    `S.role="cab";S.cid="c1";S.uid="u1";S.co="Fimela";S.pr="${role}";S.sa=false;S.pm={};S.pu={};S.mod={};S.tab={};
     S.db.cimetieres=[{id:"k1",nom:"Cimetière central",geo:{lat:14.3,lng:-16.5}}];S.db.concessions=${JSON.stringify(concessions)};SUB.cimetieres()`,
    c
  );
const expiree = {
  id: "c1",
  cimetiere_id: "k1",
  numero: "A-12",
  titulaire: "Famille Test",
  type: "temporaire",
  date_debut: "2000-01-01",
  date_fin: "2001-01-01",
  statut: "active"
};
const ok = {
  id: "c2",
  cimetiere_id: "k1",
  numero: "A-13",
  titulaire: "Autre",
  type: "perpetuelle",
  date_debut: "2000-01-01",
  date_fin: null,
  statut: "active"
};
let h = rendu("maire", [expiree, ok]);
assert.match(h, /role="alert">1 concession expirée/, "alerte d'expiration");
assert.match(h, /Cimetière central n° A-12/);
assert.match(h, /Expirée/);
assert.match(h, /data-m="cmcnew"/, "maire peut ajouter");
assert.doesNotMatch(rendu("maire", [ok]), /role="alert"/, "aucune alerte sans concession expirée");
h = rendu("technique", [expiree]);
assert.match(h, /role="alert">1 concession expirée/, "technique voit l'alerte");
assert.doesNotMatch(h, /data-m="cm/, "technique : lecture seule");
assert.doesNotMatch(rendu("adjoint", [expiree]), /data-m="cm/, "adjoint : lecture seule");
// Menu : entrée sous Administration, lecture limitée aux rôles de la politique RLS
assert.ok(vm.runInContext('SP.administration.subs.some(s=>s[0]=="cimetieres")', c));
assert.ok(vm.runInContext('S.pr="agent";S.sa=false;!can("cimetieres")', c), "agent sans accès");
assert.ok(vm.runInContext('S.pr="secretariat";can("cimetieres")', c));
console.log("OK cimetières : expiration signalée, rôles, menu");
