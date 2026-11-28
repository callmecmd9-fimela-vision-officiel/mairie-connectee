/* Paie du personnel : calcul automatique (barèmes Sénégal), mode manuel, mode Excel, exports .xlsx, paramètres datés.
   Chargé après maire.js ; encapsule SUB.paie et SUB.remun sans modifier maire.js. Moteur : js/paie-calc.js. */
E0.ppar = [];
const PCX = () => (typeof PaieCalc !== "undefined" ? PaieCalc : null),
  PC_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  pcMode = () => S.pcm || "auto",
  pcW = () => ["maire", "rh"].includes(S.pr) && !S.sa,
  pcG = id => (document.getElementById(id) || {}).value,
  pcN = v => (v === "" || v == null || !isFinite(+v) ? null : +v),
  pcE = e => {
    const c = e && e.code, m = (e && e.message) || "";
    if (c === "PGRST202" || c === "42883" || /column .* does not exist|schema cache/i.test(m))
      return "Fonction non disponible sur le serveur : appliquez la migration supabase/proposed/20261229_paie_calcul_senegal.sql.";
    if (c === "28000" || c === "PGRST301") return "Session expirée : reconnectez-vous puis réessayez.";
    return m || "Erreur réseau.";
  },
  pcDl = (octets, nom, type) => {
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([octets], { type }));
    a.download = nom;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  },
  pcParams = mois => PCX().parametres(S.db.ppar, mois || T);
