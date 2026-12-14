/* Onglet « Conformité marchés » de l'espace mairie (arrêté n° 7119 du 23 mars 2023).
   Lecture seule + enregistrement des dates de transmission du plan et de publication de l'avis général.
   Les droits réels sont contrôlés côté base (RPC marches_controle_conformite / marches_plan_publication_set). */
(function () {
  if (typeof SP == "undefined" || typeof RP == "undefined" || typeof SUB == "undefined" || typeof SPL == "undefined") return;
  const TITRE = "Conformité marchés",
    GRAV = { haute: "Élevée", moyenne: "Moyenne", basse: "Faible", info: "À prévoir" };
  RP.marchesconf = ["maire", "finances", "secretariat"];
  SPL.marchesconf = TITRE;
  SUB.marchesconf = () =>
    S.sa ? `<p class="mut">Réservé aux mairies : connectez-vous avec un compte de mairie.</p>` : `<div id="mc-root"></div>`;
  if (!SP.administration.subs.some(s => s[0] == "marchesconf")) SP.administration.subs.push(["marchesconf", TITRE]);

  const el = (t, txt, cls) => {
    const e = document.createElement(t);
    if (txt != null) e.textContent = txt;
    if (cls) e.className = cls;
    return e;
  };

  function monter(root) {
    const an = new Date().getFullYear(),
      ligne = el("div"),
      inpAn = el("input");
    inpAn.type = "number";
    inpAn.min = "2000";
    inpAn.max = "2100";
    inpAn.value = String(an);
    inpAn.id = "mc-annee";
    const bt = el("button", "Contrôler", "bt");
    bt.type = "button";
    ligne.append(el("label", "Année "), inpAn, document.createTextNode(" "), bt);
    const sortie = el("div"),
      form = el("div");
    root.replaceChildren(
      el(
        "p",
        "Contrôle des plans de passation et de la publicité des marchés (échéance du 30 avril, seuils de publicité simplifiée).",
        "mut"
      ),
      ligne,
      sortie,
      form
    );
    function dessiner(d) {
      const bloc = el("div");
      bloc.append(
        el(
          "p",
          `Marchés ${d.annee} : ${d.nb_marches} · lignes du plan : ${d.nb_plan} · échéance : ${d.echeance_30_avril} (${d.jours_avant_echeance} jour(s))`
        ),
        el(
          "p",
          `Plan transmis le : ${d.plan_transmis_le || "non enregistré"} · Avis général publié le : ${d.avis_general_le || "non enregistré"}${d.ref_avis_general ? " (" + d.ref_avis_general + ")" : ""}`,
          "mut"
        )
      );
      if (!d.alertes.length) bloc.append(el("p", "Aucune alerte : tout est conforme aux règles contrôlées.", "mut"));
      d.alertes.forEach(a => {
        const p = el("p");
        p.append(
          el("b", `[${GRAV[a.gravite] || a.gravite}] `),
          document.createTextNode((a.reference ? a.reference + " : " : "") + a.message)
        );
        bloc.append(p);
      });
      bloc.append(el("p", d.hypotheses, "mut"));
      sortie.replaceChildren(bloc);
    }
    function lancer() {
      const a = parseInt(inpAn.value, 10);
      sortie.replaceChildren(el("p", "Chargement…", "mut"));
      sb.rpc("marches_controle_conformite", { p_annee: a }).then(
        r => (r.error ? sortie.replaceChildren(el("p", "Contrôle impossible : " + r.error.message, "mut")) : dessiner(r.data)),
        () => sortie.replaceChildren(el("p", "Réseau indisponible.", "mut"))
      );
    }
    bt.onclick = lancer;
    const dt = el("input"),
      da = el("input"),
      rf = el("input"),
      ok = el("button", "Enregistrer", "bt"),
      msg = el("span", "", "mut");
    dt.type = da.type = "date";
    dt.id = "mc-dt";
    da.id = "mc-da";
    rf.id = "mc-ref";
    rf.maxLength = 120;
    rf.placeholder = "Référence de l'avis général";
    ok.type = "button";
    form.append(
      el("h4", "Enregistrer la transmission et l'avis général"),
      el("label", "Plan transmis le "),
      dt,
      el("label", " Avis publié le "),
      da,
      document.createTextNode(" "),
      rf,
      document.createTextNode(" "),
      ok,
      document.createTextNode(" "),
      msg
    );
    ok.onclick = () => {
      msg.textContent = "";
      sb.rpc("marches_plan_publication_set", {
        p_annee: parseInt(inpAn.value, 10),
        p_date_transmission: dt.value || null,
        p_date_avis: da.value || null,
        p_ref: rf.value || null
      }).then(
        r => {
          msg.textContent = r.error ? r.error.message : "Enregistré.";
          if (!r.error) lancer();
        },
        () => (msg.textContent = "Réseau indisponible.")
      );
    };
    lancer();
  }

  const render0Av = render0;
  render0 = function () {
    render0Av();
    const r = document.getElementById("mc-root");
    if (r && !r.dataset.m && typeof sb != "undefined") {
      r.dataset.m = "1";
      monter(r);
    }
  };
})();
