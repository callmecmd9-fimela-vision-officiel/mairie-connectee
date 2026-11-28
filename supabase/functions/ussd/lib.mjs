// Logique pure du suivi de demande par USSD (testable sous Node : tests/ussd.test.js). Aucune dépendance Deno :
// seul globalThis.crypto (WebCrypto) est utilisé. Sans état : tout le contexte vient du texte cumulé de la passerelle.

const enc = new TextEncoder();
export const MAX_BODY = 4096;
export const MAX_REPLY = 160; // limite USSD, préfixe CON / END compris
export const NUM_RE = /^FIM-[0-9]{4}-[0-9]{6}$/;
export const MAX_SEGMENTS = 6; // « 1*mauvais*mauvais*mauvais*bon » : au-delà, on coupe la session

export const MSG = {
  menu: "Mairie Connectee\n1 Suivre ma demande\n2 Horaires et contact",
  demandeNum: "Numero de suivi: tapez les 10 chiffres (annee + 6 chiffres), ex. 2026000123",
  numInvalide: "Numero invalide. Tapez les 10 chiffres (annee + 6 chiffres), ex. 2026000123",
  introuvable: "Aucun dossier ne correspond a ce numero et a ce telephone. Verifiez le numero ou contactez la mairie.",
  choixInvalide: "Choix invalide. Recomposez le code.",
  trop: "Trop de tentatives. Reessayez dans quelques minutes.",
  indisponible: "Service momentanement indisponible. Reessayez plus tard.",
  infoAbsente: "Informations de la mairie indisponibles pour ce service."
};

const toHex = buf => [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, "0")).join("");

export async function hmacHex(secret, message) {
  const key = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toHex(await crypto.subtle.sign("HMAC", key, enc.encode(message)));
}

// Comparaison à temps constant, sans fuite de longueur : on compare les empreintes SHA-256.
export async function safeEqual(a, b) {
  const [x, y] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(String(a))),
    crypto.subtle.digest("SHA-256", enc.encode(String(b)))
  ]);
  const u = new Uint8Array(x),
    v = new Uint8Array(y);
  let d = 0;
  for (let i = 0; i < u.length; i++) d |= u[i] ^ v[i];
  return d === 0;
}

/* Secret partagé de la passerelle : en-tête x-ussd-secret ou Authorization: Bearer (à préférer), à défaut paramètre
   d'URL « secret » pour les passerelles qui ne permettent pas d'en-tête personnalisé. Secret absent ou trop court : fermé. */
export async function verifySecret({ headers, url, secret }) {
  if (!secret || secret.length < 16) return false;
  const m = /^Bearer\s+(.+)$/i.exec(headers.get("authorization") || "");
  let given = headers.get("x-ussd-secret") || (m ? m[1].trim() : "");
  if (!given) {
    try {
      given = new URL(url).searchParams.get("secret") || "";
    } catch {
      given = "";
    }
  }
  return given ? safeEqual(given, secret) : false;
}

// MSISDN -> chiffres seuls (9 à 15, comme la RPC suivi_public) ; null si invalide.
export function normalizeMsisdn(v) {
  const d = String(v ?? "").replace(/\D/g, "");
  return d.length >= 9 && d.length <= 15 ? d : null;
}

// Clé de limitation de débit : HMAC du MSISDN (9 derniers chiffres, comme suivi_public). Le numéro n'est jamais stocké.
export const rateKey = (secret, msisdn) => hmacHex(secret, "ussd-rate:" + msisdn.slice(-9));

/* Corps de la passerelle : formulaire (sessionId, serviceCode, phoneNumber, text) ou JSON ; alias courants acceptés. */
export function parseRequest(contentType, rawBody) {
  let f = {};
  try {
    if (/json/i.test(contentType || "")) f = JSON.parse(rawBody);
    else f = Object.fromEntries(new URLSearchParams(rawBody));
  } catch {
    return null;
  }
  if (!f || typeof f !== "object" || Array.isArray(f)) return null;
  const pick = (...k) => {
    for (const x of k) if (f[x] !== undefined && f[x] !== null) return String(f[x]);
    return "";
  };
  const msisdn = normalizeMsisdn(pick("phoneNumber", "msisdn", "MSISDN", "from", "phone"));
  const sessionId = pick("sessionId", "session_id", "sessionID").slice(0, 100);
  const text = pick("text", "input", "ussd_string", "ussdString").trim();
  if (!msisdn || !sessionId || text.length > 200) return null;
  return { msisdn, sessionId, text, serviceCode: pick("serviceCode", "service_code", "shortcode").trim().slice(0, 30) };
}

/* Numéro de suivi : sur un clavier USSD on ne tape que des chiffres. « 2026000123 » ou « 2026-000123 » deviennent
   FIM-2026-000123 ; le format complet reste accepté (simulateurs, tests). */
export function normalizeNum(v) {
  const s = String(v ?? "")
    .replace(/\s+/g, "")
    .toUpperCase();
  const d = /^([0-9]{4})-?([0-9]{6})$/.exec(s);
  if (d) return `FIM-${d[1]}-${d[2]}`;
  return NUM_RE.test(s) ? s : null;
}

