// Worker d'envoi des notifications WhatsApp (modèles approuvés par Meta) - Lot 5
// Appelé chaque minute par pg_cron + pg_net avec l'en-tête x-cron-secret (verify_jwt = false).
// Principe : prise d'un lot (SKIP LOCKED) -> contrôles (consentement, modèle, quota) -> envoi -> résultat.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { decryptField } from "../_shared/assistant-crypto.ts";
import { destinataire, graphBase, metaCode, serviceKey, tokenInvalide } from "../_shared/assistant-whatsapp.ts";

const supabase = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey());
const CRON_SECRET = Deno.env.get("ASSISTANT_CRON_SECRET");
const GRAPH = graphBase();
const BATCH = 50;
const TIME_BUDGET_MS = 45_000;
// Codes d'erreur Meta à réessayer plus tard (limites de débit, indisponibilité). À vérifier dans la documentation Meta.
const RETRYABLE = new Set([130429, 131056, 80007, 131000, 131016]);
const BACKOFF_MIN = [5, 30, 120, 120];

type Statut = "envoye" | "echec" | "annule" | "retry" | "differe";
type Notif = { id: string; commune_id: string; contact_id: string; usage: string; variables: string[]; tentatives: number };
type Ctx = {
  cfg: { actif: boolean; notifications_actives: boolean; wa_phone_number_id: string; quota_notifications: number };
  token: string | null;
  modeles: Map<string, { nom_meta: string; langue: string; statut: string }>;
};

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

// Meta refuse retours à la ligne, tabulations et séries d'espaces dans un paramètre de modèle
const clean = (v: string) => v.replace(/[\r\n\t]+/g, " ").replace(/ {2,}/g, " ").trim().slice(0, 200);

async function logErrorOnce(communeId: string, code: string, minutes: number) {
  const since = new Date(Date.now() - minutes * 60_000).toISOString();
  const { data } = await supabase.from("assistant_erreurs").select("id").eq("commune_id", communeId).eq("code", code).gt("created_at", since).limit(1);
  if (!data?.length) await supabase.from("assistant_erreurs").insert({ commune_id: communeId, code });
}

// L'enregistrement du résultat est tenté 3 fois : s'il se perd après un envoi réussi, la notification resterait « en cours »
// et serait renvoyée 10 minutes plus tard (double alerte). Un résultat répété est sans effet (la base ignore un envoi déjà terminé).
async function resultat(id: string, statut: Statut, wa: string | null, erreur: string | null, minutes = 5) {
  for (let essai = 1; essai <= 3; essai++) {
    const { error } = await supabase.rpc("assistant_notification_resultat", { p_id: id, p_statut: statut, p_wa_message_id: wa, p_erreur: erreur, p_retry_minutes: minutes });
    if (!error) return;
    if (essai < 3) await new Promise(r => setTimeout(r, 150 * essai));
  }
  console.error("notify_resultat_perdu");
}

async function loadCtx(communeId: string): Promise<Ctx | null> {
  const { data: cfg } = await supabase
    .from("assistant_configs")
    .select("actif, notifications_actives, wa_phone_number_id, quota_notifications")
    .eq("commune_id", communeId)
    .maybeSingle();
  if (!cfg) return null;
  const { data: token } = await supabase.rpc("assistant_get_token", { p_commune: communeId });
  const { data: ms } = await supabase.from("assistant_modeles").select("usage, nom_meta, langue, statut").eq("commune_id", communeId);
  return { cfg, token: token ?? null, modeles: new Map((ms ?? []).map((m: any) => [m.usage, m])) };
}

