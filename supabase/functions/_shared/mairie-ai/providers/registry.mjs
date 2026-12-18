// Choix du fournisseur de texte et repli. Mêmes règles que assistant-chat/index.ts (CHAT_FOURNISSEUR, ANTHROPIC_API_KEY, CF_*).
import { creerAnthropic } from "./llm.anthropic.mjs";
import { creerCloudflare } from "./llm.cloudflare.mjs";
import { ErreurFournisseur, masquer } from "./errors.mjs";

// env : objet { NOM: valeur } (Deno.env.toObject() ou un objet de test).
export function fournisseursDisponibles(env = {}, deps = {}) {
  const liste = [];
  if (env.ANTHROPIC_API_KEY) liste.push(creerAnthropic({ apiKey: env.ANTHROPIC_API_KEY, model: env.ANTHROPIC_MODEL || undefined, ...deps }));
  if (env.CF_API_TOKEN && env.CF_ACCOUNT_ID) {
    liste.push(creerCloudflare({ token: env.CF_API_TOKEN, accountId: env.CF_ACCOUNT_ID, model: env.CF_MODEL || undefined, ...deps }));
  }
  const force = env.CHAT_FOURNISSEUR;
  if (force === "anthropic" || force === "cloudflare") return liste.filter((p) => p.name === force);
  return liste; // ordre : Claude d'abord, Cloudflare en repli
}

// Essaie le premier fournisseur, puis le suivant. Toute la panne est résumée sans détail ni secret.
export async function completerAvecRepli(fournisseurs, requete, journal = () => {}) {
  if (!fournisseurs.length) throw new ErreurFournisseur("registre", "aucun_fournisseur");
  const secrets = fournisseurs.flatMap((p) => p.secrets ?? []);
  for (const p of fournisseurs) {
    try {
      return { texte: await p.complete(requete), fournisseur: p.name };
    } catch (e) {
      journal(masquer(`assistant-chat : ${p.name} en échec (${e?.code ?? "erreur"})`, secrets));
    }
  }
  throw new ErreurFournisseur("registre", "tous_en_echec");
}
