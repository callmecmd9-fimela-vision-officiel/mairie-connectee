// Empreinte (HMAC-SHA256) de l'identité d'un citoyen, versionnée pour permettre la rotation de la clé.
//
// Pourquoi une clé versionnée : l'empreinte d'un numéro de téléphone n'est sûre que si la clé reste secrète
// (l'espace des numéros est petit : sans clé, on les retrouve par force brute). Si la clé fuit, il faut pouvoir la
// changer SANS perdre les consentements ni les demandes en cours.
//
// Secrets (Supabase) :
//   ASSISTANT_HASH_KEY       clé de la version 1 (celle qui existe déjà : aucune migration de données au départ)
//   ASSISTANT_HASH_KEY_V2…V9 clés des versions suivantes
//   ASSISTANT_HASH_VERSION   version utilisée pour les nouvelles empreintes (1 par défaut)
// Chaque clé : 32 caractères minimum (openssl rand -base64 48). Deux versions ne peuvent pas partager la même clé.
//
// Rotation (voir docs/assistant-virtuel/ROTATION_CLE_HASH.md) : les anciennes clés restent configurées ; à chaque message
// d'un citoyen, ses lignes sont migrées vers la clé courante (assistant_rekey_contact), puis l'ancienne clé est retirée.
const te = new TextEncoder();

export const HASH_KEY_MIN = 32;
const VERSION_MAX = 9;

export type HashConfig = { courante: number; cles: Map<number, string> };

// Lue à chaque appel (pas de cache) : un changement de secret est pris en compte au redémarrage de la fonction.
// Retourne null si la configuration est inutilisable : le webhook répond alors 500 plutôt que de calculer des empreintes faibles.
export function hashConfig(): HashConfig | null {
  const cles = new Map<number, string>();
  const k1 = Deno.env.get("ASSISTANT_HASH_KEY");
  if (k1) cles.set(1, k1);
  for (let v = 2; v <= VERSION_MAX; v++) {
    const k = Deno.env.get(`ASSISTANT_HASH_KEY_V${v}`);
    if (k) cles.set(v, k);
  }
  const brut = Deno.env.get("ASSISTANT_HASH_VERSION");
  const courante = brut ? Number(brut) : 1;
  if (!Number.isInteger(courante) || !cles.has(courante)) return null;
  const valeurs = [...cles.values()];
  if (valeurs.some(k => k.length < HASH_KEY_MIN)) return null;
  if (new Set(valeurs).size !== valeurs.length) return null;
  return { courante, cles };
}

export async function hmacHex(key: string, data: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", te.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", k, te.encode(data));
  return [...new Uint8Array(sig)].map(b => b.toString(16).padStart(2, "0")).join("");
}

export type Empreintes = {
  hash: string; // empreinte avec la clé courante : c'est elle qui est stockée
  version: number;
  anciens: { version: number; hash: string }[]; // empreintes avec les autres clés configurées (migration à faire)
};

// identite = BSUID s'il existe, sinon numéro (même règle qu'avant la rotation)
export async function empreintes(cfg: HashConfig, communeId: string, identite: string): Promise<Empreintes> {
  const data = `${communeId}:${identite}`;
  const hash = await hmacHex(cfg.cles.get(cfg.courante)!, data);
  const anciens: { version: number; hash: string }[] = [];
  for (const [version, cle] of cfg.cles) {
    if (version === cfg.courante) continue;
    anciens.push({ version, hash: await hmacHex(cle, data) });
  }
  return { hash, version: cfg.courante, anciens };
}
