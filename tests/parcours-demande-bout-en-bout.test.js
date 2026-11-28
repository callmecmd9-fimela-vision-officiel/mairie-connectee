// Parcours critique sans réseau : dépôt citoyen -> traitement agent -> suivi citoyen, sur UN SEUL backend en mémoire partagé.
//  1. js/citoyen.js (vm) : le citoyen dépose (creer_demande).  2. js/core.js + js/actions.js (vm) : l'agent traite (clic « dact » -> UPDATE demandes).
//  3. suivi : js/citoyen.js (suivre_demande) puis suivi.html + js/suivi.js sous jsdom (suivi_public). Aucun code applicatif modifié. node tests/parcours-demande-bout-en-bout.test.js
const vm = require("vm"),
  fs = require("fs"),
  path = require("path");
let f = 0;
const ok = (n, c) => {
  console.log(c ? "OK  " : "FAIL", n);
  if (!c) f++;
};
const R = path.join(__dirname, ".."),
  src = n => fs.readFileSync(path.join(R, "js", n + ".js"), "utf8");
let JSDOM;
try {
  ({ JSDOM } = require("jsdom"));
} catch (e) {
  JSDOM = null;
}

// ---------- Backend en mémoire (mêmes règles de visibilité que les RPC SQL : réponse de l'agent visible seulement une fois le dossier traité) ----------
const REPONSE_VISIBLE = ["traitee", "redirigee", "rejetee", "en_attente_pieces", "cloturee", "acceptee", "pret_a_retirer"];
function backend() {
  const B = { rows: [], rpcs: [], updates: [], seq: 0 };
  B.rpc = async (n, a) => {
    B.rpcs.push([n, a]);
    if (n == "commune_par_slug") return { data: [{ id: "cid1", slug: "fimela", nom: "Fimela" }] };
    if (n == "infos_commune") return { data: [{ nom: "Fimela" }] };
    if (n == "creer_demande") {
      const k = ++B.seq,
        numero =
          "FIM-000" +
          k +
          "-" +
          String(k)
            .repeat(8)
            .slice(0, 8)
            .toUpperCase()
            .replace(/[^A-Z0-9]/g, "A");
      B.rows.push({
        id: "dem-" + k,
        numero,
        num_suivi: "FIM-2026-00000" + k,
        commune: a.p_commune,
        type: a.p_type,
        nom: a.p_nom,
        message: a.p_message,
        objet: a.p_objet,
        contact: a.p_contact,
        statut: "nouvelle",
        service: null,
        reponse: null,
        created_at: "2026-11-28T08:00:00Z",
        updated_at: "2026-11-28T08:00:00Z"
      });
      return { data: numero };
    }
    if (n == "suivre_demande" || n == "suivre_demandes") {
      const nums = n == "suivre_demande" ? [a.p_numero] : a.p_numeros || [];
      return {
        data: B.rows
          .filter(r => r.commune == a.p_commune && nums.includes(r.numero))
          .map(r => ({
            numero: r.numero,
            type: r.type,
            statut: r.statut,
            service: r.service,
            reponse: REPONSE_VISIBLE.includes(r.statut) ? r.reponse : null,
            cree: r.created_at,
            historique: []
          }))
      };
    }
    if (n == "suivi_public") {
      const d = s =>
        String(s || "")
          .replace(/\D/g, "")
          .slice(-9);
      return {
        data: B.rows
          .filter(r => r.num_suivi == a.p_num && d(r.contact) == d(a.p_tel) && d(a.p_tel).length == 9)
          .map(r => ({ num_suivi: r.num_suivi, statut: r.statut, montant_du: null, lieu_retrait: null, date_maj: r.updated_at }))
      };
    }
    return { data: [] };
  };
  B.from = t => {
    const o = {
      _f: null,
      select() {
        return o;
      },
      order() {
        return o;
      },
      limit() {
        return o;
      },
      eq(k, v) {
        o._f = [k, v];
        return o;
      },
      update(v) {
        o._u = v;
        return o;
      },
      maybeSingle() {
        o._s = 1;
        return o;
      },
      then(res, rej) {
        let out;
        if (o._u && t == "demandes") {
          const r = B.rows.find(x => x[o._f[0]] == o._f[1]);
          if (r) {
            Object.assign(r, o._u);
            r.updated_at = "2026-11-28T09:00:00Z";
            B.updates.push([t, o._u, o._f]);
            out = { data: null, error: null };
          } else out = { data: null, error: { message: "introuvable" } };
        } else if (t == "citoyens")
          out = {
            data: o._s ? { prenom: "Awa", nom: "Diop", village: "Mbodiène" } : [{ prenom: "Awa", nom: "Diop", village: "Mbodiène" }],
            error: null
          };
        else out = { data: o._s ? null : [], error: null };
        return Promise.resolve(out).then(res, rej);
      }
    };
    return o;
  };
  return B;
}

