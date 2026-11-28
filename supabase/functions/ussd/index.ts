// Suivi de demande par USSD (téléphones sans smartphone), compatible passerelle USSD standard (style Africa's Talking) :
// POST formulaire ou JSON { sessionId, serviceCode, phoneNumber (MSISDN), text (cumulé, séparé par « * ») } -> texte brut « CON … » / « END … ».
// Sans état : tout le contexte vient du texte cumulé. Menu : 1 Suivre ma demande (numéro de suivi, puis RPC suivi_public avec le MSISDN) ;
// 2 Horaires et contact de la mairie. Hors périmètre : dépôt de demande, choix de l'opérateur, contrat télécom.
// Déploiement : verify_jwt = false (config.toml) — l'authentification est assurée ICI par le secret partagé de la passerelle.
// Secrets : USSD_GATEWAY_SECRET (≥ 16 caractères, absent => 503) ; USSD_COMMUNES = {"*123#":"slug","*":"slug-par-defaut"} (menu 2) ;
// USSD_RATE_MAX (défaut 15 requêtes / 60 s / MSISDN). SUPABASE_URL, SUPABASE_ANON_KEY et SUPABASE_SERVICE_ROLE_KEY sont fournis par Supabase.
// Journaux : état technique uniquement — jamais de MSISDN, de numéro de suivi, de texte saisi ni de réponse.
import { MAX_BODY, MSG, communeFor, formatInfos, formatSuivi, parseRequest, rateKey, reply, route, verifySecret } from "./lib.mjs";

const T = (body: string, status = 200) =>
  new Response(body, { status, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" } });
const log = (o: Record<string, unknown>) => console.log(JSON.stringify({ fn: "ussd", ...o }));
const END = (m: string) => T(reply("end", m));

// Appel d'une RPC PostgREST (fetch natif : aucune dépendance distante). Lève en cas d'erreur réseau, de délai ou de statut non 2xx.
async function rpc(name: string, args: Record<string, unknown>, key: string, timeoutMs: number): Promise<unknown> {
  const r = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: key, Authorization: `Bearer ${key}` },
    body: JSON.stringify(args),
    signal: AbortSignal.timeout(timeoutMs)
  });
  if (!r.ok) {
    await r.body?.cancel();
    throw new Error(`rpc_${r.status}`);
  }
  return r.json();
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return T("Methode refusee", 405);

  const secret = Deno.env.get("USSD_GATEWAY_SECRET") ?? "";
  if (secret.length < 16) {
    log({ etat: "secret_passerelle_absent" });
    return T("Service non configure", 503);
  }
  if (!(await verifySecret({ headers: req.headers, url: req.url, secret }))) {
    log({ etat: "authentification_refusee" });
    return T("Acces refuse", 401);
  }

  const declared = Number(req.headers.get("content-length") || 0);
  if (declared > MAX_BODY) return T("Corps trop volumineux", 413);
  const raw = await req.text();
  if (raw.length > MAX_BODY) return T("Corps trop volumineux", 413);
  const q = parseRequest(req.headers.get("content-type") ?? "", raw);
  if (!q) {
    log({ etat: "requete_invalide" });
    return T("Requete invalide", 400);
  }

  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  if (!Deno.env.get("SUPABASE_URL") || !service || !anon) {
    log({ etat: "supabase_non_configure" });
    return END(MSG.indisponible);
  }

  // Limitation de débit par MSISDN (compteur en base, clé = HMAC du numéro) ; fermée en cas d'erreur du compteur.
  try {
    const max = Math.min(Math.max(Number(Deno.env.get("USSD_RATE_MAX")) || 15, 1), 200);
    const ok = await rpc("ussd_limite", { p_hash: await rateKey(secret, q.msisdn), p_max: max, p_fenetre_s: 60 }, service, 2500);
    if (ok !== true) {
      log({ etat: "limite_atteinte" });
      return END(MSG.trop);
    }
  } catch (e) {
    log({ etat: "echec_limite", code: (e as Error).message });
    return END(MSG.indisponible);
  }

  const d = route(q.text);
  if (d.kind === "con" || d.kind === "end") return T(reply(d.kind, d.msg));

  try {
    if (d.kind === "suivi") {
      // suivi_public : réponse vide si numéro ou téléphone ne correspondent pas (pas d'énumération) ; le MSISDN est le facteur de preuve.
      const rows = (await rpc("suivi_public", { p_num: d.num, p_tel: q.msisdn }, anon, 4000)) as Record<string, unknown>[] | null;
      const dossier = Array.isArray(rows) ? rows[0] : null;
      const trouve = !!dossier?.num_suivi;
      log({ etat: trouve ? "suivi_trouve" : "suivi_introuvable" });
      return END(trouve ? formatSuivi(dossier) : MSG.introuvable);
    }
    // Menu 2 : coordonnées de la commune du code de service (secret USSD_COMMUNES).
    const slug = communeFor(q.serviceCode, Deno.env.get("USSD_COMMUNES") ?? "");
    if (!slug) {
      log({ etat: "commune_non_configuree" });
      return END(MSG.infoAbsente);
    }
    const rows = (await rpc("ussd_info_mairie", { p_commune: slug }, service, 3000)) as Record<string, unknown>[] | null;
    const mairie = Array.isArray(rows) ? rows[0] : null;
    const trouvee = !!mairie;
    log({ etat: trouvee ? "infos_ok" : "infos_absentes" });
    return END(trouvee ? formatInfos(mairie) : MSG.infoAbsente);
  } catch (e) {
    log({ etat: "echec_rpc", branche: d.kind, code: (e as Error).message });
    return END(MSG.indisponible);
  }
});
