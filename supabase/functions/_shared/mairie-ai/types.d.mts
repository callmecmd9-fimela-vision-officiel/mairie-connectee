// MAIRIE AI — contrats inter-modules. Chaque module ne parle qu'à travers ces types.
// Alignés sur le schéma de production (relevé du 2026-12-15) : demarches.pieces et demarches.conditions sont du TEXTE.

export type LangCode = "fr" | "wo" | "srr" | "mixte";
export const LANG_CODES: readonly LangCode[];

// ---------- NLU ----------
export interface NluResult {
  normalizedText: string;
  language: LangCode;
  languageConfidence: number; // 0..1
  matchedEntries: LexicalMatch[];
  intent: IntentResult | null;
  entities: Record<string, string>; // slots non identifiants uniquement
}

export interface LexicalMatch {
  entryId: string;
  lookupTerm: string;
  matchKind: "lemma" | "variant" | "inflected" | "translation";
  score: number; // 0..1
  senseId: string | null;
}

export interface IntentResult {
  name: string; // ex. 'demande_acte_naissance'
  confidence: number; // 0..1
  source: "rules" | "semantic" | "model";
}

// ---------- Dialogue ----------
export interface DialogueState {
  sessionId: string;
  communeId: string;
  language: LangCode;
  lastIntent: string | null;
  slots: Record<string, string>; // liste blanche uniquement
  ttlMinutes: number;
  createdAt: string; // ISO 8601
  updatedAt: string; // ISO 8601
}

// ---------- Retrieval ----------
export type SourceType = "demarche" | "service" | "kb_article";

export interface FactMetadata {
  frais?: string | null;
  delai?: string | null;
  pieces?: string | null; // texte libre (demarches.pieces)
  conditions?: string | null; // texte libre (demarches.conditions)
  autorite?: string | null;
  retrait?: string | null;
  lien_externe?: string | null;
  relevee_etat?: boolean;
  horaires?: string | null;
  contact?: string | null;
  slug?: string;
  language?: LangCode;
  [k: string]: unknown;
}

export interface RetrievedFact {
  sourceType: SourceType;
  sourceId: string;
  title: string;
  excerpt: string;
  score: number; // 0..1
  metadata: FactMetadata;
}

// ---------- Réponse ----------
export type AnswerLevel = "A" | "B" | "C";

export interface NumericCheckResult {
  passed: boolean;
  offendingTokens: string[];
}

export interface AnswerPlan {
  level: AnswerLevel;
  language: LangCode;
  templateId: string | null;
  facts: RetrievedFact[];
  numericCheck: NumericCheckResult;
  clarificationQuestion: string | null;
  fallbackReason: string | null;
}

// ---------- Fournisseurs ----------
export interface LLMRequest {
  system: string;
  messages: Array<{ role: "user" | "assistant"; content: string }>;
  maxTokens?: number;
  temperature?: number;
  metadata: { communeId: string; traceId: string };
}

export interface LLMResponse {
  text: string;
  provider: string;
  model: string;
  usage: { inputTokens: number; outputTokens: number };
  latencyMs: number;
}

export interface LLMProvider {
  name: string;
  complete(req: LLMRequest): Promise<LLMResponse>;
}

export interface EmbeddingProvider {
  name: string;
  embed(texts: string[]): Promise<number[][]>;
}

export interface ASRResult {
  text: string;
  confidence: number;
  durationMs: number;
}

export interface ASRProvider {
  name: string;
  transcribe(audio: Uint8Array, langHint: LangCode): Promise<ASRResult>;
}

export interface TTSProvider {
  name: string;
  synthesize(text: string, lang: LangCode, voice?: string): Promise<Uint8Array>;
}

// ---------- Réponse publique (contrat de assistant-chat inchangé ; champs ajoutés facultatifs) ----------
export interface AssistantResponse {
  reponse: string;
  sources?: Array<{ type: SourceType; id: string; title: string }>;
  langue?: LangCode;
  clarification?: string;
  answerLevel?: AnswerLevel;
}

// ---------- RPC kb_search (service_role uniquement) ----------
export interface KbSearchParams {
  p_commune_id: string;
  p_query: string;
  p_lang?: LangCode;
  p_limit?: number; // défaut 5, max 10
}

export interface KbSearchRow {
  source_type: SourceType;
  source_id: string;
  titre: string;
  extrait: string;
  score: number;
  metadata: FactMetadata;
}

// ---------- Slots ----------
export const ALLOWED_SLOTS: readonly [
  "intent",
  "language",
  "commune_slug",
  "localite_id",
  "type_demarche",
  "statut_demande",
  "date_rdv",
  "service_id",
];
export const FORBIDDEN_SLOTS: readonly [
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
];
export const ANSWER_LEVELS: readonly AnswerLevel[];
export const SOURCE_TYPES: readonly SourceType[];
export const KB_SEARCH_LIMIT_MAX: 10;
export const KB_FACTS_MAX: 5;

export type AllowedSlot = (typeof ALLOWED_SLOTS)[number];
export type ForbiddenSlot = (typeof FORBIDDEN_SLOTS)[number];
