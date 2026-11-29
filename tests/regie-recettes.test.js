// node tests/regie-recettes.test.js : régie de recettes (P4, 28/11/2026) — garde-fous statiques du SQL + comportement de guichet.js et rapprochement.js.
// Le comportement SQL réel est dans tests/postgres/regie-recettes-integration.sh (PostgreSQL local ou jetable uniquement).
const assert = require("node:assert/strict"), fs = require("node:fs"), vm = require("node:vm"), path = require("node:path");
const R = path.join(__dirname, ".."), lire = f => fs.readFileSync(path.join(R, f), "utf8");
const SQLF = "supabase/proposed/20261128131000_p4_regie_recettes.sql", sql = lire(SQLF).replace(/--[^\n]*/g, "");
const tests = []; const ok = (n, f) => tests.push([n, f]);

// ---------- SQL (statique)
ok("SQL additif : ni delete, ni truncate, ni drop de table/colonne/fonction, ni alter sur une table existante", () => {
  assert.doesNotMatch(sql, /\b(delete\s+from|truncate\s+table|drop\s+(table|column|function|view|schema))\b/i);
  const alters = [...sql.matchAll(/alter\s+table\s+(?:if\s+exists\s+)?(?:only\s+)?(public\.\w+)/gi)].map(m => m[1]);
  alters.forEach(t => assert.ok(["public.regisseurs", "public.versements_regie", "public.encaissements_especes", "public.regie_journal"].includes(t), "alter sur " + t));
  [...sql.matchAll(/drop\s+(trigger|policy)\s+if\s+exists\s+\w+\s+on\s+(public\.\w+)/gi)].forEach(m =>
    assert.ok(/regisseurs|versements_regie|encaissements_especes|regie_journal|paiements_taxes/.test(m[2]) && (m[2] != "public.paiements_taxes" || /ptx_regie_garde/.test(m[0])), m[0]));
});
ok("existants intacts : encaisser_demande, rapprochements_caisse, quittances jamais redéfinis ni écrits", () => {
  assert.doesNotMatch(sql, /create\s+(or\s+replace\s+)?function\s+public\.encaisser_demande/i);
  assert.doesNotMatch(sql, /(insert\s+into|update|alter\s+table|create\s+policy[^;]*\bon)\s+public\.(rapprochements_caisse|quittances|demandes)\b/i);
  assert.doesNotMatch(sql, /update\s+public\.paiements_taxes/i);
});
ok("seule modification d'une table existante : le trigger de garde sur paiements_taxes (insertion espèces, désactivé tant que regie_obligatoire absent)", () => {
  assert.match(sql, /create trigger ptx_regie_garde before insert on public\.paiements_taxes/);
  assert.match(sql, /p\.cle = 'regie_obligatoire' and p\.valeur = 'true'::jsonb/);
});
ok("chaque RPC : security definer, search_path vide, droits retirés à public/anon, accordés à authenticated", () => {
  const rpcs = ["regie_agents_eligibles", "regie_nommer", "regie_modifier", "regie_definir_obligatoire", "encaisser_especes", "regie_declarer_versement", "regie_confirmer_versement"];
  rpcs.forEach(f => {
    const m = sql.match(new RegExp("create or replace function public\\." + f + "\\([^]*?\\$\\$;?\\s*(?=create|--|$)", "i")) || sql.match(new RegExp("create or replace function public\\." + f + "\\(([^]*?)end \\$\\$", "i"));
    assert.ok(m, f + " absente"); assert.match(m[0], /security definer set search_path = ''/i, f);
    assert.match(sql, new RegExp("revoke all on function public\\." + f + "\\([^)]*\\) from public, anon"), f + " : revoke");
    assert.match(sql, new RegExp("grant execute on function public\\." + f + "\\([^)]*\\) to authenticated"), f + " : grant");
  });
});
ok("contrôles d'accès : maire (nomination), finances régisseur (encaissement, versement), comptable (confirmation) ; anonymes refusés", () => {
  const corps = f => sql.slice(sql.indexOf("function public." + f + "("), sql.indexOf("end $$;", sql.indexOf("function public." + f + "(")));
  ["regie_nommer", "regie_modifier", "regie_definir_obligatoire"].forEach(f => assert.match(corps(f), /is distinct from 'maire'/, f));
  ["encaisser_especes", "regie_declarer_versement"].forEach(f => { assert.match(corps(f), /is distinct from 'finances'/, f); assert.match(corps(f), /actif for update/, f + " : verrou du régisseur"); });
  assert.match(corps("regie_confirmer_versement"), /is distinct from 'comptable'/);
  ["encaisser_especes", "regie_nommer", "regie_declarer_versement", "regie_confirmer_versement"].forEach(f => assert.match(corps(f), /is_anonymous/, f));
});
ok("encaisser_especes : plafond bloquant, reçu numéroté AVANT l'appel à encaisser_demande, tout dans la même transaction", () => {
  const c = sql.slice(sql.indexOf("function public.encaisser_especes("), sql.indexOf("end $$;", sql.indexOf("function public.encaisser_especes(")));
  assert.match(c, /v_detenu \+ p_montant > v_reg\.plafond_encaisse/); assert.match(c, /errcode = '55000'/);
  assert.ok(c.indexOf("private.regie_num") < c.indexOf("public.encaisser_demande(p_demande, p_montant, 'guichet', v_recu)"));
  assert.ok(c.indexOf("plafond_encaisse then") < c.indexOf("private.regie_num"), "contrôle du plafond avant toute numérotation");
  assert.match(sql, /'RE'\)/); assert.match(sql, /'VR'\)/);
});
ok("immuabilité : reçus, versements, régisseurs, journal sans modification/suppression/TRUNCATE hors RPC ; audit_log branché", () => {
  ["encaissements_especes", "versements_regie", "regisseurs", "regie_journal"].forEach(t => assert.match(sql, new RegExp("before truncate on public\\." + t)));
  assert.match(sql, /before update or delete on public\.regie_journal/); assert.match(sql, /app\.regie_rpc/);
  ["regisseurs", "encaissements_especes", "versements_regie"].forEach(t => assert.match(sql, new RegExp("audit_" + t + " after insert or update or delete on public\\." + t)));
  assert.doesNotMatch(sql, /audit_regie_journal/, "private.audit exige un id uuid : le journal est bigint");
});
ok("RLS : lecture seule côté client (aucun grant insert/update/delete), isolation par commune, comptes anonymes bloqués", () => {
  assert.doesNotMatch(sql, /grant\s+(insert|update|delete|all)[^;]*on\s+public\.(regisseurs|versements_regie|encaissements_especes|regie_journal)/i);
  ["regisseurs", "versements_regie", "encaissements_especes", "regie_journal"].forEach(t => {
    assert.match(sql, new RegExp("alter table public\\." + t + " enable row level security"));
    assert.match(sql, new RegExp("create policy isolation_commune on public\\." + t + " as restrictive"));
    assert.match(sql, new RegExp("create policy bloque_anonymes_" + t + " on public\\." + t + " as restrictive"));
  });
  assert.match(sql, /with \(security_invoker = true\) as\s+select r\.id as regisseur_id/); assert.match(sql, /v_regie_jour with \(security_invoker = true\)/);
});

