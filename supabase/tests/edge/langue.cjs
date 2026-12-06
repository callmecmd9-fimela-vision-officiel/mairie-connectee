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
const menu = [
  { code: "1", parent_code: null, libelle: "Suivi", action: "SUIVI_DEMANDE", reponse: null, libelle_wo: "Topp laaj", reponse_wo: null },
  { code: "2", parent_code: null, libelle: "Horaires", action: "HORAIRES", reponse: null, libelle_wo: null, reponse_wo: null },
  { code: "3", parent_code: null, libelle: "Rendez-vous", action: "RDV", reponse: null }
];
const exp = () => new Date(Date.now() + 3600e3).toISOString();
function reset(over = {}, cfgOver = {}) {
  Object.assign(S, { cfg: { commune_id: "c1", actif: true, wa_phone_number_id: "pn1", notifications_actives: true, quota_quotidien: 2000, session_ttl_minutes: 30, message_accueil: "Bonjour", message_fallback: "?", message_accueil_wo: "Asalaa maalekum", horaires: "8h-17h", horaires_wo: null, wolof_actif: true, ...cfgOver }, menu, conv: null, convUpdates: [], msgUpdates: [], rpcCalls: [], consent: false, failOptOut: false, failOptIn: false, failRekey: false, dupMsg: false, limitStop: false, ...over });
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
const out = () => sent.map(p => p.text?.body ?? p.interactive?.body?.text ?? "").join(" | ");
const last = () => sent[sent.length - 1];
const rows = p => p.interactive?.action?.sections?.[0]?.rows?.map(r => r.title) ?? [];
let fails = 0;
const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };

(async () => {
  reset({}, { wolof_actif: false }); await post(text("menu"));
  ok(!sent.some(p => p.interactive?.action?.buttons?.some(b => b.reply.id === "LANG_WO")), "wolof inactif : aucun choix de langue proposé");
  reset({}, { wolof_actif: false }); await post(btn("LANG_WO"));
  ok(S.conv.langue === "fr" && !/Baax na/.test(out()), "wolof inactif : LANG_WO ignoré, reste en français");
  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "wo", expire_at: exp() } }, { wolof_actif: false }); await post(text("menu"));
  ok(last().interactive.action.button === "Choisir" && rows(last())[0] === "Suivi", "wolof désactivé après coup : retour au français");

  reset(); await post(text("bonjour"));
  ok(sent.some(p => p.interactive?.action?.buttons?.map(b => b.reply.id).join() === "LANG_FR,LANG_WO"), "premier contact : boutons Français / Wolof");
  ok(rows(last())[0] === "Suivi", "premier contact : le menu suit en français");

  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "fr", expire_at: exp() } }); await post(btn("LANG_WO"));
  ok(S.conv.langue === "wo", "LANG_WO : langue enregistrée");
  ok(/dinaa tontu ci wolof/.test(out()), "LANG_WO : confirmation en wolof");
  ok(last().interactive.action.button === "Tànn" && rows(last())[0] === "Topp laaj" && rows(last())[1] === "Horaires", "menu wolof : libellé traduit, sinon français");
  ok(last().interactive.body.text === "Asalaa maalekum", "accueil wolof de la commune utilisé");

  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "wo", expire_at: exp() } }); await post(btn("2"));
  ok(out() === "8h-17h", "horaires : repli sur le français sans traduction");
  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "wo", expire_at: exp() } }); await post(text("français"));
  ok(S.conv.langue === "fr" && /en français/.test(out()), "mot « français » : retour au français");
  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "fr", expire_at: exp() } }); await post(text("Wolof"));
  ok(S.conv.langue === "wo", "mot « wolof » : bascule");
  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "fr", expire_at: exp() } }); await post(text("langue"));
  ok(last().interactive.action.buttons.length === 2 && S.conv.langue === "fr", "mot « langue » : propose le choix sans changer");

  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "wo", expire_at: exp() } }); await post(btn("1"));
  ok(/nimero toppandoo/.test(out()), "suivi en wolof : question de référence");
  reset({ conv: { id: "conv1", etat: "ATTENTE_REFERENCE", contexte: {}, langue: "wo", expire_at: exp() } }); await post(text("abc"));
  ok(/Nimero bi baaxul/.test(out()), "référence invalide en wolof");

  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "wo", expire_at: exp() } }); await post(text("STOP"));
  ok(/doo jot yëgle/.test(out()) && /vous ne recevrez plus/.test(out()), "STOP : confirmation wolof ET française");
  reset({ conv: { id: "conv1", etat: "RDV_NOM", contexte: { rdv: { service: "maire", date: "2026-12-10", heure: "09:00" } }, langue: "fr", expire_at: exp() } }); await post(text("Wolof"));
  ok(S.conv.langue === "fr" && S.conv.etat === "RDV_MOTIF", "saisie du nom « Wolof » en cours de RDV : pas de bascule");

  reset({ conv: { id: "conv1", etat: "ACCUEIL", contexte: {}, langue: "wo", expire_at: exp() } }); await post(text("zzz"));
  ok(S.msgUpdates.some(m => m.action === "NON_COMPRIS"), "message non compris compté en wolof aussi");
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios langue passent");
  process.exit(fails ? 1 : 0);
})();
