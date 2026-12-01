// Réception des rapports de bug (erreurs automatiques + signalements des agents) : enregistrement en base puis e-mail via l'API Brevo.
// Public (verify_jwt = false, config.toml) : l'anonymat est voulu (un citoyen non connecté peut déclencher une erreur). Protections ICI et en base :
// origine unique (ALLOWED_ORIGIN), corps ≤ 8 Ko, nettoyage des jetons / e-mails / numéros, limitation par appelant, dédoublonnage, plafond d'e-mails.
// Secrets : BREVO_API_KEY (clé d'API Brevo, pas la clé SMTP), BUG_EMAIL_FROM (expéditeur validé dans Brevo), BUG_EMAIL_TO (défaut ci-dessous),
// ALLOWED_ORIGIN. SUPABASE_URL et SUPABASE_SERVICE_ROLE_KEY sont fournis par Supabase. Sans BREVO_API_KEY ou BUG_EMAIL_FROM : enregistrement seul, sans e-mail.
// Journaux : état technique uniquement — jamais le contenu d'un rapport.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { MAX_BODY, cleAppelant, construireMail, parseRapport } from "./lib.mjs";

const ORIGIN = Deno.env.get("ALLOWED_ORIGIN") ?? "";
const BREVO_KEY = Deno.env.get("BREVO_API_KEY") ?? "";
const FROM = Deno.env.get("BUG_EMAIL_FROM") ?? "";
const TO = Deno.env.get("BUG_EMAIL_TO") ?? "callmecmd9@proton.me";
const CORS = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  Vary: "Origin"
};
const J = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" } });

Deno.serve(async req => {
  if (!ORIGIN || (req.headers.get("Origin") ?? "") !== ORIGIN) return J({ error: "Origine refusée" }, 403);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
  if (req.method !== "POST") return J({ error: "Méthode refusée" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > MAX_BODY) return J({ error: "Requête trop grande" }, 413);
  const p = parseRapport(await req.text());
  if (!p.ok || !p.rapport) return J({ error: p.error ?? "Requête invalide" }, p.status ?? 400);
  const r = p.rapport;
  const url = Deno.env.get("SUPABASE_URL"),
    service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !service) return J({ error: "Configuration incomplète" }, 500);
  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
  const saved = await admin.rpc("rapport_bug_enregistrer", {
    p_cle: await cleAppelant(req.headers),
    p_source: r.source,
    p_app: r.app,
    p_page: r.page,
    p_message: r.message,
    p_stack: r.stack,
    p_contexte: r.contexte,
    p_contact: r.contact,
    p_ua: r.ua
  });
  if (saved.error) {
    const limite = saved.error.code === "54000";
    return J({ error: limite ? "Trop de signalements, réessayez plus tard." : "Enregistrement impossible" }, limite ? 429 : 500);
  }
  const { id, envoyer } = saved.data as { id: number; envoyer: boolean };
  if (envoyer && BREVO_KEY && FROM) {
    try {
      const m = construireMail(r, id);
      const res = await fetch("https://api.brevo.com/v3/smtp/email", {
        method: "POST",
        headers: { "api-key": BREVO_KEY, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({
          sender: { name: "Mairie Connectée — bugs", email: FROM },
          to: [{ email: TO }],
          subject: m.objet,
          textContent: m.texte
        })
      });
      if (res.ok) await admin.rpc("rapport_bug_marquer", { p_id: id, p_envoye: true });
      else console.error("signaler-bug : Brevo a refusé l'envoi (HTTP " + res.status + ")");
    } catch (_) {
      console.error("signaler-bug : envoi e-mail impossible");
    }
  }
  return J({ ok: true, id });
});
