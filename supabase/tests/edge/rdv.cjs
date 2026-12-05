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

const menu = [{ code: "1", parent_code: null, libelle: "Suivi", action: "SUIVI_DEMANDE", reponse: null }, { code: "2", parent_code: null, libelle: "Rendez-vous", action: "RDV", reponse: null }];
function reset(over = {}) {
  Object.assign(S, { cfg: { commune_id: "c1", actif: true, wa_phone_number_id: "pn1", notifications_actives: true, quota_quotidien: 2000, session_ttl_minutes: 30, message_accueil: "Bonjour", message_fallback: "?" }, menu, conv: null, convUpdates: [], msgUpdates: [], rpcCalls: [], consent: false, failOptOut: false, failOptIn: false, dupMsg: false, limitStop: false, ...over });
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
const lst = id => ({ type: "interactive", interactive: { list_reply: { id } } });
const calls = n => S.rpcCalls.filter(c => c.name === n);
const out = () => sent.map(p => p.text?.body ?? p.interactive?.body?.text ?? "").join(" | ");
const rows = () => sent.flatMap(p => p.interactive?.action?.sections?.flatMap(s => s.rows) ?? []);
const bs = { from: "", user_id: "SN.ABC123def" };
const ATT = (etat, contexte = {}) => ({ conv: { id: "conv1", etat, contexte, expire_at: new Date(Date.now() + 3600e3).toISOString() } });
const last = () => S.convUpdates.at(-1);
let fails = 0;
const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };

