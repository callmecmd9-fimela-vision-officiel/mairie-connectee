// État de session minimal et pur (la persistance ai_sessions viendra en Phase D). TTL 30 min comme la table.
import { filtrerSlots } from "./slots.mjs";

export const TTL_MS = 30 * 60 * 1000;

export const nouvelleSession = (now = Date.now()) => ({ slots: {}, updatedAt: now });
export const estExpiree = (s, now = Date.now()) => !s || now - s.updatedAt > TTL_MS;

export function avancer(session, slots, now = Date.now()) {
  const base = estExpiree(session, now) ? nouvelleSession(now) : session;
  return { slots: { ...base.slots, ...filtrerSlots(slots) }, updatedAt: now };
}
