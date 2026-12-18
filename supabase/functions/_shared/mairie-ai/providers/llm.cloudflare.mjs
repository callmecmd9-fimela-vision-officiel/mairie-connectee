import { ErreurFournisseur } from "./errors.mjs";

export function creerCloudflare({ token, accountId, model = "@cf/meta/llama-3.3-70b-instruct-fp8-fast", fetch: f = globalThis.fetch, timeoutMs = 30_000 } = {}) {
  return {
    name: "cloudflare",
    secrets: [token, accountId],
    async complete({ system, messages, maxTokens = 500 }) {
      let r;
      try {
        r = await f(`https://api.cloudflare.com/client/v4/accounts/${accountId}/ai/run/${model}`, {
          method: "POST",
          headers: { Authorization: `Bearer ${token}`, "content-type": "application/json" },
          body: JSON.stringify({ messages: [{ role: "system", content: system }, ...messages], max_tokens: maxTokens }),
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch {
        throw new ErreurFournisseur("cloudflare", "timeout_ou_reseau");
      }
      if (!r.ok) throw new ErreurFournisseur("cloudflare", "http_" + r.status);
      const d = await r.json();
      const texte = String(d?.result?.response ?? "").trim().slice(0, 2000);
      if (!texte) throw new ErreurFournisseur("cloudflare", "reponse_vide");
      return texte;
    },
  };
}
