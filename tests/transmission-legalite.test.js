// Transmission des délibérations au représentant de l'État : migration (RLS, AR, audit), onglet Conseil > Transmission, alerte de délai. node tests/transmission-legalite.test.js
const fs = require("fs"),
  path = require("path"),
  vm = require("vm");
const R = path.join(__dirname, ".."),
  lire = p => fs.readFileSync(path.join(R, p), "utf8");
let f = 0;
const ok = (n, c) => {
  console.log(c ? "OK  " : "FAIL", n);
  if (!c) f++;
};
const sql = lire("supabase/migrations/20261212000100_transmissions_legalite.sql"),
  js = lire("js/transmission.js");

/* ---- migration ---- */
ok(
  "table : colonnes du contrat",
  [
    "commune_id uuid not null",
    "acte_type text not null",
    "acte_id uuid not null",
    "destinataire text not null",
    "date_transmission date",
    "ar_reference text",
    "ar_date date",
    "created_by uuid",
    "created_at timestamptz"
  ].every(c => sql.includes(c))
);
ok(
  "table : acte_type deliberation|arrete, 5 statuts",
  /acte_type in \('deliberation', 'arrete'\)/.test(sql) &&
    /statut in \('a_transmettre', 'transmis', 'ar_recu', 'executoire', 'refuse'\)/.test(sql)
);
ok(
  "exécutoire / ar_recu impossibles sans référence et date d'AR (contrainte)",
  /statut not in \('ar_recu', 'executoire'\) or \(ar_reference is not null and ar_date is not null\)/.test(sql)
);
ok(
  "garde : délibération rendue exécutoire seulement avec AR",
  /deliberations_executoire_garde/.test(sql) &&
    /t\.statut in \('ar_recu', 'executoire'\)/.test(sql) &&
    /exécutoire impossible sans accusé/.test(sql)
);
ok(
  "RLS activée, anon révoqué, pas de politique DELETE pour le personnel",
  /enable row level security/.test(sql) &&
    /revoke all on public\.transmissions_legalite from public, anon, authenticated/.test(sql) &&
    !/for delete to authenticated\s+using \(\(select private\.can/.test(sql) &&
    !/grant[^;]*delete/.test(sql)
);
ok(
  "RLS par commune_id (lecture, création, modification + restrictive)",
  (sql.match(/commune_id = \(select private\.my_commune\(\)\)/g) || []).length >= 6 && /isolation_commune[\s\S]*as restrictive/.test(sql)
);
ok(
  "rôles maire et secrétariat uniquement",
  (sql.match(/private\.can\('\{maire,secretariat\}'::text\[\]\)/g) || []).length >= 4 && !/cabinet|adjoint/.test(sql.replace(/--.*$/gm, ""))
);
ok(
  "garde-fous communs : anonymes, maintenance, super_admin sans écriture",
  ["bloque_anonymes_transmissions_legalite", "maintenance_serveur", "sa_no_insert", "sa_no_update", "sa_no_delete"].every(c =>
    sql.includes(c)
  )
);
ok(
  "audit existant (private.audit)",
  /create trigger audit_transmissions_legalite after insert or update or delete[\s\S]*private\.audit\(\)/.test(sql)
);
ok(
  "budget exclu : aucune référence au budget dans le code",
  !/budget/i.test(sql.replace(/--.*$/gm, "")) && !/budget/i.test(js.replace(/\/\*[\s\S]*?\*\//, ""))
);
ok(
  "délai : aucune valeur par défaut insérée ni codée en dur",
  !/insert into public\.parametres_systeme/i.test(sql) &&
    !/(delai|délai)\w*\s*[=:]\s*\d/.test(js) &&
    /transmission_legalite_delai_jours/.test(js)
);
ok(
  "migration idempotente (if not exists / drop if exists / or replace)",
  /create table if not exists/.test(sql) && !/create policy(?! )/.test(sql) && (sql.match(/drop policy if exists/g) || []).length >= 9
);
ok("aucune donnée personnelle journalisée (pas de RAISE NOTICE / console)", !/raise notice/i.test(sql) && !/console\./.test(js));

/* ---- enregistrement du lot ---- */
ok(
  "déclarée dans pendingFiles et PRODUCTION_VERSION_MAP",
  lire("tests/migration-history-integrity.test.js").includes("20261212000100_transmissions_legalite.sql") &&
    lire("supabase/PRODUCTION_VERSION_MAP.md").includes("20261212000100_transmissions_legalite.sql")
);
ok(
  "script chargé dans mairie.html après secretariat.js",
  lire("mairie.html").indexOf("/js/transmission.js") > lire("mairie.html").indexOf("/js/secretariat.js")
);
ok("RP.transmission = maire, secrétariat (core.js)", /transmission: \["maire", "secretariat"\]/.test(lire("js/core.js")));

/* ---- interface (vm, DOM et Supabase simulés) ---- */
function monde() {
  const handlers = [],
    calls = [],
    vals = {},
    chain = r => {
      const c = new Proxy(function () {}, {
        get: (t, p) => (p === "then" ? res => res(r) : (...a) => (["insert", "update"].includes(p) && calls.push([p, a[0]]), c)),
        apply: () => c
      });
      return c;
    };
  const s = {
    console,
    setTimeout: () => 0,
    setInterval: () => 0,
    clearTimeout() {},
    URL: { createObjectURL: () => "" },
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
    print() {}
  };
  const el = () =>
    new Proxy(
      {
        innerHTML: "",
        value: "",
        dataset: {},
        style: {},
        classList: { add() {}, remove() {} },
        addEventListener() {},
        appendChild() {},
        remove() {}
      },
      { get: (t, p) => (p in t ? t[p] : () => el()) }
    );
  s.document = {
    querySelector: q => (q in vals ? { value: vals[q] } : el()),
    getElementById: () => el(),
    createElement: () => el(),
    addEventListener: (e, h) => e == "click" && handlers.push(h),
    body: el(),
    hidden: false,
    documentElement: el()
  };
  s.supabase = {
    createClient: () => ({
      from: () => chain({ data: [], error: null }),
      rpc: () => chain({ data: null, error: null }),
      auth: { onAuthStateChange() {} },
      channel: () => chain({})
    })
  };
  s.window = s;
  s.self = s;
  s.addEventListener = () => {};
  s.removeEventListener = () => {};
  s.Promise = Promise;
  s.Date = Date;
  s.Math = Math;
  const c = vm.createContext(s);
  [
    "core",
    "core-ui",
    "regles-municipales",
    "adjoints",
    "secretariat",
    "superadmin",
    "maire",
    "marches",
    "deliberations",
    "transmission",
    "patrimoine",
    "services_territoire",
    "budget",
    "taxes",
    "fiscalite",
    "urbanisme",
    "actions"
  ].forEach(n => vm.runInContext(lire("js/" + n + ".js"), c, { filename: n }));
  return { c, handlers, calls, vals };
}
const ev = (c, x) => vm.runInContext(x, c);
const base = (role, extra = "") =>
  `S.role="cab";S.cid="c1";S.uid="u1";S.co="Fimela";S.pr="${role}";S.sa=false;S.pm={};S.pu={};S.mod={};S.err="";S.db=Object.assign({},E0);` +
  `S.db.del=[{id:"d1",numero:"2026-01",objet:"Marché",statut:"adoptee",jour:"2020-01-01"},{id:"d2",numero:"2026-02",objet:"Taxe",statut:"projet",jour:"2020-01-01"}];` +
  `S.db.trl=[];S.db.trd=null;S.tab.cns="tr";${extra}`;

(async () => {
  let w = monde();
  for (const role of ["maire", "secretariat"]) {
    ev(w.c, base(role));
    ok(
      role + " : onglet « Transmission » visible dans Conseil",
      ev(w.c, "sconseil().includes('data-v=\"tr\"')") && ev(w.c, 'sconseil().includes("Délibérations à transmettre")')
    );
  }
  for (const role of ["finances", "cabinet", "adjoint", "agent", "conseiller"]) {
    ev(w.c, base(role));
    ok(
      role + " : pas d'onglet Transmission",
      !ev(w.c, "sconseil().includes('data-v=\"tr\"')") && !ev(w.c, 'sconseil().includes("Délibérations à transmettre")')
    );
  }
  ev(w.c, base("maire") + "S.sa=true;");
  ok("super_admin : aucun formulaire de saisie", !ev(w.c, "V.transmission_body()").includes('data-m="tlsave"'));

  ev(w.c, base("maire"));
  const h0 = ev(w.c, "V.transmission_body()");
  ok(
    "délai non paramétré : bandeau juridique, aucune alerte de retard",
    /Délai d’alerte non paramétré/.test(h0) && !/non transmise\(s\) au-delà/.test(h0)
  );
  ok("seules les délibérations adoptées sont proposées", h0.includes("2026-01") && !h0.includes("2026-02"));
  ev(w.c, base("maire", "S.db.trd=30;"));
  ok(
    "alerte si non transmise après le délai paramétré",
    /1 délibération\(s\) non transmise\(s\) au-delà de 30 jour/.test(ev(w.c, "V.transmission_body()"))
  );
  ev(w.c, base("maire", "S.db.trd=36500;"));
  ok("pas d'alerte dans le délai", !/non transmise\(s\) au-delà/.test(ev(w.c, "V.transmission_body()")));
  ev(
    w.c,
    base(
      "maire",
      `S.db.trd=30;S.db.trl=[{id:"t1",acte_type:"deliberation",acte_id:"d1",destinataire:"Préfecture",date_transmission:"2020-01-05",statut:"transmis",created_at:"2020-01-05T00:00:00Z"}];`
    )
  );
  const h1 = ev(w.c, "V.transmission_body()");
  ok(
    "transmise : plus d'alerte, saisie de l'AR proposée, pas d'exécutoire",
    !/non transmise\(s\) au-delà/.test(h1) && h1.includes('data-m="tlar"') && !h1.includes('data-m="tlex"')
  );
  ev(
    w.c,
    base(
      "maire",
      `S.db.trl=[{id:"t1",acte_type:"deliberation",acte_id:"d1",destinataire:"Préfecture",date_transmission:"2020-01-05",ar_reference:"AR-1",ar_date:"2020-01-06",statut:"ar_recu",created_at:"2020-01-05T00:00:00Z"}];`
    )
  );
  const h2 = ev(w.c, "V.transmission_body()");
  ok("AR reçu : « Marquer exécutoire » proposé", h2.includes('data-m="tlex"') && h2.includes("AR-1"));
  ev(
    w.c,
    base(
      "maire",
      `S.db.trl=[{id:"t1",acte_type:"deliberation",acte_id:"d1",destinataire:"X",date_transmission:"2020-01-05",ar_reference:"A",ar_date:"2020-01-06",statut:"executoire",created_at:"2020-01-05T00:00:00Z"}];`
    )
  );
  const h3 = ev(w.c, "V.transmission_body()");
  ok("exécutoire : plus d'action, présent dans l'historique", !/data-m="tl(ar|ex|ref)"/.test(h3) && h3.includes("Exécutoire"));

  /* clics : validations côté client (la base reste l'autorité) */
  const clic = async (m, id, vals) => {
    w.calls.length = 0;
    Object.keys(w.vals).forEach(k => delete w.vals[k]);
    Object.assign(w.vals, vals || {});
    for (const h of w.handlers) await h({ target: { closest: s => (s.includes("tl") ? { dataset: { m, id } } : null) } });
    return ev(w.c, "S.err");
  };
  ev(
    w.c,
    base(
      "maire",
      `S.db.trl=[{id:"t1",acte_type:"deliberation",acte_id:"d1",destinataire:"X",date_transmission:"2020-01-05",statut:"transmis",created_at:"2020-01-05T00:00:00Z"}];`
    )
  );
  let err = await clic("tlex", "t1");
  ok("exécutoire refusé sans AR (aucun appel base)", /sans AR/.test(err) && w.calls.length == 0);
  err = await clic("tlar", "t1", { "#tl_ar_t1": "", "#tl_ad_t1": "2020-01-06" });
  ok("AR sans référence refusé", /obligatoires/.test(err) && w.calls.length == 0);
  err = await clic("tlar", "t1", { "#tl_ar_t1": "AR-9", "#tl_ad_t1": "2019-12-31" });
  ok("AR antérieur à la transmission refusé", /précède/.test(err) && w.calls.length == 0);
  err = await clic("tlar", "t1", { "#tl_ar_t1": "AR-9", "#tl_ad_t1": "2020-01-06" });
  ok(
    "AR valide : update statut ar_recu",
    w.calls.length == 1 && w.calls[0][0] == "update" && w.calls[0][1].statut == "ar_recu" && w.calls[0][1].ar_reference == "AR-9"
  );
  err = await clic("tlsave", "", { "#tl_ac": "d1", "#tl_de": "Préfecture", "#tl_dt": "" });
  ok(
    "saisie sans date : statut a_transmettre, type deliberation",
    w.calls.length == 1 && w.calls[0][1].statut == "a_transmettre" && w.calls[0][1].acte_type == "deliberation"
  );
  err = await clic("tlsave", "", { "#tl_ac": "d1", "#tl_de": "", "#tl_dt": "" });
  ok("destinataire obligatoire", /obligatoires/.test(err) && w.calls.length == 0);
  ev(w.c, base("finances"));
  await clic("tlsave", "", { "#tl_ac": "d1", "#tl_de": "X", "#tl_dt": "" });
  ok("autre rôle : aucun appel", w.calls.length == 0);

  console.log(f ? "ECHEC : " + f : "OK : transmission-legalite");
  process.exit(f ? 1 : 0);
})();
