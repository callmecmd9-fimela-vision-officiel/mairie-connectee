// Wolof citoyen : aucune clé brute à l'écran, repli français si texte vide/absent, sélecteur persistant. node tests/i18n-wolof-citoyen.test.js
// Partie DOM : jsdom (SKIP si absent, comme les autres tests jsdom). Les textes wolof restent « a_verifier » en livraison : ils sont forcés « valide » ici seulement pour le test.
const vm = require("vm"),
  fs = require("fs"),
  path = require("path");
let f = 0;
const ok = (n, c) => {
  console.log(c ? "OK  " : "FAIL", n);
  if (!c) f++;
};
let JSDOM = null;
try {
  JSDOM = require("jsdom").JSDOM;
} catch (e) {}
const rd = p => fs.readFileSync(path.join(__dirname, "..", p), "utf8");
const RAW = /\b(?:u|v|x|h|st|sl|sx|sv|rvs|rvx|pcl|pjl)_[a-z0-9_]{2,}\b/;
async function boot(store, valide) {
  const app = { innerHTML: "" },
    handlers = { click: [], input: [] };
  const dm = [{ id: "d1", type: "État civil", titre: "Acte de naissance (copie littérale)", delai: "3 jours" }];
  const rows = {
    commune_par_slug: [{ id: "cid1", slug: "fimela", nom: "Fimela" }],
    infos_commune: [{ nom: "Fimela" }],
    actualites: [],
    demarches_commune: dm,
    identite_commune: [{}],
    portail_commune: [{}],
    suivre_demandes: []
  };
  const sb = {
    auth: { getSession: async () => ({ data: { session: null } }), signOut: async () => {} },
    rpc: async n => ({ data: rows[n] || [] })
  };
  const ctx = {
    supabase: { createClient: () => sb },
    document: {
      querySelector: s => (s == "#app" ? app : s == "#tl" ? { innerHTML: "" } : null),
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
    setTimeout,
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
  vm.runInContext(rd("js/i18n.js"), ctx);
  if (valide) ctx.MC_LANGS.wo.statut = "valide";
  vm.runInContext(rd("js/citoyen.js"), ctx);
  await new Promise(r => setTimeout(r, 60));
  const click = async d => {
    const t = { dataset: d, textContent: "" };
    for (const h of handlers.click) await h({ target: { closest: s => (s == "[data-a]" ? t : null) } });
  };
  return { ctx, click, H: () => app.innerHTML, ev: c => vm.runInContext(c, ctx), store };
}
const texte = h => h.replace(/<script[\s\S]*?<\/script>/g, "").replace(/<[^>]+>/g, " ");
(async () => {
  // 1. Audit : toutes les clés du français ont un texte wolof non vide (aucune absente)
  const e = await boot({ mc_co: "fimela" }, false);
  ok("audit : 0 clé absente ou vide en wolof", e.ev("Object.keys(TX.fr).filter(k=>!(TX.wo[k]&&String(TX.wo[k]).trim())).length") === 0);
  ok("livré : wolof « a_verifier » → sélecteur non publié", e.ev("langsOk().length") === 0 && !/class="lgs"/.test(e.H()));
  // 2. Wolof actif : aucune clé brute sur les écrans citoyen
  const w = await boot({ mc_co: "fimela" }, true);
  ok("wolof validé (test) : sélecteur dans l’en-tête", /class="lgs"/.test(w.H()) && /data-a="lang" data-l="wo"/.test(w.H()));
  await w.click({ a: "lang", l: "wo" });
  ok("choix mémorisé (mc_lang) + S.lang", w.store.mc_lang === "wo" && w.ev("S.lang") === "wo" && /Yónnee laaj/.test(w.H()));
  const ecrans = [
    ["accueil", () => w.click({ a: "back" })],
    ["service", () => w.click({ a: "cat", c: "État civil et documents" })],
    ["démarche", () => w.click({ a: "dm", d: "d1" })],
    ["retour", () => w.click({ a: "back" })]
  ];
  for (const [n, go] of ecrans) {
    try {
      await go();
    } catch (x) {}
    const h = w.H();
    ok("écran « " + n + " » : 0 clé brute, pas de « undefined »", !RAW.test(texte(h)) && !/undefined/.test(h));
    ok("écran « " + n + " » : sélecteur toujours présent", /data-a="lang" data-l="fr"/.test(h) && /data-a="lang" data-l="wo"/.test(h));
  }
  // 3. Repli français : texte vide ou clé absente → français, jamais vide ni clé brute
  w.ev('TX.wo.h_req="";TX.wo.x_reessayer="  ".trim();delete TX.wo.h_trk');
  ok("texte wolof vide → français", w.ev('tr("h_req")') === "Faire une demande" && w.ev('tr("x_reessayer")') === "Réessayer");
  ok("clé wolof absente → français", w.ev('tr("h_trk")') === w.ev("TX.fr.h_trk"));
  ok("clé inconnue → chaîne vide (jamais undefined ni clé brute)", w.ev('tr("zz_inconnue")') === "");
  await w.click({ a: "back" });
  w.ev('S.lang="wo";render()');
  const h2 = w.H();
  ok(
    "écran rendu avec trous : français affiché, 0 clé brute",
    /Faire une demande/.test(h2) && !RAW.test(texte(h2)) && !/undefined/.test(h2)
  );
  ok(
    "repli sur toutes les clés : aucun texte vide",
    w.ev('Object.keys(TX.fr).every(k=>{TX.wo[k]="";return tr(k)===TX.fr[k]&&tr(k)!==""})')
  );
  // 4. Persistance : rechargement avec mc_lang=wo
  const r = await boot({ mc_co: "fimela", mc_lang: "wo" }, true);
  ok("rechargement : langue wolof restaurée", r.ev("S.lang") === "wo" && /Yónnee laaj/.test(r.H()));
  const r2 = await boot({ mc_co: "fimela", mc_lang: "wo" }, false);
  ok("wolof non validé : choix mémorisé ignoré (français)", r2.ev("S.lang") === "fr");
  // 5. Partie jsdom : DOM réel
  if (!JSDOM) console.log("SKIP: jsdom absent (partie DOM)");
  else {
    const d = new JSDOM("<body>" + r.H() + "</body>").window.document;
    ok(
      "jsdom : boutons de langue (fr + wo) dans l’en-tête, wo marqué actif",
      d.querySelectorAll("header .lgs button").length === 2 &&
        d.querySelector('header .lgs button[data-l="wo"]').getAttribute("aria-pressed") === "true"
    );
    ok("jsdom : 0 clé brute dans le texte visible", !RAW.test(d.body.textContent));
    ok(
      "jsdom : aucun bouton sans texte ni aria-label",
      [...d.querySelectorAll("button")].every(b => b.textContent.trim() || b.getAttribute("aria-label"))
    );
  }
  // 6. Garde-fous : mairie et circuit non touchés
  ok(
    "mairie non touchée (core/secretariat hors i18n)",
    !/MC_LANGS|langSel|mc_lang/.test(rd("js/core.js")) && !/MC_LANGS|langSel|mc_lang/.test(rd("js/secretariat.js"))
  );
  console.log(f ? "ÉCHECS " + f : "TOUS OK");
  process.exit(f ? 1 : 0);
})();