// ---------- guichet.js
const esc = s => String(s == null ? "" : s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
function mkG({ role = "finances", regie = null, rpcData = {} } = {}) {
  const H = { click: [] }, rpcs = [], loads = [], nav = [];
  const q = () => { const o = { select() { return o; }, eq() { return o; }, maybeSingle: async () => ({ data: { reference_paiement: "QT-ABC" } }) }; return o; };
  const ctx = { SP: { administration: { subs: [] } }, RP: {}, SPL: {}, SUB: {}, S: { cid: "c1", co: "Fimela", pr: role, sa: false, uid: "u1",
      db: { dem_pay: [{ id: "d1", statut: "a_payer", montant_du: 2000, num_suivi: "FIM-2026-000001", objet: "Extrait", nom: "Awa" }], regie_enc: regie ? [regie] : [] } },
    D: () => ctx.S.db, esc, pn: (t, i, b, f) => `<section>${t}${b}${f || ""}</section>`, emp: m => `<p>${m}</p>`, st2: l => `<span>${l}</span>`, rw: (a, b) => `<div>${a}${b}</div>`, frm: b => `<div>${b}</div>`,
    inp: () => "", sel: () => "", $: () => null, render() {}, load: async k => { loads.push(k); }, confirm: () => true, prompt: () => "2000", crypto: { randomUUID: () => "11111111-2222-4333-8444-555555555555" },
    sb: { from: q, rpc: async (n, a) => { rpcs.push([n, a]); return { data: rpcData[n] !== undefined ? rpcData[n] : (n == "encaisser_demande" ? "QUIT-2026-000001" : {}) }; } },
    location: { origin: "https://x.sn", assign: u => nav.push(u) }, window: { addEventListener() {}, removeEventListener() {}, print() {}, scrollTo() {} }, setTimeout: f => f(), scrollTo() {}, console,
    document: { addEventListener: (n, f) => H[n].push(f) } };
  vm.createContext(ctx); vm.runInContext(lire("js/guichet.js"), ctx);
  const click = async (m, d = {}) => { const t = { dataset: Object.assign({ gm: m }, d) }; for (const h of H.click) await h({ target: { closest: s => s == "[data-gm]" ? t : null } }); };
  return { ctx, rpcs, loads, click };
}
const REG = { regisseur_id: "r1", agent_id: "u1", actif: true, plafond_encaisse: 100000, encaisse_detenue: 40000, a_declarer: 40000, nb_recus_detenus: 3 };
ok("guichet sans régie : circuit inchangé (encaisser_demande, aucun panneau régie)", async () => {
  const t = mkG(); assert.doesNotMatch(t.ctx.SUB.guichet(), /Régie de recettes/); await t.click("tab", { v: "cai" }); await t.click("enc", { id: "d1" });
  assert.equal(t.rpcs[0][0], "encaisser_demande"); assert.equal(t.rpcs[0][1].p_source, "guichet");
});
ok("guichet régisseur : panneau encaisse/plafond, encaissement par encaisser_especes (sans source ni référence côté client)", async () => {
  const t = mkG({ regie: REG, rpcData: { encaisser_especes: { num_recu: "RE-2026-000007", num_quittance: "QUIT-2026-000009", encaisse_detenue: 42000, plafond: 100000 } } });
  await t.click("tab", { v: "cai" }); const h = t.ctx.SUB.guichet();
  assert.match(h, /Régie de recettes/); assert.match(h, /Encaisse détenue : 40[\s  ]000 FCFA \/ 100[\s  ]000 FCFA/); assert.match(h, /Verser au comptable/);
  await t.click("enc", { id: "d1" }); assert.deepEqual(JSON.parse(JSON.stringify(t.rpcs[0])), ["encaisser_especes", { p_demande: "d1", p_montant: 2000 }]);
  assert.ok(t.loads.some(k => k.includes("regie_enc")), "encaisse rechargée");
});
ok("guichet : déclaration de versement par RPC, réservée à la caisse (finances), rien à déclarer = aucun appel", async () => {
  let t = mkG({ regie: REG, rpcData: { regie_declarer_versement: { num_bordereau: "VR-2026-000001", montant: 40000, nb_recus: 3 } } });
  await t.click("tab", { v: "cai" }); await t.click("vers"); assert.equal(t.rpcs[0][0], "regie_declarer_versement");
  t = mkG({ regie: Object.assign({}, REG, { a_declarer: 0 }) }); await t.click("vers"); assert.equal(t.rpcs.length, 0);
  t = mkG({ role: "secretariat", regie: REG }); await t.click("vers"); assert.equal(t.rpcs.length, 0, "secrétariat : pas de versement");
});

// ---------- rapprochement.js
function mkR({ role, db = {}, rpcData = {}, prompts = [] }) {
  const H = { click: [] }, rpcs = [], loads = []; let pi = 0;
  const b = () => { const o = { select: () => o, eq: () => o, order: () => o, limit: () => o, then: r => Promise.resolve({ data: [] }).then(r) }; return o; };
  const ctx = { E0: {}, LG: {}, SP: { finances: { subs: [] } }, SPL: {}, SUB: {}, RP: { taxes: [] }, S: { cid: "c1", pr: role, sa: false, db: Object.assign({ rapprochements_caisse: [] }, db) },
    D: () => ctx.S.db, DE: { ascending: false }, LQ: () => b(), esc, pn: (t, i, bd, f) => `<section>${t}${bd}${f || ""}</section>`, emp: m => `<p>${m}</p>`, st2: l => `<span>${l}</span>`, rw: (a, c) => `<div>${a}${c}</div>`,
    frm: x => x, inp: () => "", $: () => null, render() {}, load: async k => { loads.push(k); }, confirm: () => true, prompt: () => prompts[pi++], scrollTo() {},
    sb: { from: b, rpc: async (n, a) => { rpcs.push([n, a]); return { data: rpcData[n] !== undefined ? rpcData[n] : {} }; } }, window: { scrollTo() {} }, console, document: { addEventListener: (n, f) => H[n].push(f) } };
  vm.createContext(ctx); vm.runInContext(lire("js/rapprochement.js"), ctx);
  const click = async (m, d = {}) => { const t = { dataset: Object.assign({ m }, d) }; for (const h of H.click) await h({ target: { closest: s => s == "[data-m]" ? t : null } }); };
  return { ctx, rpcs, loads, click, html: () => ctx.SUB.rapprochement() };
}
const DB = { regisseurs: [{ id: "r1", agent_id: "abcdef12-0000", actif: true, plafond_encaisse: 100000, reference_nomination: "Arrêté 12" }], regie_enc: [Object.assign({}, REG, { regisseur_id: "r1" })],
  regie_vers: [{ id: "v1", statut: "declare", num_bordereau: "VR-2026-000001", montant: 40000, nb_recus: 3, declare_le: "2026-11-28" }], regie_jour: [{ jour: "2026-11-28", total_especes_regie: 40000, nb_recus: 3 }],
  rapprochements_caisse: [{ id: "x", date: "2026-11-28", total_verse: 40000, total_attendu: 90000, ecart: -50000, valide_par: null }], regie_obl: [{ valeur: false }] };
ok("chargements de la régie tolérants : migration absente = liste vide, jamais d'erreur globale", async () => {
  const t = mkR({ role: "maire" }); for (const k of ["regisseurs", "regie_enc", "regie_vers", "regie_jour", "regie_obl"]) { assert.ok(t.ctx.LG[k], k); const r = await t.ctx.LG[k][0](); assert.ok(Array.isArray(r.data)); }
  const bad = { select: () => bad, eq: () => bad, order: () => bad, limit: () => bad, then: r => Promise.resolve({ error: { code: "42P01" } }).then(r) };
  t.ctx.LQ = () => bad; t.ctx.sb.from = () => bad; for (const k of ["regisseurs", "regie_vers"]) assert.deepEqual(JSON.parse(JSON.stringify(await t.ctx.LG[k][0]())), { data: [] });
});
ok("maire : panneau régie (nommer, modifier, obligation) ; espèces de régie du jour à côté du rapprochement ; pas de bouton de confirmation", () => {
  const h = mkR({ role: "maire", db: DB }).html();
  assert.match(h, /Nommer un régisseur/); assert.match(h, /data-m="rgmod"/); assert.match(h, /Rendre la régie obligatoire/); assert.doesNotMatch(h, /data-m="rgconf"/);
  assert.match(h, /dont espèces de régie : 40[\s  ]000 FCFA \(3 reçu\(s\)\)/);
});
ok("comptable : versements à confirmer + bouton ; aucun bouton de nomination", () => {
  const h = mkR({ role: "comptable", db: DB }).html();
  assert.match(h, /Versements à confirmer/); assert.match(h, /VR-2026-000001/); assert.match(h, /data-m="rgconf"/); assert.doesNotMatch(h, /Nommer un régisseur|data-m="rgmod"/);
});
ok("finances : aucun bouton de gestion de la régie", () => { const h = mkR({ role: "finances", db: DB }).html(); assert.doesNotMatch(h, /data-m="rg(nom|mod|obl|conf)"/); });
ok("maire : nomination par regie_nommer (agent choisi, plafond entier, référence) ; obligation par regie_definir_obligatoire", async () => {
  let t = mkR({ role: "maire", db: DB, rpcData: { regie_agents_eligibles: [{ agent_id: "u9", agent_nom: "Awa Diop" }] }, prompts: ["1", "150000", "Arrêté 12"] });
  await t.click("rgnom"); assert.deepEqual(JSON.parse(JSON.stringify(t.rpcs[1])), ["regie_nommer", { p_agent: "u9", p_plafond: 150000, p_reference: "Arrêté 12" }]);
  t = mkR({ role: "maire", db: DB, rpcData: { regie_agents_eligibles: [{ agent_id: "u9", agent_nom: "Awa" }] }, prompts: ["1", "abc"] }); await t.click("rgnom"); assert.equal(t.rpcs.length, 1, "plafond invalide : pas de nomination");
  t = mkR({ role: "maire", db: DB }); await t.click("rgobl"); assert.deepEqual(JSON.parse(JSON.stringify(t.rpcs[0])), ["regie_definir_obligatoire", { p_valeur: true }]);
});
ok("comptable : confirmation par regie_confirmer_versement avec référence obligatoire ; le maire ne peut pas confirmer", async () => {
  let t = mkR({ role: "comptable", db: DB, prompts: ["REC-COMPTA-77"] }); await t.click("rgconf", { id: "v1" });
  assert.deepEqual(JSON.parse(JSON.stringify(t.rpcs[0])), ["regie_confirmer_versement", { p_id: "v1", p_reference: "REC-COMPTA-77" }]);
  t = mkR({ role: "comptable", db: DB, prompts: [" "] }); await t.click("rgconf", { id: "v1" }); assert.equal(t.rpcs.length, 0);
  t = mkR({ role: "maire", db: DB, prompts: ["X"] }); await t.click("rgconf", { id: "v1" }); assert.equal(t.rpcs.length, 0);
});
ok("rapprochement existant inchangé : la saisie reste réservée au comptable, aucune écriture client sur les tables de la régie", () => {
  const js = lire("js/rapprochement.js") + lire("js/guichet.js");
  assert.doesNotMatch(js, /from\("(regisseurs|versements_regie|encaissements_especes|regie_journal)"\)\s*\.\s*(insert|update|delete|upsert)/);
  assert.match(lire("js/rapprochement.js"), /RC_SAISIE = \(\) => S\.pr == "comptable" && !S\.sa/);
});

(async () => { let f = 0; for (const [n, fn] of tests) { try { await fn(); console.log("OK  ", n); } catch (e) { f++; console.log("FAIL", n, "\n   ", String(e && e.message || e).split("\n")[0]); } }
  console.log(f ? "ECHECS: " + f : "TOUS OK"); process.exit(f ? 1 : 0); })();
