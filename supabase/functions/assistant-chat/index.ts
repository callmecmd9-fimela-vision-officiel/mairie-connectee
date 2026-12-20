// Assistant de chat du portail citoyen (public, verify_jwt = false dans config.toml : le citoyen n'est pas forcément connecté).
// Protections : origine du portail, corps ≤ 8 Ko, commune pilote uniquement (CHAT_COMMUNES), limitation par appelant ET par commune
// (public.assistant_chat_limiter, fail-closed), instructions construites côté serveur depuis les données PUBLIQUES de la commune,
// aucune donnée de citoyen lue, rien n'est enregistré (ni question ni réponse). Journaux : état technique uniquement.
// Fournisseur IA (au choix, selon les secrets présents) : Claude si ANTHROPIC_API_KEY (ANTHROPIC_MODEL facultatif), sinon Cloudflare Workers AI
// (gratuit dans la limite du quota) si CF_API_TOKEN et CF_ACCOUNT_ID (CF_MODEL facultatif). CHAT_FOURNISSEUR = "anthropic" | "cloudflare" force le choix.
// CHAT_LEXIQUE = "observation" (désactivé par défaut) : journalise langue et intention détectées, sans le texte ; réponse inchangée.
// CHAT_LEXIQUE_COMMUNES = liste de communes en mode « v2 » (observation : écrit ai_turn_metrics sans texte ; la réponse reste celle de « legacy »). Vide = legacy partout.
// Mode « agent » (Claude uniquement) : l'IA dispose d'outils (suivre / déposer / corriger une demande, rendez-vous) via des fonctions SQL réservées à service_role,
// avec preuve d'identité numéro de suivi + téléphone et confirmation explicite avant toute écriture (voir agent.mjs). ASSISTANT_OUTILS = "off" le désactive.
// Autres secrets : CHAT_COMMUNES (facultatif, « fimela » par défaut), ALLOWED_ORIGIN.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { MAX_BODY, communesActives, construireSysteme, lireRequete } from "./lib.mjs";
import { OUTILS, boucleAgent, nouveauContexte } from "./agent.mjs";
import { observer } from "../_shared/mairie-ai/nlu/observer.mjs";
import { modeLexique } from "../_shared/mairie-ai/nlu/mode.mjs";
import { observerTour } from "../_shared/mairie-ai/nlu/metrics.mjs";

const PORTAIL = "https://mairie-connectee.callmecmd9-916.workers.dev";
const ORIGINES = [PORTAIL, Deno.env.get("ALLOWED_ORIGIN") ?? ""].filter(Boolean);
const LIMITE_APPELANT = 20; // messages par 10 minutes et par appelant
const LIMITE_COMMUNE = { anthropic: 600, cloudflare: 100 }; // messages par jour et par commune (plafond de coût ; 100 = quota gratuit Cloudflare)

