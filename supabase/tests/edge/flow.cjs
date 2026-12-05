const nodeCrypto = require("crypto");
const path = require("path");
const env = { SUPABASE_URL: "http://x", SUPABASE_SERVICE_ROLE_KEY: "k", WA_APP_SECRET: "appsecret", WA_VERIFY_TOKEN: "vt", ASSISTANT_HASH_KEY: "k1-" + "a".repeat(40), ASSISTANT_ENC_KEY: nodeCrypto.randomBytes(32).toString("base64") };
let handler; const pending = [];
globalThis.Deno = { env: { get: k => env[k] }, serve: h => { handler = h; } };
globalThis.EdgeRuntime = { waitUntil: p => pending.push(p) };
const S = globalThis.__STATE = {};
const sent = [];
globalThis.fetch = async (url, init) => { sent.push(JSON.parse(init.body)); return { ok: true, status: 200, json: async () => ({}) }; };
require("./webhook.cjs");

const menu = [{ code: "1", parent_code: null, libelle: "Suivi", action: "SUIVI_DEMANDE", reponse: null }];
function reset(over = {}) {
  Object.assign(S, { cfg: { commune_id: "c1", actif: true, wa_phone_number_id: "pn1", notifications_actives: true, quota_quotidien: 2000, session_ttl_minutes: 30, message_accueil: "Bonjour", message_fallback: "?" }, menu, conv: null, convUpdates: [], msgUpdates: [], rpcCalls: [], consent: false, failOptOut: false, failOptIn: false, failRekey: false, dupMsg: false, limitStop: false, ...over });
  sent.length = 0;
}
async function post(msg) {
  const body = JSON.stringify({ entry: [{ changes: [{ value: { metadata: { phone_number_id: "pn1" }, messages: [{ id: "m" + Math.random(), from: "221770000001", ...msg }] } }] }] });
  const sig = "sha256=" + nodeCrypto.createHmac("sha256", "appsecret").update(body).digest("hex");
  const r = await handler(new Request("http://x", { method: "POST", headers: { "x-hub-signature-256": sig }, body }));
  await Promise.all(pending.splice(0)); return r.status;
}
const text = t => ({ type: "text", text: { body: t } });
const btn = id => ({ type: "interactive", interactive: { button_reply: { id } } });
const calls = n => S.rpcCalls.filter(c => c.name === n);
const out = s => sent.map(p => p.text?.body ?? p.interactive?.body?.text ?? "").join(" | ");
let fails = 0;
const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };

(async () => {
  // 1. STOP
  reset({ consent: true }); await post(text("STOP"));
  ok(calls("assistant_opt_out").length === 1, "STOP appelle assistant_opt_out");
  ok(/vous ne recevrez plus d'alertes/.test(out()), "STOP : confirmation envoyée");
  reset(); await post(text("stop svp"));
  ok(calls("assistant_opt_out").length === 1, "« stop svp » désabonne aussi");
  reset(); await post(text("je voudrais savoir si la mairie ouvre, stop ou pas"));
  ok(calls("assistant_opt_out").length === 0, "longue phrase contenant « stop » ne désabonne pas");
  reset({ failOptOut: true }); await post(text("STOP"));
  ok(!/vous ne recevrez plus/.test(out()), "STOP en échec base : pas de fausse confirmation");

  // 2. suivi réussi -> bouton « Me prévenir »
  reset({ conv: { id: "conv1", etat: "ATTENTE_REFERENCE", contexte: {}, expire_at: new Date(Date.now() + 3600e3).toISOString() } });
  await post(text("fim-2026-000123"));
  const bouton = sent.find(p => p.interactive?.type === "button");
  ok(!!bouton && bouton.interactive.action.buttons[0].reply.id === "SUIVRE:FIM-2026-000123", "après suivi : bouton SUIVRE:<ref> proposé");
  reset({ cfg: { ...S.cfg, notifications_actives: false }, conv: { id: "conv1", etat: "ATTENTE_REFERENCE", contexte: {}, expire_at: new Date(Date.now() + 3600e3).toISOString() } });
  S.cfg.notifications_actives = false; await post(text("FIM-2026-000123"));
  ok(!sent.some(p => p.interactive?.type === "button"), "alertes désactivées : aucun bouton proposé");

  // 3. SUIVRE sans consentement -> question de consentement + référence mémorisée
  reset(); await post(btn("SUIVRE:FIM-2026-000123"));
  ok(sent.some(p => p.interactive?.action?.buttons?.[0]?.reply?.id === "OPTIN_OUI"), "SUIVRE sans consentement : question posée");
  ok(S.convUpdates.at(-1)?.etat === "ATTENTE_CONSENTEMENT" && S.convUpdates.at(-1)?.contexte?.pending_ref === "FIM-2026-000123", "état ATTENTE_CONSENTEMENT + référence mémorisée");
  ok(calls("assistant_opt_in").length === 0, "aucun consentement enregistré avant la réponse");

  // 4. OPTIN_OUI juste après la question
  await post(btn("OPTIN_OUI"));
  const oi = calls("assistant_opt_in")[0];
  ok(!!oi && oi.args.p_msisdn_chiffre.startsWith("v1:") && !oi.args.p_msisdn_chiffre.includes("221770000001"), "OPTIN_OUI : numéro enregistré chiffré, jamais en clair");
  ok(calls("assistant_subscribe")[0]?.args.p_reference === "FIM-2026-000123", "OPTIN_OUI : abonnement à la référence mémorisée");
  ok(/c'est enregistré/.test(out()), "OPTIN_OUI : confirmation envoyée");

  // 5. OPTIN_OUI hors contexte (replay / session expirée)
  reset(); await post(btn("OPTIN_OUI"));
  ok(calls("assistant_opt_in").length === 0, "OPTIN_OUI sans question préalable : ignoré");
  reset({ conv: { id: "conv1", etat: "ATTENTE_CONSENTEMENT", contexte: { pending_ref: "FIM-2026-000123" }, expire_at: new Date(Date.now() - 1000).toISOString() } });
  await post(btn("OPTIN_OUI"));
  ok(calls("assistant_opt_in").length === 0, "OPTIN_OUI après expiration de session : ignoré");

  // 6. OPTIN_NON
  reset({ conv: { id: "conv1", etat: "ATTENTE_CONSENTEMENT", contexte: {}, expire_at: new Date(Date.now() + 3600e3).toISOString() } });
  await post(btn("OPTIN_NON"));
  ok(calls("assistant_opt_in").length === 0 && /ne recevrez pas/.test(out()), "OPTIN_NON : rien enregistré");

  // 7. SUIVRE sur une référence qui n'appartient pas au numéro
  reset(); await post(btn("SUIVRE:FIM-2026-999999"));
  ok(!sent.some(p => p.interactive?.action?.buttons?.[0]?.reply?.id === "OPTIN_OUI") && /Aucune demande/.test(out()), "SUIVRE sur la demande d'autrui : refusé, pas de consentement demandé");

  // 8. SUIVRE avec consentement déjà donné -> abonnement direct
  reset({ consent: true }); await post(btn("SUIVRE:FIM-2026-000123"));
  ok(calls("assistant_subscribe").length === 1 && /prévenu/.test(out()), "SUIVRE avec consentement existant : abonnement direct");

  // 9. Menu NOTIFICATIONS
  reset({ menu: [{ code: "5", parent_code: null, libelle: "Alertes", action: "NOTIFICATIONS", reponse: null }] }); S.menu = [{ code: "5", parent_code: null, libelle: "Alertes", action: "NOTIFICATIONS", reponse: null }];
  await post({ type: "interactive", interactive: { list_reply: { id: "5" } } });
  ok(sent.some(p => p.interactive?.action?.buttons?.[0]?.reply?.id === "OPTIN_OUI"), "menu NOTIFICATIONS : consentement demandé");

  // 10. Passage à un agent
  const humainMenu = [{ code: "4", parent_code: null, libelle: "Agent", action: "HUMAIN", reponse: null }];
  const enH = (over = {}) => ({ conv: { id: "conv1", etat: "HUMAIN", contexte: {}, expire_at: new Date(Date.now() + 3600e3).toISOString() }, handoffOpen: true, ...over });
  reset({ menu: humainMenu, handoffOpen: false }); S.menu = humainMenu;
  await post({ type: "interactive", interactive: { list_reply: { id: "4" } } });
  const ho = calls("assistant_handoff_open")[0];
  ok(!!ho && ho.args.p_msisdn_chiffre.startsWith("v1:") && !ho.args.p_msisdn_chiffre.includes("221770000001"), "HUMAIN : demande ouverte, numéro chiffré");
  ok(S.convUpdates.at(-1)?.etat === "HUMAIN" && new Date(S.convUpdates.at(-1).expire_at) - Date.now() > 20 * 3600e3, "HUMAIN : état agent, session de 24 h");
  ok(/agent de la mairie/.test(out()) && /30 jours/.test(out()), "HUMAIN : information du citoyen (conservation)");
  reset({ menu: humainMenu, failHandoff: true }); S.menu = humainMenu;
  await post({ type: "interactive", interactive: { list_reply: { id: "4" } } });
  ok(!/agent de la mairie/.test(out()), "HUMAIN en échec base : pas de fausse promesse");

  reset(enH()); await post(text("Bonjour, mon acte est bloqué"));
  const mi = calls("assistant_handoff_message_in")[0];
  ok(mi?.args.p_contenu === "Bonjour, mon acte est bloqué" && sent.length === 0, "message en échange agent : transmis, aucune réponse automatique");
  ok(S.convUpdates.at(-1)?.etat === "HUMAIN", "l'échange reste en état HUMAIN");
  reset(enH()); await post({ type: "image", image: {} });
  ok(mi && calls("assistant_handoff_message_in")[0]?.args.p_contenu === null && /texte/.test(out()), "message non texte : refusé poliment, rien stocké");
  reset(enH()); await post(text("Menu"));
  ok(calls("assistant_handoff_close").length === 1 && sent.some(p => p.interactive?.type === "list"), "« menu » : demande clôturée, retour au menu");
  reset(enH({ handoffOpen: false })); await post(text("encore là ?"));
  ok(sent.some(p => p.interactive?.type === "list"), "demande clôturée par l'agent : le citoyen revient au menu");
  reset(enH()); await post(text("stop"));
  ok(calls("assistant_opt_out").length === 1, "STOP pendant un échange : effacement demandé");
  // 11. Statistique « non compris »
  reset(); await post(text("blablabla"));
  ok(S.msgUpdates.at(-1)?.action === "NON_COMPRIS", "texte hors menu : action NON_COMPRIS");
  reset(); await post(text("menu"));
  ok(S.msgUpdates.at(-1)?.action === "MENU_PRINCIPAL", "« menu » : pas compté comme non compris");
  // 12. Robustesse : STOP répété, réactions
  reset({ consent: true }); S.limitStop = true; await post(text("STOP"));
  ok(calls("assistant_opt_out").length === 1 && !/vous ne recevrez plus/.test(out()), "STOP répété : effacement exécuté, confirmation limitée");
  S.limitStop = false;
  reset(); await post({ type: "reaction", reaction: { emoji: "👍" } });
  ok(sent.length === 0 && calls("assistant_rate_limit_hit").length === 0, "réaction : ignorée, aucune réponse");
  // 13. Lot 10 : identifiants WhatsApp (BSUID), messages système, réponse tapée, incident, taille
  const bs = { from: "", user_id: "SN.ABC123def" };
  reset(); await post({ ...bs, ...text("menu") });
  ok(sent.length > 0 && sent.every(p => p.recipient === "SN.ABC123def" && p.to === undefined), "BSUID seul (numéro masqué) : réponse envoyée par « recipient »");
  const ATT = (etat, contexte = {}) => ({ conv: { id: "conv1", etat, contexte, expire_at: new Date(Date.now() + 3600e3).toISOString() } });
  reset(ATT("ATTENTE_REFERENCE")); await post({ ...bs, ...text("FIM-2026-000123") });
  ok(calls("assistant_suivi").length === 0 && /numéro de téléphone/.test(out()), "BSUID seul : pas de suivi sans numéro vérifiable, message explicatif");
  reset(); await post({ ...bs, ...btn("SUIVRE:FIM-2026-000123") });
  ok(calls("assistant_suivi").length === 0 && !sent.some(p => p.interactive?.action?.buttons?.[0]?.reply?.id === "OPTIN_OUI"), "BSUID seul : pas d'abonnement à une demande non vérifiée");
  reset(); await post({ from: "221770000001", user_id: "SN.ABC123def", ...text("menu") });
  ok(calls("assistant_rate_limit_hit")[0]?.args.p_contact_hash.length === 64 && sent.every(p => p.to === "221770000001"), "numéro + BSUID : réponse au numéro, identité sur le BSUID");
  reset(); await post({ type: "system", system: { body: "User changed number" } });
  ok(sent.length === 0 && calls("assistant_rate_limit_hit").length === 0, "message système (changement de numéro) : ignoré");
  reset(ATT("ATTENTE_CONSENTEMENT", { pending_ref: "FIM-2026-000123" })); await post(text("Oui"));
  ok(calls("assistant_opt_in").length === 1, "« Oui » tapé après la question de consentement : consentement enregistré");
  reset(ATT("ATTENTE_CONSENTEMENT")); await post(text("non merci"));
  ok(calls("assistant_opt_in").length === 0 && /ne recevrez pas/.test(out()), "« non merci » tapé : rien enregistré");
  reset(); await post(text("oui"));
  ok(calls("assistant_opt_in").length === 0, "« oui » hors question de consentement : aucun effet");
  reset({ failOptOut: true }); await post(text("STOP"));
  ok(/incident technique/.test(out()) && !/vous ne recevrez plus/.test(out()), "incident de traitement : le citoyen est prévenu (sans fausse confirmation)");
  // 14. Lot 10 : idempotence (Meta peut livrer deux fois le même message)
  reset({ dupMsg: true }); await post(text("menu"));
  ok(sent.length === 0 && calls("assistant_rate_limit_hit").length === 0 && S.convUpdates.length === 0, "message déjà vu : aucune réponse, aucun décompte de limite ni de quota");
  reset({ dupMsg: true }); await post(text("STOP"));
  ok(sent.length === 0 && calls("assistant_opt_out").length === 0, "STOP livré deux fois : traité une seule fois, pas de seconde confirmation");
  reset(); await post(text("STOP"));
  ok(calls("assistant_opt_out").length === 1 && sent.length === 1 && S.msgUpdates.at(-1)?.action === "STOP", "STOP livré une fois : effacement, confirmation, message marqué traité");
  const big = "x".repeat(300_000);
  const r413 = await handler(new Request("http://x", { method: "POST", headers: { "x-hub-signature-256": "sha256=00" }, body: big }));
  ok(r413.status === 413, "corps démesuré : refusé (413) avant tout calcul");
  // 15. Lot 11 : empreinte versionnée et rotation de clé
  const K1 = env.ASSISTANT_HASH_KEY, K2 = "k2-" + "b".repeat(40), K3 = "k3-" + "c".repeat(40);
  const hm = (k, id = "221770000001") => nodeCrypto.createHmac("sha256", k).update("c1:" + id).digest("hex");
  reset(); await post(text("menu"));
  ok(calls("assistant_rekey_contact").length === 0 && calls("assistant_rate_limit_hit")[0]?.args.p_contact_hash === hm(K1), "une seule clé (v1) : empreinte inchangée, aucun appel de migration");
  env.ASSISTANT_HASH_KEY_V2 = K2; env.ASSISTANT_HASH_VERSION = "2";
  reset(); await post(text("menu"));
  const rk = calls("assistant_rekey_contact")[0];
  ok(calls("assistant_rekey_contact").length === 1 && rk.args.p_old_hash === hm(K1) && rk.args.p_new_hash === hm(K2) && rk.args.p_new_version === 2, "rotation v1 -> v2 : l'ancienne empreinte est migrée vers la nouvelle");
  ok(rk.args.p_msisdn_chiffre.startsWith("v1:") && !rk.args.p_msisdn_chiffre.includes("221770000001"), "migration : le numéro est rechiffré, jamais en clair");
  ok(calls("assistant_rate_limit_hit")[0]?.args.p_contact_hash === hm(K2), "après rotation : les limites utilisent la nouvelle empreinte");
  reset({ consent: true }); await post(text("STOP"));
  const iRk = S.rpcCalls.findIndex(c => c.name === "assistant_rekey_contact"), iOut = S.rpcCalls.findIndex(c => c.name === "assistant_opt_out");
  ok(iRk >= 0 && iRk < iOut && S.rpcCalls[iOut].args.p_contact_hash === hm(K2), "STOP après rotation : migration d'abord, puis effacement avec la nouvelle empreinte");
  reset({ failRekey: true }); await post(text("STOP"));
  ok(calls("assistant_opt_out").length === 0 && /incident technique/.test(out()), "migration en échec : rien n'est traité, le citoyen est prévenu");
  reset(ATT("ATTENTE_CONSENTEMENT", { pending_ref: "FIM-2026-000123" })); await post(btn("OPTIN_OUI"));
  ok(calls("assistant_opt_in")[0]?.args.p_hash_version === 2 && calls("assistant_opt_in")[0]?.args.p_contact_hash === hm(K2), "consentement après rotation : enregistré en version 2");
  env.ASSISTANT_HASH_KEY_V3 = K3;
  reset(); await post(text("menu"));
  ok(calls("assistant_rekey_contact").length === 2, "deux anciennes clés configurées : deux migrations");
  env.ASSISTANT_HASH_VERSION = "1"; delete env.ASSISTANT_HASH_KEY_V3;
  reset(); await post(text("menu"));
  ok(calls("assistant_rekey_contact")[0]?.args.p_old_hash === hm(K2) && calls("assistant_rekey_contact")[0]?.args.p_new_version === 1, "retour arrière v2 -> v1 possible");
  // configurations refusées : 500, aucun calcul d'empreinte faible
  const cfgRefusee = async (maj, nom) => {
    const sauve = { ...env }; Object.assign(env, maj);
    reset(); const st = await post(text("menu")); Object.keys(env).forEach(k => delete env[k]); Object.assign(env, sauve);
    ok(st === 500 && calls("assistant_rate_limit_hit").length === 0, nom);
  };
  await cfgRefusee({ ASSISTANT_HASH_VERSION: "3" }, "version courante sans clé : service refusé (500)");
  await cfgRefusee({ ASSISTANT_HASH_VERSION: "2", ASSISTANT_HASH_KEY_V2: "court" }, "clé trop courte : service refusé (500)");
  await cfgRefusee({ ASSISTANT_HASH_VERSION: "2", ASSISTANT_HASH_KEY_V2: K1 }, "deux versions avec la même clé : service refusé (500)");
  await cfgRefusee({ ASSISTANT_HASH_VERSION: "abc" }, "version illisible : service refusé (500)");
  delete env.ASSISTANT_HASH_KEY_V2; delete env.ASSISTANT_HASH_VERSION;
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios passent");
  process.exit(fails ? 1 : 0);
})();
