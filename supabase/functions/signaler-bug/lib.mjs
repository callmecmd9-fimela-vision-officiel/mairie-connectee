// Logique pure de signaler-bug (testable sous Node : tests/rapports-bug.test.js). Aucune dépendance Deno : seul globalThis.crypto est utilisé.
// Principe : ne jamais conserver de donnée personnelle ni de secret. Tout texte reçu est nettoyé (jetons, e-mails, numéros) puis tronqué.

export const MAX_BODY = 8192;
export const APPS = ["citoyen", "mairie", "saas"];
export const SOURCES = ["auto", "agent"];
const SLUG_RE = /^[a-z0-9-]{1,40}$/;
const TELEPHONE_RE = /\+?\d(?:[\s.-]?\d){7,}/g;
const JETON_RE = /eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]*/g;
const CLE_RE =
  /\b(access_token|refresh_token|token|apikey|api_key|secret|password|mot_de_passe|authorization|bearer)(["']?\s*[:=]\s*["']?|\s+)[^\s"'&,;]{4,}/gi;
const EMAIL_RE = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;

/** Retire caractères de contrôle, jetons, secrets, e-mails et numéros ; tronque à max caractères. */
export function nettoyer(valeur, max = 500) {
  if (valeur === null || valeur === undefined) return "";
  let s = String(valeur).replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, " ");
  s = s
    .replace(JETON_RE, "[jeton]")
    .replace(CLE_RE, (_m, nom) => `${nom}=[masqué]`)
    .replace(EMAIL_RE, "[email]")
    .replace(TELEPHONE_RE, "[numéro]");
  return s.trim().slice(0, max);
}

const nettoyerLigne = (v, max) => nettoyer(v, max).replace(/\s+/g, " ");

/** Valide et nettoie le corps JSON reçu. Retourne { ok:true, rapport } ou { ok:false, status, error }. */
export function parseRapport(texte) {
  if (typeof texte !== "string" || !texte.length || texte.length > MAX_BODY)
    return { ok: false, status: 413, error: "Requête trop grande" };
  let b;
  try {
    b = JSON.parse(texte);
  } catch (_) {
    return { ok: false, status: 400, error: "JSON invalide" };
  }
  if (!b || typeof b !== "object" || Array.isArray(b)) return { ok: false, status: 400, error: "Requête invalide" };
  if (!SOURCES.includes(b.source) || !APPS.includes(b.app)) return { ok: false, status: 400, error: "Requête invalide" };
  const message = nettoyer(b.message, 1000);
  if (!message) return { ok: false, status: 400, error: "Message obligatoire" };
  let page = String(b.page ?? "").split(/[?#]/)[0];
  page = page.startsWith("/") ? nettoyerLigne(page, 200) : "";
  const c = b.contexte && typeof b.contexte === "object" && !Array.isArray(b.contexte) ? b.contexte : {};
  const contexte = {};
  if (typeof c.commune === "string" && SLUG_RE.test(c.commune)) contexte.commune = c.commune;
  if (typeof c.vp === "string") contexte.vp = nettoyerLigne(c.vp, 20);
  if (typeof c.lang === "string") contexte.lang = nettoyerLigne(c.lang, 12);
  if (typeof c.online === "boolean") contexte.online = c.online;
  if (Array.isArray(c.recents))
    contexte.recents = c.recents
      .slice(0, 3)
      .map(x => nettoyerLigne(x, 200))
      .filter(Boolean);
  return {
    ok: true,
    rapport: {
      source: b.source,
      app: b.app,
      page,
      message,
      stack: nettoyer(b.stack, 3000),
      contexte,
      contact: b.source === "agent" ? nettoyerLigne(b.contact, 200) : "",
      ua: nettoyerLigne(b.ua, 300)
    }
  };
}

/** Clé de limitation : empreinte tronquée de l'IP vue par la passerelle (jamais l'IP elle-même). */
export async function cleAppelant(headers) {
  const ip = (headers.get("cf-connecting-ip") ?? headers.get("x-real-ip") ?? headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
  if (!ip) return "inconnu";
  const h = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("bug:" + ip));
  return Array.from(new Uint8Array(h))
    .slice(0, 8)
    .map(x => x.toString(16).padStart(2, "0"))
    .join("");
}

/** Objet et corps (texte brut, aucun HTML) de l'e-mail. */
export function construireMail(r, id) {
  const type = r.source === "agent" ? "Signalement" : "Erreur";
  const objet = `[Bug ${r.app}] ${type} #${id} : ${r.message.replace(/\s+/g, " ").slice(0, 70)}`;
  const lignes = [
    `${type} (${r.source === "agent" ? "signalé par un agent" : "détectée automatiquement"})`,
    `Application : ${r.app}`,
    `Page : ${r.page || "—"}`,
    ...(r.contexte.commune ? [`Commune : ${r.contexte.commune}`] : []),
    `Navigateur : ${r.ua || "—"}`,
    ...(r.contact ? [`Contact laissé : ${r.contact}`] : []),
    "",
    "Message :",
    r.message,
    ...(r.stack ? ["", "Trace :", r.stack] : []),
    ...(r.contexte.recents && r.contexte.recents.length
      ? ["", "Erreurs récentes sur la page :", ...r.contexte.recents.map(x => "- " + x)]
      : []),
    "",
    `Rapport n° ${id} (table rapports_bug).`
  ];
  return { objet, texte: lignes.join("\n") };
}
