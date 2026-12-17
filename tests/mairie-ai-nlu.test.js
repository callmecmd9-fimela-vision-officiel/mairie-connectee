// MAIRIE AI Phase C : interrupteur par commune, métriques sans texte, session, slots (T-10 : corpus français verrouillé).
// Aucun cas wolof : il attend des locuteurs validés.
const assert = require("node:assert/strict");
const path = require("node:path");
const fs = require("node:fs");
const { pathToFileURL } = require("node:url");
const base = path.join(__dirname, "../supabase/functions/_shared/mairie-ai");
const load = (p) => import(pathToFileURL(path.join(base, p)).href);

(async () => {
  const { modeLexique } = await load("nlu/mode.mjs");
  const { construireMetrique, ecrireMetrique, observerTour } = await load("nlu/metrics.mjs");
  const { analyze } = await load("nlu/engine.mjs");
  const { ALLOWED_SLOTS, FORBIDDEN_SLOTS, filtrerSlots } = await load("dialogue/slots.mjs");
  const { nouvelleSession, estExpiree, avancer, TTL_MS } = await load("dialogue/session.mjs");
  const { chercherLexique } = await load("retrieval/lexicon.mjs");
  const { chercherFaits } = await load("retrieval/kb.mjs");

  // Interrupteur : legacy par défaut, Fimela désactivée.
  for (const v of [undefined, "", " ", "fimela!"]) assert.equal(modeLexique(v, "fimela"), "legacy");
  assert.equal(modeLexique("fimela", "fimela"), "v2");
  assert.equal(modeLexique("Fimela, autre", "autre"), "v2");
  assert.equal(modeLexique("autre", "fimela"), "legacy");

  // Métrique : aucune clé de texte, valeurs conformes aux contraintes de ai_turn_metrics.
  const a = analyze("Je voudrais obtenir un extrait d'acte de naissance");
  const m = construireMetrique(a, { communeId: "c1", outcome: "answered", latenceMs: 12.6, fournisseur: "anthropic" });
  assert.deepEqual(Object.keys(m).sort(), ["commune_id", "confidence", "intent", "language", "latency_ms", "outcome", "provider"]);
  assert.equal(m.language, "fr");
  assert.equal(m.latency_ms, 13);
  assert.ok(m.confidence >= 0 && m.confidence <= 1);
  assert.match(m.intent, /^[a-z][a-z0-9_]{1,63}$/);
  assert.equal(construireMetrique({ language: "mixte" }, { outcome: "inconnu" }).language, null);
  assert.equal(construireMetrique({}, { outcome: "inconnu" }).outcome, "error");

  // Écriture : n'échoue jamais, ne journalise pas le texte.
  const logs = [];
  await ecrireMetrique({ from: () => ({ insert: async () => { throw new Error("x"); } }) }, m, (l) => logs.push(l));
  await ecrireMetrique({ from: () => ({ insert: async () => ({ error: { code: "42501" } }) }) }, m, (l) => logs.push(l));
  let ecrit;
  await observerTour({ from: (t) => ({ insert: async (r) => { ecrit = { t, r }; return {}; } }) }, "Je voudrais un extrait d'acte de naissance", { communeId: "c1", outcome: "answered" }, (l) => logs.push(l));
  assert.equal(ecrit.t, "ai_turn_metrics");
  assert.ok(!JSON.stringify(ecrit.r).toLowerCase().includes("extrait"));
  assert.ok(logs.length === 2 && logs.every((l) => !l.includes("extrait")));

  // Slots : liste blanche, aucun identifiant.
  assert.ok(ALLOWED_SLOTS.every((s) => !FORBIDDEN_SLOTS.includes(s)));
  assert.deepEqual(filtrerSlots({ intent: "x", nom: "Fall", telephone: "77", step: "a", inconnu: "z", localite: "y".repeat(65) }), { intent: "x", step: "a" });

  // Session : TTL 30 min, slots filtrés.
  const s0 = avancer(nouvelleSession(0), { localite: "fimela", cni: "123" }, 1000);
  assert.deepEqual(s0.slots, { localite: "fimela" });
  assert.equal(estExpiree(s0, 1000 + TTL_MS), false);
  assert.equal(estExpiree(s0, 1001 + TTL_MS), true);
  assert.deepEqual(avancer(s0, { step: "b" }, 2000 + TTL_MS).slots, { step: "b" });

  // Retrieval : candidats non validés ; KB vide avant Phase D.
  const l = chercherLexique("J'habite à Kobongoye 2");
  assert.equal(l.valide, false);
  assert.deepEqual(l.localites.map((x) => x.id), ["kobongoye-2"]);
  assert.deepEqual(chercherFaits("x").faits, []);

  // T-10 : corpus français verrouillé.
  const corpus = [
    ["Je voudrais déclarer la naissance d'un enfant", "birth_declaration"],
    ["Je veux un extrait d'acte de naissance", "birth_certificate_request"],
  ];
  for (const [t, i] of corpus) assert.equal(analyze(t).intent, i, t);
  assert.equal(analyze("Bonjour et merci").intent, null);

  // Le wolof ne déclenche jamais de réponse automatique.
  assert.equal(analyze("Dama bëgg am extrait bu juddu").automatic_reply_allowed, false);

  // Pureté : aucun module du noyau ne touche réseau, base ou secrets.
  for (const f of ["nlu/mode.mjs", "nlu/metrics.mjs", "dialogue/slots.mjs", "dialogue/session.mjs", "retrieval/lexicon.mjs", "retrieval/kb.mjs", "answer/numeric-guard.mjs"]) {
    const src = fs.readFileSync(path.join(base, f), "utf8");
    assert.ok(!/(fetch\(|Deno\.|process\.env|createClient)/.test(src), f + " doit rester pur");
  }

  // index.ts : legacy par défaut, v2 = observation.
  const idx = fs.readFileSync(path.join(__dirname, "../supabase/functions/assistant-chat/index.ts"), "utf8");
  assert.ok(idx.includes('modeLexique(Deno.env.get("CHAT_LEXIQUE_COMMUNES"), q.commune)'));
  assert.ok(idx.includes('if (mode === "v2") await observerTour('));
  console.log("mairie-ai-nlu : OK");
})().catch((e) => { console.error(e); process.exit(1); });
