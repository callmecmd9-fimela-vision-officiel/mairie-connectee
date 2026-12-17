// MAIRIE LEXICON : normalisation, langue, intentions, localités, abstention.
const assert = require("node:assert/strict");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const load = (p) => import(pathToFileURL(path.join(__dirname, "../supabase/functions/_shared/mairie-ai", p)).href);

(async () => {
  const e = await load("nlu/engine.mjs");
  const n = await load("nlu/normalize.mjs");
  const d = await load("lexicon/data.mjs");
  const { LANG_CODES } = await load("types.mjs");

  assert.equal(n.normalize("  Sama  DOOM juddu ’ "), "sama doom juddu '");
  assert.equal(n.fold("Bëgg ñaari Ŋaam"), "beg nari nam");

  const ids = new Set(d.INTENTS.map((i) => i[0]));
  assert.equal(ids.size, 38);
  assert.ok(d.UTTERANCES.every((u) => ids.has(u[0]) && ["fr", "wo"].includes(u[1])));
  assert.equal(d.META.validated, false);

  const fr = e.analyze("Je voudrais obtenir un extrait d'acte de naissance");
  assert.equal(fr.intent, "birth_certificate_request");
  assert.equal(fr.language, "fr");
  assert.equal(fr.automatic_reply_allowed, false);

  const wo = e.analyze("Dama bëgg am extrait bu juddu.");
  assert.equal(wo.intent, "birth_certificate_request");
  assert.equal(wo.language, "wo");
  assert.equal(e.analyze("dama begg am extrait bu judu").intent, "birth_certificate_request"); // sans diacritiques

  for (const vide of ["", null, "???", "xyzzy qwerty plof"]) {
    const r = e.analyze(vide);
    assert.equal(r.issue, "abstention");
    assert.equal(r.intent, null);
    assert.ok(LANG_CODES.includes(r.language) || r.language === null);
  }

  assert.deepEqual(e.findLocalites("J'habite à Kobongoye 2").map((l) => l.id), ["kobongoye-2"]);
  assert.deepEqual(e.findLocalites("yayeme").map((l) => l.nom), ["Yayème"]);
  assert.deepEqual(e.findLocalites("Samba Diallo").map((l) => l.nom), ["Samba Diallo"]);
  assert.equal(e.findLocalites("je viens de Ndangane").filter((l) => l.ambigu).length, 2);
  assert.ok(e.analyze("a".repeat(100000)).issue); // entrée bornée

  const flou = e.analyze("sama doom dafa juddu fi Simal");
  assert.equal(flou.issue, "clarification");
  assert.equal(flou.intent, null);
  assert.ok(!flou.question.includes(". "));

  const { observer } = await load("nlu/observer.mjs");
  const lignes = [];
  const log = (l) => lignes.push(l);
  observer("Dama bëgg am extrait bu juddu.", { log });
  assert.equal(lignes.length, 0, "désactivé par défaut");
  observer("Je voudrais un extrait de naissance, tel 771234567 à Simal", { actif: true, log });
  assert.equal(lignes.length, 1);
  assert.ok(!/771234567|Simal|voudrais/i.test(lignes[0]), "ni texte ni donnée personnelle");
  observer({ toString() { throw new Error("x"); } }, { actif: true, log });
  assert.equal(lignes[1], "assistant-chat : lexique en échec");

  console.log("mairie-ai-lexicon : OK");
})().catch((err) => { console.error(err); process.exit(1); });