type Fournisseur = "anthropic" | "cloudflare";
function choisirFournisseur(): Fournisseur | null {
  const cle = !!Deno.env.get("ANTHROPIC_API_KEY");
  const cf = !!Deno.env.get("CF_API_TOKEN") && !!Deno.env.get("CF_ACCOUNT_ID");
  const force = Deno.env.get("CHAT_FOURNISSEUR");
  if (force === "anthropic") return cle ? "anthropic" : null;
  if (force === "cloudflare") return cf ? "cloudflare" : null;
  return cle ? "anthropic" : cf ? "cloudflare" : null;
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
    const q = lireRequete(corps);
    if (!q.ok) return j({ error: q.error }, q.status);

    const fournisseur = choisirFournisseur();
    const actif = !!fournisseur && communesActives(Deno.env.get("CHAT_COMMUNES")).includes(q.commune);
    if (q.ping) return j({ actif });
    if (!actif) return j({ error: "Assistant indisponible" }, 403);

    const url = Deno.env.get("SUPABASE_URL");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !service) return j({ error: "Configuration incomplète" }, 500);
    const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });

    // Limitation : par appelant (adresse IP) puis par commune. En cas de doute (erreur de la base) on refuse : fail-closed.
    const ip = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for") ?? "inconnu").split(",")[0].trim();
    const octets = new TextEncoder().encode("assistant-chat|" + ip);
    const empreinte = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", octets)))
      .slice(0, 12)
      .map(x => x.toString(16).padStart(2, "0"))
      .join("");
    const jour = new Date().toISOString().slice(0, 10);
    for (const [cleLimite, max, fenetre] of [
      ["assistant-chat:ip:" + empreinte, LIMITE_APPELANT, "10 minutes"],
      ["assistant-chat:commune:" + q.commune + ":" + jour, LIMITE_COMMUNE[fournisseur!], "1 day"],
    ] as const) {
      const r = await admin.rpc("assistant_chat_limiter", { p_cle: cleLimite, p_max: max, p_fenetre: fenetre });
      if (r.error) {
        if (r.error.code === "54000") return j({ error: "Trop de questions pour le moment. Réessayez plus tard." }, 429);
        return j({ error: "Assistant indisponible" }, 503);
      }
    }

    // Données publiques de la commune uniquement.
    const { data: com } = await admin.from("communes").select("id,nom,slug,statut").eq("slug", q.commune).in("statut", ["essai", "actif"]).maybeSingle();
    if (!com) return j({ error: "Commune inconnue" }, 404);
    const dernier = q.messages[q.messages.length - 1].content;
    const mode = modeLexique(Deno.env.get("CHAT_LEXIQUE_COMMUNES"), q.commune); // « legacy » par défaut ; « v2 » = observation seulement
    const debut = Date.now();
    observer(dernier, { actif: mode === "v2" || Deno.env.get("CHAT_LEXIQUE") === "observation" });
    const [ind, dem, tar] = await Promise.all([
      admin.from("indicateurs").select("slogan,devise,horaires,contact_tel,contact_adresse,contact_email").eq("commune_id", com.id).maybeSingle(),
      admin.from("demarches").select("id,titre,frais,delai,pieces,conditions").eq("commune_id", com.id).eq("actif", true).order("titre").limit(80),
      admin.from("tarifs_demarches").select("type_service,montant").eq("commune_id", com.id).limit(80),
    ]);
    const i: Record<string, unknown> = ind.data ?? {};
    const modeAgent = fournisseur === "anthropic" && Deno.env.get("ASSISTANT_OUTILS") !== "off";
    const systeme = construireSysteme({
      outils: modeAgent,
      commune: com,
      infos: { slogan: i.slogan, devise: i.devise, horaires: i.horaires, tel: i.contact_tel, adresse: i.contact_adresse, email: i.contact_email },
      demarches: dem.data ?? [],
      tarifs: tar.data ?? [],
    });

    let reponse = "";
    if (fournisseur === "anthropic") {
      const appeler = async (messages: unknown[]) => {
        const r = await fetch("https://api.anthropic.com/v1/messages", {
          method: "POST",
          headers: { "x-api-key": Deno.env.get("ANTHROPIC_API_KEY")!, "anthropic-version": "2023-06-01", "content-type": "application/json" },
          body: JSON.stringify({
            model: Deno.env.get("ANTHROPIC_MODEL") ?? "claude-sonnet-5-5",
            max_tokens: modeAgent ? 900 : 500,
            system: systeme,
            messages,
            ...(modeAgent ? { tools: OUTILS } : {}),
          }),
          signal: AbortSignal.timeout(30_000),
        });
        if (!r.ok) throw new Error("fournisseur IA HTTP " + r.status);
        return await r.json();
      };
      try {
        if (modeAgent) {
          const ctx = nouveauContexte({ admin, communeId: com.id, demarches: dem.data ?? [], nbMessages: q.messages.length });
          const res = await boucleAgent({ messages: q.messages, appeler, ctx });
          reponse = res.reponse;
          // Journal technique : nombre d'actions seulement (jamais de texte ni de numéro).
          const c = res.compte;
          if (c.creations + c.modifications + c.rdv + c.annulations) console.error(`assistant-chat : actions c=${c.creations} m=${c.modifications} r=${c.rdv} a=${c.annulations}`);
        } else {
          const d = await appeler(q.messages);
          reponse = (d.content ?? []).map((x: { text?: string }) => x.text ?? "").join("").trim().slice(0, 2000);
        }
      } catch (e) {
        console.error("assistant-chat : " + (e instanceof Error ? e.message.slice(0, 60) : "erreur fournisseur"));
        return j({ error: "Assistant indisponible" }, 502);
      }
    } else {
      const modele = Deno.env.get("CF_MODEL") ?? "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
      const r = await fetch(`https://api.cloudflare.com/client/v4/accounts/${Deno.env.get("CF_ACCOUNT_ID")}/ai/run/${modele}`, {
        method: "POST",
        headers: { Authorization: `Bearer ${Deno.env.get("CF_API_TOKEN")}`, "content-type": "application/json" },
        body: JSON.stringify({ messages: [{ role: "system", content: systeme }, ...q.messages], max_tokens: 500 }),
        signal: AbortSignal.timeout(30_000),
      });
      if (!r.ok) {
        console.error("assistant-chat : fournisseur IA HTTP " + r.status);
        return j({ error: "Assistant indisponible" }, 502);
      }
      const d = await r.json();
      reponse = String(d?.result?.response ?? "").trim().slice(0, 2000);
    }
    if (!reponse) return j({ error: "Réponse vide, réessayez." }, 502);
    if (mode === "v2") await observerTour(admin, dernier, { communeId: com.id, outcome: "answered", latenceMs: Date.now() - debut, fournisseur });
    return j({ reponse });
  } catch (_e) {
    console.error("assistant-chat : erreur interne");
    return j({ error: "Erreur serveur" }, 500);
  }
});
