// Module Collecte des déchets : rattachement signalement → point, statut de tournée par l'agent, droits d'affichage. node tests/dechets.test.js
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
const handlers = [];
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
  querySelector: () => ({ value: "p1", innerHTML: "" }),
  getElementById: () => el(),
  createElement: () => el(),
  addEventListener: (n, f) => n == "click" && handlers.push(f),
  body: el(),
  hidden: false,
  documentElement: el()
};
const calls = [];
const q = (t, k) => {
  const x = { eq: () => x, select: async () => (calls.push([k, t, x.o]), { data: [{ id: "x" }], error: null }) };
  return x;
};
const mockSb = {
  from: t => ({
    insert: async o => (calls.push(["insert", t, o]), { error: null }),
    update: o => Object.assign(q(t, "update"), { o }),
    delete: () => q(t, "delete")
  })
};
s.supabase = { createClient: () => mockSb };
s.window = s;
s.self = s;
s.addEventListener = () => {};
s.removeEventListener = () => {};
s.Promise = Promise;
s.Date = Date;
s.Math = Math;
const c = vm.createContext(s);
for (const f of ["core", "core-ui", "regles-municipales", "adjoints", "secretariat", "superadmin", "maire", "dechets"])
  vm.runInContext(fs.readFileSync(path.join(R, "js", f + ".js"), "utf8"), c, { filename: f });

const jour = new Date().toISOString().slice(0, 10);
const setup = (role, uid) =>
  vm.runInContext(
    `S.role="cab";S.cid="c1";S.uid="${uid}";S.co="Fimela";S.pr="${role}";S.sa=false;S.pm={};S.pu={};S.mod={};S.tab={};S.err="";
     S.db.points_collecte=[{id:"p1",nom:"Marché central",type:"depot_sauvage",geo:{lat:14.3,lng:-16.5}}];
     S.db.signalements_citoyens=[{id:"s1",categorie:"Dépôt sauvage",description:"Ordures près du marché",statut:"nouveau"},{id:"s2",categorie:"Voirie",description:"x",statut:"rejete"}];
     S.db.signalements_points=[];S.an=undefined;S.db.an=[{user_id:"ag1",nom:"Agent Un",role:"agent"},{user_id:"ag2",nom:"Agent Deux",role:"agent"}];
     S.db.tournees=[{id:"t1",jour:"${jour}",agent_id:"ag1",statut:"planifiee"},{id:"t2",jour:"${jour}",agent_id:"ag2",statut:"planifiee"}];`,
    c
  );
const rendu = () => vm.runInContext("SUB.dechets()", c);
const clic = async (m, dataset = {}) => {
  calls.length = 0;
  vm.runInContext("load=async()=>{};render=()=>{}", c);
  const t = { dataset: { m, ...dataset } };
  for (const h of handlers) await h({ target: { closest: sel => (sel.startsWith("[data-m^=dc") ? t : null) } });
  return JSON.parse(JSON.stringify(calls));
};

(async () => {
  // Gestionnaire : un signalement non rattaché propose « Rattacher » ; le clic crée le lien signalement → point
  setup("technique", "u1");
  let h = rendu();
  assert.match(h, /data-m="dclink" data-id="s1"/, "signalement à rattacher proposé");
  assert.doesNotMatch(h, /data-id="s2"/, "signalement rejeté non proposé");
  assert.match(h, /data-m="dctnew"/);
  let calls = await clic("dclink", { id: "s1" });
  assert.deepEqual(calls[0], ["insert", "signalements_points", { signalement_id: "s1", point_id: "p1", commune_id: "c1" }]);
  // Une fois rattaché : « Détacher » et plus de bouton « Rattacher »
  vm.runInContext('S.db.signalements_points=[{signalement_id:"s1",point_id:"p1"}]', c);
  h = rendu();
  assert.match(h, /Marché central/);
  assert.match(h, /data-m="dcunlink" data-id="s1"/);
  assert.doesNotMatch(h, /data-m="dclink"/);
  // Agent : ne voit que les boutons de statut de sa tournée, aucune gestion
  setup("agent", "ag1");
  vm.runInContext('S.db.tournees=S.db.tournees.filter(t=>t.agent_id=="ag1")', c);
  h = rendu();
  assert.match(h, /Mes tournées/);
  assert.match(h, /data-m="dctstat" data-id="t1" data-v="en_cours"/);
  assert.doesNotMatch(h, /data-m="(dcp|dctnew|dctann|dctdel|dclink)/, "agent : aucune action de gestion");
  assert.doesNotMatch(h, /Dépôts sauvages signalés/, "agent : pas de signalements");
  calls = await clic("dctstat", { id: "t1", v: "en_cours" });
  assert.deepEqual(calls[0], ["update", "tournees", { statut: "en_cours" }]);
  assert.equal((await clic("dctann", { id: "t1" })).length, 0, "agent ne peut pas annuler");
  assert.equal((await clic("dcpdel", { id: "p1" })).length, 0, "agent ne peut pas supprimer un point");
  assert.equal((await clic("dctstat", { id: "t1", v: "terminee" })).length, 0, "agent : planifiée → terminée refusé côté client");
  // Adjoint : lecture seule
  setup("adjoint", "u2");
  h = rendu();
  assert.doesNotMatch(h, /data-m="(dc|dct)/, "adjoint : lecture seule");
  // Menu
  assert.ok(vm.runInContext('SP.administration.subs.some(s=>s[0]=="dechets")', c));
  assert.ok(vm.runInContext('S.pr="agent";can("dechets")', c));
  assert.ok(vm.runInContext('S.pr="finances";!can("dechets")', c));
  console.log("OK déchets : rattachement signalement → point, statut de tournée par l'agent, droits");
})().catch(e => {
  console.error(e);
  process.exit(1);
});
