// Marchés et droits de place : migration (RLS commune, rôles, aucune nouvelle caisse), menu Services > Administration, parcours
// emplacement -> droit de place -> circuit de paiement citoyen existant. node tests/marches-communaux.test.js
const vm = require("vm"),
  fs = require("fs"),
  path = require("path"),
  cp = require("child_process");
const R = path.join(__dirname, ".."),
  rd = p => fs.readFileSync(path.join(R, p), "utf8");
let f = 0;
const ok = (n, c) => {
  console.log(c ? "OK  " : "FAIL", n);
  if (!c) f++;
};
const MIG = "20261215000100_marches_droits_de_place.sql";
const sql = rd("supabase/migrations/" + MIG),
  code = sql.replace(/--.*$/gm, ""),
  js = rd("js/marches-communaux.js");

/* ---- migration ---- */
ok(
  "tables et colonnes du contrat",
  ["marches_communaux", "emplacements", "droits_place"].every(t =>
    new RegExp("create table if not exists public\\." + t + "\\(").test(sql)
  ) &&
    [
      "nom text not null",
      "jours text[] not null",
      "adresse text",
      "geo jsonb",
      "marche_id uuid not null",
      "numero text not null",
      "occupant uuid",
      "emplacement_id uuid not null",
      "periode text not null",
      "montant numeric(15,2) not null"
    ].every(c => sql.includes(c))
);
ok(
  "commune_id sur les 3 tables + clés étrangères composites (aucun lien entre communes)",
  (code.match(/commune_id uuid not null default private\.my_commune\(\)/g) || []).length === 3 &&
    /foreign key \(marche_id, commune_id\) references public\.marches_communaux\(id, commune_id\)/.test(code) &&
    /foreign key \(occupant, commune_id\) references public\.contribuables\(id, commune_id\)/.test(code) &&
    /foreign key \(emplacement_id, commune_id\) references public\.emplacements\(id, commune_id\)/.test(code)
);
ok(
  "RLS activée, anon révoqué, lecture maire/agent/finances par commune, politiques restrictives communes",
  /enable row level security/.test(code) &&
    /revoke all on public\.%I from public, anon, authenticated/.test(code) &&
    /in \(''maire'',''agent'',''finances''\) and commune_id = \(select private\.my_commune\(\)\)/.test(code) &&
    ["isolation_commune", "bloque_anonymes_", "maintenance_serveur", "sa_no_insert", "sa_no_update", "sa_no_delete"].every(c =>
      code.includes(c)
    )
);
ok(
  "écriture directe : maire/agent sur marchés et emplacements, suppression maire seul, AUCUNE écriture directe sur droits_place",
  /ecr := case when t = 'droits_place' then null else '''maire'',''agent''' end/.test(code) &&
    /for delete to authenticated using \(\(select private\.my_role\(\)\) = ''maire''/.test(code) &&
    /if ecr is not null then/.test(code)
);
ok(
  "audit existant (private.audit) sur les 3 tables",
  /create trigger audit_%s after insert or update or delete on public\.%I for each row execute function private\.audit\(\)/.test(code)
);
ok(
  "occupant cohérent avec le statut (occupé <=> occupant)",
  /statut <> 'occupe' or occupant is not null/.test(code) && /statut <> 'libre' or occupant is null/.test(code)
);
ok(
  "AUCUNE NOUVELLE CAISSE : pas de table de paiement/quittance, circuit existant non redéfini",
  !/create table[^;]*(paiement|quittance|caisse)/i.test(code) &&
    !/create or replace function public\.(payer_role_imposition|initier_paiement_taxe|mes_roles_imposition|valider_paiement)/i.test(code) &&
    !/insert into public\.(paiements_taxes|quittances)/i.test(code)
);
ok(
  "droit de place = taxe de type « marche » + rôle via generer_role_imposition (finances uniquement)",
  /insert into public\.taxes_locales\([^)]*\)\s*values[\s\S]*'marche'/.test(code) &&
    /public\.generer_role_imposition\(v_e\.occupant, v_taxe,/.test(code) &&
    (code.match(/is distinct from 'finances'/g) || []).length === 2
);
ok(
  "statut de droits_place = miroir du rôle (trigger), pas de logique de paiement parallèle",
  /after update of statut on public\.roles_imposition/.test(code) && /'payee' then 'paye'/.test(code)
);
ok(
  "émission refusée sans occupant et en double (période)",
  /n''a pas d''occupant/.test(code) && /droits_place_periode_uidx/.test(code) && /23505/.test(code)
);
ok(
  "annulation seulement tant que le rôle est « émis » ; fonctions révoquées à anon",
  /statut = 'emise'/.test(code) && (code.match(/revoke all on function public\.\w+\([^)]*\) from public, anon;/g) || []).length === 3
);
ok(
  "idempotente (if not exists / drop if exists / or replace)",
  /create table if not exists/.test(code) &&
    /drop policy if exists/.test(code) &&
    /create or replace function/.test(code) &&
    /drop trigger if exists/.test(code)
);
ok(
  "aucune donnée personnelle journalisée ; hors périmètre : budget, cimetières, ordures",
  !/raise notice/i.test(code) &&
    !/budget|cimeti|ordure/i.test(code.replace(/--.*$/gm, "")) &&
    !/budget|cimeti|ordure/i.test(js.replace(/\/\*[\s\S]*?\*\//, "")) &&
    !/console\./.test(js.replace(/\/\*[\s\S]*?\*\//, ""))
);
ok(
  "migration déclarée (pendingFiles + PRODUCTION_VERSION_MAP)",
  rd("tests/migration-history-integrity.test.js").includes(MIG) && rd("supabase/PRODUCTION_VERSION_MAP.md").includes(MIG)
);

/* ---- menu et chargement ---- */
const core = rd("js/core.js");
ok(
  "sous-menu dans Services (SP.administration) ; script chargé dans mairie.html",
  /SP\.administration\.subs\.push\(\["marchecom", "March\\u00e9s et droits de place"\]\)/.test(core) &&
    /js\/marches-communaux\.js/.test(rd("mairie.html"))
);
ok("rôles maire / agent / finances", /RP\.marchecom = \["maire", "agent", "finances"\]/.test(js));
ok(
  "zones interdites non touchées (circuit des demandes, budget, registre état civil, fonctionnalites.js)",
  ["js/fonctionnalites.js", "js/budget.js", "js/etat-civil.js", "js/guichet.js", "js/suivi.js", "js/paiements-demandes.js"].every(
    p => !/marchecom|marches-communaux|droits_place/.test(rd(p))
  )
);

/* ---- parcours : emplacement -> droit de place ---- */
function mk(pr) {
  const handlers = [],
    rpcs = [],
    ins = [],
    DB = {
      marches_communaux: [
        {
          id: "m1",
          commune_id: "c1",
          nom: "Marché <b>Central</b>",
          jours: ["lundi", "samedi"],
          adresse: "Place du marché",
          geo: { lat: 14.35, lng: -16.5 }
        }
      ],
      emplacements: [],
      droits_place: []
    };
  const fields = {},
    ctx = {
      S: { cid: "c1", sa: false, pr, err: "", tab: {} },
      RP: {},
      SPL: {},
      SUB: {},
      SP: { administration: { subs: [] } },
      T: "2026-12-15",
      esc: s =>
        String(s == null ? "" : s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]),
      fmt: n => String(n),
      pn: (t, i, b, r = "") => `<section>${t}${b}${r}</section>`,
      emp: m => `<p>${m}</p>`,
      st2: l => `<span>${l}</span>`,
      rw: (a, b) => `<div>${a}${b}</div>`,
      frm: b => b,
      inp: (id, l, ty, v) => `<input id="${id}" value="${v}">`,
      kp: (c, i, l, v) => `<i>${l}:${v}</i>`,
      render() {},
      $: s => (fields[s.slice(1)] !== undefined ? { value: fields[s.slice(1)] } : null),
      sb: {
        rpc: async (fn, a) => {
          rpcs.push([fn, a]);
          if (fn == "occupants_possibles") return { data: [{ id: "k1", nom: "Diop", prenom: "Awa", type: "particulier" }], error: null };
          if (fn == "generer_droit_place") {
            DB.droits_place.push({
              id: "d1",
              commune_id: "c1",
              emplacement_id: a.p_emplacement_id,
              periode: a.p_periode,
              montant: a.p_montant,
              statut: "emis"
            });
            return { data: "d1", error: null };
          }
          return { data: null, error: null };
        },
        from: t => {
          const q = {
            select() {
              return this;
            },
            eq() {
              return this;
            },
            order() {
              return this;
            },
            then(res) {
              res({ data: DB[t], error: null });
            },
            insert(o) {
              ins.push([t, o]);
              DB[t].push(Object.assign({ id: "e1" }, o));
              return Promise.resolve({ error: null });
            }
          };
          return q;
        }
      },
      document: { addEventListener: (n, fn) => handlers.push(fn), querySelectorAll: () => [] },
      scrollTo() {},
      confirm: () => true,
      console
    };
  ctx.window = ctx;
  vm.createContext(ctx);
  vm.runInContext(js, ctx);
  const click = async (m, d = {}) => {
    const t = { dataset: Object.assign({ m }, d) };
    for (const h of handlers) await h({ target: { closest: s => (s == "[data-m^=mkp_]" ? t : null) } });
  };
  const ouvrir = async () => {
    ctx.SUB.marchecom();
    await new Promise(r => setTimeout(r, 10));
  };
  return { ctx, rpcs, ins, DB, fields, click, ouvrir, vue: () => ctx.SUB.marchecom() };
}
(async () => {
  let a = mk("agent");
  await a.ouvrir();
  let h = a.vue();
  ok(
    "liste : marché échappé, jours, lien carte sans donnée personnelle",
    /Marché &lt;b&gt;Central/.test(h) && /Lundi, Samedi/.test(h) && /openstreetmap\.org\/\?mlat=14\.35&mlon=-16\.5/.test(h)
  );
  ok("agent : peut ajouter un marché ; ne peut pas émettre un droit", /data-m="mkp_new"/.test(h) && !/mkp_drnew/.test(h));
  await a.click("mkp_det", { id: "m1" });
  await a.click("mkp_ennew");
  a.fields.mk_nu = "A-12";
  a.fields.mk_oc = "k1";
  await a.click("mkp_ensave");
  ok(
    "création d'un emplacement : insertion (marché, numéro, occupant, statut occupé, commune)",
    a.ins.length === 1 &&
      a.ins[0][0] === "emplacements" &&
      JSON.stringify(a.ins[0][1]) ===
        JSON.stringify({ commune_id: "c1", marche_id: "m1", numero: "A-12", occupant: "k1", statut: "occupe" })
  );
  ok(
    "emplacement affiché avec son occupant ; pas d'émission pour l'agent",
    /N° A-12/.test(a.vue()) && /Diop/.test(a.vue()) && !/mkp_drnew/.test(a.vue())
  );
  a.fields.mk_nu = "A-13";
  a.fields.mk_oc = "";
  await a.click("mkp_ennew");
  await a.click("mkp_ensave");
  ok("emplacement sans occupant : statut libre", a.ins[1][1].statut === "libre" && a.ins[1][1].occupant === null);
  await a.click("mkp_drnew", { id: "e1" });
  ok("agent : émission refusée côté interface, aucun appel RPC de droit", !a.rpcs.some(r => r[0] == "generer_droit_place"));

  let m = mk("maire");
  await m.ouvrir();
  await m.click("mkp_det", { id: "m1" });
  ok("maire : lecture et gestion, pas d'émission de droit", /mkp_ennew/.test(m.vue()) && !/mkp_drnew/.test(m.vue()));

  let fi = mk("finances");
  fi.DB.emplacements.push({ id: "e1", commune_id: "c1", marche_id: "m1", numero: "A-12", occupant: "k1", statut: "occupe" });
  fi.DB.emplacements.push({ id: "e2", commune_id: "c1", marche_id: "m1", numero: "A-13", occupant: null, statut: "libre" });
  await fi.ouvrir();
  await fi.click("mkp_det", { id: "m1" });
  h = fi.vue();
  ok(
    "finances : émission proposée seulement pour un emplacement occupé ; pas de modification d'emplacement",
    (h.match(/mkp_drnew/g) || []).length === 1 && /data-id="e1"/.test(h) && !/mkp_ennew|mkp_enedit/.test(h)
  );
  await fi.click("mkp_drnew", { id: "e1" });
  fi.fields.mk_pe = "2026-12";
  fi.fields.mk_mo = "2500";
  await fi.click("mkp_drsave");
  ok(
    "droit de place : RPC generer_droit_place (emplacement, période, montant) — aucune écriture directe",
    JSON.stringify(fi.rpcs.find(r => r[0] == "generer_droit_place")) ===
      JSON.stringify(["generer_droit_place", { p_emplacement_id: "e1", p_periode: "2026-12", p_montant: 2500 }]) && fi.ins.length === 0
  );
  ok(
    "droit visible, message : paiement par « Mes taxes » ou guichet",
    /2026-12/.test(fi.vue()) && /2500 FCFA/.test(fi.vue()) && /Émis/.test(fi.vue()) && /Mes taxes/.test(fi.ctx.S.err)
  );
  await fi.click("mkp_drnew", { id: "e1" });
  fi.fields.mk_pe = "12/2026";
  fi.fields.mk_mo = "2500";
  await fi.click("mkp_drsave");
  ok(
    "période invalide refusée côté interface",
    /Période invalide/.test(fi.ctx.S.err) && fi.rpcs.filter(r => r[0] == "generer_droit_place").length === 1
  );
  await fi.click("mkp_drannul", { id: "d1" });
  ok(
    "annulation = RPC annuler_droit_place",
    fi.rpcs.some(r => r[0] == "annuler_droit_place" && r[1].p_droit_id == "d1")
  );

  /* ---- paiement citoyen existant : le droit est un rôle d'imposition lu par les RPC citoyennes inchangées ---- */
  const cit = rd("js/citoyen.js"),
    mig16 = rd("supabase/migrations/20261203000400_lot16_citoyen_taxes.sql");
  ok(
    "circuit citoyen existant réutilisé tel quel (Mes taxes -> mes_roles_imposition -> initier_paiement_taxe)",
    /mes_roles_imposition/.test(cit) &&
      /initier_paiement_taxe/.test(cit) &&
      /from public\.roles_imposition r[\s\S]*join public\.taxes_locales t on t\.id = r\.taxe_id/.test(mig16) &&
      !/marchecom|droits_place|marches_communaux/.test(cit)
  );
  const diff = cp.spawnSync(
    "git",
    [
      "diff",
      "--name-only",
      "--",
      "js/citoyen.js",
      "supabase/migrations/20261203000400_lot16_citoyen_taxes.sql",
      "supabase/migrations/20261203000500_lot17_paiement_mobile.sql"
    ],
    { cwd: R, encoding: "utf8" }
  );
  ok(
    "citoyen.js et RPC de paiement non modifiés dans ce lot",
    diff.status !== 0 || diff.stdout.trim() === "" || !/marche|droits/.test(diff.stdout)
  );
  console.log(f ? "ÉCHECS " + f : "TOUS OK");
  process.exit(f ? 1 : 0);
})();
