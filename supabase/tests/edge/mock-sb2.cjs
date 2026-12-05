// Comme le vrai builder Supabase : thenable sans .catch (une utilisation de .catch sur rpc() doit échouer ici aussi)
const thenableOnly = p => ({ then: (res, rej) => p.then(res, rej) });
const S = globalThis.__S;
function builder(table) {
  const b = { op: "select", payload: null };
  const run = () => {
    if (table === "assistant_configs") { if (b.op === "update") { S.cfgUpdates.push(b.payload); return { data: null, error: null }; } return { data: S.cfg, error: null }; }
    if (table === "assistant_modeles") return { data: S.modeles, error: null };
    if (table === "assistant_contacts") return { data: S.contact, error: null };
    if (table === "assistant_erreurs") { if (b.op === "insert") S.errors.push(b.payload.code); return { data: [], error: null }; }
    return { data: null, error: null };
  };
  const chain = new Proxy(b, { get(t, k) {
    if (k === "then") return (res, rej) => Promise.resolve(run()).then(res, rej);
    if (["select", "eq", "gt", "order", "limit"].includes(k)) return () => chain;
    if (k === "insert" || k === "update") return p => { b.op = k; b.payload = p; return chain; };
    if (k === "single" || k === "maybeSingle") return () => Promise.resolve(run());
  } });
  return chain;
}
module.exports = { createClient: () => ({ from: builder, rpc: (name, a) => thenableOnly((async () => {
  S.rpc.push({ name, a });
  if (name === "assistant_claim_notifications") return { data: S.batch, error: null };
  if (name === "assistant_get_token") return { data: S.token, error: null };
  if (name === "assistant_rate_limit_hit") return { data: !!S.limited, error: null };
  return { data: null, error: null };
})()) }) };
