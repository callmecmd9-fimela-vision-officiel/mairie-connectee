// Chiffrement AES-256-GCM d'un champ sensible (numéro de téléphone d'un citoyen consentant)
// Clé : secret ASSISTANT_ENC_KEY = 32 octets aléatoires encodés en base64  (openssl rand -base64 32)
// Le contexte (aad) lie le texte chiffré à sa ligne : un chiffré copié sur un autre contact ne se déchiffre pas.
// Format stocké : "v1:" + base64(iv[12] || chiffré). Le préfixe permet une rotation de clé future.
const te = new TextEncoder();
const td = new TextDecoder();

function toB64(u: Uint8Array): string {
  let s = "";
  for (const b of u) s += String.fromCharCode(b);
  return btoa(s);
}

function fromB64(s: string): Uint8Array {
  return Uint8Array.from(atob(s), c => c.charCodeAt(0));
}

function fail(name: string): never {
  const e = new Error(name);
  e.name = name;
  throw e;
}

async function getKey(): Promise<CryptoKey> {
  const raw = Deno.env.get("ASSISTANT_ENC_KEY");
  if (!raw) fail("enc_key_absente");
  let bytes: Uint8Array;
  try {
    bytes = fromB64(raw!);
  } catch {
    fail("enc_key_invalide");
  }
  if (bytes!.length !== 32) fail("enc_key_invalide");
  return crypto.subtle.importKey("raw", new Uint8Array(bytes!), "AES-GCM", false, ["encrypt", "decrypt"]);
}

export function chiffrementConfigure(): boolean {
  try {
    const raw = Deno.env.get("ASSISTANT_ENC_KEY");
    return !!raw && fromB64(raw).length === 32;
  } catch {
    return false;
  }
}

export async function encryptField(plain: string, aad: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: te.encode(aad) }, await getKey(), te.encode(plain))
  );
  const out = new Uint8Array(iv.length + ct.length);
  out.set(iv, 0);
  out.set(ct, iv.length);
  return "v1:" + toB64(out);
}

export async function decryptField(stored: string, aad: string): Promise<string> {
  if (!stored.startsWith("v1:")) fail("enc_format_inconnu");
  const all = fromB64(stored.slice(3));
  if (all.length < 13) fail("enc_format_invalide");
  const pt = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: all.slice(0, 12), additionalData: te.encode(aad) },
    await getKey(),
    all.slice(12)
  );
  return td.decode(pt);
}