/* Routage pur : texte cumulé -> décision. Suivre = « 1 » puis le numéro ; en cas de saisie invalide, le dernier
   segment fait foi (« 1*123*2026000123 »). */
export function route(text) {
  const seg = text === "" ? [] : text.split("*").map(s => s.trim());
  if (seg.length > MAX_SEGMENTS) return { kind: "end", msg: MSG.trop };
  if (!seg.length) return { kind: "con", msg: MSG.menu };
  if (seg[0] === "2" && seg.length === 1) return { kind: "infos" };
  if (seg[0] !== "1") return { kind: "end", msg: MSG.choixInvalide };
  if (seg.length === 1) return { kind: "con", msg: MSG.demandeNum };
  const num = normalizeNum(seg[seg.length - 1]);
  if (!num) return seg.length >= 5 ? { kind: "end", msg: MSG.trop } : { kind: "con", msg: MSG.numInvalide };
  return { kind: "suivi", num };
}

/* Commune du service : USSD_COMMUNES = {"*123#":"fimela","*":"slug-par-defaut"} (code de service -> slug). */
export function communeFor(serviceCode, mapJson) {
  let m;
  try {
    m = JSON.parse(mapJson || "{}");
  } catch {
    return null;
  }
  if (!m || typeof m !== "object") return null;
  const slug = m[serviceCode] ?? m["*"];
  return typeof slug === "string" && /^[a-z0-9][a-z0-9_-]{0,62}$/i.test(slug) ? slug : null;
}

// Alphabet sûr pour tous les terminaux : ASCII imprimable (accents et typographie repliés), retours à la ligne conservés.
export function ascii(s) {
  return String(s ?? "")
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[’‘`]/g, "'")
    .replace(/[“”«»]/g, '"')
    .replace(/[–—]/g, "-")
    .replace(/œ/g, "oe")
    .replace(/Œ/g, "OE")
    .replace(/æ/g, "ae")
    .replace(/Æ/g, "AE")
    .replace(/[^\x20-\x7E\n]/g, "");
}

const flat = s => ascii(s).replace(/\s+/g, " ").trim();

// Réponse finale : « CON » ou « END » + message, jamais plus de 160 caractères au total.
export function reply(kind, msg) {
  const head = kind === "con" ? "CON " : "END ";
  let body = ascii(msg).trim();
  const room = MAX_REPLY - head.length;
  if (body.length > room) body = body.slice(0, room - 3).trimEnd() + "...";
  return head + body;
}

const ST = {
  nouvelle: "Recue",
  depose: "Deposee",
  orientee: "Orientee vers le service competent",
  en_cours: "En cours de traitement",
  a_valider: "En attente de validation",
  en_attente_pieces: "Pieces complementaires a fournir",
  a_payer: "En attente de paiement",
  paye: "Payee",
  en_production: "En cours de preparation",
  traitee: "Traitee",
  acceptee: "Acceptee",
  pret_a_retirer: "Prete a retirer",
  retire: "Retiree",
  redirigee: "Redirigee vers un autre organisme",
  rejetee: "Rejetee",
  cloturee: "Cloturee"
};

const fmtDate = v => {
  const d = v ? new Date(v) : null;
  return d && !isNaN(d)
    ? [String(d.getUTCDate()).padStart(2, "0"), String(d.getUTCMonth() + 1).padStart(2, "0"), d.getUTCFullYear()].join("/")
    : "";
};

/* État d'un dossier (ligne de v_suivi_public) -> texte ≤ 156 caractères. L'essentiel d'abord ; les compléments ne sont
   ajoutés que s'ils tiennent en entier. */
export function formatSuivi(x) {
  const st = String(x.statut || "");
  const must = `${x.num_suivi} : ${ST[st] || ST.en_cours}.`;
  const extras = [];
  const du = Number(x.montant_du) || 0;
  if (st === "a_payer" && du > 0) extras.push(`A payer: ${Math.round(du)} FCFA au guichet.`);
  if (x.presence_requise) extras.push("Presence requise en mairie.");
  if (st === "pret_a_retirer") extras.push("Munissez-vous de votre piece d'identite.");
  const dt = fmtDate(x.date_maj);
  if (dt) extras.push(`Maj ${dt}.`);
  let out = ascii(must);
  const room = MAX_REPLY - 4;
  for (const e of extras) if ((out + " " + e).length <= room) out += " " + ascii(e);
  return out;
}

// Informations de la mairie (RPC ussd_info_mairie) -> texte ≤ 156 caractères ; les horaires sont raccourcis en dernier.
export function formatInfos(i) {
  const room = MAX_REPLY - 4;
  const nom = flat(i?.nom) || "Mairie";
  const tel = flat(i?.tel);
  const head = tel ? `${nom}. Tel: ${tel}.` : `${nom}.`;
  let hor = flat(i?.horaires);
  if (!hor) return head.length <= room ? head : head.slice(0, room - 3) + "...";
  const left = room - head.length - 1 - "Horaires: ".length;
  if (left < 8) return head.length <= room ? head : head.slice(0, room - 3) + "...";
  if (hor.length > left) hor = hor.slice(0, left - 3).trimEnd() + "...";
  return `${head} Horaires: ${hor}`;
}
