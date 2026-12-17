// MAIRIE LEXICON — noyau de compréhension wolof/français. Pur : sans réseau, sans base, sans journal.
import { INTENTS, UTTERANCES, TERMS, META } from "../lexicon/data.mjs";
import { LOCALITES } from "../lexicon/localites.mjs";
import { fold, tokens } from "./normalize.mjs";

export const MAX_INPUT = 500;
export const THRESHOLDS = Object.freeze({ accept: 0.5, margin: 0.1, clarify: 0.25 }); // non calibrés

const words = (s) => new Set(tokens(s));
const STOP_FR = words("je j tu il elle on nous vous le la les l un une des d de du au aux à a et ou en pour dans sur avec mon ma mes ton ta son sa ses ce ça cette qui que qu quoi est suis être avoir ai voudrais veux souhaite bonjour merci comment où mairie");
const STOP_WO = words("dama dafa damay ma maa mu nu ñu yu bi ba mi gi ji li si wi ak ci ca la laa lan naka ngir bu su na nga ngeen war def bëgg sama sunu am");
const STOP = new Set([...STOP_FR, ...STOP_WO]);

function features(text) {
  const out = new Map();
  const add = (k, w) => out.set(k, (out.get(k) ?? 0) + w);
  for (const t of tokens(text)) {
    if (STOP.has(t)) continue;
    add(t, 1);
    const p = `^${t}$`;
    for (let i = 0; i + 3 <= p.length; i++) add("#" + p.slice(i, i + 3), 0.3);
  }
  return out;
}

const docs = [...UTTERANCES, ...INTENTS.map(([id, , need]) => [id, "fr", need])]
  .map(([intent, , text]) => ({ intent, f: features(text) }));
const df = new Map();
for (const { f } of docs) for (const k of f.keys()) df.set(k, (df.get(k) ?? 0) + 1);
const weigh = (f) => {
  let n = 0;
  const v = new Map();
  for (const [k, tf] of f) {
    const x = tf * Math.log(1 + docs.length / (1 + (df.get(k) ?? 0)));
    v.set(k, x);
    n += x * x;
  }
  return { v, n: Math.sqrt(n) };
};
const index = docs.map((d) => ({ intent: d.intent, ...weigh(d.f) }));

// Indices de langue : uniquement les mots propres à une seule des deux langues.
const vocab = { fr: new Set(STOP_FR), wo: new Set(STOP_WO) };
for (const [, lang, text] of UTTERANCES) for (const t of tokens(text)) vocab[lang].add(t);
const shared = new Set([...vocab.fr].filter((t) => vocab.wo.has(t)));

export function detectLanguage(text) {
  let fr = 0, wo = 0;
  for (const t of tokens(text)) {
    if (shared.has(t)) continue;
    if (vocab.fr.has(t)) fr++;
    else if (vocab.wo.has(t)) wo++;
  }
  if (fr >= 2 && wo >= 2) return "mixte";
  if (wo >= 2 && wo > fr) return "wo";
  if (fr >= 2 && fr > wo) return "fr";
  return null; // abstention : un seul mot ne suffit pas
}

const places = LOCALITES.map((nom) => ({ id: fold(nom).replace(/ /g, "-"), nom, key: ` ${fold(nom)} ` }))
  .sort((a, b) => b.key.length - a.key.length);

export function findLocalites(text) {
  let rest = ` ${fold(text)} `;
  const found = [];
  for (const { id, nom, key } of places) {
    if (!rest.includes(key)) continue;
    found.push({ id, nom });
    rest = rest.split(key).join(" | ");
  }
  // « Ndangane » seul : deux localités possibles, aucune n'est choisie d'office.
  if (rest.includes(" ndangane ")) {
    found.push(...places.filter((p) => p.key.startsWith(" ndangane ")).map(({ id, nom }) => ({ id, nom, ambigu: true })));
  }
  return found;
}

const terms = TERMS.map(([id, fr, wo]) => ({
  id, fr, wo,
  keys: `${fr}/${wo}`.split(/[\/;]/).map(fold).filter((k) => k.length >= 4 && !STOP.has(k)),
}));

export function findTerms(text, limit = 8) {
  const hay = ` ${fold(text)} `;
  return terms.filter((t) => t.keys.some((k) => hay.includes(` ${k} `)))
    .slice(0, limit).map(({ id, fr, wo }) => ({ id, fr, wo, statut: "candidat" }));
}

export function rankIntents(text, limit = 3) {
  const q = weigh(features(text));
  if (!q.n) return [];
  const best = new Map();
  for (const d of index) {
    let dot = 0;
    for (const [k, x] of q.v) dot += x * (d.v.get(k) ?? 0);
    const score = dot / (q.n * d.n || 1);
    if (score > (best.get(d.intent) ?? 0)) best.set(d.intent, score);
  }
  return [...best].sort((a, b) => b[1] - a[1]).slice(0, limit).map(([id, score]) => {
    const [, domaine, besoin] = INTENTS.find((i) => i[0] === id);
    return { intent: id, domaine, besoin, score: Math.round(score * 1000) / 1000 };
  });
}

export function analyze(input) {
  const text = String(input ?? "").slice(0, MAX_INPUT);
  const candidates = rankIntents(text);
  const [a, b] = candidates;
  let issue = "abstention";
  if (a && a.score >= THRESHOLDS.accept && a.score - (b?.score ?? 0) >= THRESHOLDS.margin) issue = "candidat";
  else if (a && a.score >= THRESHOLDS.clarify) issue = "clarification";

  // Texte français seul : aucune formulation wolof non validée n'est adressée au citoyen.
  const question = issue === "clarification"
    ? `Voulez-vous : ${candidates.filter((c) => c.score >= THRESHOLDS.clarify)
        .map((c) => c.besoin.replace(/\.$/, "").replace(/^./, (x) => x.toLowerCase())).join(" ; ou ")} ?`
    : issue === "abstention"
      ? "Je n'ai pas bien compris. Pouvez-vous reformuler, ou contacter l'accueil de la mairie ?"
      : null;

  return {
    language: detectLanguage(text),
    issue,
    intent: issue === "candidat" ? a.intent : null,
    candidates: issue === "abstention" ? [] : candidates,
    question,
    localites: findLocalites(text),
    termes: findTerms(text),
    automatic_reply_allowed: false,
    lexicon_version: META.version,
  };
}
