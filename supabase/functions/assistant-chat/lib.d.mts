// Types de lib.mjs (fonctions pures, testées avec Node) pour le contrôle de types Deno.
export const MAX_BODY: number;
export const MAX_MESSAGES: number;
export const MAX_CHARS: number;
export const DEMARCHES_MAX: number;
export function nettoyer(v: unknown, n?: number): string;
export function communesActives(env: string | undefined | null): string[];
export type Message = { role: "user" | "assistant"; content: string };
export type Requete =
  | { ok: false; status: number; error: string }
  | { ok: true; commune: string; ping: boolean; messages: Message[] };
export function lireRequete(texte: string): Requete;
export type Infos = { slogan?: unknown; devise?: unknown; horaires?: unknown; tel?: unknown; adresse?: unknown; email?: unknown };
export type Demarche = { titre?: unknown; frais?: unknown; delai?: unknown; pieces?: unknown; conditions?: unknown };
export type Tarif = { type_service?: unknown; montant?: unknown };
export function construireSysteme(d: { commune: { nom?: unknown }; infos?: Infos; demarches?: Demarche[]; tarifs?: Tarif[]; outils?: boolean }): string;
