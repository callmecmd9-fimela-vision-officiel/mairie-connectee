// MAIRIE AI — constantes d'exécution partagées (les types sont dans types.d.mts).
// Les listes de slots sont une liste blanche : tout slot inconnu est refusé, jamais « toléré ».

export const LANG_CODES = Object.freeze(["fr", "wo", "srr", "mixte"]);

export const ALLOWED_SLOTS = Object.freeze([
  "intent",
  "language",
  "commune_slug",
  "localite_id",
  "type_demarche",
  "statut_demande",
  "date_rdv",
  "service_id",
]);

// Données identifiantes : jamais conservées dans ai_sessions, jamais envoyées à un modèle.
export const FORBIDDEN_SLOTS = Object.freeze([
  "nom",
  "prenom",
  "telephone",
  "email",
  "numero_dossier",
  "numero_piece",
  "adresse",
  "date_naissance",
  "nin",
  "cni",
  "iban",
  "compte",
  "mot_de_passe",
]);

export const ANSWER_LEVELS = Object.freeze(["A", "B", "C"]);
export const SOURCE_TYPES = Object.freeze(["demarche", "service", "kb_article"]);
export const KB_SEARCH_LIMIT_MAX = 10;
export const KB_FACTS_MAX = 5;