// ---------- 1. Citoyen : dépôt (js/citoyen.js) ----------
async function citoyen(B) {
  const app = { innerHTML: "" },
    handlers = { click: [], input: [] },
    els = {},
    store = { mc_co: "fimela" },
    U = { id: "u1", phone: "221771234567", is_anonymous: false };
  const sb = {
    auth: {
      getSession: async () => ({ data: { session: { user: U } } }),
      signOut: async () => {},
      signInAnonymously: async () => ({}),
      signInWithOtp: async () => ({}),
      verifyOtp: async () => ({ data: { user: U } })
    },
    from: B.from,
    rpc: B.rpc
  };
  const ctx = {
    supabase: { createClient: () => sb },
    document: {
      querySelector: s => (s == "#app" ? app : els[s] || null),
      getElementById: () => null,
      addEventListener: (n, fn) => (handlers[n] = handlers[n] || []).push(fn),
      createElement: () => ({}),
      head: { appendChild() {} },
      documentElement: { style: { setProperty() {}, removeProperty() {} } },
      hidden: false
    },
    localStorage: { getItem: k => store[k] ?? null, setItem: (k, v) => (store[k] = String(v)), removeItem: k => delete store[k] },
    location: { search: "", pathname: "/", origin: "https://m.x", hostname: "x.workers.dev" },
    history: { replaceState() {} },
    navigator: { onLine: true },
    URL,
    Blob,
    URLSearchParams,
    setInterval() {},
    setTimeout() {},
    addEventListener() {},
    scrollTo() {},
    console,
    Promise,
    JSON,
    Math,
    Date,
    crypto: {},
    matchMedia: () => ({ matches: true })
  };
  ctx.window = ctx;
  vm.createContext(ctx);
  vm.runInContext(src("citoyen").replace(/const SMS_ON\s*=\s*true;/, "const SMS_ON=false;"), ctx);
  await new Promise(r => setTimeout(r, 60));
  const click = async d => {
    const t = { dataset: d, textContent: "" };
    for (const h of handlers.click) await h({ target: { closest: s => (s == "[data-a]" ? t : null) } });
  };
  return { app, els, click, H: () => app.innerHTML, S: () => vm.runInContext("S", ctx) };
}

