// L'original n'est jamais modifié : ces formes sont dérivées, pour la comparaison seulement.
export const normalize = (text) =>
  String(text ?? "").normalize("NFC").replace(/[’‘ʼ`´]/g, "'").replace(/\s+/g, " ").trim().toLocaleLowerCase("fr");

// Clé tolérante aux saisies sans diacritiques et aux voyelles longues (§6.4).
export const fold = (text) =>
  normalize(text).replace(/ŋ/g, "ng").normalize("NFD").replace(/\p{M}/gu, "")
    .replace(/([a-z])\1+/g, "$1").replace(/[^a-z0-9]+/g, " ").trim();

export const tokens = (text) => fold(text).split(" ").filter(Boolean);