/* Paramètres de la commune (table paie_parametres) : chargés à la demande, valeurs par défaut si la table est absente. */
function pcLoad() {
  if (S.pcpc === S.cid || !S.cid || typeof sb === "undefined") return;
  S.pcpc = S.cid;
  Promise.resolve(sb.from("paie_parametres").select("*").order("date_effet"))
    .then(r => {
      S.db.ppar = r && !r.error ? r.data || [] : [];
      render();
    })
    .catch(() => {
      S.db.ppar = [];
    });
}
const pcLignes = o => D().pli.filter(l => l.paie_id == o.id);
const pcCalcul = o => {
  const d = D(), P = pcParams(o.mois);
  return pcLignes(o)
    .map(l => {
      const p = d.per.find(x => x.id == l.personnel_id) || {}, r = d.rem.find(x => x.personnel_id == l.personnel_id);
      return { l, p, r, c: r ? PCX().calculer(PCX().agentDepuis(r), P) : null };
    })
    .sort((a, b) => pnm(a.p).localeCompare(pnm(b.p)));
};
const pcDetailLigne = x => {
  const c = x.c || (x.l.detail && Object.keys(x.l.detail).length ? x.l.detail : null);
  if (!c) return `<div class="mut" data-sty="font-size:13px">Brut ${fmt(x.l.brut)} · retenues ${fmt(x.l.retenues)} · <b>net ${fmt(x.l.net)}</b></div>`;
  const rc = (+c.ipres || 0) + (+c.ipres_cadre || 0) + (+c.pension || 0);
  return `<div class="mut" data-sty="font-size:13px">Brut ${fmt(c.brut)} · cotisations ${fmt(rc)}${+c.ipm ? " · IPM " + fmt(c.ipm) : ""} · IR ${fmt(c.ir)} · TRIMF ${fmt(c.trimf)}${+c.autres_retenues ? " · autres " + fmt(c.autres_retenues) : ""} · <b>net ${fmt(c.net)}</b></div>${(c.alertes || []).map(a => `<div class="mut" data-sty="font-size:12px">⚠ ${esc(a)}</div>`).join("")}`;
};
function pcLignesExport(o) {
  const d = D();
  return pcLignes(o)
    .map(l => ({ l, p: d.per.find(x => x.id == l.personnel_id) || {}, c: l.detail && Object.keys(l.detail).length ? l.detail : null }))
    .sort((a, b) => pnm(a.p).localeCompare(pnm(b.p)));
}
function pcExportEtat(o) {
  const X = pcLignesExport(o), n = v => +v || 0;
  const etat = [["Matricule", "Agent", "Fonction", "Service", "Mode", "Brut (FCFA)", "IPRES / pension", "IPM", "IR", "TRIMF", "Autres retenues", "Total retenues", "Net à payer", "Charges employeur"]].concat(
    X.map(({ l, p, c }) => [p.matricule || "", pnm(p), p.fonction || "", p.service || "", l.mode_calcul || "manuel", n(l.brut), c ? n(c.ipres) + n(c.ipres_cadre) + n(c.pension) : "", c ? n(c.ipm) : "", c ? n(c.ir) : "", c ? n(c.trimf) : "", c ? n(c.autres_retenues) : "", n(l.retenues), n(l.net), n(l.charges_employeur)])
  );
  const ch = [["Matricule", "Agent", "IPRES", "IPRES cadres", "CSS famille", "CSS accidents", "CFCE", "IPM", "Pension", "Total charges", "Coût employeur"]].concat(
    X.map(({ l, p, c }) => { const k = (c && c.charges) || {}; return [p.matricule || "", pnm(p), n(k.ipres), n(k.ipres_cadre), n(k.css_famille), n(k.css_at), n(k.cfce), n(k.ipm), n(k.pension), n(l.charges_employeur), n(l.brut) + n(l.charges_employeur)]; })
  );
  const rec = [["Rubrique", "Valeur"], ["Mois", fmois(o.mois)], ["Statut", PAS[o.statut] || o.statut], ["Agents", n(o.nb_agents)], ["Brut (FCFA)", n(o.total_brut)], ["Retenues (FCFA)", n(o.total_retenues)], ["Net à payer (FCFA)", n(o.total_net)], ["Charges employeur (FCFA)", n(o.total_charges_employeur)], ["Date de paiement", o.date_paiement || ""], ["Référence de paiement", o.reference_paiement || ""]];
  pcDl(PCX().xlsxBuild([{ nom: "État de paie", lignes: etat }, { nom: "Charges employeur", lignes: ch }, { nom: "Récapitulatif", lignes: rec }]), "paie-" + String(o.mois).slice(0, 7) + ".xlsx", PC_MIME);
}
function pcExportToutes() {
  const n = v => +v || 0;
  pcDl(PCX().xlsxBuild([{ nom: "Paies", lignes: [["Mois", "Statut", "Agents", "Brut (FCFA)", "Retenues (FCFA)", "Net (FCFA)", "Charges employeur (FCFA)", "Date de paiement", "Référence"]].concat(D().pai.map(x => [String(x.mois).slice(0, 7), PAS[x.statut] || x.statut, n(x.nb_agents), n(x.total_brut), n(x.total_retenues), n(x.total_net), n(x.total_charges_employeur), x.date_paiement || "", x.reference_paiement || ""])) }]), "paies-" + T + ".xlsx", PC_MIME);
}
function pcExportRem() {
  const d = D(), n = v => +v || 0;
  pcDl(PCX().xlsxBuild([{ nom: "Rémunérations", lignes: [["Matricule", "Agent", "Fonction", "Service", "Statut", "Cadre", "Indice", "Salaire de base", "Indemnités", "Indemnité exonérée", "Parts IR", "Parts TRIMF", "Autres retenues", "Retenues saisies", "Brut"]].concat(d.per.filter(x => x.actif).map(p => { const r = d.rem.find(x => x.personnel_id == p.id) || {}; return [p.matricule || "", pnm(p), p.fonction || "", p.service || "", r.statut_agent === "fonctionnaire" ? "Fonctionnaire" : "Non fonctionnaire", r.cadre ? "Oui" : "Non", r.indice == null ? "" : n(r.indice), n(r.salaire_base), n(r.indemnites), r.indemnite_exoneree == null ? "" : n(r.indemnite_exoneree), n(r.parts_fiscales || 1), n(r.parts_trimf || 1), n(r.autres_retenues), n(r.retenues), n(r.salaire_base) + n(r.indemnites)]; })) }]), "remunerations-" + T + ".xlsx", PC_MIME);
}
function pcPanelParams() {
  const P = pcParams(T), pc = v => Math.round(v * 10000) / 100;
  return pn(
    "Paramètres de calcul (Sénégal)",
    "coins",
    frm(
      inp("pc_p_de", "Date d’effet", "date", T) + inp("pc_p_pt", "Valeur du point indiciaire (FCFA)", "number", P.valeur_point, "", 'step="0.01" min="0"') +
        inp("pc_p_inf", "Indemnité mensuelle non-fonctionnaires (FCFA)", "number", P.indemnite_non_fonctionnaire, "", 'min="0"') +
        inp("pc_p_pe", "Retenue pension fonctionnaire, part agent (%)", "number", pc(P.pension.taux_sal), "", 'step="0.01" min="0"') +
        inp("pc_p_pp", "Pension fonctionnaire, part employeur (%)", "number", pc(P.pension.taux_emp), "", 'step="0.01" min="0"') +
        inp("pc_p_at", "Accidents du travail CSS (%) : 1, 3 ou 5", "number", pc(P.css.taux_at), "", 'step="0.01" min="0"') +
        inp("pc_p_is", "IPM, part agent (%)", "number", pc(P.ipm.taux_sal), "", 'step="0.01" min="0"') +
        inp("pc_p_ie", "IPM, part employeur (%)", "number", pc(P.ipm.taux_emp), "", 'step="0.01" min="0"')
    ) +
      `<p data-sty="margin-top:10px"><button class="bt" data-m="pcparam">Enregistrer les paramètres</button></p>` +
      emp("Barèmes IPRES, CSS, CFCE, IR et TRIMF : valeurs 2026 intégrées. À confirmer avant usage officiel : valeur du point, retenue pension des fonctionnaires, taux IPM, assiette du régime cadres, parts TRIMF, exonération de l’indemnité 2026 (Direction de la Solde, DGID, IPRES). Une paie ancienne est recalculée avec les paramètres en vigueur à son mois.")
  );
}
function paieCalcPanel(o) {
  const X = PCX(), V = ["maire", "rh", "finances"].includes(S.pr) && !S.sa;
  if (!X || !V) return "";
  pcLoad();
  const W = pcW(), bro = o && o.statut == "brouillon", mode = pcMode();
  let h = "";
  if (o && W && pcLignes(o).length) {
    const rows = pcCalcul(o), L = rows.filter(x => x.c), tot = k => L.reduce((s, x) => s + (+x.c[k] || 0), 0), totCh = L.reduce((s, x) => s + x.c.charges.total, 0);
    let corps = "";
    if (bro) {
      corps = `<p data-sty="display:flex;gap:8px;flex-wrap:wrap">${[["auto", "Automatique"], ["manuel", "Manuel"], ["excel", "Excel"]].map(([v, t]) => `<button class="tg ${mode == v ? "ok" : ""}" data-m="pcmode" data-v="${v}">${t}</button>`).join("")}</p>`;
      if (mode == "auto")
        corps +=
          `<div class="kp">${kp("k1", "coins", "Brut calculé", fm(tot("brut")) + " FCFA")}${kp("k3", "coins", "Retenues", fm(tot("retenues")) + " FCFA")}${kp("k2", "coins", "Net calculé", fm(tot("net")) + " FCFA")}${kp("k4", "users", "Charges employeur", fm(totCh) + " FCFA")}</div>` +
          rows.map(x => rw(`<b>${esc(pnm(x.p))}</b>${x.c ? "" : ' <span class="tg or" data-sty="cursor:default">Profil de rémunération non saisi</span>'}${x.c ? pcDetailLigne(x) : ""}`, "")).join("") +
          `<p data-sty="margin-top:10px"><button class="bt" data-m="pcauto" data-id="${o.id}">Adopter ce calcul (${L.length} ligne${L.length > 1 ? "s" : ""})</button></p>` +
          emp("Le calcul est proposé, jamais imposé : après adoption, chaque ligne reste modifiable à la main (mode Manuel) tant que la paie est en brouillon.");
      else if (mode == "manuel")
        corps += emp("Saisissez brut et retenues directement sur chaque ligne de la paie ci-dessus, puis validez. Aucun calcul n’est appliqué.");
      else
        corps += `<p data-sty="display:flex;gap:8px;flex-wrap:wrap;align-items:center"><button class="bo" data-m="pcmod" data-id="${o.id}">Télécharger le modèle (.xlsx)</button><input id="pc_file" type="file" accept=".xlsx,.csv"><button class="bt" data-m="pcimp" data-id="${o.id}">Importer et appliquer</button></p>` +
          emp("Complétez les colonnes Brut et Retenues du modèle (Excel ou CSV), sans modifier Matricule ni Agent. Le fichier est refusé en entier si une ligne est invalide.");
    } else corps = rows.map(x => rw(`<b>${esc(pnm(x.p))}</b> <span class="mut">${esc(x.l.mode_calcul || "")}</span>${pcDetailLigne({ l: x.l, c: x.l.detail && Object.keys(x.l.detail).length ? x.l.detail : null })}`, "")).join("");
    h += pn("Calcul de la paie : " + fmois(o.mois), "coins", corps + `<p data-sty="margin-top:10px"><button class="tg" data-m="pcxl" data-id="${o.id}">Excel (.xlsx) : état, charges, récapitulatif</button></p>`);
  }
  if (V && D().pai.length) h += `<p><button class="tg" data-m="pcxlall">Exporter toutes les paies (.xlsx)</button></p>`;
  return h + (W ? pcPanelParams() : "");
}
function paieRemunExtra(e, W) {
  const X = PCX();
  if (!X || !W) return "";
  if (!e) return `<p><button class="tg" data-m="pcrx">Exporter les rémunérations (.xlsx)</button></p>`;
  const r = S.ed.r || {}, c = X.calculer(X.agentDepuis(r), pcParams(T));
  return pn(
    "Profil de paie : " + esc(pnm(D().per.find(x => x.id == r.personnel_id))),
    "coins",
    frm(
      sel("pc_st", "Statut", [["non_fonctionnaire", "Non fonctionnaire (salaire contractuel)"], ["fonctionnaire", "Fonctionnaire territorial (indice)"]], ev("rem", "statut_agent", "non_fonctionnaire")) +
        sel("pc_cd", "Cadre (régime complémentaire IPRES)", [["0", "Non"], ["1", "Oui"]], ev("rem", "cadre", false) ? "1" : "0") +
        inp("pc_in", "Indice (fonctionnaire)", "number", ev("rem", "indice", ""), "", 'min="0"') +
        inp("pc_ex", "Indemnité exonérée (FCFA, vide = barème national)", "number", ev("rem", "indemnite_exoneree", ""), "", 'min="0"') +
        inp("pc_pf", "Parts fiscales (IR)", "number", ev("rem", "parts_fiscales", 1), "", 'min="1" max="5" step="0.5"') +
        inp("pc_pt", "Parts TRIMF", "number", ev("rem", "parts_trimf", 1), "", 'min="1" max="5" step="0.5"') +
        inp("pc_ar", "Autres retenues mensuelles (avances, acomptes)", "number", ev("rem", "autres_retenues", 0), "", 'min="0"')
    ) +
      `<p data-sty="margin-top:10px"><button class="bt" data-m="pcprof">Enregistrer le profil</button></p>` +
      emp(`Simulation avec le profil enregistré : brut ${fmt(c.brut)} · retenues ${fmt(c.retenues)} · net ${fmt(c.net)} FCFA · charges employeur ${fmt(c.charges.total)} FCFA.${c.alertes.length ? " ⚠ " + esc(c.alertes.join(" ; ")) : ""}`)
  );
}
async function pcApply(o, items, mode) {
  const r = await sb.rpc("paie_appliquer_calcul", { p_paie: o.id, p_lignes: items, p_mode: mode });
  if (r.error && (r.error.code === "PGRST202" || r.error.code === "42883")) {
    for (const it of items) {
      const q = await sb.rpc("paie_maj_ligne", { p_ligne: it.id, p_brut: it.brut, p_retenues: it.retenues });
      if (q.error) throw new Error(pcE(q.error));
    }
    return false;
  }
  if (r.error) throw new Error(pcE(r.error));
  return true;
}
const pcFin = async msg => {
  await load(["paies", "paie_lignes"]);
  S.err = msg;
};
document.addEventListener("click", async e => {
  const t = e.target.closest && e.target.closest("[data-m^=pc]");
  if (!t || S.sa || !PCX()) return;
  const m = t.dataset.m;
  if (!/^pc(mode|xl|xlall|rx|auto|mod|imp|prof|param)$/.test(m)) return;
  const d = D(), o = d.pai.find(x => x.id == (t.dataset.id || S.sel.pai));
  S.err = "";
  try {
    if (m == "pcmode") S.pcm = t.dataset.v;
    else if (m == "pcxl" && o) return void pcExportEtat(o);
    else if (m == "pcxlall") return void pcExportToutes();
    else if (m == "pcrx") return void pcExportRem();
    else if (m == "pcauto" && pcW() && o && o.statut == "brouillon") {
      const L = pcCalcul(o).filter(x => x.c);
      if (!L.length) throw new Error("Aucune rémunération saisie : renseignez d’abord les rémunérations du personnel.");
      if (!confirm("Remplacer les montants de " + L.length + " ligne(s) par le calcul automatique ?")) return;
      const ok = await pcApply(o, L.map(x => ({ id: x.l.id, brut: x.c.brut, retenues: x.c.retenues, charges: x.c.charges.total, detail: x.c })), "auto");
      await pcFin(ok ? "Calcul automatique appliqué. Les lignes restent modifiables avant validation." : "Montants appliqués (détail non enregistré : migration paie non appliquée sur le serveur).");
    } else if (m == "pcmod" && o) {
      const X = pcLignesExport(o);
      pcDl(PCX().xlsxBuild([{ nom: "Paie " + String(o.mois).slice(0, 7), lignes: [["Matricule", "Agent", "Brut", "Retenues"]].concat(X.map(({ l, p }) => [p.matricule || "", pnm(p), +l.brut || 0, +l.retenues || 0])) }]), "modele-paie-" + String(o.mois).slice(0, 7) + ".xlsx", PC_MIME);
      return;
    } else if (m == "pcimp" && pcW() && o && o.statut == "brouillon") {
      const f = (document.getElementById("pc_file") || {}).files && document.getElementById("pc_file").files[0];
      if (!f) throw new Error("Choisissez un fichier .xlsx ou .csv.");
      const rows = /\.csv$/i.test(f.name) ? PCX().csvParse(await f.text()) : await PCX().xlsxRead(await f.arrayBuffer());
      const lignes = pcLignes(o).map(l => { const p = d.per.find(x => x.id == l.personnel_id) || {}; return { id: l.id, matricule: p.matricule, nom: pnm(p) }; });
      const r = PCX().importer(rows, lignes);
      if (r.erreurs.length) throw new Error("Import refusé : " + r.erreurs.slice(0, 5).join(" ") + (r.erreurs.length > 5 ? " (+" + (r.erreurs.length - 5) + ")" : ""));
      if (!confirm("Appliquer " + r.maj.length + " ligne(s) importées ?")) return;
      const ok = await pcApply(o, r.maj.map(x => ({ id: x.ligne, brut: x.brut, retenues: x.retenues, charges: 0 })), "excel");
      await pcFin(ok ? "Import Excel appliqué : " + r.maj.length + " ligne(s)." : "Import appliqué (mode non enregistré : migration paie non appliquée sur le serveur).");
    } else if (m == "pcprof" && pcW() && S.ed && S.ed.e == "rem") {
      const pf = pcN(pcG("pc_pf")), pt = pcN(pcG("pc_pt"));
      if (pf == null || pf < 1 || pf > 5 || pt == null || pt < 1 || pt > 5) throw new Error("Les parts doivent être comprises entre 1 et 5.");
      const r = await sb.from("remunerations").upsert({ personnel_id: S.ed.r.personnel_id, commune_id: S.cid, statut_agent: pcG("pc_st") == "fonctionnaire" ? "fonctionnaire" : "non_fonctionnaire", cadre: pcG("pc_cd") == "1", indice: pcN(pcG("pc_in")), indemnite_exoneree: pcN(pcG("pc_ex")), parts_fiscales: pf, parts_trimf: pt, autres_retenues: pcN(pcG("pc_ar")) || 0, updated_at: new Date().toISOString() }, { onConflict: "personnel_id" });
      if (r.error) throw new Error(pcE(r.error));
      S.ed = {};
      await load(["remunerations"]);
      S.err = "Profil de paie enregistré.";
    } else if (m == "pcparam" && pcW()) {
      const p = v => (pcN(v) == null ? undefined : pcN(v) / 100), v = {};
      const set = (k, x) => { if (x !== undefined && x !== null) v[k] = x; };
      set("valeur_point", pcN(pcG("pc_p_pt"))); set("indemnite_non_fonctionnaire", pcN(pcG("pc_p_inf")));
      v.pension = { taux_sal: p(pcG("pc_p_pe")) || 0, taux_emp: p(pcG("pc_p_pp")) || 0 };
      v.css = { taux_at: p(pcG("pc_p_at")) || 0 };
      v.ipm = { taux_sal: p(pcG("pc_p_is")) || 0, taux_emp: p(pcG("pc_p_ie")) || 0 };
      if (!pcG("pc_p_de")) throw new Error("Indiquez la date d’effet.");
      const r = await sb.rpc("paie_parametres_enregistrer", { p_date: pcG("pc_p_de"), p_valeurs: v, p_observations: null });
      if (r.error) throw new Error(pcE(r.error));
      S.pcpc = null;
      S.err = "Paramètres enregistrés (effet au " + pcG("pc_p_de") + ").";
    } else return;
  } catch (x) {
    S.err = x.message || "Erreur réseau.";
  }
  render();
  window.scrollTo(0, 0);
});
/* Encapsulation : insère les panneaux juste après le panneau existant (repère data-m), sinon en fin de page ; met à jour les textes obsolètes. */
const pcApresPanneau = (h, repere, ajout) => {
  const i = h.indexOf(repere), f = i < 0 ? -1 : h.indexOf("</section>", i);
  return f < 0 ? h + ajout : h.slice(0, f + 10) + ajout + h.slice(f + 10);
};
if (typeof SUB !== "undefined") {
  const bp = SUB.paie, br = SUB.remun;
  if (typeof bp === "function")
    SUB.paie = () =>
      pcApresPanneau(bp(), 'data-k="pai"', paieCalcPanel(S.sel.pai && D().pai.find(x => x.id == S.sel.pai))).replace(
        "Aucun taux de cotisation ni d’impôt n’est appliqué automatiquement : saisissez le total des retenues.",
        "Trois modes de calcul sont proposés sur chaque paie en brouillon : automatique (barèmes Sénégal), manuel et Excel."
      );
  if (typeof br === "function")
    SUB.remun = () => {
      const e = !!(S.ed && S.ed.e == "rem"), W = pcW(), h = br().replace(
        "Les retenues (cotisations sociales, impôts) sont à saisir selon la réglementation applicable : aucun taux n’est appliqué par l’application.",
        "Retenues saisies : utilisées en mode manuel. Le profil de paie ci-dessous alimente le calcul automatique (IPRES, IR, TRIMF)."
      );
      return e ? pcApresPanneau(h, 'data-m="rmsave"', paieRemunExtra(e, W)) : h + paieRemunExtra(e, W);
    };
}
