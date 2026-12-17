import { analyze } from "./engine.mjs";

// Métrique d'un tour : intention, langue, confiance, issue, latence, fournisseur. JAMAIS de texte (Cahier §11.3).
const OUTCOMES = ["answered", "fallback", "handoff", "error", "rate_limited"];

export function construireMetrique(analyse, { communeId, outcome, latenceMs, fournisseur } = {}) {
  const top = analyse?.candidates?.[0];
  return {
    commune_id: communeId,
    intent: analyse?.intent ?? null,
    language: ["fr", "wo", "srr"].includes(analyse?.language) ? analyse.language : null, // « mixte » n'existe pas en base
    confidence: top ? Math.min(1, Math.max(0, Math.round(top.score * 1000) / 1000)) : null,
    outcome: OUTCOMES.includes(outcome) ? outcome : "error",
    latency_ms: Number.isFinite(latenceMs) ? Math.max(0, Math.round(latenceMs)) : null,
    provider: fournisseur ? String(fournisseur).slice(0, 64) : null,
  };
}

// Écrit une ligne dans ai_turn_metrics (service_role). N'échoue jamais et ne ralentit pas la réponse au-delà d'un aller-retour.
export async function ecrireMetrique(admin, ligne, log = console.log) {
  try {
    const r = await admin.from("ai_turn_metrics").insert(ligne);
    if (r?.error) log("assistant-chat : métrique non écrite");
  } catch {
    log("assistant-chat : métrique en échec");
  }
}

// Mode v2 (observation) : analyse le dernier message et écrit la métrique. Le texte n'est ni stocké ni journalisé.
export async function observerTour(admin, texte, ctx, log = console.log) {
  try {
    await ecrireMetrique(admin, construireMetrique(analyze(texte), ctx), log);
  } catch {
    log("assistant-chat : observation en échec");
  }
}
