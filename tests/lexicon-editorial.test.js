// Espace éditorial (8 onglets) : lecture via RLS, actions par RPC, publication seulement avec 2 approbations comptées.
const fs = require("node:fs"),
  vm = require("node:vm"),
  assert = require("node:assert/strict");
const src = f => fs.readFileSync(f, "utf8");
const editorial = src("js/lexicon-editorial.js");
assert.ok(!/innerHTML|style="/.test(editorial), "pas d'innerHTML ni de style en ligne");
assert.ok(!/\.(insert|update|delete|upsert)\(/.test(editorial), "aucune écriture directe : RPC uniquement");
assert.ok(/V, \{ lex_editor: lxe2Page \}/.test(editorial.replace(/\s+/g, " ")), "la route lex_editor est reprise");

const rpcs = [],
  on = {};
const rows = {
  lex_contributions: [
    {
      id: "c1",
      contribution_type: "new_entry",
      payload: { entry: { lemma: "jamm" } },
      submitter_id: "u9",
      status: "approved",
      current_round: 1,
      ai_requested_by: null,
      created_at: "2026-12-16T10:00:00Z"
    },
    {
      id: "c2",
      contribution_type: "new_entry",
      payload: { entry: { lemma: "xam" } },
      submitter_id: "u9",
      status: "approved",
      current_round: 1,
      ai_requested_by: null,
      created_at: "2026-12-16T11:00:00Z"
    },
    {
      id: "c3",
      contribution_type: "new_entry",
      payload: { entry: { lemma: "dëkk" } },
      submitter_id: "u9",
      status: "arbitration",
      current_round: 1,
      ai_requested_by: "u2",
      created_at: "2026-12-16T12:00:00Z"
    }
  ],
  lex_validations: [
    { id: "v1", contribution_id: "c1", decision: "approve", validation_round: 1, validator_id: "a" },
    { id: "v2", contribution_id: "c1", decision: "approve", validation_round: 1, validator_id: "b" },
    { id: "v3", contribution_id: "c2", decision: "approve", validation_round: 1, validator_id: "a" },
    { id: "v4", contribution_id: "c2", decision: "approve", validation_round: 1, validator_id: "a" }
  ],
  lex_arbitrations: [
    { id: "r1", contribution_id: "c3", validation_round: 1, outcome: "reject", reason: "Doublon", created_at: "2026-12-16" }
  ],
  lex_sources: [
    { id: "s1", title: "Dictionnaire wolof", source_type: "book", language_code: "wo", author_name: null, access_level: "public" }
  ],
  lex_orthographic_rules: [{ id: "o1", language_code: "wo", pattern: "ng", replacement: "ŋ", priority: 10, status: "validated" }],
  lex_localities: [{ id: "l1", name: "Fimela", aliases: ["Fimla"], is_active: true }],
  ai_provider_configs: [{ kind: "stt", provider: "kiriku", secret_ref: "KIRIKU_TOKEN", enabled: false }],
  ai_intents: [{ code: "horaires", label_fr: "Horaires", scope: "global", enabled: true }],
  ai_turn_metrics: [
    { outcome: "answered", latency_ms: 100, language: "wo", created_at: "x" },
    { outcome: "answered", latency_ms: 300, language: "fr", created_at: "x" },
    { outcome: "fallback", latency_ms: null, language: "wo", created_at: "x" }
  ]
};
let denyAi = false;
const query = table => {
  let window_range = null;
  const q = {
    select: () => q,
    eq: () => q,
    or: () => q,
    gte: () => q,
    is: () => q,
    order: () => q,
    limit: () => q,
    range: (a, b) => ((window_range = [a, b]), q),
    then: res =>
      res(
        table.startsWith("ai_") && denyAi
          ? { error: { message: "permission denied" } }
          : { data: window_range ? (rows[table] || []).slice(window_range[0], window_range[1] + 1) : rows[table] || [] }
      )
  };
  return q;
};
const sb = { from: query, rpc: async (name, args) => (rpcs.push([name, args]), {}) };
const ctx = {
  sb,
  S: { view: "lex_editor", uid: "u1", cid: "k1", co: "Fimela" },
  V: {},
  esc: s => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"),
  page: (t, b) => b,
  render: () => {},
  document: { addEventListener: (t, f) => (on[t] = [...(on[t] || []), f]) },
  window: { alert: m => assert.fail(m), prompt: () => "Doublon sans valeur ajoutée" }
};
vm.createContext(ctx);
vm.runInContext(src("js/lexicon-editor.js"), ctx);
vm.runInContext(editorial, ctx);
const run = c => vm.runInContext(c, ctx);

(async () => {
  assert.equal(run("V.lex_editor === lxe2Page"), true);
  run('LXE.roles=[{role:"lex_manager"},{role:"lex_arbitrator"}]; LXE.loaded=true;');
  await run("lxe2Load()");
  const tab = t => (run(`LXE.tab=${JSON.stringify(t)}`), run("lxe2Page()"));

  const nav = tab("entries");
  for (const l of [
    "Entrées",
    "Contributions",
    "Validations",
    "Arbitrages",
    "Sources",
    "Règles orthographiques",
    "Localités",
    "Configuration AI et métriques"
  ])
    assert.ok(nav.includes(l), "onglet " + l);
  assert.equal((nav.match(/<div class="lx-tabs">(.*?)<\/div>/s)[1].match(/<button/g) || []).length, 8, "8 onglets");

  // Publication : jamm (2 validateurs distincts) oui ; xam (le même validateur deux fois) non.
  const v = tab("validations");
  assert.match(v, /jamm[\s\S]*2 \/ 2[\s\S]*data-lxe="publish" data-id="c1"/);
  assert.match(v, /xam[\s\S]*1 \/ 2[\s\S]*approbations incomplètes/);
  assert.ok(!v.includes('data-id="c2"'), "pas de bouton publier pour une seule approbation");
  console.log("PASS: publier n'apparaît qu'avec 2 approbations de validateurs différents");

  // Plus de 1000 approbations : toutes sont lues (pagination), aucune ne retombe à 0 / 2.
  {
    const lignes = [];
    for (let i = 0; i < 1200; i++) lignes.push({ id: "z" + i, contribution_id: "zz" + i, decision: "approve", validation_round: 1, validator_id: "a" });
    rows.lex_validations.unshift(...lignes);
    await run("lxe2Load()");
    assert.equal(run("LXE2.validations.length"), 1204, "toutes les approbations chargées");
    rows.lex_validations.splice(0, 1200);
    await run("lxe2Load()");
    console.log("PASS: plus de 1000 approbations lues par pages");
  }

  assert.match(tab("contributions"), /IA, relue par des humains/);
  const arb = tab("arbitrations");
  assert.match(arb, /data-lxe2="arbitrate"[^>]*data-outcome="reject"/);
  assert.match(arb, /Doublon/);
  assert.match(tab("sources"), /Dictionnaire wolof/);
  assert.match(tab("rules"), /ŋ/);
  assert.match(tab("localities"), /Fimela[\s\S]*Fimla/);
  const ai = tab("ai");
  assert.match(ai, /KIRIKU_TOKEN/);
  assert.match(ai, /Réponse donnée<\/td><td>2<\/td><td>200 ms/);
  assert.ok(!/sk-|api[_-]?key/i.test(ai), "aucune valeur secrète");
  console.log("PASS: 8 onglets rendus avec les données");

  // Sans rôle d'administration : section AI refusée proprement, le reste fonctionne.
  denyAi = true;
  await run("lxe2Load()");
  assert.match(tab("ai"), /Réservé aux administrateurs/);
  assert.match(tab("validations"), /Validations/);
  denyAi = false;
  await run("lxe2Load()");

  // Boutons de création conservés pour un contributeur (renvoient aux formulaires de l'atelier).
  assert.match(tab("entries"), /data-tab="new"/);
  assert.match(tab("sources"), /data-tab="source"/);

  // Arbitrage : appelle lex_arbitrate avec le motif saisi.
  const btn = { dataset: { lxe2: "arbitrate", id: "c3", outcome: "return_to_draft" } };
  for (const f of on.click) await f({ target: { closest: s => (s === "[data-lxe2]" ? btn : null) } });
  const [[name, args]] = rpcs;
  assert.equal(name, "lex_arbitrate");
  assert.equal(
    JSON.stringify(args),
    JSON.stringify({ p_contribution_id: "c3", p_outcome: "return_to_draft", p_reason: "Doublon sans valeur ajoutée" })
  );
  console.log("PASS: l'arbitrage passe par lex_arbitrate");

  await new Promise(r => setTimeout(r, 30)); // fin du rechargement lancé par l'action
  // Un lecteur simple ne voit ni publier ni arbitrer.
  run('LXE.roles=[{role:"lex_reader"}]');
  const lecteur = tab("arbitrations");
  assert.ok(!lecteur.includes('data-lxe2="arbitrate"') && lecteur.includes("Réservé aux arbitres"));
  assert.ok(!tab("validations").includes('data-lxe="publish"'));
  assert.ok(!tab("entries").includes('data-tab="new"'));
  console.log("PASS: un lecteur ne peut ni publier, ni arbitrer, ni créer");
})().catch(e => {
  console.error(e);
  process.exit(1);
});

// Soumission groupée : uniquement les brouillons de l'auteur, un par un, par RPC.
{
  const e = src("js/lexicon-editorial.js").replace(/\s+/g, " ");
  assert.ok(/x\.status === "draft" && x\.submitter_id === S\.uid/.test(e), "brouillons de l'auteur seulement");
  assert.ok(/for \(const \[i, id\] of ids\.entries\(\)\) \{ await lxeSubmit\(id\)/.test(e), "soumission une par une, avec progression");
  assert.ok(/\.limit\(1000\)/.test(e), "plus de 200 propositions visibles");
  assert.ok(/action === "submit-all"/.test(src("js/lexicon-editor.js")), "action routée");
}

// Approbation par sélection : lex_review un par un, jamais le sien, jamais deux fois, alertes signalées.
{
  const e = src("js/lexicon-editorial.js").replace(/\s+/g, " ");
  assert.ok(/x\.submitter_id !== S\.uid/.test(e) && /v\.validator_id === S\.uid/.test(e), "ni sa propre proposition, ni deux fois");
  assert.ok(/p_decision: "approve"/.test(e) && /sb\.rpc\("lex_review"/.test(e), "approbation par lex_review");
  assert.ok(/LEX-V7-\(0471\|0500\|0505\|0510\|0519\|0524\)/.test(e) && /à compléter/.test(e), "alertes");
  assert.ok(/avoir relu ces/.test(e), "confirmation explicite");
}

// Publication groupée : réservée aux gestionnaires, 2 approbations comptées, lex_publish un par un.
{
  const e = src("js/lexicon-editorial.js").replace(/\s+/g, " ");
  assert.ok(/lxeHas\("lex_manager", "lex_admin"\) \? LXE2\.contributions\.filter\(x => x\.status === "approved" && lxe2Approvals\(x\) >= 2\)/.test(e), "2 approbations, rôle gestionnaire");
  assert.ok(/sb\.rpc\("lex_publish", \{ p_contribution_id: x\.id \}\)/.test(e), "publication par lex_publish");
  assert.ok(/action === "publish-all"/.test(src("js/lexicon-editor.js")), "action routée");
}