const R = o => { for (const k of ["rdvListe", "rdvError", "rdvJours", "rdvAnnuler", "limitRdv", "planning", "dupMsg"]) delete S[k]; reset(o); };
(async () => {
  // 1. Entrée dans le parcours
  R(); await post(lst("2"));
  ok(rows().some(r => r.id === "RDVS:secretariat") && rows().some(r => r.id === "RDVL") && last()?.etat === "RDV_SERVICE", "menu Rendez-vous : liste des services, état RDV_SERVICE");
  R(); await post({ ...bs, ...lst("2") });
  ok(!rows().some(r => String(r.id).startsWith("RDVS:")) && /numéro de téléphone/.test(out()), "BSUID seul : pas de réservation sans numéro, message explicatif");
  R({ planning: false }); await post(lst("2"));
  ok(/pas disponible/.test(out()) && last()?.etat !== "RDV_SERVICE", "aucun planning actif : rendez-vous indisponible");

  // 2. Parcours complet jusqu'à la confirmation
  R(ATT("RDV_SERVICE", { rdv: {} })); await post(lst("RDVS:secretariat"));
  ok(rows().filter(r => String(r.id).startsWith("RDVD:")).length === 2 && last()?.etat === "RDV_DATE" && last()?.contexte?.rdv?.service === "secretariat", "service choisi : jours libres proposés");
  R(ATT("RDV_DATE", { rdv: { service: "secretariat" } })); await post(lst("RDVD:2026-12-10"));
  ok(rows().some(r => r.id === "RDVH:09:00") && last()?.etat === "RDV_HEURE" && last()?.contexte?.rdv?.date === "2026-12-10", "jour choisi : créneaux libres proposés");
  R(ATT("RDV_HEURE", { rdv: { service: "secretariat", date: "2026-12-10" } })); await post(lst("RDVH:09:00"));
  ok(/nom complet/.test(out()) && last()?.etat === "RDV_NOM" && last()?.contexte?.rdv?.heure === "09:00", "heure choisie : nom demandé");
  const full = { service: "secretariat", date: "2026-12-10", heure: "09:00" };
  R(ATT("RDV_NOM", { rdv: full })); await post(text("A"));
  ok(/nom complet/.test(out()) && last()?.etat === "RDV_NOM", "nom trop court : redemandé, même étape");
  R(ATT("RDV_NOM", { rdv: full })); await post(text("Awa Diop"));
  ok(/objet de votre visite/.test(out()) && last()?.etat === "RDV_MOTIF" && last()?.contexte?.rdv?.nom === "Awa Diop", "nom saisi : objet demandé");
  R(ATT("RDV_MOTIF", { rdv: { ...full, nom: "Awa Diop" } })); await post(text("Extrait de naissance"));
  ok(sent.some(p => p.interactive?.action?.buttons?.[0]?.reply?.id === "RDV_OK") && /Awa Diop/.test(out()) && /seul rendez-vous/.test(out()) && last()?.etat === "RDV_CONFIRM", "récapitulatif avec mention de la finalité et boutons Confirmer / Annuler");
  const conf = { ...full, nom: "Awa Diop", motif: "Extrait de naissance" };
  R(ATT("RDV_CONFIRM", { rdv: conf })); await post(btn("RDV_OK"));
  const c = calls("assistant_rdv_creer")[0];
  ok(!!c && c.args.p_commune === "c1" && c.args.p_contact === "221770000001" && c.args.p_date === "2026-12-10" && c.args.p_heure === "09:00" && c.args.p_nom === "Awa Diop", "confirmation : demande créée pour la bonne commune, le numéro WhatsApp et le créneau");
  ok(/RDV-TEST1/.test(out()) && /en attente/.test(out()), "confirmation : référence donnée, demande dite « en attente »");
  ok(last()?.etat === "ACCUEIL" && !("rdv" in (last()?.contexte ?? {})), "fin du parcours : brouillon (nom, objet) effacé de la conversation");

  // 3. Erreurs et garde-fous
  R({ ...ATT("RDV_CONFIRM", { rdv: conf }), rdvError: "creneau" }); await post(btn("RDV_OK"));
  ok(/vient d'être pris/.test(out()) && rows().some(r => String(r.id).startsWith("RDVD:")) && last()?.etat === "RDV_DATE" && !last()?.contexte?.rdv?.heure, "créneau pris entre-temps : jours reproposés");
  R({ ...ATT("RDV_CONFIRM", { rdv: conf }), rdvError: "limite" }); await post(btn("RDV_OK"));
  ok(/trois demandes/.test(out()) && last()?.etat === "ACCUEIL", "limite de demandes en attente : message clair");
  R({ ...ATT("RDV_CONFIRM", { rdv: conf }), rdvError: "autre" }); await post(btn("RDV_OK"));
  ok(/pas disponible/.test(out()) && !out().includes("RDV-TEST1"), "erreur inattendue : aucun faux numéro de rendez-vous");
  R({ ...ATT("RDV_CONFIRM", { rdv: conf }), limitRdv: true }); await post(btn("RDV_OK"));
  ok(calls("assistant_rdv_creer").length === 0 && /Trop de tentatives/.test(out()), "trop de tentatives par heure : aucune création");
  R(ATT("RDV_CONFIRM", { rdv: conf })); await post(btn("RDV_NO"));
  ok(calls("assistant_rdv_creer").length === 0 && last()?.etat === "ACCUEIL", "Annuler : rien n'est envoyé à la mairie");
  R(ATT("RDV_CONFIRM", { rdv: conf })); await post(text("peut-être"));
  ok(calls("assistant_rdv_creer").length === 0 && last()?.etat === "RDV_CONFIRM", "texte libre à l'étape de confirmation : pas de création");
  R(ATT("RDV_NOM", { rdv: full })); await post(text("menu"));
  ok(calls("assistant_rdv_creer").length === 0 && last()?.etat === "ACCUEIL" && !("rdv" in (last()?.contexte ?? {})), "« menu » en cours de parcours : abandon, brouillon effacé");
  R(ATT("RDV_SERVICE", { rdv: {} })); await post(lst("RDVH:09:00"));
  ok(calls("assistant_rdv_heures").length === 0 && rows().some(r => String(r.id).startsWith("RDVS:")), "réponse d'une autre étape rejouée : ignorée, services reproposés");
  R(ATT("RDV_SERVICE", { rdv: {} })); await post(lst("RDVS:pirate"));
  ok(calls("assistant_rdv_dates").length === 0, "service inconnu : refusé avant tout appel base");
  R(ATT("RDV_DATE", { rdv: { service: "secretariat" } })); await post(lst("RDVD:2026-12-10'; drop table x;--"));
  ok(calls("assistant_rdv_heures").length === 0, "date mal formée : refusée avant tout appel base");
  R({ ...ATT("RDV_SERVICE", { rdv: {} }), rdvJours: [] }); await post(lst("RDVS:maire"));
  ok(/Aucun créneau/.test(out()) && last()?.etat === "ACCUEIL", "aucun jour libre : message, retour à l'accueil");

  // 4. Mes rendez-vous et annulation
  R({ ...ATT("RDV_SERVICE", { rdv: {} }), rdvListe: [{ numero: "RDV-A1", service: "maire", jour: "2026-12-10", heure: "09:00:00", statut: "demandee" }] }); await post(lst("RDVL"));
  ok(rows().some(r => r.id === "RDVA:RDV-A1") && last()?.etat === "RDV_ANNULER" && calls("assistant_rdv_liste")[0]?.args.p_contact === "221770000001", "Mes rendez-vous : liste du numéro, choix pour annuler");
  R(ATT("RDV_ANNULER", { rdv: {} })); await post(lst("RDVA:RDV-A1"));
  const an = calls("assistant_rdv_annuler")[0];
  ok(an?.args.p_numero === "RDV-A1" && an.args.p_contact === "221770000001" && /annulé/.test(out()), "annulation : numéro de rendez-vous ET numéro WhatsApp transmis à la base");
  R({ ...ATT("RDV_ANNULER", { rdv: {} }), rdvAnnuler: false }); await post(lst("RDVA:RDV-A1"));
  ok(/introuvable/.test(out()), "annulation refusée par la base : message neutre");
  R(ATT("RDV_SERVICE", { rdv: {} })); await post(lst("RDVL"));
  ok(/aucun rendez-vous/.test(out()), "aucun rendez-vous à venir : message clair");
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios RDV passent");
  process.exit(fails ? 1 : 0);
})();