async function processOne(n: Notif, cache: Map<string, Ctx | null>): Promise<Statut> {
  if (!cache.has(n.commune_id)) cache.set(n.commune_id, await loadCtx(n.commune_id));
  const ctx = cache.get(n.commune_id);

  if (!ctx || !ctx.cfg.actif || !ctx.cfg.notifications_actives) {
    await resultat(n.id, "differe", null, "notifications_inactives", 60);
    return "differe";
  }
  if (!ctx.token) {
    await logErrorOnce(n.commune_id, "token_absent", 60);
    await resultat(n.id, "differe", null, "token_absent", 60);
    return "differe";
  }

  // Consentement revérifié au moment de l'envoi (un STOP a pu arriver entre-temps)
  const { data: contact } = await supabase
    .from("assistant_contacts")
    .select("commune_id, contact_hash, consentement, msisdn_chiffre")
    .eq("id", n.contact_id)
    .maybeSingle();
  if (!contact || contact.consentement !== "accepte" || !contact.msisdn_chiffre) {
    await resultat(n.id, "annule", null, "consentement_absent");
    return "annule";
  }

  const modele = ctx.modeles.get(n.usage);
  if (!modele || modele.statut !== "APPROVED") {
    if (modele?.statut === "PENDING") {
      await resultat(n.id, "differe", null, "modele_en_attente", 30);
      return "differe";
    }
    await resultat(n.id, "annule", null, "modele_non_approuve");
    return "annule";
  }

  // Quota quotidien de notifications par commune : décompté une seule fois par notification (première tentative),
  // pas à chaque reprise après une erreur Meta (sinon une panne de quelques minutes épuiserait le quota)
  const { data: limite } = n.tentatives > 1
    ? { data: false }
    : await supabase.rpc("assistant_rate_limit_hit", {
        p_commune: n.commune_id,
        p_contact_hash: "__notif__",
        p_max: ctx.cfg.quota_notifications,
        p_window_seconds: 86400
      });
  if (limite) {
    await logErrorOnce(n.commune_id, "quota_notifications_depasse", 60);
    await resultat(n.id, "differe", null, "quota_notifications", 60);
    return "differe";
  }

  let to: string;
  try {
    to = await decryptField(contact.msisdn_chiffre, `${contact.commune_id}:${contact.contact_hash}`);
  } catch (e) {
    await logErrorOnce(n.commune_id, `dechiffrement_${(e as Error).name}`.slice(0, 60), 60);
    await resultat(n.id, "echec", null, "dechiffrement");
    return "echec";
  }

  const res = await fetch(`${GRAPH}/${ctx.cfg.wa_phone_number_id}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${ctx.token}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp",
      ...destinataire(to),
      type: "template",
      template: {
        name: modele.nom_meta,
        language: { code: modele.langue },
        components: [{ type: "body", parameters: n.variables.map(v => ({ type: "text", text: clean(v) })) }]
      }
    }),
    signal: AbortSignal.timeout(10_000)
  });

  if (res.ok) {
    const j = await res.json().catch(() => ({}));
    await resultat(n.id, "envoye", j?.messages?.[0]?.id ?? null, null);
    return "envoye";
  }

  const err = await res.json().catch(() => ({}));
  const code: number = Number(err?.error?.code ?? 0);
  if (tokenInvalide(res.status, code)) {
    // Token révoqué (HTTP 401 ou erreur OAuth 190) : on coupe l'assistant (comme le webhook) et on reportera l'envoi
    await supabase.from("assistant_configs").update({ actif: false }).eq("commune_id", n.commune_id);
    await logErrorOnce(n.commune_id, "token_invalide_assistant_desactive", 60);
    cache.set(n.commune_id, null);
    await resultat(n.id, "differe", null, "token_invalide", 60);
    return "differe";
  }

  await logErrorOnce(n.commune_id, `notif_erreur_${code || res.status}`, 15);
  if (res.status >= 500 || RETRYABLE.has(code)) {
    await resultat(n.id, "retry", null, `meta_${code || res.status}`, BACKOFF_MIN[Math.min(n.tentatives, BACKOFF_MIN.length) - 1] ?? 120);
    return "retry";
  }
  await resultat(n.id, "echec", null, `meta_${code || res.status}`);
  return "echec";
}

Deno.serve(async req => {
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });
  const given = req.headers.get("x-cron-secret") ?? "";
  if (!CRON_SECRET || !safeEqual(given, CRON_SECRET)) return new Response("unauthorized", { status: 401 });

  const t0 = Date.now();
  const { data: batch, error } = await supabase.rpc("assistant_claim_notifications", { p_limit: BATCH });
  if (error) return new Response(JSON.stringify({ error: "claim_echec" }), { status: 500 });

  const cache = new Map<string, Ctx | null>();
  const stats: Record<Statut, number> = { envoye: 0, echec: 0, annule: 0, retry: 0, differe: 0 };
  for (const n of (batch ?? []) as Notif[]) {
    try {
      if (Date.now() - t0 > TIME_BUDGET_MS) {
        await resultat(n.id, "differe", null, "temps_depasse", 1);
        stats.differe++;
        continue;
      }
      stats[await processOne(n, cache)]++;
    } catch (e) {
      // nom de l'erreur seulement : aucun numéro ni contenu dans les journaux
      console.error("notify_error", (e as Error).name);
      // le builder Supabase n'a pas de .catch : on l'enveloppe dans une vraie Promise pour qu'une erreur ici ne fasse pas tomber le lot
      await Promise.resolve(resultat(n.id, "retry", null, `worker_${(e as Error).name}`.slice(0, 60), 5)).catch(() => {});
      stats.retry++;
    }
  }
  return new Response(JSON.stringify({ traites: (batch ?? []).length, ...stats }), { headers: { "Content-Type": "application/json" } });
});
