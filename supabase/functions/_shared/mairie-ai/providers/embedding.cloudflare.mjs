// Adaptateur d'embeddings : disponible pour la suite (Phase F : pgvector), non branché aujourd'hui.
// TODO: vérifier le modèle d'embedding retenu et sa licence avant tout usage.
import { ErreurFournisseur } from "./errors.mjs";

export function creerEmbeddingCloudflare({ token, accountId, model = "@cf/baai/bge-m3", fetch: f = globalThis.fetch, timeoutMs = 30_000 } = {}) {
  return {
    name: "cloudflare-embedding",
    secrets: [token, accountId],
    async embed(textes) {
      if (!Array.isArray(textes) || !textes.length || textes.length > 16) throw new ErreurFournisseur("cloudflare-embedding", "entree_invalide");
      let r;
      try {
        r = await f(`https://api.cloudflare.com/client/v4/accounts/${accountId}/ai/run/${model}`, {
          method: "POST",
          headers: { Authorization: `Bearer ${token}`, "content-type": "application/json" },
          body: JSON.stringify({ text: textes.map((t) => String(t).slice(0, 600)) }),
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch {
        throw new ErreurFournisseur("cloudflare-embedding", "timeout_ou_reseau");
      }
      if (!r.ok) throw new ErreurFournisseur("cloudflare-embedding", "http_" + r.status);
      const d = await r.json();
      const v = d?.result?.data;
      if (!Array.isArray(v) || v.length !== textes.length) throw new ErreurFournisseur("cloudflare-embedding", "reponse_vide");
      return v;
    },
  };
}
