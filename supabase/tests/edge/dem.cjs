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

const menu = [{ code: "1", parent_code: null, libelle: "Suivi", action: "SUIVI_DEMANDE", reponse: null }, { code: "2", parent_code: null, libelle: "Démarrer une demande", action: "DEMANDE", reponse: null, libelle_wo: "Tambali laaj" }];
function reset(over = {}) {
  for (const k of ["demListe", "demInfo", "demError", "limitRdv", "dupMsg"]) delete S[k];
  Object.assign(S, { cfg: { commune_id: "c1", actif: true, wa_phone_number_id: "pn1", notifications_actives: true, quota_quotidien: 2000, session_ttl_minutes: 30, message_accueil: "Bonjour", message_fallback: "?", wolof_actif: false }, menu, conv: null, convUpdates: [], msgUpdates: [], rpcCalls: [], consent: false, ...over });
  sent.length = 0;
}
async function post(msg, from = "221770000001") {
  const body = JSON.stringify({ entry: [{ changes: [{ value: { metadata: { phone_number_id: "pn1" }, messages: [{ id: "m" + Math.random(), from, ...msg }] } }] }] });
  const sig = "sha256=" + nodeCrypto.createHmac("sha256", "appsecret").update(body).digest("hex");
  const r = await handler(new Request("http://x", { method: "POST", headers: { "x-hub-signature-256": sig }, body }));
  await Promise.all(pending.splice(0)); return r.status;
}
const text = t => ({ type: "text", text: { body: t } });
const btn = id => ({ type: "interactive", interactive: { button_reply: { id } } });
const lst = id => ({ type: "interactive", interactive: { list_reply: { id } } });
const calls = n => S.rpcCalls.filter(c => c.name === n);
const out = () => sent.map(p => p.text?.body ?? p.interactive?.body?.text ?? "").join(" | ");
const rows = () => sent.flatMap(p => p.interactive?.action?.sections?.flatMap(s => s.rows) ?? []);
const ATT = (etat, contexte = {}) => ({ conv: { id: "conv1", etat, contexte, expire_at: new Date(Date.now() + 3600e3).toISOString() } });
const last = () => S.convUpdates.at(-1);
const D0 = "00000000-0000-4000-8000-000000000000";
let fails = 0;
const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };

(async () => {
  reset(); await post(lst("2"));
  ok(rows().filter(r => r.id.startsWith("DEMD:")).length === 8 && rows().some(r => r.id === "DEMP:1") && rows().some(r => r.id === "0") && rows().length === 10 && last().etat === "DEM_CHOIX", "entrée : 8 démarches + Suite + Menu principal (10 lignes), état DEM_CHOIX");
  reset(ATT("DEM_CHOIX")); await post(lst("DEMP:1"));
  ok(rows().filter(r => r.id.startsWith("DEMD:")).length === 3 && !rows().some(r => r.id.startsWith("DEMP:")) && last().etat === "DEM_CHOIX", "page 2 : les 3 dernières, sans « Suite »");
  reset(ATT("DEM_CHOIX")); await post(lst("DEMP:99"));
  ok(rows().filter(r => r.id.startsWith("DEMD:")).length === 3, "page hors limites : ramenée à la dernière page");
  reset({ demListe: [] }); await post(lst("2"));
  ok(/pas disponible/.test(out()) && last().etat === "ACCUEIL", "aucune démarche : message, pas d'état de demande");
  // BSUID sans numéro
  reset();
  { const body = JSON.stringify({ entry: [{ changes: [{ value: { metadata: { phone_number_id: "pn1" }, contacts: [{ user_id: "SN.ABC123def", profile: { name: "x" } }], messages: [{ id: "mb" + Math.random(), user_id: "SN.ABC123def", type: "interactive", interactive: { list_reply: { id: "2" } } }] } }] }] });
    const sig = "sha256=" + nodeCrypto.createHmac("sha256", "appsecret").update(body).digest("hex");
    await handler(new Request("http://x", { method: "POST", headers: { "x-hub-signature-256": sig }, body })); await Promise.all(pending.splice(0)); }
  ok(/partage son numéro/.test(out()) && calls("assistant_demarches_liste").length === 0, "sans numéro (BSUID) : refusé avant toute liste");

  reset(ATT("DEM_CHOIX")); await post(lst("DEMD:" + D0));
  ok(/Pièces à fournir : Pièce d'identité/.test(out()) && /Délai : 48 h/.test(out()) && !/Frais/.test(out()) && /nom complet/.test(out()) && last().etat === "DEM_NOM" && last().contexte.dem.id === D0, "démarche choisie : informations, question du nom");
  reset(ATT("DEM_CHOIX")); await post(lst("DEMD:pas-un-uuid"));
  ok(calls("assistant_demarche_info").length === 0 && rows().length > 0, "identifiant falsifié : aucun appel, liste réaffichée");
  reset({ ...ATT("DEM_CHOIX"), demInfo: null }); await post(lst("DEMD:" + D0));
  ok(rows().some(r => r.id.startsWith("DEMD:")) && last().etat === "DEM_CHOIX", "démarche retirée entre-temps : liste réaffichée");

  reset(ATT("DEM_NOM", { dem: { id: D0, titre: "Acte" } })); await post(text("A"));
  ok(/2 à 120/.test(out()) && last().etat === "DEM_NOM", "nom trop court refusé");
  reset(ATT("DEM_NOM", { dem: { id: D0, titre: "Acte" } })); await post(text("Awa Ndiaye"));
  ok(last().etat === "DEM_MESSAGE" && last().contexte.dem.nom === "Awa Ndiaye", "nom accepté");
  reset(ATT("DEM_MESSAGE", { dem: { id: D0, titre: "Acte", nom: "Awa" } })); await post(text("abc"));
  ok(last().etat === "DEM_MESSAGE", "message trop court refusé");
  reset(ATT("DEM_MESSAGE", { dem: { id: D0, titre: "Acte", nom: "Awa" } })); await post(text("Je voudrais un acte de naissance"));
  ok(last().etat === "DEM_CONFIRM" && /Confirmez-vous/.test(out()) && /Awa/.test(out()), "récapitulatif avant envoi");
  reset(ATT("DEM_MESSAGE", { dem: { id: D0, titre: "Acte", nom: "Awa" } })); await post(lst("2"));
  ok(last().etat === "DEM_MESSAGE", "message non texte pendant la saisie : on reste à l'étape");

  const ctx = { dem: { id: D0, titre: "Acte", nom: "Awa", message: "Je voudrais un acte" } };
  reset(ATT("DEM_CONFIRM", ctx)); await post(btn("DEM_OK"));
  const c = calls("assistant_demande_creer")[0]?.args;
  ok(calls("assistant_demande_creer").length === 1 && c.p_contact === "221770000001" && c.p_demarche === D0 && c.p_nom === "Awa", "confirmation : RPC appelée avec le numéro WhatsApp");
  ok(/FIM-2026-000777/.test(out()) && sent.some(p => p.interactive?.action?.buttons?.some(b => b.reply.id === "SUIVRE:FIM-2026-000777")), "numéro de suivi renvoyé + bouton « Me prévenir »");
  ok(last().etat === "ACCUEIL" && !last().contexte.dem, "fin : brouillon effacé");
  reset(ATT("DEM_CONFIRM", ctx)); S.cfg.notifications_actives = false; await post(btn("DEM_OK"));
  ok(!sent.some(p => p.interactive?.action?.buttons), "alertes désactivées : pas de bouton « Me prévenir »");
  reset(ATT("DEM_CONFIRM", ctx)); await post(btn("DEM_NO"));
  ok(calls("assistant_demande_creer").length === 0 && last().etat === "ACCUEIL" && !last().contexte.dem, "annulation : aucune demande, brouillon effacé");
  reset(ATT("DEM_CONFIRM", ctx)); await post(text("oui"));
  ok(calls("assistant_demande_creer").length === 0 && last().etat === "DEM_CONFIRM", "texte libre à la confirmation : pas de création");
  reset(ATT("DEM_CONFIRM", { dem: { id: D0, titre: "Acte" } })); await post(btn("DEM_OK"));
  ok(calls("assistant_demande_creer").length === 0, "brouillon incomplet : pas de création");
  reset({ ...ATT("DEM_CONFIRM", ctx), demError: "limite" }); await post(btn("DEM_OK"));
  ok(/cinq demandes/.test(out()) && last().etat === "ACCUEIL", "plafond de la base : message clair");
  reset({ ...ATT("DEM_CONFIRM", ctx), demError: "boom" }); await post(btn("DEM_OK"));
  ok(/pas disponible/.test(out()) && !/boom/.test(out()) && last().etat === "ACCUEIL", "erreur technique : message neutre sans détail");

  reset(ATT("DEM_NOM", { dem: { id: D0, titre: "Acte" } })); await post(text("menu"));
  ok(last().etat === "ACCUEIL" && !last().contexte.dem, "« menu » abandonne la demande");
  reset(ATT("DEM_NOM", { dem: { id: D0, titre: "Acte" } })); await post(btn("0"));
  ok(last().etat === "ACCUEIL" && !last().contexte.dem, "bouton Retour abandonne la demande");

  reset(ATT("DEM_CONFIRM", { dem: { id: D0, titre: "Acte", nom: "Awa", message: "Je voudrais un acte" } }));
  S.cfg.wolof_actif = true; S.conv.langue = "wo"; await post(btn("DEM_OK"));
  ok(/Nimero toppandoo/.test(out()), "parcours en wolof : confirmation en wolof");
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios demande passent");
  process.exit(fails ? 1 : 0);
})();
