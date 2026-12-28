// Démarrage d'une demande par la voix (portail citoyen, public : verify_jwt = false dans config.toml, le citoyen n'est pas connecté).
// Deux actions : « liste » (démarches actives) et « creer » (crée la demande). Mêmes fonctions SQL que le canal WhatsApp
// (assistant_demarches_liste, assistant_demande_creer : service_role uniquement ; validation, idempotence 15 min et plafond de 5 demandes par heure et par numéro dans la base).
// Protections : origine du portail, corps ≤ 4 Ko, commune autorisée (VOIX_COMMUNES, « fimela » par défaut), limitation par appelant, par numéro et par commune
// (public.assistant_chat_limiter, fail-closed). Le téléphone n'est PAS vérifié par SMS : la demande est rattachée au numéro déclaré, comme sur WhatsApp
// (la propriété du dossier se prouve ensuite par numéro de suivi + téléphone). Aucune donnée personnelle n'est journalisée.
// Interrupteur « assistant_voix » (Fonctionnalités nationales) vérifié côté serveur : voix désactivée par défaut.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const PORTAIL = "https://mairie-connectee.callmecmd9-916.workers.dev";
const ORIGINES = [PORTAIL, Deno.env.get("ALLOWED_ORIGIN") ?? ""].filter(Boolean);
const MAX_BODY = 4096;
const SLUG = /^[a-z0-9-]{2,60}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ERREURS: Record<string, [number, string]> = {
  contact: [422, "Le numéro de téléphone n'est pas valide."],
  nom: [422, "Le nom n'est pas valide."],
  message: [422, "Le message est trop court ou trop long."],
  demarche: [422, "Cette démarche n'est pas disponible."],
  limite: [429, "Trop de demandes avec ce numéro. Réessayez plus tard ou passez à la mairie."],
  commune: [404, "Commune indisponible."],
};

function communesAutorisees(v: string | undefined): string[] {
  const l = String(v ?? "").split(",").map((s) => s.trim().toLowerCase()).filter((s) => SLUG.test(s));
  return l.length ? l : ["fimela"];
}
async function empreinte(sel: string): Promise<string> {
  const h = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(sel));
  return Array.from(new Uint8Array(h)).slice(0, 12).map((x) => x.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin") ?? "";
  const cors = {
    "Access-Control-Allow-Origin": ORIGINES.includes(origin) ? origin : ORIGINES[0],
    "Access-Control-Allow-Headers": "content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "86400",
    Vary: "Origin",
  };
  const j = (b: unknown, s = 200) =>
    new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });

  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (!ORIGINES.includes(origin)) return j({ error: "Origine refusée" }, 403);
  if (req.method !== "POST") return j({ error: "Méthode refusée" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > MAX_BODY) return j({ error: "Requête trop grande" }, 413);

  try {
    const corps = await req.text();
    if (corps.length > MAX_BODY) return j({ error: "Requête trop grande" }, 413);
    let q: Record<string, unknown>;
    try {
      q = JSON.parse(corps);
    } catch (_e) {
      return j({ error: "Requête invalide" }, 400);
    }
    if (!q || typeof q !== "object") return j({ error: "Requête invalide" }, 400);
    const action = q.action;
    const commune = typeof q.commune === "string" ? q.commune : "";
    if ((action !== "liste" && action !== "creer") || !SLUG.test(commune)) return j({ error: "Requête invalide" }, 400);
    if (!communesAutorisees(Deno.env.get("VOIX_COMMUNES")).includes(commune)) return j({ error: "Service indisponible" }, 403);

    let demarche = "", nom = "", contact = "", message = "", tel9 = "";
    if (action === "creer") {
      demarche = typeof q.demarche === "string" ? q.demarche : "";
      nom = typeof q.nom === "string" ? q.nom.trim() : "";
      contact = typeof q.contact === "string" ? q.contact : "";
      message = typeof q.message === "string" ? q.message.trim() : "";
      tel9 = contact.replace(/\D/g, "").slice(-9);
      if (!UUID.test(demarche)) return j({ error: ERREURS.demarche[1] }, 422);
      if (nom.length < 2 || nom.length > 120) return j({ error: ERREURS.nom[1] }, 422);
      if (contact.replace(/\D/g, "").length < 9 || contact.length > 30) return j({ error: ERREURS.contact[1] }, 422);
      if (message.length < 5 || message.length > 500) return j({ error: ERREURS.message[1] }, 422);
    }

    const url = Deno.env.get("SUPABASE_URL");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !service) return j({ error: "Configuration incomplète" }, 500);
    const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });

    // Interrupteur Super Admin « assistant_voix » : suspendu, ligne absente ou lecture impossible = service fermé,
    // avant toute limitation ou lecture de données.
    const ff = await admin.from("fonctionnalites_plateforme").select("suspendue").eq("code", "assistant_voix").maybeSingle();
    if (ff.error || !ff.data || ff.data.suspendue !== false) return j({ error: "Service indisponible" }, 403);

    // Les clés commencent par « assistant-chat: » : c'est le préfixe que la fonction SQL assistant_chat_limiter impose (sinon erreur 22023, donc 503).
    // Limitation fail-closed : en cas de doute (erreur de la base) on refuse.
    const ip = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for") ?? "inconnu").split(",")[0].trim();
    const eIp = await empreinte("voix-demande|" + ip);
    const jour = new Date().toISOString().slice(0, 10);
    const limites: [string, number, string][] = action === "liste"
      ? [["assistant-chat:voix-liste:ip:" + eIp, 30, "10 minutes"]]
      : [
        ["assistant-chat:voix-creer:ip:" + eIp, 8, "1 hour"],
        ["assistant-chat:voix-creer:tel:" + (await empreinte(commune + "|" + tel9)), 5, "1 hour"],
        ["assistant-chat:voix-creer:commune:" + commune + ":" + jour, 300, "1 day"],
      ];
    for (const [cle, max, fenetre] of limites) {
      const r = await admin.rpc("assistant_chat_limiter", { p_cle: cle, p_max: max, p_fenetre: fenetre });
      if (r.error) {
        if (r.error.code === "54000") return j({ error: ERREURS.limite[1] }, 429);
        return j({ error: "Service indisponible" }, 503);
      }
    }

    const { data: com } = await admin.from("communes").select("id").eq("slug", commune).in("statut", ["essai", "actif"]).maybeSingle();
    if (!com) return j({ error: ERREURS.commune[1] }, 404);

    if (action === "liste") {
      const r = await admin.rpc("assistant_demarches_liste", { p_commune: com.id });
      if (r.error) return j({ error: "Service indisponible" }, 502);
      const demarches = (Array.isArray(r.data) ? r.data : [])
        .filter((d: { id?: string; titre?: string }) => typeof d?.id === "string" && typeof d?.titre === "string")
        .map((d: { id: string; titre: string }) => ({ id: d.id, titre: d.titre }));
      return j({ demarches });
    }

    const r = await admin.rpc("assistant_demande_creer", {
      p_commune: com.id,
      p_demarche: demarche,
      p_nom: nom,
      p_contact: contact,
      p_message: message,
    });
    if (r.error) {
      const e = ERREURS[String(r.error.message ?? "").trim()];
      if (e) return j({ error: e[1] }, e[0]);
      console.error("assistant-voix-demande : creation refusée");
      return j({ error: "Service indisponible" }, 502);
    }
    if (typeof r.data !== "string" || !r.data) return j({ error: "Service indisponible" }, 502);
    return j({ num_suivi: r.data });
  } catch (_e) {
    console.error("assistant-voix-demande : erreur interne");
    return j({ error: "Erreur serveur" }, 500);
  }
});
