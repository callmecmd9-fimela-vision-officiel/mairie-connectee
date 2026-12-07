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

const menu = [{ code: "1", parent_code: null, libelle: "Mes taxes", action: "TAXES", reponse: null }];
function reset(over = {}) {
  for (const k of ["taxes", "taxError"]) delete S[k];
  Object.assign(S, { cfg: { commune_id: "c1", actif: true, wa_phone_number_id: "pn1", notifications_actives: true, quota_quotidien: 2000, session_ttl_minutes: 30, message_accueil: "Bonjour", message_fallback: "?", wolof_actif: false }, menu, conv: null, convUpdates: [], msgUpdates: [], rpcCalls: [], consent: false, ...over });
  sent.length = 0;
}
async function post(msg, extra = {}) {
  const m = { id: "m" + Math.random(), from: "221770000001", ...msg, ...extra };
  const body = JSON.stringify({ entry: [{ changes: [{ value: { metadata: { phone_number_id: "pn1" }, ...(extra.user_id ? { contacts: [{ user_id: extra.user_id, profile: { name: "x" } }] } : {}), messages: [m] } }] }] });
  const sig = "sha256=" + nodeCrypto.createHmac("sha256", "appsecret").update(body).digest("hex");
  await handler(new Request("http://x", { method: "POST", headers: { "x-hub-signature-256": sig }, body })); await Promise.all(pending.splice(0));
}
const lst = id => ({ type: "interactive", interactive: { list_reply: { id } } });
const calls = n => S.rpcCalls.filter(c => c.name === n);
const out = () => sent.map(p => p.text?.body ?? p.interactive?.body?.text ?? "").join(" | ");
let fails = 0;
const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };

(async () => {
  reset({ taxes: [{ libelle: "Taxe de voirie", annee: 2026, montant: 15000, statut: "emise" }, { libelle: "Patente", annee: 2025, montant: 7500, statut: "en_attente_paiement" }] }); await post(lst("1"));
  ok(calls("assistant_taxes_a_payer")[0]?.args.p_tel === "221770000001" && calls("assistant_taxes_a_payer")[0]?.args.p_commune === "c1", "RPC appelée avec la commune et le numéro WhatsApp");
  ok(/Taxe de voirie 2026 : 15 000 FCFA \(à payer\)/.test(out()) && /Patente 2025 : 7 500 FCFA \(paiement en cours\)/.test(out()), "lignes : libellé, année, montant, statut");
  ok(/Total : 22 500 FCFA/.test(out()) && /mairie/.test(out()), "total et renvoi à la mairie pour payer");
  reset({ taxes: [] }); await post(lst("1"));
  ok(/Aucune taxe à payer/.test(out()) && /numéro doit être celui déclaré/.test(out()), "aucune taxe : message neutre");
  reset({ taxError: "54000" }); await post(lst("1"));
  ok(/Trop de consultations/.test(out()), "plafond de la base : message clair");
  reset({ taxError: "XX000" }); await post(lst("1"));
  ok(/pas disponible/.test(out()) && !/XX000/.test(out()), "erreur technique : message neutre sans détail");
  reset(); await post({ type: "interactive", interactive: { list_reply: { id: "1" } }, from: undefined, user_id: "SN.ABC123def" }, { from: undefined, user_id: "SN.ABC123def" });
  ok(/partage son numéro/.test(out()) && calls("assistant_taxes_a_payer").length === 0, "sans numéro (BSUID) : refusé avant toute lecture");
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios taxes passent");
  process.exit(fails ? 1 : 0);
})();
