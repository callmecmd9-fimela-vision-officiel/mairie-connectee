// Paie : panneau de calcul (auto / manuel / Excel), adoption par RPC groupée, repli sans migration, import refusé si invalide. node tests/paie-ui.test.js
const vm = require("vm"), fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const eq = (a, b) => assert.equal(JSON.stringify(a), JSON.stringify(b)), J = f => fs.readFileSync(path.join(__dirname, "..", "js", f), "utf8");
function mk({ pr = "rh", rpc = async () => ({ data: 1, error: null }), statut = "brouillon" } = {}) {
  const handlers = [], rpcs = [], downloads = [], loads = [];
  const esc = s => String(s == null ? "" : s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const ctx = {
    E0: {}, T: "2026-11-28", PAS: { brouillon: "Brouillon" }, fmois: d => d, pnm: x => (x ? x.prenom + " " + x.nom : "—"), esc,
    fmt: n => String(+n || 0), fm: n => String(+n || 0), pn: (t, i, b) => `<section>${t}${b}</section>`, emp: m => `<p>${m}</p>`, frm: b => b,
    inp: (id, l, t, v) => `<input id="${id}" value="${esc(v)}">`, sel: (id, l, o, v) => `<select id="${id}">${v}</select>`, rw: (a, b) => `<div>${a}${b}</div>`,
    kp: (c, i, l, v) => `<k>${l}${v}</k>`, ev: (e, k, d) => d, render() {}, window: { scrollTo() {} }, scrollTo() {}, confirm: () => true,
    S: { cid: "c1", sa: false, pr, err: "", sel: { pai: "p1" }, pcpc: "c1", pcm: "auto", ed: {},
      db: { ppar: [], pai: [{ id: "p1", mois: "2026-11-01", statut, nb_agents: 1, total_brut: 0 }],
        per: [{ id: "a1", prenom: "Awa", nom: "<b>Diop</b>", matricule: "M1", actif: true }],
        rem: [{ personnel_id: "a1", salaire_base: 250000, indemnites: 0, statut_agent: "non_fonctionnaire", parts_fiscales: 3, parts_trimf: 2 }],
        pli: [{ id: "l1", paie_id: "p1", personnel_id: "a1", brut: 0, retenues: 0, net: 0 }] } },
    sb: { rpc: async (fn, a) => { rpcs.push([fn, a]); return rpc(fn, a); }, from: () => ({ select: () => ({ order: async () => ({ data: [], error: null }) }) }) },
    load: async k => loads.push(k), console, Blob: class { constructor(p, o) { this.p = p; this.o = o; } }, URL: { createObjectURL: () => "blob:x", revokeObjectURL() {} },
    document: { addEventListener: (n, fn) => handlers.push(fn), createElement: () => ({ click() { downloads.push(this.download); }, remove() {} }), body: { appendChild() {} }, getElementById: id => ctx.els[id] },
    SUB: { paie: () => '<section>A data-k="pai" x</section><section>LISTE</section>Aucun taux de cotisation ni d’impôt n’est appliqué automatiquement : saisissez le total des retenues.', remun: () => "<section>R</section>Les retenues (cotisations sociales, impôts) sont à saisir selon la réglementation applicable : aucun taux n’est appliqué par l’application." },
    els: {}, setTimeout: () => 0, TextEncoder, TextDecoder
  };
  ctx.D = () => ctx.S.db; ctx.globalThis = ctx;
  vm.createContext(ctx); vm.runInContext(J("paie-calc.js"), ctx); vm.runInContext(J("paie-ui.js"), ctx);
  const click = async (m, d = {}) => { const t = { dataset: Object.assign({ m }, d) }; for (const h of handlers) await h({ target: { closest: s => (s == "[data-m^=pc]" ? t : null) } }); };
  return { ctx, rpcs, downloads, loads, click, panel: () => vm.runInContext("paieCalcPanel(D().pai[0])", ctx) };
}
(async () => {
  let t = mk(), h = t.panel();
  assert.ok(/Adopter ce calcul \(1 ligne\)/.test(h) && /Automatique/.test(h) && /Manuel/.test(h) && /Excel/.test(h), "3 modes + adoption");
  assert.ok(h.includes("&lt;b&gt;Diop") && !h.includes("<b>Diop</b>"), "nom échappé");
  assert.ok(/net 304000/.test(h), "aperçu : exemple de référence 304 000");
  await t.click("pcauto", { id: "p1" });
  assert.equal(t.rpcs.length, 1); assert.equal(t.rpcs[0][0], "paie_appliquer_calcul");
  const it = t.rpcs[0][1].p_lignes[0]; eq([it.id, it.brut, it.retenues, it.charges, t.rpcs[0][1].p_mode], ["l1", 320000, 16000, 33540, "auto"]);
  eq(t.loads[0], ["paies", "paie_lignes"]); assert.ok(/appliqué/.test(t.ctx.S.err));
  // encapsulation : panneau inséré juste après le panneau de la paie sélectionnée, textes obsolètes remplacés, maire.js intact
  const w = t.ctx.SUB.paie();
  assert.ok(w.indexOf("Calcul de la paie") > w.indexOf("A data-k") && w.indexOf("Calcul de la paie") < w.indexOf("LISTE"), "panneau après la paie sélectionnée");
  assert.ok(!/Aucun taux de cotisation/.test(w) && /Trois modes de calcul/.test(w), "texte obsolète remplacé");
  const rm = t.ctx.SUB.remun(); assert.ok(/Exporter les rémunérations/.test(rm) && !/aucun taux n’est appliqué/.test(rm), "remun : export + texte");
  t.ctx.S.ed = { e: "rem", r: { personnel_id: "a1", salaire_base: 250000, parts_fiscales: 3, parts_trimf: 2 } };
  assert.ok(/Profil de paie/.test(t.ctx.SUB.remun()), "remun : profil en édition"); t.ctx.S.ed = {};
  // repli : migration absente -> RPC existante paie_maj_ligne, avec message explicite
  t = mk({ rpc: async fn => (fn == "paie_appliquer_calcul" ? { error: { code: "PGRST202" } } : { data: null, error: null }) });
  await t.click("pcauto", { id: "p1" });
  eq(t.rpcs.map(r => r[0]), ["paie_appliquer_calcul", "paie_maj_ligne"]); eq([t.rpcs[1][1].p_brut, t.rpcs[1][1].p_retenues], [320000, 16000]);
  assert.ok(/migration/.test(t.ctx.S.err));
  // droits : le comptable ne peut ni calculer ni appliquer ; paie non brouillon -> aucune application
  t = mk({ pr: "finances" }); assert.ok(!/Adopter/.test(t.panel())); await t.click("pcauto", { id: "p1" }); assert.equal(t.rpcs.length, 0);
  t = mk({ statut: "valide" }); assert.ok(!/Adopter/.test(t.panel())); await t.click("pcauto", { id: "p1" }); assert.equal(t.rpcs.length, 0);
  // exports .xlsx
  t = mk(); await t.click("pcxl", { id: "p1" }); await t.click("pcxlall"); await t.click("pcrx"); await t.click("pcmod", { id: "p1" });
  eq(t.downloads, ["paie-2026-11.xlsx", "paies-2026-11-28.xlsx", "remunerations-2026-11-28.xlsx", "modele-paie-2026-11.xlsx"]);
  // import CSV : fichier invalide refusé en entier, rien n'est écrit ; fichier valide appliqué en mode excel
  t = mk(); t.ctx.els.pc_file = { files: [{ name: "x.csv", text: async () => "Matricule;Agent;Brut;Retenues\nM1;;100;200\nM7;;1;0\n" }] };
  await t.click("pcimp", { id: "p1" }); assert.equal(t.rpcs.length, 0); assert.ok(/Import refusé/.test(t.ctx.S.err));
  t.ctx.els.pc_file = { files: [{ name: "x.csv", text: async () => "Matricule;Agent;Brut;Retenues\nM1;;300000;12 000\n" }] };
  await t.click("pcimp", { id: "p1" }); assert.equal(t.rpcs[0][1].p_mode, "excel"); eq([t.rpcs[0][1].p_lignes[0].brut, t.rpcs[0][1].p_lignes[0].retenues], [300000, 12000]);
  console.log("OK   paie-ui : modes, adoption, repli, droits, exports, import");
})().catch(e => { console.error(e); process.exit(1); });
