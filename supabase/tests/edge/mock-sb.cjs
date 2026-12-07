const thenableOnly = p => ({ then: (res, rej) => p.then(res, rej) });
// Faux @supabase/supabase-js en mémoire, juste ce qu'il faut pour le webhook
const S = globalThis.__STATE;
function builder(table) {
  const b = { table, op: "select", filters: {}, payload: null };
  const run = () => {
    if (table === "assistant_configs") return { data: S.cfg, error: null };
    if (table === "assistant_menu_items") return { data: S.menu, error: null };
    if (table === "rdv_planning") return { data: S.planning === false ? null : { actif: true }, error: null };
    if (table === "assistant_conversations") {
      if (b.op === "insert") { S.conv = { id: "conv1", etat: "ACCUEIL", contexte: {}, expire_at: new Date(Date.now() + 3600e3).toISOString(), ...b.payload }; return { data: S.conv, error: null }; }
      if (b.op === "update") { S.convUpdates.push(b.payload); Object.assign(S.conv, b.payload); return { data: null, error: null }; }
      return { data: S.conv, error: null };
    }
    if (table === "assistant_contacts") return { data: S.consent ? { consentement: "accepte" } : null, error: null };
    if (table === "assistant_messages") { if (b.op === "update") S.msgUpdates.push(b.payload); if (b.op === "insert" && S.dupMsg) return { data: null, error: { code: "23505" } }; return { data: null, error: null }; }
    return { data: [], error: null };
  };
  const chain = new Proxy(b, {
    get(t, k) {
      if (k === "then") return (res, rej) => Promise.resolve(run()).then(res, rej);
      if (["select", "eq", "gt", "order", "limit", "in"].includes(k)) return () => chain;
      if (k === "insert" || k === "update") return (p) => { b.op = k; b.payload = p; return chain; };
      if (k === "single" || k === "maybeSingle") return () => Promise.resolve(run());
      return undefined;
    }
  });
  return chain;
}
module.exports = {
  createClient: () => ({
    from: builder,
    rpc: (name, args) => thenableOnly((async () => {
      S.rpcCalls.push({ name, args });
      if (name === "assistant_rate_limit_hit") return { data: !!((S.limitStop && String(args.p_contact_hash).startsWith("stop:")) || (S.limitRdv && String(args.p_contact_hash).startsWith("rdv:"))) };
      if (name === "assistant_get_token") return { data: "TOKEN" };
      if (name === "assistant_suivi") return args.p_commune === "c1" && args.p_num === "FIM-2026-000123" && args.p_tel === "221770000001" ? { data: { message: "Votre demande est prête." }, error: null } : { data: null, error: null };
      if (name === "assistant_opt_in") { S.consent = true; return { data: "cid", error: S.failOptIn ? { message: "x" } : null }; }
      if (name === "assistant_opt_out") { S.consent = false; return { data: null, error: S.failOptOut ? { message: "x" } : null }; }
      if (name === "assistant_handoff_open") { S.handoffOpen = true; return { data: "h1", error: S.failHandoff ? { message: "x" } : null }; }
      if (name === "assistant_handoff_message_in") return { data: !!S.handoffOpen, error: null };
      if (name === "assistant_handoff_close") { S.handoffOpen = false; return { data: true, error: null }; }
      if (name === "assistant_rekey_contact") return { data: "aucun", error: S.failRekey ? { message: "x" } : null };
      if (name === "assistant_subscribe") return { data: true, error: null };
      if (name === "assistant_rdv_dates") return { data: S.rdvJours ?? [{ jour: "2026-12-10" }, { jour: "2026-12-11" }], error: null };
      if (name === "assistant_rdv_heures") return { data: S.rdvHeures ?? [{ heure: "09:00:00" }, { heure: "09:30:00" }], error: null };
      if (name === "assistant_rdv_creer") return S.rdvError ? { data: null, error: { message: S.rdvError } } : { data: "RDV-TEST1", error: null };
      if (name === "assistant_rdv_liste") return { data: S.rdvListe ?? [], error: null };
      if (name === "assistant_rdv_annuler") return { data: S.rdvAnnuler !== false, error: null };
      if (name === "assistant_taxes_a_payer") return S.taxError ? { data: null, error: { code: S.taxError, message: "x" } } : { data: S.taxes ?? [], error: null };
      if (name === "assistant_demarches_liste") return { data: S.demListe ?? Array.from({ length: 11 }, (_, i) => ({ id: `00000000-0000-4000-8000-0000000000${String(i).padStart(2, "0")}`, titre: `Démarche ${i + 1}` })), error: null };
      if (name === "assistant_demarche_info") return { data: S.demInfo === null ? [] : [S.demInfo ?? { titre: "Acte de naissance", pieces: "Pièce d'identité", delai: "48 h", frais: "" }], error: null };
      if (name === "assistant_demande_creer") return S.demError ? { data: null, error: { message: S.demError } } : { data: "FIM-2026-000777", error: null };
      return { data: null, error: null };
    })())
  })
};
