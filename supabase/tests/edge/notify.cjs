const nodeCrypto = require("crypto");
const KEY = nodeCrypto.randomBytes(32).toString("base64");
const env = { SUPABASE_URL: "http://x", SUPABASE_SERVICE_ROLE_KEY: "k", ASSISTANT_CRON_SECRET: "cronsecret", ASSISTANT_ENC_KEY: KEY };
let handler;
globalThis.Deno = { env: { get: k => env[k] }, serve: h => { handler = h; } };
const S = globalThis.__S = {};
let metaReply = { status: 200, body: { messages: [{ id: "wamid.OK" }] } };
const sent = [];
globalThis.fetch = async (url, init) => { if (globalThis.__throw) throw new TypeError("net"); sent.push({ url, body: JSON.parse(init.body) }); return { ok: metaReply.status < 300, status: metaReply.status, json: async () => metaReply.body }; };
require("./notify-bundle.cjs");
const crypt = require("./crypto.cjs"); // même module partagé
let fails = 0; const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };
const res = () => S.rpc.filter(r => r.name === "assistant_notification_resultat").map(r => `${r.a.p_statut}:${r.a.p_erreur ?? ""}`);

async function run(over = {}, reply) {
  const aad = "c1:" + "h".repeat(64);
  Object.assign(S, { rpc: [], cfgUpdates: [], errors: [], token: "TOKEN", limited: false,
    cfg: { actif: true, notifications_actives: true, wa_phone_number_id: "pn1", quota_notifications: 500 },
    modeles: [{ usage: "STATUT_DEMANDE", nom_meta: "suivi_statut_demande_v1", langue: "fr", statut: "APPROVED" }],
    contact: { commune_id: "c1", contact_hash: "h".repeat(64), consentement: "accepte", msisdn_chiffre: await crypt.encryptField("221770000001", aad) },
    batch: [{ id: "n1", commune_id: "c1", contact_id: "k1", usage: "STATUT_DEMANDE", variables: ["Commune", "FIM-2026-000123", "Prête\nà retirer"], tentatives: 1 }], ...over });
  sent.length = 0; metaReply = reply ?? { status: 200, body: { messages: [{ id: "wamid.OK" }] } };
  const r = await handler(new Request("http://x", { method: "POST", headers: { "x-cron-secret": "cronsecret" } }));
  return r;
}
(async () => {
  let r = await handler(new Request("http://x", { method: "POST" })); ok(r.status === 401, "sans secret : 401");
  r = await handler(new Request("http://x", { method: "POST", headers: { "x-cron-secret": "faux" } })); ok(r.status === 401, "mauvais secret : 401");
  r = await handler(new Request("http://x", { method: "GET", headers: { "x-cron-secret": "cronsecret" } })); ok(r.status === 405, "GET : 405");

  await run();
  ok(sent.length === 1 && sent[0].body.to === "221770000001" && sent[0].body.type === "template", "envoi d'un modèle au numéro déchiffré");
  ok(sent[0].body.template.name === "suivi_statut_demande_v1" && sent[0].body.template.language.code === "fr", "bon modèle et bonne langue");
  ok(sent[0].body.template.components[0].parameters[2].text === "Prête à retirer", "retour à la ligne retiré du paramètre");
  ok(res()[0] === "envoye:", "résultat : envoyé");
  ok(S.rpc.find(r => r.name === "assistant_notification_resultat").a.p_wa_message_id === "wamid.OK", "identifiant WhatsApp conservé");

  await run({ contact: { consentement: "retire", msisdn_chiffre: null } });
  ok(sent.length === 0 && res()[0] === "annule:consentement_absent", "consentement retiré : aucun envoi");
  await run({ modeles: [{ usage: "STATUT_DEMANDE", nom_meta: "x", langue: "fr", statut: "REJECTED" }] });
  ok(sent.length === 0 && res()[0] === "annule:modele_non_approuve", "modèle refusé : annulé");
  await run({ modeles: [{ usage: "STATUT_DEMANDE", nom_meta: "x", langue: "fr", statut: "PENDING" }] });
  ok(sent.length === 0 && res()[0] === "differe:modele_en_attente", "modèle en attente : différé");
  await run({ cfg: { actif: true, notifications_actives: false, wa_phone_number_id: "pn1", quota_notifications: 5 } });
  ok(sent.length === 0 && res()[0] === "differe:notifications_inactives", "alertes désactivées : différé");
  await run({ limited: true });
  ok(sent.length === 0 && res()[0] === "differe:quota_notifications", "quota dépassé : différé");
  await run({ token: null });
  ok(sent.length === 0 && res()[0] === "differe:token_absent", "token absent : différé");
  await run({ contact: { commune_id: "c1", contact_hash: "x".repeat(64), consentement: "accepte", msisdn_chiffre: await crypt.encryptField("221770000001", "c1:" + "h".repeat(64)) } });
  ok(sent.length === 0 && res()[0] === "echec:dechiffrement", "chiffré copié sur un autre contact : échec, aucun envoi");

  await run({}, { status: 429, body: { error: { code: 130429 } } });
  ok(res()[0] === "retry:meta_130429", "limite de débit Meta : retry");
  await run({}, { status: 400, body: { error: { code: 131026 } } });
  ok(res()[0] === "echec:meta_131026", "destinataire injoignable : échec définitif");
  await run({}, { status: 503, body: {} });
  ok(res()[0] === "retry:meta_503", "erreur 5xx : retry");
  await run({}, { status: 401, body: {} });
  ok(res()[0] === "differe:token_invalide" && S.cfgUpdates.some(u => u.actif === false), "token révoqué : assistant désactivé, envoi différé");
  // Lot 10 : erreur OAuth 190 renvoyée avec un statut HTTP autre que 401 = token révoqué aussi
  await run({}, { status: 400, body: { error: { code: 190 } } });
  ok(res()[0] === "differe:token_invalide" && S.cfgUpdates.some(u => u.actif === false), "erreur OAuth 190 (HTTP 400) : assistant désactivé");
  // Lot 10 : utilisateur ayant masqué son numéro (BSUID) -> « recipient » et non « to »
  await run({ contact: { commune_id: "c1", contact_hash: "h".repeat(64), consentement: "accepte", msisdn_chiffre: await crypt.encryptField("SN.ABC123def", "c1:" + "h".repeat(64)) } });
  ok(sent.length === 1 && sent[0].body.recipient === "SN.ABC123def" && sent[0].body.to === undefined, "BSUID : envoi par « recipient »");
  globalThis.__throw = true; r = await run(); globalThis.__throw = false;
  ok(r.status === 200 && res().some(x => x.startsWith("retry:worker_TypeError")), "coupure réseau : retry enregistré, le lot ne plante pas");
  ok(S.errors.every(c => !/\d{9,}/.test(c)), "aucun numéro dans les codes d'erreur journalisés");
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios passent"); process.exit(fails ? 1 : 0);
})();
