// Webhook WhatsApp Cloud API - assistant virtuel par commune (multi-tenant) - Lot 6 (consentement, STOP, alertes de suivi, passage à un agent)
// Réception (signature) -> accusé immédiat 200 -> traitement en arrière-plan (switch case) -> envoi
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { encryptField } from "../_shared/assistant-crypto.ts";
import { empreintes, hashConfig, hmacHex } from "../_shared/assistant-hash.ts";
import { destinataire, graphBase, identifiants, metaCode, serviceKey, tokenInvalide } from "../_shared/assistant-whatsapp.ts";

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void };

const supabase = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey());
const APP_SECRET = Deno.env.get("WA_APP_SECRET")!;
const VERIFY_TOKEN = Deno.env.get("WA_VERIFY_TOKEN")!;
// Version de l'API Graph : voir _shared/assistant-whatsapp.ts (surchargeable par WA_GRAPH_VERSION)
const GRAPH = graphBase();
const MAX_BODY = 256 * 1024; // un webhook Meta fait quelques Ko : on refuse le reste avant tout calcul
// ADAPTER : format de référence et devise propres à ton SaaS
const REF_RE = new RegExp(Deno.env.get("ASSISTANT_REF_REGEX") ?? "^FIM-\\d{4}-\\d{6}$", "i");
const CURRENCY = Deno.env.get("ASSISTANT_CURRENCY") ?? "FCFA";
const RETOUR = "0";
const MSG_REF_INVALIDE = "Référence invalide. Format attendu : FIM-AAAA-NNNNNN";
const MSG_REF_INCONNUE = "Aucune demande correspondante. Vérifiez la référence et le numéro utilisé.";
const enc = new TextEncoder();

// STOP : message court (3 mots maximum) dont le premier mot est un mot d'arrêt (« stop », « stop svp »).
// Accents, casse et ponctuation ignorés. Une longue phrase qui contient « stop » ne désabonne pas.
const STOP_WORDS = new Set(["STOP", "ARRET", "ARRETER", "DESABONNER", "DESABONNEMENT", "UNSUBSCRIBE"]);
const normStop = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toUpperCase().replace(/[^A-Z]/g, "");
function isStop(texte: string): boolean {
  const mots = texte.trim().split(/\s+/).filter(Boolean);
  return mots.length > 0 && mots.length <= 3 && STOP_WORDS.has(normStop(mots[0]));
}

// ADAPTER avec le juriste / DPO de la commune : finalité, conservation, droits
const MSG_STOP = "C'est noté : vous ne recevrez plus d'alertes et votre numéro a été supprimé de notre liste d'alertes. Écrivez « menu » pour continuer à utiliser l'assistant.";
const MSG_CONSENT =
  "🔔 Alertes de suivi\nLa mairie peut vous écrire sur WhatsApp quand le statut de votre demande change. " +
  "Pour cela, votre numéro est conservé (chiffré) jusqu'à la fin du suivi ou jusqu'à votre désabonnement. " +
  "Envoyez STOP à tout moment pour arrêter. Acceptez-vous ?";
const MSG_OPTIN_OK = "Merci, c'est enregistré. Vous serez prévenu(e) des changements de statut. Envoyez STOP à tout moment pour arrêter.";
const MSG_OPTIN_NON = "D'accord, vous ne recevrez pas d'alertes. Écrivez « menu » pour continuer.";
const MSG_ALERTES_INDISPONIBLES = "Les alertes de suivi ne sont pas disponibles pour le moment.";
const MSG_ALERTES_DEJA = "Vous recevez déjà les alertes de suivi. Envoyez STOP pour les arrêter.";
const MSG_HUMAIN_NON_TEXTE = "Seuls les messages texte sont transmis à l'agent. Écrivez « menu » pour revenir au menu.";
const MSG_ERREUR = "Désolé, un incident technique empêche de traiter votre message. Merci de réessayer dans quelques minutes.";
const MSG_SUIVI_SANS_NUMERO =
  "Pour protéger vos données, le suivi d'une demande n'est possible que depuis un compte WhatsApp qui partage son numéro de téléphone avec la mairie." +
  " Contactez la mairie ou choisissez « Parler à un agent ».";
const MSG_SUIVI_OK = "C'est fait : vous serez prévenu(e) des changements de cette demande. Envoyez STOP pour arrêter.";

// Prise de rendez-vous (lot 11)
const SERVICES_RDV: Record<string, string> = {
  secretariat: "Secrétariat",
  etat_civil: "État civil",
  maire: "Maire",
  technique: "Services techniques",
  finances: "Finances"
};
const MSG_RDV_SANS_NUMERO =
  "Pour réserver un rendez-vous, la mairie doit pouvoir vous joindre : cette fonction n'est possible que depuis un compte WhatsApp qui partage son numéro de téléphone." +
  " Contactez la mairie ou choisissez « Parler à un agent ».";
