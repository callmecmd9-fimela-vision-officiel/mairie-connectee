// T-13 : contrat des fournisseurs, repli, masquage des secrets. Aucun appel réseau : fetch est simulé.
const assert = require("node:assert/strict");
const path = require("node:path");
const fs = require("node:fs");
const { pathToFileURL } = require("node:url");
const base = path.join(__dirname, "../supabase/functions/_shared/mairie-ai/providers");
const load = (p) => import(pathToFileURL(path.join(base, p)).href);

const ok = (corps) => async () => ({ ok: true, status: 200, json: async () => corps });
const ko = (status) => async () => ({ ok: false, status, json: async () => ({ error: "SECRET-DANS-LA-REPONSE" }) });

(async () => {
  const { creerAnthropic } = await load("llm.anthropic.mjs");
  const { creerCloudflare } = await load("llm.cloudflare.mjs");
  const { creerEmbeddingCloudflare } = await load("embedding.cloudflare.mjs");
  const { fournisseursDisponibles, completerAvecRepli } = await load("registry.mjs");
  const { masquer, ErreurFournisseur } = await load("errors.mjs");
  const { asrStub } = await load("asr.stub.mjs");
  const { ttsStub } = await load("tts.stub.mjs");

  const KEY = "sk-ant-cle-de-test-123456";
  const CF = "cf-token-de-test-123456";
  const req = { system: "SYS", messages: [{ role: "user", content: "Bonjour" }] };

  // Contrat Anthropic : requête et réponse.
  let vu;
  const a = creerAnthropic({ apiKey: KEY, model: "m-test", fetch: async (url, init) => { vu = { url, init }; return ok({ content: [{ text: "  Réponse  " }, { text: "!" }] })(); } });
  assert.equal(await a.complete(req), "Réponse  !");
  assert.equal(vu.url, "https://api.anthropic.com/v1/messages");
  assert.equal(vu.init.headers["x-api-key"], KEY);
  const corps = JSON.parse(vu.init.body);
  assert.deepEqual([corps.model, corps.system, corps.max_tokens], ["m-test", "SYS", 500]);
  assert.deepEqual(corps.messages, req.messages);

  // Contrat Cloudflare.
  const c = creerCloudflare({ token: CF, accountId: "acc1", fetch: async (url, init) => { vu = { url, init }; return ok({ result: { response: " Salut " } })(); } });
  assert.equal(await c.complete(req), "Salut");
  assert.match(vu.url, /\/accounts\/acc1\/ai\/run\//);
  assert.equal(JSON.parse(vu.init.body).messages[0].role, "system");

  // Réponse trop longue bornée ; réponse vide refusée.
  const long = creerCloudflare({ token: CF, accountId: "a", fetch: ok({ result: { response: "x".repeat(5000) } }) });
  assert.equal((await long.complete(req)).length, 2000);
  await assert.rejects(creerCloudflare({ token: CF, accountId: "a", fetch: ok({ result: {} }) }).complete(req), (e) => e.code === "reponse_vide");

  // Erreurs : jamais le corps de réponse, jamais la clé.
  const e1 = await creerAnthropic({ apiKey: KEY, fetch: ko(502) }).complete(req).catch((e) => e);
  assert.ok(e1 instanceof ErreurFournisseur);
  assert.equal(e1.code, "http_502");
  assert.ok(!e1.message.includes("SECRET-DANS-LA-REPONSE") && !e1.message.includes(KEY));
  const e2 = await creerAnthropic({ apiKey: KEY, fetch: async () => { throw new Error("connexion avec " + KEY); } }).complete(req).catch((e) => e);
  assert.equal(e2.code, "timeout_ou_reseau");
  assert.ok(!e2.message.includes(KEY));

  // Choix et repli.
  const env = { ANTHROPIC_API_KEY: KEY, CF_API_TOKEN: CF, CF_ACCOUNT_ID: "acc1" };
  assert.deepEqual(fournisseursDisponibles(env).map((p) => p.name), ["anthropic", "cloudflare"]);
  assert.deepEqual(fournisseursDisponibles({ CF_API_TOKEN: CF, CF_ACCOUNT_ID: "acc1" }).map((p) => p.name), ["cloudflare"]);
  assert.deepEqual(fournisseursDisponibles({ ...env, CHAT_FOURNISSEUR: "cloudflare" }).map((p) => p.name), ["cloudflare"]);
  assert.deepEqual(fournisseursDisponibles({ CHAT_FOURNISSEUR: "anthropic", CF_API_TOKEN: CF, CF_ACCOUNT_ID: "acc1" }), []);
  assert.deepEqual(fournisseursDisponibles({}), []);

  const journal = [];
  const r = await completerAvecRepli(
    fournisseursDisponibles(env, { fetch: async (url) => (url.includes("anthropic") ? ko(529)() : ok({ result: { response: "via repli" } })()) }),
    req, (l) => journal.push(l));
  assert.deepEqual(r, { texte: "via repli", fournisseur: "cloudflare" });
  assert.equal(journal.length, 1);
  assert.ok(journal.every((l) => !l.includes(KEY) && !l.includes("SECRET-DANS-LA-REPONSE")));

  const toutKo = await completerAvecRepli(fournisseursDisponibles(env, { fetch: ko(500) }), req, (l) => journal.push(l)).catch((e) => e);
  assert.equal(toutKo.code, "tous_en_echec");
  assert.ok(!toutKo.message.includes(KEY));
  assert.equal((await completerAvecRepli([], req).catch((e) => e)).code, "aucun_fournisseur");

  // Masquage.
  assert.equal(masquer(`clé ${KEY} et ${CF}`, [KEY, CF]), "clé *** et ***");
  assert.equal(masquer("abc", ["abc"]), "abc"); // secret trop court : non masqué (évite de détruire le texte)

  // Embeddings : contrat et bornes.
  const emb = creerEmbeddingCloudflare({ token: CF, accountId: "a", fetch: ok({ result: { data: [[0.1], [0.2]] } }) });
  assert.deepEqual(await emb.embed(["a", "b"]), [[0.1], [0.2]]);
  await assert.rejects(emb.embed([]), (e) => e.code === "entree_invalide");
  await assert.rejects(emb.embed(["a"]), (e) => e.code === "reponse_vide");

  // Voix : aucun fournisseur tant que la décision n'est pas prise.
  assert.equal(asrStub.disponible, false);
  assert.equal(ttsStub.disponible, false);
  await assert.rejects(asrStub.transcribe(), (e) => e.code === "non_disponible");
  await assert.rejects(ttsStub.synthesize(), (e) => e.code === "non_disponible");

  // Aucun secret en dur dans les adaptateurs.
  for (const f of fs.readdirSync(base)) assert.ok(!/(sk-ant|Bearer [A-Za-z0-9]{20,})/.test(fs.readFileSync(path.join(base, f), "utf8")), f);

  console.log("mairie-ai-providers : OK");
})().catch((e) => { console.error(e); process.exit(1); });
