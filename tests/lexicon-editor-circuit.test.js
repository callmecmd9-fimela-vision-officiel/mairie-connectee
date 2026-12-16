// L'éditeur passe par le circuit de la migration 2 : brouillon sans statut, puis lex_submit.
const fs = require("node:fs"),
  vm = require("node:vm"),
  assert = require("node:assert/strict");
const calls = [],
  on = {},
  fields = {};
const sb = {
  from: table => ({ insert: row => (calls.push([table, row]), { select: () => ({ single: async () => ({ data: { id: "c1" } }) }) }) }),
  rpc: async (name, args) => (calls.push([name, args]), {})
};
const ctx = {
  sb,
  S: { view: "lex_editor", uid: "u1", cid: null },
  V: {},
  document: { addEventListener: (t, f) => (on[t] = f) },
  window: { alert: m => assert.fail(m) },
  FormData: class {
    get(k) {
      return fields[k];
    }
  }
};
vm.createContext(ctx);
vm.runInContext(fs.readFileSync("js/lexicon-editor.js", "utf8") + ';LXE.roles=[{role:"lex_contributor"}]', ctx);
(async () => {
  Object.assign(fields, {
    lemma: "jamm",
    language_code: "wo",
    entry_kind: "word",
    visibility: "commune",
    definition: "paix",
    source_id: "s1"
  });
  await on.submit({ target: { id: "lxe-new" }, preventDefault() {} });
  const [[table, row], [rpc, args]] = calls;
  assert.equal(table, "lex_contributions");
  assert.deepEqual(Object.keys(row).sort(), ["commune_id", "contribution_type", "payload", "submitter_id"]);
  assert.equal(row.payload.entry.lemma, "jamm");
  assert.equal(row.payload.sources[0].source_id, "s1");
  assert.equal(rpc, "lex_submit");
  assert.equal(args.p_contribution_id, "c1");
  console.log("PASS: l'éditeur crée un brouillon puis appelle lex_submit");
})().catch(e => {
  console.error(e);
  process.exit(1);
});
