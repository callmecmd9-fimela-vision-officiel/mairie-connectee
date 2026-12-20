// Types de agent.mjs (fonctions pures, testées avec Node) pour le contrôle de types Deno.
export const MAX_TOURS: number;
export const MAX_ECRITURES: number;
export const STATUTS: Record<string, string>;
export const OUTILS: { name: string; description: string; input_schema: Record<string, unknown> }[];
export type Compte = { creations: number; modifications: number; rdv: number; annulations: number };
export type Contexte = {
  admin: { rpc: (nom: string, args: Record<string, unknown>) => PromiseLike<{ data: any; error: { message?: string; code?: string } | null }> };
  communeId: string;
  demarches: { id: string; titre?: unknown }[];
  nbMessages: number;
  ecritures: { n: number };
  compte: Compte;
};
export function executerOutil(nom: string, entree: unknown, ctx: Contexte): Promise<Record<string, unknown>>;
export function boucleAgent(a: {
  messages: { role: "user" | "assistant"; content: string }[];
  appeler: (messages: unknown[]) => Promise<{ stop_reason?: string; content?: any[] }>;
  ctx: Contexte;
}): Promise<{ reponse: string; tours: number; compte: Compte }>;
export function nouveauContexte(a: { admin: Contexte["admin"]; communeId: string; demarches?: { id: string; titre?: unknown }[]; nbMessages: number }): Contexte;
