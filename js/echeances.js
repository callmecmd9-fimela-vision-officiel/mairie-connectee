/* Échéances et passation (espace mairie > Finances). Lecture seule : aucune table nouvelle, aucune écriture.
   Sources : CMO du PACASEN (brochure CMO 1 et 2, arrêté n° 024665 du 04/10/2024), CGCT (compte de gestion au 1er juillet),
   mandat des élus issus du scrutin du 23/01/2022. Ces dates peuvent changer (arrêté annuel, loi de prorogation). */
(() => {
  const LECTURE = ["maire", "adjoint", "finances"],
    FIN_MANDAT = "2027-01-23",
    VOTES = ["vote", "approuve", "cloture"],
    peutLire = () => !S.sa && LECTURE.includes(S.pr),
    jours = (a, b) => Math.round((Date.parse(b) - Date.parse(a)) / 86400000);

  /* Fonction pure : liste des échéances à la date « auj » (AAAA-MM-JJ). */
  function echeances(auj, budgets, comptes) {
    const an = +auj.slice(0, 4),
      bp = (budgets || []).find(b => +b.annee == an + 1),
      ca = (comptes || []).find(c => +c.exercice == an - 1),
      L = [
        {
          titre: "Budget primitif " + (an + 1) + " voté et transmis au représentant de l’État",
          date: an + "-12-31",
          fait: !!(bp && VOTES.includes(bp.statut) && bp.date_transmission_tutelle),
          source: "PACASEN, CMO 1 (communes éligibles)"
        },
        {
          titre: "Compte de gestion " + (an - 1) + " reçu du comptable",
          date: an + "-07-01",
          fait: !!(ca && ca.cg_recu_le),
          source: "Code général des collectivités territoriales"
        },
        {
          titre: "Compte administratif " + (an - 1) + " voté et transmis",
          date: an + "-10-31",
          fait: !!(ca && ca.ca_resultat == "arrete" && ca.transmis_le),
          source: "PACASEN, CMO 2 (date à confirmer dans l’arrêté de l’année)"
        }
      ];
    if (jours(auj, FIN_MANDAT) >= -365)
      L.push({
        titre: "Fin légale du mandat des élus : préparer la passation",
        date: FIN_MANDAT,
        fait: false,
        source:
          "Scrutin du 23/01/2022. Au 28/12/2026 : scrutin annoncé le 17/01/2027 mais décret de convocation non signé (report de fait selon la presse), aucune loi de prorogation trouvée ; vérifier au Journal officiel",
        mandat: true
      });
    return L.map(e => ({ ...e, reste: jours(auj, e.date) })).sort((a, b) => a.date.localeCompare(b.date));
  }
  /* Après la fin légale du mandat, seul le Journal officiel dit si les élus restent en fonction : ne rien conclure ici. */
  const etat = e =>
    e.fait
      ? "Enregistré"
      : e.reste >= 0
        ? "Dans " + e.reste + " j"
        : e.mandat
          ? "Prorogation à vérifier"
          : "Date dépassée de " + -e.reste + " j";
  window.MCEcheances = { echeances, etat };

  const liste = () => echeances(T, D().budgets, D().comptes_annuels),
    dossier = () => {
      const n = k => (D()[k] || []).length;
      return [
        "DOSSIER DE PASSATION — établi le " + fdd(T),
        "",
        "ÉCHÉANCES",
        ...liste().map(e => "- " + fdd(e.date) + " : " + e.titre + " — " + etat(e)),
        "",
        "BUDGETS",
        ...(D().budgets || []).map(b => "- " + b.annee + " : " + b.statut),
        "",
        "COMPTES ANNUELS",
        ...(D().comptes_annuels || []).map(
          c => "- " + c.exercice + " : " + (c.transmis_le ? "transmis" : c.ca_vote_le ? "voté, à transmettre" : "compte de gestion reçu")
        ),
        "",
        ...(window.MCPlan ? [...window.MCPlan.lignes(D().proj, T), ""] : []),
        "VOLUMES (données visibles par ce compte)",
        "- Projets : " + n("proj"),
        "- Marchés : " + n("mar"),
        "- Délibérations : " + n("del"),
        "- Arrêtés : " + n("arretes"),
        "",
        "À COMPLÉTER À LA MAIN",
        "- Situation de trésorerie et restes à payer",
        "- Contrats en cours et contentieux",
        "- Clés, cachets, véhicules, biens communaux",
        "- Comptes utilisateurs à désactiver ou à créer après l’installation"
      ].join("\r\n");
    },
    corps = () =>
      pn(
        "Échéances",
        "cal",
        liste()
          .map(e =>
            rw(
              `<b>${esc(e.titre)}</b><div class="mut">${fdd(e.date)} · ${esc(e.source)}</div>`,
              st2(etat(e), e.fait ? "ok" : e.reste <= 30 ? "rd" : "or")
            )
          )
          .join("") +
          `<p class="mut">« Enregistré » reflète les saisies dans l’application, pas une validation officielle.</p><p><button class="bt" data-m="echdl">Télécharger le dossier de passation</button></p>`
      );

  RP.echeances = LECTURE;
  SP.finances.subs.push(["echeances", "Échéances et passation"]);
  SUB.echeances = () => page("Échéances et passation", peutLire() ? corps() : emp("Accès réservé au maire, aux adjoints et aux finances."));

  document.addEventListener("click", e => {
    if (!e.target.closest("[data-m=echdl]") || !peutLire()) return;
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob(["\ufeff" + dossier()], { type: "text/plain;charset=utf-8" }));
    a.download = "dossier-passation-" + T + ".txt";
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  });
})();
