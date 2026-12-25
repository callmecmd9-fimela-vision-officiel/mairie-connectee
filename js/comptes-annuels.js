/* Compte de gestion et compte administratif (espace mairie > Finances > Comptes annuels).
   Table public.comptes_annuels (proposed/20261225_comptes_annuels.sql) : la base reste l'autorité (RLS, contraintes, garde-fou).
   Module encapsulé. Dépend de core.js, core-ui.js, adjoints.js (fdd), budget.js : à charger après budget.js. */
(() => {
  const LECTURE = ["maire", "adjoint", "finances"],
    peutLire = () => !S.sa && LECTURE.includes(S.pr),
    peutEcrire = () => !S.sa && ["maire", "finances"].includes(S.pr);
  let enCours = false;

  RP.comptes = LECTURE;
  E0.comptes_annuels = [];
  LG.comptes_annuels = [
    () => (peutLire() ? LQ("comptes_annuels").order("exercice", { ascending: false }) : Promise.resolve({ data: [], error: null })),
    r => {
      S.db.comptes_annuels = r || [];
    }
  ];

  const lignes = () => D().comptes_annuels || [],
    champ = (id, l, type, val) => inp(id, l, type || "text", val || "", "", type == "date" ? "" : 'maxlength="120"'),
    etape = c => {
      const i = esc(c.id);
      if (c.transmis_le) return `<div class="mut">Transmis le ${fdd(c.transmis_le)} · ${esc(c.transmission_reference)}</div>`;
      /* Compte de gestion attendu au plus tard le 1er juillet de l'année suivant l'exercice */
      const tardif =
        c.cg_recu_le > c.exercice + 1 + "-07-01"
          ? `<div class="al">Compte de gestion reçu après le 1er juillet ${c.exercice + 1}.</div>`
          : "";
      if (!c.ca_vote_le)
        return (
          tardif +
          (peutEcrire()
            ? `<div class="fr">${champ("ca_vd_" + c.id, "Date du vote", "date", T)}${sel("ca_vr_" + c.id, "Résultat", [
                ["arrete", "Arrêté"],
                ["rejete", "Rejeté"]
              ])}${champ("ca_pv_" + c.id, "Référence du PV")}<button class="bo" data-m="cavote" data-id="${i}">Enregistrer le vote</button></div>`
            : `<div class="mut">Vote du compte administratif en attente.</div>`)
        );
      return (
        `<div class="mut">${c.ca_resultat == "arrete" ? "Arrêté" : "Rejeté"} le ${fdd(c.ca_vote_le)} · PV ${esc(c.ca_pv_reference)}</div>` +
        `<div class="al">À transmettre au représentant de l’État (délai à vérifier : quinze jours après la date limite d’adoption).</div>` +
        (peutEcrire()
          ? `<div class="fr">${champ("ca_td_" + c.id, "Date de transmission", "date", T)}${champ("ca_tr_" + c.id, "Référence de l’accusé")}<button class="bo" data-m="catrans" data-id="${i}">Enregistrer la transmission</button></div>`
          : "")
      );
    },
    corps = () =>
      (peutEcrire()
        ? pn(
            "Enregistrer un compte de gestion reçu",
            "doc",
            frm(
              champ("ca_ex", "Exercice (année)", "number", String(+T.slice(0, 4) - 1)) +
                champ("ca_cd", "Date de réception", "date", T) +
                champ("ca_cr", "Référence") +
                `<button class="bt" data-m="caadd">Enregistrer</button>`
            )
          )
        : "") +
      pn(
        "Exercices",
        "check",
        lignes()
          .map(
            c =>
              `<div class="rw" data-sty="display:block"><b>Exercice ${esc(c.exercice)}</b><div class="mut">Compte de gestion reçu le ${fdd(c.cg_recu_le)} · ${esc(c.cg_reference)}</div>${etape(c)}</div>`
          )
          .join("") || emp("Aucun exercice enregistré.")
      );

  SP.finances.subs.push(["comptes", "Comptes annuels"]);
  SUB.comptes = () => page("Comptes annuels", peutLire() ? corps() : emp("Accès réservé au maire, aux adjoints et aux finances."));

  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-m^=ca]"),
      m = t && t.dataset.m;
    if (!["caadd", "cavote", "catrans"].includes(m) || !peutEcrire() || enCours) return;
    const g = id => (($("#" + id) || {}).value || "").trim(),
      id = t.dataset.id;
    enCours = true;
    try {
      let o, r;
      if (m == "caadd") o = { commune_id: S.cid, exercice: +g("ca_ex"), cg_recu_le: g("ca_cd"), cg_reference: g("ca_cr") };
      else if (m == "cavote") o = { ca_vote_le: g("ca_vd_" + id), ca_resultat: g("ca_vr_" + id), ca_pv_reference: g("ca_pv_" + id) };
      else o = { transmis_le: g("ca_td_" + id), transmission_reference: g("ca_tr_" + id) };
      if (Object.values(o).some(v => !v)) throw new Error("Tous les champs sont obligatoires.");
      r = m == "caadd" ? await sb.from("comptes_annuels").insert(o) : await sb.from("comptes_annuels").update(o).eq("id", id);
      if (r.error) throw new Error("Enregistrement refusé : " + r.error.message);
      await load(["comptes_annuels"]);
      S.err = "Enregistré.";
    } catch (x) {
      S.err = x && x.message ? x.message : "Erreur réseau. Réessayez.";
    } finally {
      enCours = false;
    }
    render();
  });
})();