// ---------- 2. Agent : traitement (js/core.js + js/actions.js, clic « dact ») ----------
async function agent(B, vals) {
  const chain = () =>
    new Proxy(function () {}, { get: (t, p) => (p === "then" ? res => res({ data: [], error: null }) : chain()), apply: () => chain() });
  const el = () =>
    new Proxy(
      {
        innerHTML: "",
        value: "",
        files: [],
        dataset: {},
        children: [],
        style: {},
        checked: false,
        classList: { add() {}, remove() {} },
        addEventListener() {},
        appendChild() {},
        remove() {},
        click() {}
      },
      { get: (t, p) => (p in t ? t[p] : () => el()) }
    );
  const H = { click: [] },
    s = {
      console,
      setTimeout: () => 0,
      setInterval: () => 0,
      clearTimeout() {},
      URL: { createObjectURL: () => "", revokeObjectURL() {} },
      Blob: function () {},
      crypto: { randomUUID: () => "u", getRandomValues: a => a },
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
      createImageBitmap: async () => ({}),
      caches: { keys: async () => [], delete: async () => 1 }
    };
  s.document = {
    querySelector: q => {
      const k = q.replace(/^#/, "");
      return k in vals ? { value: vals[k] } : el();
    },
    getElementById: () => el(),
    createElement: () => el(),
    addEventListener: (n, fn) => {
      (H[n] = H[n] || []).push(fn);
    },
    body: el(),
    hidden: false,
    documentElement: el()
  };
  s.supabase = { createClient: () => new Proxy({ from: B.from, rpc: B.rpc }, { get: (t, p) => (p in t ? t[p] : chain()) }) };
  s.window = s;
  s.self = s;
  s.addEventListener = () => {};
  s.removeEventListener = () => {};
  s.Promise = Promise;
  s.Date = Date;
  s.Math = Math;
  const c = vm.createContext(s);
  for (const n of [
    "core",
    "core-ui",
    "regles-municipales",
    "adjoints",
    "secretariat",
    "superadmin",
    "maire",
    "marches",
    "deliberations",
    "patrimoine",
    "services_territoire",
    "budget",
    "taxes",
    "fiscalite",
    "urbanisme",
    "actions"
  ])
    vm.runInContext(src(n), c, { filename: n });
  // Le rechargement des données et l'ouverture du détail sont hors sujet ici : l'UPDATE passe, lui, par le vrai gestionnaire de js/actions.js.
  vm.runInContext("load=async()=>{};openD=async()=>{};render=()=>{}", c);
  const click = async d => {
    const t = { dataset: d };
    for (const h of H.click) await h({ target: { closest: q => (q == "[data-a]" ? t : null) } });
  };
  return { c, click, S: () => vm.runInContext("S", c), set: code => vm.runInContext(code, c) };
}

(async () => {
  const B = backend();
  // --- 1. dépôt citoyen
  const ci = await citoyen(B);
  await ci.click({ a: "cat", c: "Sport, culture et associations" });
  ci.els["#fcons"] = { checked: true };
  ci.els["#ff"] = { files: [] };
  ci.els["#fo"] = { value: "Salle polyvalente" };
  ci.els["#fm"] = { value: "Je souhaite réserver la salle samedi." };
  await ci.click({ a: "send" });
  const cd = B.rpcs.find(x => x[0] == "creer_demande");
  ok(
    "dépôt : RPC creer_demande appelée pour la commune",
    !!cd && cd[1].p_commune == "fimela" && cd[1].p_message == "Je souhaite réserver la salle samedi."
  );
  ok("dépôt : une demande « nouvelle » créée en base", B.rows.length == 1 && B.rows[0].statut == "nouvelle" && B.rows[0].reponse == null);
  ok("dépôt : numéro renvoyé au citoyen", ci.S().ok === B.rows[0].numero);
  const dem = B.rows[0];

  // --- 2. traitement par l'agent (secrétariat de la commune)
  const vals = {};
  const ag = await agent(B, vals);
  ag.set(
    `S.role="secretariat";S.pr="secretariat";S.cid="cid1";S.uid="agent1";S.sa=false;S.dd="${dem.id}";S.db=Object.assign({},E0,{req:[{id:"${dem.id}",statut:"nouvelle"}]})`
  );
  await ag.click({ a: "dact", s: "en_cours" });
  ok(
    "agent : passage « en cours » écrit dans demandes",
    B.updates.length == 1 && B.updates[0][1].statut == "en_cours" && B.updates[0][2][1] == dem.id && dem.statut == "en_cours"
  );
  vals.drp = "";
  await ag.click({ a: "dact", s: "traitee" });
  ok(
    "agent : « traitée » refusée sans message au citoyen",
    dem.statut == "en_cours" && B.updates.length == 1 && /message au citoyen/.test(ag.S().err)
  );
  vals.drp = "Votre réservation est confirmée : retrait des clés au secrétariat.";
  await ag.click({ a: "dact", s: "traitee", r: "1" });
  ok("agent : « traitée » + réponse enregistrées", dem.statut == "traitee" && dem.reponse == vals.drp && B.updates.length == 2);

  // --- 3a. suivi citoyen dans l'application (suivre_demande)
  const ci2 = await citoyen(B);
  ci2.els["#tk"] = { value: dem.numero.toLowerCase() };
  await ci2.click({ a: "track" });
  ok(
    "suivi : le citoyen retrouve son dossier par son numéro",
    ci2.S().res && ci2.S().res.numero === dem.numero && ci2.S().res.statut == "traitee"
  );
  ok("suivi : la réponse de l'agent est affichée", /retrait des clés au secrétariat/.test(ci2.H()));
  ok(
    "suivi : numéro d'une autre commune introuvable",
    (await B.rpc("suivre_demande", { p_commune: "autre", p_numero: dem.numero })).data.length == 0
  );
  dem.statut = "en_cours";
  ok(
    "suivi : réponse masquée tant que le dossier n'est pas traité",
    (await B.rpc("suivre_demande", { p_commune: "fimela", p_numero: dem.numero })).data[0].reponse === null
  );
  dem.statut = "traitee";

  // --- 3b. suivi public suivi.html (jsdom) : numéro de suivi + téléphone
  if (!JSDOM) {
    console.log("SKIP: jsdom absent (suivi.html non vérifié)");
    if (f) {
      console.log(f + " échec(s)");
      process.exit(1);
    }
    process.exit(0);
  }
  const html = fs.readFileSync(path.join(R, "suivi.html"), "utf8"),
    sv = src("suivi");
  const suivi = async (num, tel) => {
    const w = new JSDOM(html, { runScripts: "outside-only", url: "https://x.sn/suivi.html" }).window;
    w.supabase = { createClient: () => ({ rpc: B.rpc }) };
    w.eval(sv);
    w.document.getElementById("sv-n").value = num;
    w.document.getElementById("sv-t2").value = tel;
    w.document.getElementById("sv-f").dispatchEvent(new w.Event("submit", { cancelable: true }));
    await new Promise(r => setTimeout(r, 20));
    return w.document.getElementById("sv-r").textContent;
  };
  let t = await suivi(dem.num_suivi, "77 123 45 67");
  ok("suivi.html : numéro de suivi + téléphone -> statut « Traitée »", /Traitée/.test(t) && !/Aucune demande/.test(t));
  t = await suivi(dem.num_suivi, "78 999 99 99");
  ok("suivi.html : mauvais téléphone -> aucun dossier", /Aucune demande trouvée/.test(t));
  t = await suivi("FIM-2026-009999", "77 123 45 67");
  ok("suivi.html : numéro inconnu -> aucun dossier", /Aucune demande trouvée/.test(t));
  if (f) {
    console.log(f + " échec(s)");
    process.exit(1);
  }
  console.log("PASS: parcours-demande-bout-en-bout");
})().catch(e => {
  console.log("FAIL exception", (e && e.stack) || e);
  process.exit(1);
});
