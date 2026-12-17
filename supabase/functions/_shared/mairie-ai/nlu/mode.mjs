// Interrupteur par commune : « legacy » (par défaut) ou « v2 » (observation seulement : la réponse reste celle de legacy).
// Source : secret CHAT_LEXIQUE_COMMUNES (liste de slugs séparés par des virgules). Vide ou absent = legacy partout.
export function modeLexique(env, commune) {
  const liste = String(env ?? "").split(",").map((s) => s.trim().toLowerCase()).filter((s) => /^[a-z0-9-]{2,60}$/.test(s));
  return liste.includes(String(commune ?? "").toLowerCase()) ? "v2" : "legacy";
}
