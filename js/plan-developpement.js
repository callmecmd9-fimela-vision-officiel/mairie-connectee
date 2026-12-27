/* Suivi du plan de développement communal, par village ou localité (espace mairie > Développement communal).
   Lecture seule : aucune table nouvelle, aucune écriture. Source : la table « projets » déjà chargée (S.db.proj) :
   localité, domaine, financement, budget, dates, avancement, statut. Fournit aussi des lignes au dossier de passation (MCEcheances). */
(() => {
  const LECTURE = ["maire", "adjoint", "technique", "cabinet"],
    NON_LOC = "Localité non précisée",
    NON_FIN = "Financement non précisé",
    peutLire = () => !S.sa && LECTURE.includes(S.pr),
    net = s =>
      String(s == null ? "" : s)
        .trim()
        .replace(/\s+/g, " "),
    cle = s =>
      net(s)
        .normalize("NFD")
        .replace(/[\u0300-\u036f]/g, "")
        .toLowerCase(),
    pct = p => (p.statut === "termine" ? 100 : Math.max(0, Math.min(100, Math.round(+p.avancement || 0)))),
    montant = p => (+p.budget > 0 ? +p.budget : 0),
    retard = (p, auj) =>
      p.statut === "en_retard" || !!(p.date_fin && String(p.date_fin) < auj && !["termine", "suspendu"].includes(p.statut)),
    nf = n => String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, " "),
    jma = d => (/^\d{4}-\d{2}-\d{2}/.test(d || "") ? d.slice(8, 10) + "/" + d.slice(5, 7) + "/" + d.slice(0, 4) : "date non fixée"),
    moy = L => (L.length ? Math.round(L.reduce((s, p) => s + pct(p), 0) / L.length) : 0);

  function regrouper(L, champ, vide, auj) {
    const m = new Map();
    L.forEach(p => {
      const nom = net(p[champ]) || vide,
        k = nom === vide ? "" : cle(nom);
      if (!m.has(k)) m.set(k, { nom, projets: [] });
      m.get(k).projets.push(p);
    });
    return [...m.values()]
      .map(g => ({
        nom: g.nom,
        n: g.projets.length,
        budget: g.projets.reduce((s, p) => s + montant(p), 0),
        avancement: moy(g.projets),
        termines: g.projets.filter(p => p.statut === "termine").length,
        retard: g.projets.filter(p => retard(p, auj)).length,
        projets: g.projets
      }))
      .sort((a, b) => (a.nom === vide) - (b.nom === vide) || b.retard - a.retard || a.nom.localeCompare(b.nom, "fr"));
  }

  /* Fonction pure : synthèse à la date « auj » (AAAA-MM-JJ). */
  function synthese(projets, auj) {
    const L = (projets || []).filter(Boolean);
    return {
      total: L.length,
      budget: L.reduce((s, p) => s + montant(p), 0),
      avancement: moy(L),
      termines: L.filter(p => p.statut === "termine").length,
      retard: L.filter(p => retard(p, auj)).length,
      villages: regrouper(L, "localite", NON_LOC, auj),
      financements: regrouper(L, "financement", NON_FIN, auj),
      enRetard: L.filter(p => retard(p, auj))
    };
  }

  /* Lignes de texte pour le dossier de passation. */
  function lignes(projets, auj) {
    const s = synthese(projets, auj);
    if (!s.total) return ["PLAN DE DÉVELOPPEMENT", "- Aucun projet enregistré"];
    return [
      "PLAN DE DÉVELOPPEMENT",
      "- " +
        s.total +
        " projet(s) · budget " +
        nf(s.budget) +
        " FCFA · avancement moyen " +
        s.avancement +
        "% · " +
        s.termines +
        " terminé(s) · " +
        s.retard +
        " en retard",
      ...s.villages.map(v => "- " + v.nom + " : " + v.n + " projet(s), avancement " + v.avancement + "%, " + v.retard + " en retard"),
      ...(s.enRetard.length
        ? [
            "",
            "PROJETS EN RETARD",
            ...s.enRetard.map(p => "- " + net(p.titre) + " (" + (net(p.localite) || NON_LOC) + ") : fin prévue " + jma(p.date_fin))
          ]
        : [])
    ];
  }

  /* CSV pour tableur : guillemets doublés, formules neutralisées. */
  function csv(projets, auj) {
    const ent = [
      "Localité",
      "Projet",
      "Domaine",
      "Financement",
      "Budget (FCFA)",
      "Statut",
      "Avancement (%)",
      "Début",
      "Fin prévue",
      "En retard"
    ];
    return [ent]
      .concat(
        (projets || []).map(p => [
          net(p.localite),
          net(p.titre),
          net(p.domaine),
          net(p.financement),
          montant(p),
          p.statut || "",
          pct(p),
          p.date_debut || "",
          p.date_fin || "",
          retard(p, auj) ? "oui" : "non"
        ])
      )
      .map(l =>
        l
          .map(v => String(v == null ? "" : v))
          .map(v => '"' + (/^[=+\-@\t\r]/.test(v) ? "'" + v : v).replace(/"/g, '""') + '"')
          .join(";")
      )
      .join("\r\n");
  }
  window.MCPlan = { synthese, lignes, csv };

  const lib = st => (typeof PSS !== "undefined" && PSS[st]) || st || "",
    cls = st => (typeof TC2 !== "undefined" && TC2[st]) || "",
    barre = v => `<progress max="100" value="${v}" aria-label="Avancement ${v}%">${v}%</progress>`,
    ligne = (g, auj) =>
      rw(
        `<b>${esc(g.nom)}</b><div class="mut">${g.n} projet(s) · ${nf(g.budget)} FCFA · avancement moyen ${g.avancement}%${g.retard ? " · <b>" + g.retard + " en retard</b>" : ""}</div>${barre(g.avancement)}${g.projets
          .slice(0, 5)
          .map(
            p => `<div class="mut">• ${esc(net(p.titre))} (${esc(lib(p.statut))}, ${pct(p)}%${retard(p, auj) ? ", en retard" : ""})</div>`
          )
          .join("")}${g.n > 5 ? `<div class="mut">… et ${g.n - 5} autre(s)</div>` : ""}`,
        `<span class="tg" data-sty="cursor:default">${g.n}</span>`
      ),
    corps = () => {
      const s = synthese(D().proj, T),
        decl = +((S.ind || {}).villages || 0),
        nomm = s.villages.filter(v => v.nom !== NON_LOC).length;
      if (!s.total) return emp("Aucun projet enregistré. Ajoutez-les dans Projets et travaux, avec la localité et le financement.");
      return (
        `<div class="kp">${kp("k2", "tools", "Projets", s.total)}${kp("k1", "pie", "Avancement moyen", s.avancement + "%")}${kp("k1", "check", "Terminés", s.termines)}${kp("k6", "alert", "En retard", s.retard)}${kp("k3", "coins", "Budget total", nf(s.budget), "FCFA")}</div>` +
        pn(
          "Avancement par village ou localité",
          "map",
          (decl > 0
            ? `<p class="mut">${decl} village(s) ou localité(s) déclaré(s) dans les indicateurs ; ${nomm} ont au moins un projet.${decl > nomm ? " Les autres n’ont encore aucun projet enregistré." : ""}</p>`
            : "") + s.villages.map(g => ligne(g, T)).join("")
        ) +
        pn("Répartition par financement", "coins", s.financements.map(g => ligne(g, T)).join("")) +
        `<p class="mut">Les noms sont regroupés sans tenir compte des accents ni des majuscules. Une localité ou un financement vide apparaît sous « ${NON_LOC} » ou « ${NON_FIN} ».</p><p class="noprint"><button class="bo" data-m="pdccsv">Exporter le suivi (CSV)</button> <button class="bt" data-a="print">Imprimer / PDF</button></p>`
      );
    };

  RP.pdc = LECTURE;
  SP.developpement.subs.push(["pdc", "Suivi du plan"]);
  SUB.pdc = () =>
    page(
      "Suivi du plan de développement",
      peutLire() ? corps() : emp("Accès réservé au maire, aux adjoints, au service technique et au cabinet.")
    );

  document.addEventListener("click", e => {
    if (!e.target.closest("[data-m=pdccsv]") || !peutLire()) return;
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob(["\ufeff" + csv(D().proj, T)], { type: "text/csv;charset=utf-8" }));
    a.download = "suivi-plan-developpement-" + T + ".csv";
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  });
})();