const MSG_RDV_INDISPONIBLE = "La prise de rendez-vous en ligne n'est pas disponible pour le moment. Contactez la mairie.";
const MSG_RDV_AUCUN_CRENEAU = "Aucun créneau n'est libre dans les trois prochaines semaines pour ce service. Contactez la mairie.";
const MSG_RDV_TROP = "Trop de tentatives de rendez-vous. Réessayez plus tard ou contactez la mairie.";
const dateCourte = (iso: string) => new Date(`${iso}T12:00:00Z`).toLocaleDateString("fr-FR", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });
const heureCourte = (h: string) => h.slice(0, 5).replace(":", "h");

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

type Cfg = Record<string, any>;
type Item = { code: string; parent_code: string | null; libelle: string; action: string; reponse: string | null };

// Journal d'erreurs : un code seulement, jamais de numéro ni de contenu
async function logError(communeId: string | null, code: string) {
  await supabase.from("assistant_erreurs").insert({ commune_id: communeId, code });
}

async function logErrorOnce(communeId: string, code: string, minutes: number) {
  const since = new Date(Date.now() - minutes * 60_000).toISOString();
  const { data } = await supabase
    .from("assistant_erreurs")
    .select("id")
    .eq("commune_id", communeId)
    .eq("code", code)
    .gt("created_at", since)
    .limit(1);
  if (!data?.length) await logError(communeId, code);
}

// Marque le message en échec pour supervision (statut seulement, aucun contenu)
// Complète la ligne de déduplication (statut, action, conversation) sans jamais faire échouer le traitement
async function setMsg(communeId: string, waMessageId: string, patch: Record<string, unknown>) {
  try {
    await supabase.from("assistant_messages").update(patch).eq("commune_id", communeId).eq("wa_message_id", waMessageId);
  } catch {
    /* journal en meilleur effort */
  }
}

async function markFailed(communeId: string, waMessageId: string) {
  try {
    await supabase.from("assistant_messages").update({ statut: "echec" }).eq("commune_id", communeId).eq("wa_message_id", waMessageId);
  } catch {
    // ignoré : la supervision ne doit jamais faire échouer le traitement
  }
}

async function hasConsent(communeId: string, contactHash: string): Promise<boolean> {
  const { data } = await supabase
    .from("assistant_contacts")
    .select("consentement")
    .eq("commune_id", communeId)
    .eq("contact_hash", contactHash)
    .maybeSingle();
  return data?.consentement === "accepte";
}

// Contrôle de propriété : même appel que le suivi (le numéro doit être celui de la demande)
// ADAPTER aux paramètres réels de la RPC suivi_public
// RPC assistant_suivi (migration lot 10) : même contrôle que suivi_public, restreint à la commune de l'assistant
async function suiviPublic(cfg: Cfg, ref: string, msisdn: string) {
  return await supabase.rpc("assistant_suivi", { p_commune: cfg.commune_id, p_num: ref, p_tel: msisdn });
}
async function refAppartient(cfg: Cfg, ref: string, msisdn: string): Promise<boolean> {
  const { data, error } = await suiviPublic(cfg, ref, msisdn);
  return !error && !!data?.message;
}

function fail(name: string): never {
  const e = new Error(name);
  e.name = name;
  throw e;
}

