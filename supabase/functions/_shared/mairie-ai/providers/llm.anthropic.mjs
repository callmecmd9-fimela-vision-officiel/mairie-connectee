import { ErreurFournisseur } from "./errors.mjs";

export function creerAnthropic({ apiKey, model = "claude-sonnet-5-5", fetch: f = globalThis.fetch, timeoutMs = 30_000 } = {}) {
  return {
    name: "anthropic",
    secrets: [apiKey],
    async complete({ system, messages, maxTokens = 500 }) {
      let r;
      try {
        r = await f("https://api.anthropic.com/v1/messages", {
          method: "POST",
          headers: { "x-api-key": apiKey, "anthropic-version": "2023-06-01", "content-type": "application/json" },
          body: JSON.stringify({ model, max_tokens: maxTokens, system, messages }),
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch {
        throw new ErreurFournisseur("anthropic", "timeout_ou_reseau");
      }
      if (!r.ok) throw new ErreurFournisseur("anthropic", "http_" + r.status);
      const d = await r.json();
      const texte = (d.content ?? []).map((x) => x.text ?? "").join("").trim().slice(0, 2000);
      if (!texte) throw new ErreurFournisseur("anthropic", "reponse_vide");
      return texte;
    },
  };
}
