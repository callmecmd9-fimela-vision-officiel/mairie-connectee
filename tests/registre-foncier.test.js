// Registre foncier communal : migration (FK, trigger, RLS) + interface (onglet, droits, délibération obligatoire). node tests/registre-foncier.test.js
const vm = require("vm"),
  fs = require("fs"),
  path = require("path");
const R = path.join(__dirname, "..");
let failures = 0;
const ok = (name, pass) => {
  console.log(pass ? "OK  " : "FAIL", name);
  if (!pass) failures++;
};

/* ---------- 1. Migration : lecture statique du SQL (commentaires retirés) ---------- */
const MIG = "20261211000400_registre_foncier.sql";
const sql = fs
  .readFileSync(path.join(R, "supabase", "migrations", MIG), "utf8")
  .replace(/\/\*[\s\S]*?\*\//g, "")
  .replace(/--.*$/gm, "");
const re = x => x.test(sql);
const bloc = nom => (sql.match(new RegExp("create table if not exists public\\." + nom + "\\(([\\s\\S]*?)\\n\\);", "i")) || [])[1] || "";
const aff = bloc("affectations_foncieres"),
  par = bloc("parcelles");

ok("SQL tables parcelles et affectations_foncieres créées", par.length > 0 && aff.length > 0);
ok(
  "SQL colonnes demandées (parcelles)",
  ["reference", "geo", "superficie", "statut_domanial", "commune_id"].every(c => new RegExp("\\b" + c + "\\b").test(par))
);
ok(
  "SQL colonnes demandées (affectations)",
  ["parcelle_id", "beneficiaire", "date_deliberation", "delib_id", "statut", "commune_id"].every(c =>
    new RegExp("\\b" + c + "\\b").test(aff)
  )
);
ok("SQL affectation : delib_id NOT NULL", /\bdelib_id uuid not null\b/i.test(aff));
ok(
  "SQL affectation : FK composite vers deliberations(id, commune_id)",
  /foreign key \(delib_id, commune_id\) references public\.deliberations\(id, commune_id\)/i.test(aff)
);
ok(
  "SQL parcelles : FK composite vers patrimoine_biens(id, commune_id) (pas de doublon)",
  /foreign key \(bien_id, commune_id\) references public\.patrimoine_biens\(id, commune_id\)/i.test(par)
);
ok(
  "SQL aucune table patrimoine / deliberations recréée",
  !/create table (if not exists )?public\.(patrimoine_biens|deliberations)\s*\(/i.test(sql)
);
ok(
  "SQL trigger : délibération adoptée exigée + date recopiée",
  re(/d\.statut is distinct from 'adoptee'/) && re(/new\.date_deliberation := d\.jour/) && re(/trg_affectations_foncieres_garde/)
);
ok("SQL trigger : refus sans délibération", re(/Une affectation foncière exige une délibération liée/));
ok(
  "SQL trigger : champs immuables en UPDATE",
  re(/new\.delib_id is distinct from old\.delib_id/) && re(/new\.parcelle_id is distinct from old\.parcelle_id/)
);
ok(
  "SQL une seule affectation active par parcelle",
  re(/create unique index if not exists affectations_foncieres_une_active_uq[\s\S]*where statut = 'active'/)
);
ok(
  "SQL RLS activée sur les deux tables",
  re(/alter table public\.parcelles enable row level security/) &&
    re(/alter table public\.affectations_foncieres enable row level security/)
);
ok("SQL anon sans accès", re(/revoke all on public\.parcelles, public\.affectations_foncieres from anon/));
ok("SQL affectations : DELETE retiré à authenticated", re(/revoke delete on public\.affectations_foncieres from authenticated/));
ok(
  "SQL isolation par commune_id (restrictive) + anonymes + maintenance + super_admin",
  ["isolation_commune", "bloque_anonymes_%s", "maintenance_serveur", "sa_no_insert", "sa_no_update", "sa_no_delete"].every(n =>
    sql.includes(n)
  )
);
ok(
  "SQL isolation : commune_id = private.my_commune()",
  /isolation_commune on public\.%I as restrictive for all to authenticated using \(commune_id = \(select private\.my_commune\(\)\)\)/.test(
    sql
  )
);
const pol = n => (sql.match(new RegExp("_" + n + "', t\\)[\\s\\S]*?\\|\\| '_" + n + "'", "i")) || [""])[0];
const lect = (sql.match(/for select to authenticated using \(\(select private\.my_role\(\)\) in \(([^)]*)\)/) || [])[1] || "",
  crea = (sql.match(/for insert to authenticated with check \(\(select private\.my_role\(\)\) in \(([^)]*)\)/) || [])[1] || "",
  modi = (sql.match(/for update to authenticated using \(\(select private\.my_role\(\)\) in \(([^)]*)\)/) || [])[1] || "";
ok("SQL lecture : maire, adjoint, agent", /maire/.test(lect) && /adjoint/.test(lect) && /agent/.test(lect));
ok(
  "SQL écriture (insert) : maire, adjoint seulement",
  /maire/.test(crea) && /adjoint/.test(crea) && !/agent|secretariat|technique|finances/.test(crea)
);
ok(
  "SQL écriture (update) : maire, adjoint seulement",
  /maire/.test(modi) && /adjoint/.test(modi) && !/agent|secretariat|technique|finances/.test(modi)
);
ok("SQL périmètre : ni permis_construire ni demandes", !/permis_construire|public\.demandes|demandes_/i.test(sql));
ok(
  "SQL audit sur les deux tables",
  re(/create trigger audit_%s after insert or update or delete on public\.%I for each row execute function private\.audit\(\)/)
);
void pol;

/* ---------- 2. Interface : rendu et actions avec un Supabase simulé ---------- */
const MODULES = [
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
  "foncier",
  "services_territoire",
  "budget",
  "taxes",
  "fiscalite",
  "urbanisme",
  "actions"
];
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

function boot(role) {
  const calls = [],
    listeners = [],
    fields = {};
  const client = {
    from(t) {
      const q = { t, ops: [] };
      calls.push(q);
      const p = new Proxy(function () {}, {
        get: (_, k) =>
          k === "then"
            ? res => res({ data: q.ops.some(o => o === "update" || o === "delete") ? [{ id: "x" }] : [], error: null })
            : (...a) => {
                q.ops.push(k);
                q.args = (q.args || []).concat([a]);
                return p;
              },
        apply: () => p
      });
      return p;
    },
    rpc: async () => ({ data: null, error: null }),
    auth: new Proxy({}, { get: () => async () => ({ data: {}, error: null }) })
  };
  const s = {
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
  let capture = false;
  s.document = {
    querySelector: sel => {
      const e = el();
      e.value = fields[String(sel).replace("#", "")] || "";
      return e;
    },
    getElementById: () => el(),
    createElement: () => el(),
    addEventListener: (n, f) => {
      if (capture && n == "click") listeners.push(f);
    },
    body: el(),
    hidden: false,
    documentElement: el()
  };
  s.supabase = { createClient: () => client };
  s.window = s;
  s.self = s;
  s.addEventListener = () => {};
  s.removeEventListener = () => {};
  s.Promise = Promise;
  s.Date = Date;
  s.Math = Math;
  const c = vm.createContext(s);
  for (const f of MODULES) {
    capture = f == "foncier";
    vm.runInContext(fs.readFileSync(path.join(R, "js", f + ".js"), "utf8"), c, { filename: f });
  }
  capture = false;
  vm.runInContext(
    `S.role="cab";S.cid="c1";S.uid="u1";S.co="Fimela";S.pr="${role}";S.sa=false;S.email="a@b.c";S.pm={};S.pu={};S.mod={};
    S.db.proj=[{id:1,titre:"Marché",statut:"en_cours",avancement:10,budget:5,categorie:"Santé",lat:1,lng:1,date_fin:"2020-01-01"}];
    S.db.del=[{id:"d1",numero:"2026-01",objet:"Affectation des terres de la zone de terroirs",jour:"2026-03-01",statut:"adoptee"},{id:"d2",numero:"2026-02",objet:"Projet en cours de vote",jour:"2026-04-01",statut:"projet"}];
    S.db.patrimoine_biens=[{id:"b1",categorie:"terrain",nom:"Terrain du marché",statut:"actif"},{id:"b2",categorie:"vehicule",nom:"Camion",statut:"actif"}];
    S.db.parcelles=[{id:"p1",reference:"TF-1234",statut_domanial:"domaine_national",superficie:5000,bien_id:"b1",geo:{type:"Point",coordinates:[-16.5,14.3]}}];
    S.db.affectations_foncieres=[{id:"a1",parcelle_id:"p1",beneficiaire:"Coopérative des femmes",date_deliberation:"2026-03-01",delib_id:"d1",statut:"active"}];`,
    c
  );
  const vue = onglet =>
    vm.runInContext(`S.view="s_dev";S.tab.developpement="territoire";${onglet ? `S.tab.terr_t="${onglet}";` : ""}V.s_dev()`, c);
  const clic = async (m, data) => {
    const btn = { dataset: Object.assign({ m }, data || {}) };
    for (const f of listeners) await f({ target: { closest: () => btn } });
  };
  const etat = x => vm.runInContext(x, c);
  return { calls, fields, vue, clic, etat };
}

(async () => {
  /* Agent : lecture seule, onglet Registre foncier, aucun bouton d'écriture, pas de carte des projets */
  let b = boot("agent");
  let h = b.vue();
  ok(
    "agent : l'onglet Territoire et foncier est accessible",
    b.etat('can("territoire")') === true && b.etat('espAll().some(x=>x.v=="s_dev")') === true
  );
  ok("agent : voit le registre foncier", h.includes("TF-1234") && h.includes("Coopérative des femmes"));
  ok("agent : aucun bouton d'écriture", !/data-m="fc(newp|editp|delp|newa|enda|savep|savea)"/.test(h));
  ok("agent : mention consultation seule", h.includes("Consultation seule"));
  ok(
    "agent : pas d'accès à la carte des projets (onglet non proposé)",
    !h.includes('data-v="carte"') && !h.includes("Carte de la commune")
  );
  await b.clic("fcsavep");
  await b.clic("fcsavea", { id: "p1" });
  ok(
    "agent : toute écriture directe est ignorée côté interface",
    b.calls.every(q => !q.ops.some(o => ["insert", "update", "delete"].includes(o)))
  );

  /* Maire : onglets, boutons, délibération obligatoire */
  b = boot("maire");
  h = b.vue("foncier");
  ok("maire : onglets Carte et projets / Registre foncier", h.includes('data-v="carte"') && h.includes('data-v="foncier"'));
  ok("maire : boutons d'écriture présents", /data-m="fcnewp"/.test(h) && /data-m="fcnewa"/.test(h) && /data-m="fceditp"/.test(h));
  ok("maire : l'onglet carte reste disponible et inchangé", b.vue("carte").includes("Carte de la commune"));
  ok("maire : parcelle liée au bien communal existant (pas de doublon)", h.includes("Terrain du marché"));
  await b.clic("fcnewa", { id: "p1" });
  h = b.vue("foncier");
  ok("maire : formulaire d'affectation ne propose que les délibérations adoptées", h.includes("N° 2026-01") && !h.includes("N° 2026-02"));
  b.fields.fc_ben = "Association des jeunes";
  await b.clic("fcsavea");
  ok(
    "maire : affectation sans délibération refusée, aucune requête envoyée",
    /exige une délibération liée/.test(b.etat("S.err")) && !b.calls.some(q => q.t == "affectations_foncieres" && q.ops.includes("insert"))
  );
  b.fields.fc_del = "d2";
  await b.clic("fcsavea");
  ok(
    "maire : délibération non adoptée refusée côté interface",
    /doit être adoptée/.test(b.etat("S.err")) && !b.calls.some(q => q.ops.includes("insert"))
  );
  b.fields.fc_del = "d1";
  await b.clic("fcsavea");
  const ins = b.calls.find(q => q.t == "affectations_foncieres" && q.ops.includes("insert"));
  ok(
    "maire : affectation avec délibération adoptée envoyée (delib_id, date reprise)",
    !!ins && ins.args.some(a => a[0] && a[0].delib_id == "d1" && a[0].date_deliberation == "2026-03-01" && a[0].commune_id == "c1")
  );
  ok("maire : aucune donnée personnelle dans le message affiché", !/Association des jeunes/.test(String(b.etat("S.err"))));
  b.fields.fc_ref = "TF-9";
  b.fields.fc_dom = "domaine_national";
  b.fields.fc_la = "14.3";
  await b.clic("fcnewp");
  await b.clic("fcsavep");
  ok("maire : latitude sans longitude refusée", /latitude ET la longitude/.test(b.etat("S.err")));

  /* Adjoint : écriture autorisée ; autres rôles : pas de registre */
  b = boot("adjoint");
  ok("adjoint : boutons d'écriture présents", /data-m="fcnewp"/.test(b.vue("foncier")));
  b = boot("technique");
  h = b.vue();
  ok("technique : pas d'onglet Registre foncier", !h.includes("TF-1234") && !h.includes('data-v="foncier"'));
  b = boot("secretariat");
  ok("secrétariat : pas d'accès au registre", b.etat('can("foncier")') === false);

  console.log(failures ? "ECHECS: " + failures : "TOUS OK");
  process.exit(failures ? 1 : 0);
})();