async function send(cfg: Cfg, to: string, payload: Record<string, unknown>): Promise<boolean> {
  // Token lu une seule fois par traitement (chaque lecture déchiffre le Vault)
  if (cfg._token === undefined) cfg._token = (await supabase.rpc("assistant_get_token", { p_commune: cfg.commune_id })).data ?? null;
  const token: string | null = cfg._token;
  if (!token) {
    await logErrorOnce(cfg.commune_id, "token_absent", 60);
    return false;
  }
  const res = await fetch(`${GRAPH}/${cfg.wa_phone_number_id}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({ messaging_product: "whatsapp", ...destinataire(to), ...payload }),
    signal: AbortSignal.timeout(10_000)
  });
  const codeMeta = res.ok ? 0 : await metaCode(res);
  if (tokenInvalide(res.status, codeMeta)) {
    // Token révoqué ou expiré : on coupe l'assistant et on prévient la mairie (alerte visible dans l'onglet Assistant)
    await supabase.from("assistant_configs").update({ actif: false }).eq("commune_id", cfg.commune_id);
    await logErrorOnce(cfg.commune_id, "token_invalide_assistant_desactive", 60);
    return false;
  }
  if (!res.ok) {
    await logErrorOnce(cfg.commune_id, `envoi_http_${codeMeta || res.status}`, 15);
    return false;
  }
  return true;
}

const sendText = (cfg: Cfg, to: string, body: string) => send(cfg, to, { type: "text", text: { body: body.slice(0, 1000) } });

const sendButtons = (cfg: Cfg, to: string, body: string, buttons: { id: string; title: string }[]) =>
  send(cfg, to, {
    type: "interactive",
    interactive: {
      type: "button",
      body: { text: body.slice(0, 1000) },
      action: { buttons: buttons.slice(0, 3).map(b => ({ type: "reply", reply: { id: b.id, title: b.title.slice(0, 20) } })) }
    }
  });

const sendConsent = (cfg: Cfg, to: string) =>
  sendButtons(cfg, to, MSG_CONSENT, [
    { id: "OPTIN_OUI", title: "Oui, j'accepte" },
    { id: "OPTIN_NON", title: "Non merci" }
  ]);

// Liste WhatsApp (10 lignes au plus ; titre 24 caractères, description 72)
function sendRows(cfg: Cfg, to: string, header: string, rows: { id: string; title: string; description?: string }[]) {
  return send(cfg, to, {
    type: "interactive",
    interactive: {
      type: "list",
      body: { text: header.slice(0, 1000) },
      action: {
        button: "Choisir",
        sections: [{ title: "Choix", rows: rows.slice(0, 10).map(r => ({ id: r.id, title: r.title.slice(0, 24), ...(r.description ? { description: r.description.slice(0, 72) } : {}) })) }]
      }
    }
  });
}

const RDV_RETOUR = { id: RETOUR, title: "↩ Menu principal" };
async function listeServicesRdv(cfg: Cfg, to: string) {
  return sendRows(cfg, to, "Rendez-vous en mairie : pour quel service ?", [
    ...Object.entries(SERVICES_RDV).map(([id, title]) => ({ id: `RDVS:${id}`, title })),
    { id: "RDVL", title: "Mes rendez-vous" },
    RDV_RETOUR
  ]);
}

function sendMenu(cfg: Cfg, to: string, items: Item[], header: string, withBack = false) {
  // 10 lignes maximum : on réserve une ligne au retour dans les sous-menus
  const rows = items.slice(0, withBack ? 9 : 10).map(i => ({ id: i.code, title: i.libelle }));
  if (withBack) rows.push({ id: RETOUR, title: "↩ Retour" });
  return send(cfg, to, {
    type: "interactive",
    interactive: {
      type: "list",
      body: { text: header.slice(0, 1000) },
      action: {
        button: "Choisir",
        sections: [{ title: "Menu", rows }]
      }
    }
  });
}

// phone : numéro si WhatsApp le partage (nécessaire au suivi de demande) ; bsuid : identifiant stable de l'utilisateur
// (obligatoire à terme : un utilisateur ayant adopté un nom d'utilisateur n'a plus de numéro dans le webhook)
async function handle(cfg: Cfg, msg: any, contacts?: any[]) {
  // Réactions (👍), stickers, messages système (changement de numéro ou de BSUID), etc. : aucune réponse
  if (["reaction", "sticker", "unsupported", "system"].includes(msg.type)) return;

  const { phone, bsuid } = identifiants(msg, contacts);
  const from = phone ?? bsuid; // destinataire des réponses : le numéro si connu, sinon le BSUID
  if (!from) return;
  // Identité de la conversation : le BSUID s'il existe (stable), sinon le numéro
  const hcfg = hashConfig();
  if (!hcfg) fail("hash_config_invalide");
  const emp = await empreintes(hcfg!, cfg.commune_id, (bsuid ?? phone)!);
  const contactHash = emp.hash;
  const hashVersion = emp.version;

  // Rotation de clé : si des lignes de ce citoyen existent encore sous une ancienne clé, elles sont migrées vers la clé courante
  // AVANT toute autre action (sinon un STOP ne trouverait pas le consentement). Sans effet (aucun appel) hors période de rotation.
  if (emp.anciens.length) {
    const chiffre = await encryptField(from, `${cfg.commune_id}:${contactHash}`);
    for (const a of emp.anciens) {
      const { error } = await supabase.rpc("assistant_rekey_contact", {
        p_commune: cfg.commune_id,
        p_old_hash: a.hash,
        p_new_hash: contactHash,
        p_new_version: hashVersion,
        p_msisdn_chiffre: chiffre
      });
      if (error) fail("rekey_echec");
    }
  }

  // 0. Idempotence : le wa_message_id est réservé AVANT toute action (STOP, limites, quota, réponse).
  //    Meta peut livrer deux fois le même message : le second passage s'arrête ici, sans doublon de réponse ni de décompte.
  const dup = await supabase.from("assistant_messages").insert({ commune_id: cfg.commune_id, wa_message_id: msg.id, direction: "in", type: msg.type });
  if (dup.error?.code === "23505") return;

  // 0 bis. STOP : traité avant toute limite ou quota, un désabonnement ne doit jamais être refusé
  if (msg.type === "text" && isStop(msg.text?.body ?? "")) {
    const { error } = await supabase.rpc("assistant_opt_out", { p_commune: cfg.commune_id, p_contact_hash: contactHash });
    if (error) fail("opt_out_echec"); // pas de confirmation si le numéro n'a pas été effacé
    // L'effacement est toujours exécuté ; la confirmation est limitée (3 par heure) pour qu'un STOP répété ne génère pas de messages en boucle
    const { data: tropDeStop } = await supabase.rpc("assistant_rate_limit_hit", { p_commune: cfg.commune_id, p_contact_hash: `stop:${contactHash}`, p_max: 3, p_window_seconds: 3600 });
    if (!tropDeStop) await sendText(cfg, from, MSG_STOP);
    await setMsg(cfg.commune_id, msg.id, { statut: "traite", action: "STOP" });
    return;
  }

  // 1. Limite par contact d'abord (le spam d'un numéro ne consomme pas le quota de la commune)
  const { data: limited } = await supabase.rpc("assistant_rate_limit_hit", { p_commune: cfg.commune_id, p_contact_hash: contactHash });
  if (limited) {
    await setMsg(cfg.commune_id, msg.id, { statut: "limite" });
    return;
  }

  // 2. Quota quotidien de la commune (disjoncteur contre les coûts et les attaques distribuées)
  const { data: quotaDepasse } = await supabase.rpc("assistant_rate_limit_hit", {
    p_commune: cfg.commune_id,
    p_contact_hash: "__commune__",
    p_max: cfg.quota_quotidien ?? 2000,
    p_window_seconds: 86400
  });
  if (quotaDepasse) {
    await logErrorOnce(cfg.commune_id, "quota_quotidien_depasse", 60);
    await setMsg(cfg.commune_id, msg.id, { statut: "quota" });
    return;
  }

  // 3. Conversation (état), réinitialisée si expirée
  const expire = new Date(Date.now() + cfg.session_ttl_minutes * 60_000).toISOString();
  let { data: conv } = await supabase
    .from("assistant_conversations")
    .select("*")
    .eq("commune_id", cfg.commune_id)
    .eq("contact_hash", contactHash)
    .maybeSingle();
  if (!conv) {
    const ins = await supabase
      .from("assistant_conversations")
      .insert({ commune_id: cfg.commune_id, contact_hash: contactHash, expire_at: expire })
      .select()
      .single();
    conv = ins.data;
    if (!conv) {
      // deux messages simultanés du même citoyen : l'autre traitement a créé la ligne, on la relit
      conv = (await supabase.from("assistant_conversations").select("*").eq("commune_id", cfg.commune_id).eq("contact_hash", contactHash).maybeSingle()).data;
    }
  } else if (new Date(conv.expire_at) < new Date()) {
    conv.etat = "ACCUEIL";
    conv.contexte = {}; // un sous-menu ou une référence mémorisés avant l'expiration ne doivent pas survivre
  }
  if (!conv) return;

  const { data: items } = await supabase
    .from("assistant_menu_items")
    .select("code,parent_code,libelle,action,reponse")
    .eq("commune_id", cfg.commune_id)
    .eq("actif", true)
    .order("ordre");
  const menu: Item[] = items ?? [];
  const root = menu.filter(i => !i.parent_code);

  let input: string =
    msg.type === "interactive"
      ? (msg.interactive?.list_reply?.id ?? msg.interactive?.button_reply?.id ?? "")
      : (msg.text?.body ?? "").trim();

  // Réponse tapée (« oui », « non merci ») à la question de consentement : même effet que les boutons
  if (conv.etat === "ATTENTE_CONSENTEMENT" && msg.type === "text") {
    const rep = input.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toUpperCase().replace(/[^A-Z]/g, "");
    if (["OUI", "ACCEPTE", "JACCEPTE"].includes(rep)) input = "OPTIN_OUI";
    else if (["NON", "NONMERCI"].includes(rep)) input = "OPTIN_NON";
  }

  let etat = "ACCUEIL";
  let action = "AUCUNE";
  let menuCourant: string | null = null; // code du sous-menu affiché, pour le bouton retour
  let pendingRef: string | null = null; // demande à suivre une fois le consentement obtenu
  let rdvCtx: Record<string, string> | null = null; // brouillon de rendez-vous (effacé dès la fin du parcours)

  // Échange avec un agent : les messages du citoyen lui sont transmis jusqu'à « menu » (ou clôture par l'agent)
  const motMenu = input.normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim().toLowerCase();
  let humain = false;
  if (conv.etat === "HUMAIN") {
    if (motMenu === "menu" || input === RETOUR) {
      await supabase.rpc("assistant_handoff_close", { p_commune: cfg.commune_id, p_contact_hash: contactHash });
    } else {
      const contenu = msg.type === "text" && input ? input : null;
      const { data: ouvert } = await supabase.rpc("assistant_handoff_message_in", { p_commune: cfg.commune_id, p_contact_hash: contactHash, p_contenu: contenu });
      humain = ouvert === true; // false : demande clôturée entre-temps, on revient au menu
      if (humain && !contenu) await sendText(cfg, from, MSG_HUMAIN_NON_TEXTE);
    }
  }

  if (humain) {
    action = "HUMAIN_MESSAGE";
    etat = "HUMAIN";
  } else if (input.startsWith("SUIVRE:")) {
    // Bouton « Me prévenir » proposé après un suivi réussi
    action = "SUIVRE";
    const ref = input.slice(7).toUpperCase();
    if (!cfg.notifications_actives) {
      await sendText(cfg, from, MSG_ALERTES_INDISPONIBLES);
    } else if (!REF_RE.test(ref) || !phone || !(await refAppartient(cfg, ref, phone))) {
      await sendText(cfg, from, MSG_REF_INCONNUE);
    } else if (await hasConsent(cfg.commune_id, contactHash)) {
      const { data: ok } = await supabase.rpc("assistant_subscribe", { p_commune: cfg.commune_id, p_contact_hash: contactHash, p_reference: ref });
      await sendText(cfg, from, ok ? MSG_SUIVI_OK : "Impossible d'ajouter cette demande aux alertes (limite atteinte).");
    } else {
      pendingRef = ref;
      etat = "ATTENTE_CONSENTEMENT";
      await sendConsent(cfg, from);
    }
  } else if (input === "OPTIN_OUI" || input === "OPTIN_NON") {
    // Une réponse au consentement n'est valable que juste après la question (état + session non expirée)
    action = input === "OPTIN_OUI" ? "OPTIN_OUI" : "OPTIN_NON";
    if (!cfg.notifications_actives || conv.etat !== "ATTENTE_CONSENTEMENT") {
      await sendMenu(cfg, from, root, cfg.message_accueil);
    } else if (input === "OPTIN_NON") {
      await sendText(cfg, from, MSG_OPTIN_NON);
    } else {
      const chiffre = await encryptField(from, `${cfg.commune_id}:${contactHash}`);
      const { error } = await supabase.rpc("assistant_opt_in", { p_commune: cfg.commune_id, p_contact_hash: contactHash, p_msisdn_chiffre: chiffre, p_hash_version: hashVersion });
      if (error) fail("opt_in_echec");
      const ref: string | undefined = conv.contexte?.pending_ref;
      if (ref && REF_RE.test(ref)) {
        await supabase.rpc("assistant_subscribe", { p_commune: cfg.commune_id, p_contact_hash: contactHash, p_reference: ref });
      }
      await sendText(cfg, from, MSG_OPTIN_OK);
    }
  } else if (typeof conv.etat === "string" && conv.etat.startsWith("RDV_") && input !== RETOUR && motMenu !== "menu") {
    // === Prise de rendez-vous : un état par étape, chaque réponse n'est valable que dans son étape ===
    action = "RDV";
    etat = conv.etat;
    const ctx: Record<string, string> = { ...(conv.contexte?.rdv ?? {}) };
    rdvCtx = ctx;
    const texte = msg.type === "text" ? input.replace(/\s+/g, " ").trim() : "";
    const abandon = () => {
      rdvCtx = null;
      etat = "ACCUEIL";
    };
    const proposerDates = async () => {
      const { data: jours } = await supabase.rpc("assistant_rdv_dates", { p_commune: cfg.commune_id, p_service: ctx.service });
      if (!jours?.length) {
        await sendText(cfg, from, MSG_RDV_AUCUN_CRENEAU);
        abandon();
        return;
      }
      await sendRows(cfg, from, `Rendez-vous ${SERVICES_RDV[ctx.service]} : quel jour ?`, [
        ...jours.map((j: any) => ({ id: `RDVD:${j.jour}`, title: dateCourte(j.jour) })).slice(0, 9),
        RDV_RETOUR
      ]);
      etat = "RDV_DATE";
    };
    if (conv.etat === "RDV_SERVICE") {
      if (input === "RDVL") {
        const { data: liste } = await supabase.rpc("assistant_rdv_liste", { p_commune: cfg.commune_id, p_contact: phone });
        if (!liste?.length) {
          await sendText(cfg, from, "Vous n'avez aucun rendez-vous à venir.");
          abandon();
        } else {
          await sendRows(cfg, from, "Vos rendez-vous à venir. Choisissez-en un pour l'annuler.", [
            ...liste.map((r: any) => ({
              id: `RDVA:${r.numero}`,
              title: `${dateCourte(r.jour)} ${heureCourte(r.heure ?? "00:00")}`,
              description: `${SERVICES_RDV[r.service] ?? r.service} · ${r.statut === "confirmee" ? "confirmé" : "en attente"} · annuler`
            })),
            RDV_RETOUR
          ]);
          etat = "RDV_ANNULER";
        }
      } else if (input.startsWith("RDVS:") && SERVICES_RDV[input.slice(5)]) {
        ctx.service = input.slice(5);
        await proposerDates();
      } else {
        await listeServicesRdv(cfg, from);
      }
    } else if (conv.etat === "RDV_ANNULER") {
      const num = input.startsWith("RDVA:") ? input.slice(5).toUpperCase() : "";
      const { data: ok } = num ? await supabase.rpc("assistant_rdv_annuler", { p_commune: cfg.commune_id, p_numero: num, p_contact: phone }) : { data: false };
      await sendText(cfg, from, ok ? "C'est fait : votre rendez-vous est annulé. La mairie en est informée." : "Ce rendez-vous est introuvable ou déjà annulé.");
      abandon();
    } else if (conv.etat === "RDV_DATE") {
      const jour = /^RDVD:(\d{4}-\d{2}-\d{2})$/.exec(input)?.[1];
      if (!jour || !ctx.service) {
        await proposerDates();
      } else {
        const { data: heures } = await supabase.rpc("assistant_rdv_heures", { p_commune: cfg.commune_id, p_service: ctx.service, p_date: jour });
        if (!heures?.length) {
          await proposerDates();
        } else {
          ctx.date = jour;
          await sendRows(cfg, from, `${dateCourte(jour)} : quelle heure ?`, [
            ...heures.map((h: any) => ({ id: `RDVH:${String(h.heure).slice(0, 5)}`, title: heureCourte(String(h.heure)) })),
            RDV_RETOUR
          ]);
          etat = "RDV_HEURE";
        }
      }
    } else if (conv.etat === "RDV_HEURE") {
      const h = /^RDVH:(\d{2}:\d{2})$/.exec(input)?.[1];
      if (!h || !ctx.date || !ctx.service) {
        await sendText(cfg, from, "Choisissez une heure dans la liste, ou écrivez « menu ».");
      } else {
        ctx.heure = h;
        await sendText(cfg, from, "Quel est votre nom complet ?");
        etat = "RDV_NOM";
      }
    } else if (conv.etat === "RDV_NOM") {
      if (texte.length < 2 || texte.length > 120) {
        await sendText(cfg, from, "Écrivez votre nom complet (2 à 120 caractères).");
      } else {
        ctx.nom = texte;
        await sendText(cfg, from, "En quelques mots, quel est l'objet de votre visite ?");
        etat = "RDV_MOTIF";
      }
    } else if (conv.etat === "RDV_MOTIF") {
      if (texte.length < 5 || texte.length > 300) {
        await sendText(cfg, from, "Décrivez l'objet de votre visite en quelques mots (5 à 300 caractères).");
      } else {
        ctx.motif = texte;
        await sendButtons(
          cfg,
          from,
          `Confirmez-vous cette demande ?\n${SERVICES_RDV[ctx.service]} · ${dateCourte(ctx.date)} à ${heureCourte(ctx.heure)}\nNom : ${ctx.nom}\nObjet : ${ctx.motif}\n` +
            "Ces informations et votre numéro sont transmis à la mairie pour ce seul rendez-vous. La mairie confirmera ensuite le créneau.",
          [
            { id: "RDV_OK", title: "Confirmer" },
            { id: "RDV_NO", title: "Annuler" }
          ]
        );
        etat = "RDV_CONFIRM";
      }
    } else if (conv.etat === "RDV_CONFIRM") {
      if (input === "RDV_NO") {
        await sendText(cfg, from, "D'accord, aucune demande n'a été envoyée. Écrivez « menu » pour continuer.");
        abandon();
      } else if (input !== "RDV_OK") {
        await sendText(cfg, from, "Appuyez sur « Confirmer » ou « Annuler », ou écrivez « menu ».");
      } else {
        const { data: trop } = await supabase.rpc("assistant_rate_limit_hit", { p_commune: cfg.commune_id, p_contact_hash: `rdv:${contactHash}`, p_max: 5, p_window_seconds: 3600 });
        if (trop) {
          await sendText(cfg, from, MSG_RDV_TROP);
          abandon();
        } else {
          const { data: numero, error } = await supabase.rpc("assistant_rdv_creer", {
            p_commune: cfg.commune_id,
            p_service: ctx.service,
            p_nom: ctx.nom,
            p_contact: phone,
            p_motif: ctx.motif,
            p_date: ctx.date,
            p_heure: ctx.heure
          });
          const motif = (error?.message ?? "").trim();
          if (!error && numero) {
            await sendText(
              cfg,
              from,
              `Votre demande de rendez-vous est enregistrée : ${SERVICES_RDV[ctx.service]}, ${dateCourte(ctx.date)} à ${heureCourte(ctx.heure)}.\nRéférence : ${numero}\n` +
                "Elle est en attente : la mairie la confirmera. Vous pouvez la retrouver ou l'annuler depuis « Rendez-vous » > « Mes rendez-vous »."
            );
            abandon();
          } else if (motif === "creneau") {
            await sendText(cfg, from, "Ce créneau vient d'être pris. Choisissez-en un autre.");
            delete ctx.heure;
            delete ctx.date;
            await proposerDates();
          } else if (motif === "limite") {
            await sendText(cfg, from, "Vous avez déjà trois demandes de rendez-vous en attente. Attendez la réponse de la mairie ou annulez-en une.");
            abandon();
          } else {
            if (motif !== "planning") await logErrorOnce(cfg.commune_id, "rdv_creation_echec", 15);
            await sendText(cfg, from, MSG_RDV_INDISPONIBLE);
            abandon();
          }
        }
      }
    }
  } else if (conv.etat === "ATTENTE_REFERENCE") {
    action = "SUIVI_REFERENCE";
    // Anti-énumération : 5 tentatives par heure et par contact, quelle que soit l'issue
    const { data: trop } = await supabase.rpc("assistant_rate_limit_hit", {
      p_commune: cfg.commune_id,
      p_contact_hash: `ref:${contactHash}`,
      p_max: 5,
      p_window_seconds: 3600
    });
    if (trop) {
      await sendText(cfg, from, "Trop de tentatives. Réessayez plus tard ou contactez la mairie.");
    } else if (!phone) {
      // Sans numéro, impossible de vérifier que la demande appartient bien à ce citoyen : on ne répond pas sur la demande
      await sendText(cfg, from, MSG_SUIVI_SANS_NUMERO);
    } else if (REF_RE.test(input)) {
      const { data, error } = await suiviPublic(cfg, input.toUpperCase(), phone);
      // Même réponse que la référence n'existe pas ou appartienne à un autre numéro
      const trouve = !error && !!data?.message;
      await sendText(cfg, from, trouve ? data.message : MSG_REF_INCONNUE);
      // Proposition d'alerte uniquement si la commune a activé les notifications
      if (trouve && cfg.notifications_actives) {
        await sendButtons(cfg, from, "Souhaitez-vous être prévenu(e) quand le statut de cette demande change ?", [
          { id: `SUIVRE:${input.toUpperCase()}`, title: "🔔 Me prévenir" },
          { id: RETOUR, title: "Menu principal" }
        ]);
      }
    } else {
      await sendText(cfg, from, MSG_REF_INVALIDE);
      etat = "ATTENTE_REFERENCE";
    }
  } else {
    const item = input === RETOUR ? undefined : menu.find(i => i.code === input);
    action = item?.action ?? "MENU_PRINCIPAL";
    const courant: string | null = conv.contexte?.menu ?? null;
    // === le "switch case" de la vidéo ===
    switch (item?.action) {
      case "MENU": {
        const enfants = menu.filter(i => i.parent_code === item.code);
        if (enfants.length) {
          await sendMenu(cfg, from, enfants, item.libelle, true);
          menuCourant = item.code;
        } else {
          await sendText(cfg, from, "Cette rubrique est vide pour le moment.");
        }
        break;
      }
      case "SUIVI_DEMANDE": {
        await sendText(cfg, from, "Envoyez votre numéro de référence (ex. FIM-2026-000123).");
        etat = "ATTENTE_REFERENCE";
        break;
      }
      case "HORAIRES":
      case "CONTACT": {
        await sendText(cfg, from, `${cfg.horaires ?? "Horaires non renseignés."}\n${cfg.contact_tel ?? ""}`.trim());
        break;
      }
      case "TARIFS": {
        const { data: t } = await supabase.from("tarifs_demarches").select("type_service, montant").eq("commune_id", cfg.commune_id).order("type_service").limit(8);
        await sendText(cfg, from, (t ?? []).map((r: any) => `${r.type_service} : ${r.montant} ${CURRENCY}`).join("\n") || "Tarifs non renseignés.");
        break;
      }
      case "RDV": {
        if (!phone) {
          await sendText(cfg, from, MSG_RDV_SANS_NUMERO);
        } else {
          // Le planning doit exister : sans lui, aucun créneau n'est réservable depuis WhatsApp
          const { data: planning } = await supabase.from("rdv_planning").select("actif").eq("commune_id", cfg.commune_id).eq("actif", true).maybeSingle();
          if (!planning) {
            await sendText(cfg, from, MSG_RDV_INDISPONIBLE);
          } else {
            await listeServicesRdv(cfg, from);
            etat = "RDV_SERVICE";
            rdvCtx = {};
          }
        }
        break;
      }
      case "NOTIFICATIONS": {
        if (!cfg.notifications_actives) {
          await sendText(cfg, from, MSG_ALERTES_INDISPONIBLES);
        } else if (await hasConsent(cfg.commune_id, contactHash)) {
          await sendText(cfg, from, MSG_ALERTES_DEJA);
        } else {
          etat = "ATTENTE_CONSENTEMENT";
          await sendConsent(cfg, from);
        }
        break;
      }
      case "HUMAIN": {
        // Le numéro est chiffré le temps de l'échange (réponse de l'agent) ; effacé à la clôture, au STOP ou après 7 jours
        const chiffre = await encryptField(from, `${cfg.commune_id}:${contactHash}`);
        const { error } = await supabase.rpc("assistant_handoff_open", { p_commune: cfg.commune_id, p_contact_hash: contactHash, p_msisdn_chiffre: chiffre, p_hash_version: hashVersion });
        if (error) fail("handoff_open_echec");
        await sendText(
          cfg,
          from,
          "Un agent de la mairie vous répondra ici, selon sa disponibilité. Écrivez votre message maintenant : il sera lu par la mairie et conservé 30 jours après la fin de l'échange. " +
            "Écrivez « menu » pour revenir au menu, STOP pour tout effacer." +
            (cfg.contact_tel ? ` Urgent : ${cfg.contact_tel}.` : "")
        );
        etat = "HUMAIN";
        break;
      }
      case "REPONSE": {
        await sendText(cfg, from, item.reponse ?? cfg.message_fallback);
        break;
      }
      default: {
        if (input === RETOUR && courant) {
          // Retour d'un niveau : menu parent, ou menu principal si on était au premier sous-menu
          const parent = menu.find(i => i.code === courant)?.parent_code ?? null;
          action = "RETOUR";
          if (parent) {
            await sendMenu(cfg, from, menu.filter(i => i.parent_code === parent), menu.find(i => i.code === parent)?.libelle ?? cfg.message_accueil, true);
            menuCourant = parent;
          } else {
            await sendMenu(cfg, from, root, cfg.message_accueil);
          }
        } else {
          const nonCompris = !!input && motMenu !== "menu" && input !== RETOUR;
          if (nonCompris) action = "NON_COMPRIS"; // alimente la statistique « taux de messages non compris »
          await sendMenu(cfg, from, root, nonCompris ? cfg.message_fallback : cfg.message_accueil);
        }
      }
    }
  }

  await supabase
    .from("assistant_conversations")
    .update({ etat, contexte: { ...(menuCourant ? { menu: menuCourant } : {}), ...(pendingRef ? { pending_ref: pendingRef } : {}), ...(rdvCtx && etat.startsWith("RDV_") ? { rdv: rdvCtx } : {}) }, derniere_activite: new Date().toISOString(), expire_at: etat === "HUMAIN" ? new Date(Date.now() + 24 * 3600_000).toISOString() : expire })
    .eq("id", conv.id);
  await setMsg(cfg.commune_id, msg.id, { statut: "traite", action, conversation_id: conv.id });
}

// Traitement hors du cycle de la requête : Meta reçoit son 200 immédiatement
async function processBody(body: any) {
  for (const entry of body.entry ?? []) {
    for (const change of entry.changes ?? []) {
      const v = change.value;
      const pnid = v?.metadata?.phone_number_id;
      if (!pnid || (!v.messages?.length && !v.statuses?.length)) continue;
      const { data: cfg } = await supabase.from("assistant_configs").select("*").eq("wa_phone_number_id", pnid).eq("actif", true).maybeSingle();
      if (!cfg) continue;
      // Accusés de livraison : seuls les échecs sont journalisés (code Meta uniquement, aucun numéro)
      for (const st of v.statuses ?? []) {
        if (st?.status === "failed") await logErrorOnce(cfg.commune_id, `livraison_${st?.errors?.[0]?.code ?? "inconnu"}`.slice(0, 60), 15).catch(() => {});
      }
      for (const msg of v.messages ?? []) {
        try {
          await handle(cfg, msg, v.contacts);
        } catch (e) {
          // nom de l'erreur seulement : le message peut contenir des données
          await markFailed(cfg.commune_id, msg.id);
          // Meta ne rejouera pas ce message (accusé immédiat) : on prévient le citoyen plutôt que de le laisser sans réponse
          const cible = identifiants(msg, v.contacts);
          const dest = cible.phone ?? cible.bsuid;
          if (dest) await Promise.resolve(sendText(cfg, dest, MSG_ERREUR)).catch(() => {});
          await logError(cfg.commune_id, `traitement_${(e as Error).name}`.slice(0, 60)).catch(() => {});
          console.error("assistant_error", (e as Error).name);
        }
      }
    }
  }
}

Deno.serve(async req => {
  const url = new URL(req.url);

  if (req.method === "GET") {
    const ok = url.searchParams.get("hub.mode") === "subscribe" && url.searchParams.get("hub.verify_token") === VERIFY_TOKEN;
    return ok ? new Response(url.searchParams.get("hub.challenge")) : new Response("forbidden", { status: 403 });
  }
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });

  if (!APP_SECRET || !VERIFY_TOKEN || !hashConfig()) return new Response("misconfigured", { status: 500 });
  if (Number(req.headers.get("content-length") ?? 0) > MAX_BODY) return new Response("payload too large", { status: 413 });
  const raw = await req.text();
  if (raw.length > MAX_BODY) return new Response("payload too large", { status: 413 });
  const sig = (req.headers.get("x-hub-signature-256") ?? "").replace("sha256=", "");
  if (!safeEqual(sig, await hmacHex(APP_SECRET, raw))) return new Response("invalid signature", { status: 401 });

  let body: any;
  try {
    body = JSON.parse(raw);
  } catch {
    return new Response("bad request", { status: 400 });
  }

  EdgeRuntime.waitUntil(processBody(body));
  return new Response("ok");
});
