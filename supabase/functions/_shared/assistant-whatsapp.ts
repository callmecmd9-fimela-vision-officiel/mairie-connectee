// Utilitaires WhatsApp / Supabase communs aux Edge Functions de l'assistant (lot 10)
// Les noms de champs BSUID sont à confronter à la référence du webhook « messages » de Meta (voir REVUE_LOT10.md).

// Version de l'API Graph : surchargeable par le secret WA_GRAPH_VERSION sans redéployer
export const GRAPH_VERSION_DEFAULT = "v27.0";
export const graphBase = (): string => `https://graph.facebook.com/${Deno.env.get("WA_GRAPH_VERSION") ?? GRAPH_VERSION_DEFAULT}`;

// Clés Supabase : nouvelles clés (SUPABASE_SECRET_KEYS / SUPABASE_PUBLISHABLE_KEYS, JSON {"default": "..."}) si présentes,
// sinon anciennes clés (service_role / anon, dépréciées fin 2026)
function cleJson(nomJson: string, nomLegacy: string): string {
  const raw = Deno.env.get(nomJson);
  if (raw) {
    try {
      const k = JSON.parse(raw)?.default;
      if (typeof k === "string" && k) return k;
    } catch {
      /* JSON invalide : repli sur l'ancienne clé */
    }
  }
  return Deno.env.get(nomLegacy)!;
}
export const serviceKey = (): string => cleJson("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
export const publishableKey = (): string => cleJson("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");

// Identifiant d'utilisateur WhatsApp : numéro (chiffres seuls) ou BSUID (« SN.xxxx », utilisateur ayant adopté un nom d'utilisateur)
export const estBsuid = (id: string): boolean => /^[A-Za-z]{2}\./.test(id);

// Un BSUID s'envoie dans « recipient », un numéro dans « to »
export const destinataire = (id: string): { to: string } | { recipient: string } => (estBsuid(id) ? { recipient: id } : { to: id });

// deno-lint-ignore no-explicit-any
type Msg = Record<string, any>;

// Extrait numéro et BSUID d'un message entrant.
// `from` peut être vide ou contenir un BSUID quand le numéro est masqué ; le BSUID est lu dans le message ou dans `contacts`.
// deno-lint-ignore no-explicit-any
export function identifiants(msg: Msg, contacts?: any[]): { phone: string | null; bsuid: string | null } {
  const brut = String(msg.from ?? "");
  const phone = /^\d{6,15}$/.test(brut) ? brut : null;
  const contact = (contacts ?? []).find(c => c?.wa_id === msg.from || (msg.user_id && c?.user_id === msg.user_id)) ?? contacts?.[0];
  const candidat = String(msg.user_id ?? msg.from_user_id ?? contact?.user_id ?? (estBsuid(brut) ? brut : "") ?? "");
  return { phone, bsuid: estBsuid(candidat) ? candidat : null };
}

// Code d'erreur Meta (0 si illisible). Ne lève jamais.
export async function metaCode(res: Response): Promise<number> {
  try {
    return Number((await res.json())?.error?.code ?? 0);
  } catch {
    return 0;
  }
}

// Token révoqué ou expiré : HTTP 401, ou erreur OAuth 190 (renvoyée parfois avec un autre statut HTTP)
export const tokenInvalide = (status: number, code: number): boolean => status === 401 || code === 190;
