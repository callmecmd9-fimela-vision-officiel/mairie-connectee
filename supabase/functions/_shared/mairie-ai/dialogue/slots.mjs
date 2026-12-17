// Slots de dialogue : liste blanche stricte. Aucune donnée d'identité ou de paiement n'est conservée (Cahier §11.3).
export const ALLOWED_SLOTS = Object.freeze(["intent", "language", "localite", "type_acte", "step"]);
export const FORBIDDEN_SLOTS = Object.freeze([
  "nom", "prenom", "telephone", "email", "adresse", "cni", "nin", "date_naissance", "montant", "iban", "carte", "mot_de_passe", "texte",
]);

export function filtrerSlots(slots) {
  const out = {};
  for (const [k, v] of Object.entries(slots ?? {})) {
    if (FORBIDDEN_SLOTS.includes(k) || !ALLOWED_SLOTS.includes(k)) continue;
    if (typeof v === "string" && v.length <= 64) out[k] = v;
  }
  return out;
}
