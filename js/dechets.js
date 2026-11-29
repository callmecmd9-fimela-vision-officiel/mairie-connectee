/* Collecte des déchets (espace mairie > Administration > Collecte des déchets) : carte des points de collecte, points (ajout / modification / suppression),
   tournées (planification, annulation) et rattachement d'un signalement citoyen (dépôt sauvage) à un point de collecte.
   L'agent voit SES tournées et en met à jour le statut (planifiée → en cours → terminée) ; le serveur verrouille colonnes et transitions.
   Écriture : maire, secrétariat, technique (RLS identique côté base) ; lecture : + adjoint ; agent : points et ses tournées.
   Tables public.points_collecte, public.tournees, public.signalements_points (migration 20261128124400_collecte_dechets.sql) ;
   signalements_citoyens est seulement lue (aucune modification du circuit des demandes ni des signalements).
   Carte : mapbox3d (js/carte3d.js), comme les autres cartes de l'espace mairie (Leaflet n'est plus référencé par mairie.html : test carte3d-mairie).
   Hors périmètre : tarification, taxes.
   Module encapsulé : seul window.dechets_peut (droits d'écriture, utilisé par les tests) est exposé. Aucune donnée personnelle dans URL ou logs.
   Dépend de core.js, core-ui.js (pn, rw, tabs, frm, sel, inp, emp, kp), maire.js (st2), carte3d.js, signalements.js (données) : à charger après maire.js. */
(() => {
  const ROLES = ["maire", "secretariat", "technique"],
    TYPES = [
      ["bac", "Bac de collecte"],
      ["point_regroupement", "Point de regroupement"],
      ["decheterie", "Déchèterie"],
      ["depot_sauvage", "Dépôt sauvage"]
    ],
    TL = Object.fromEntries(TYPES),
    TK = { bac: "#16A34A", point_regroupement: "#2563EB", decheterie: "#7C3AED", depot_sauvage: "#DC2626" },
    STS = { planifiee: "Planifiée", en_cours: "En cours", terminee: "Terminée", annulee: "Annulée" },
    STC = { planifiee: "bl", en_cours: "or", terminee: "ok", annulee: "rd" },
    SUIV = { planifiee: ["en_cours", "Démarrer la tournée"], en_cours: ["terminee", "Terminer la tournée"] },
    ACTIONS = /^dc(pnew|pcancel|psave|pedit|pdel|tnew|tcancel|tsave|tann|tdel|tstat|link|unlink)$/,
    gere = () => !S.sa && ROLES.includes(S.pr),
    agent = () => !S.sa && S.pr == "agent",
    fdate = d => (d ? new Date(d + "T00:00").toLocaleDateString("fr-FR") : "—"),
    jour = () => new Date().toISOString().slice(0, 10);
  window.dechets_peut = gere;

  let ouvert = null /* "p" (point) ou "t" (tournée) : formulaire ouvert */,
    edit = null /* id du point en cours de modification */,
    carte = null,
    busy = false;

  E0.points_collecte = [];
  E0.tournees = [];
  E0.signalements_points = [];
  LG.points_collecte = [
    () => LQ("points_collecte").order("nom"),
    r => {
      S.db.points_collecte = r || [];
    }
  ];
  LG.tournees = [
    () => LQ("tournees").order("jour", { ascending: false }),
    r => {
      S.db.tournees = r || [];
    }
  ];
  LG.signalements_points = [
    () => LQ("signalements_points"),
    r => {
      S.db.signalements_points = r || [];
    }
  ];

  const coord = (v, max) => {
    if (v === "" || v == null) return null;
    const n = Number(String(v).replace(",", "."));
    if (!Number.isFinite(n) || Math.abs(n) > max) throw new Error("Coordonnée invalide (latitude ±90, longitude ±180).");
    return n;
  };
  const nomAgent = id => (((D().an || []).find(a => a.user_id == id) || {}).nom || "Agent") + "";
  const coupe = s => (String(s || "").length > 90 ? String(s).slice(0, 90) + "…" : String(s || ""));

  const formPoint = () => {
    const x = edit ? D().points_collecte.find(p => p.id == edit) || {} : {},
      g = x.geo || {};
    return pn(
      edit ? "Modifier le point de collecte" : "Ajouter un point de collecte",
      "tools",
      frm(
        inp("dcp_nm", "Nom", "text", x.nom || "", "", 'maxlength="200"') +
          sel("dcp_ty", "Type", TYPES, x.type || "bac") +
          inp("dcp_la", "Latitude (facultatif)", "number", g.lat ?? "", "Ex. 14.3500", 'min="-90" max="90" step="any"') +
          inp("dcp_lg", "Longitude (facultatif)", "number", g.lng ?? "", "Ex. -16.5000", 'min="-180" max="180" step="any"')
      ) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="dcpsave">${edit ? "Enregistrer" : "Ajouter"}</button> <button class="bo" data-m="dcpcancel">Annuler</button></p>`
    );
  };

  const formTournee = () => {
    const A = (D().an || []).filter(a => ["agent", "technique"].includes(a.role));
    return pn(
      "Planifier une tournée",
      "cal",
      A.length
        ? frm(
            inp("dct_jo", "Jour", "date", jour()) +
              sel(
                "dct_ag",
                "Agent",
                A.map(a => [a.user_id, a.nom + " (" + (RL[a.role] || a.role) + ")"]),
                A[0].user_id
              )
          ) +
            `<p data-sty="margin-top:10px"><button class="bt" data-m="dctsave">Planifier</button> <button class="bo" data-m="dctcancel">Annuler</button></p>`
        : emp("Aucun agent disponible dans l’annuaire de la commune.") + `<p><button class="bo" data-m="dctcancel">Fermer</button></p>`
    );
  };

  function dechets() {
    const P = D().points_collecte,
      Tn = D().tournees,
      SP_ = D().signalements_points,
      Sg = D().signalements_citoyens || [],
      g = gere(),
      ag = agent(),
      auj = jour(),
      lie = Object.fromEntries(SP_.map(x => [x.signalement_id, x.point_id])),
      nomP = id => (P.find(p => p.id == id) || {}).nom || "—",
      aRatt = Sg.filter(s => !lie[s.id] && s.statut != "rejete" && s.statut != "resolu"),
      ratt = Sg.filter(s => lie[s.id]);
    return (
      `<div class="kp">${kp("k2", "pin", "Points de collecte", P.length)}${kp("k3", "cal", "Tournées aujourd’hui", Tn.filter(t => t.jour == auj && t.statut != "annulee").length)}${kp("k4", "alert", "Tournées en cours", Tn.filter(t => t.statut == "en_cours").length)}${kp("k5", "alert", "Dépôts à rattacher", g ? aRatt.length : "—")}</div>` +
      pn(
        "Carte des points de collecte",
        "map",
        `<div id="dechmap" class="map" role="img" aria-label="Carte des points de collecte de la commune"></div><div class="lgd">${TYPES.map(
          t => `<span><i data-sty="background:${TK[t[0]]}"></i>${esc(t[1])}</span>`
        ).join("")}</div>`
      ) +
      (g && ouvert == "p" ? formPoint() : "") +
      (g && ouvert == "t" ? formTournee() : "") +
      pn(
        "Points de collecte",
        "pin",
        P.map(p =>
          rw(
            `<b>${esc(p.nom)}</b><div class="mut" data-sty="font-size:13px">${esc(TL[p.type] || p.type)}${p.geo ? "" : " · non localisé"}${SP_.filter(x => x.point_id == p.id).length ? " · " + SP_.filter(x => x.point_id == p.id).length + " signalement(s) rattaché(s)" : ""}</div>`,
            g
              ? `<button class="bo" data-m="dcpedit" data-id="${esc(p.id)}">Modifier</button> <button class="bo" data-m="dcpdel" data-id="${esc(p.id)}">Supprimer</button>`
              : ""
          )
        ).join("") || emp("Aucun point de collecte enregistré."),
        g && !ouvert ? `<button class="bt" data-m="dcpnew">Ajouter un point</button>` : ""
      ) +
      pn(
        ag ? "Mes tournées" : "Tournées",
        "cal",
        Tn.map(t =>
          rw(
            `<b>${esc(fdate(t.jour))}</b><div class="mut" data-sty="font-size:13px">${esc(nomAgent(t.agent_id))}</div>`,
            `<div data-sty="display:grid;gap:4px;justify-items:end">${st2(STS[t.statut] || t.statut, STC[t.statut] || "")}<div>${
              (g || (ag && t.agent_id == S.uid)) && SUIV[t.statut]
                ? `<button class="bt" data-m="dctstat" data-id="${esc(t.id)}" data-v="${SUIV[t.statut][0]}">${SUIV[t.statut][1]}</button>`
                : ""
            }${
              g && (t.statut == "planifiee" || t.statut == "en_cours")
                ? ` <button class="bo" data-m="dctann" data-id="${esc(t.id)}">Annuler</button>`
                : ""
            }${g && t.statut == "planifiee" ? ` <button class="bo" data-m="dctdel" data-id="${esc(t.id)}">Supprimer</button>` : ""}</div></div>`
          )
        ).join("") || emp(ag ? "Aucune tournée ne vous est affectée." : "Aucune tournée planifiée."),
        g && !ouvert ? `<button class="bt" data-m="dctnew">Planifier une tournée</button>` : ""
      ) +
      (g
        ? pn(
            "Dépôts sauvages signalés par les citoyens",
            "alert",
            (P.length ? "" : emp("Créez d’abord un point de collecte pour y rattacher un signalement.")) +
              aRatt
                .slice(0, 30)
                .map(s =>
                  rw(
                    `<b>${esc(s.categorie || "Autre")}</b><div class="mut" data-sty="font-size:13px">${esc(coupe(s.description))}</div>`,
                    P.length
                      ? `<select id="dcl_${esc(s.id)}" aria-label="Point de collecte à rattacher">${P.map(p => `<option value="${esc(p.id)}">${esc(p.nom)}</option>`).join("")}</select> <button class="bt" data-m="dclink" data-id="${esc(s.id)}">Rattacher</button>`
                      : ""
                  )
                )
                .join("") +
              (aRatt.length > 30 ? emp(`${aRatt.length - 30} autre(s) signalement(s) non affiché(s).`) : "") +
              (aRatt.length || !P.length ? "" : emp("Aucun signalement à rattacher.")) +
              (ratt.length
                ? `<h3>Déjà rattachés</h3>` +
                  ratt
                    .map(s =>
                      rw(
                        `<b>${esc(s.categorie || "Autre")}</b> → ${esc(nomP(lie[s.id]))}`,
                        `<button class="bo" data-m="dcunlink" data-id="${esc(s.id)}">Détacher</button>`
                      )
                    )
                    .join("")
                : "")
          )
        : "")
    );
  }

  /* Carte : une pastille par point localisé, colorée selon son type (comme sgMap de signalements.js). */
  function dechMap() {
    if (carte) {
      try {
        carte.remove();
      } catch (e) {}
      carte = null;
    }
    const el = $("#dechmap");
    if (!el || typeof mapbox3d != "function") return;
    const I = S.ind || {},
      pts = [];
    D().points_collecte.forEach(p => {
      const a = p.geo && Number(p.geo.lat),
        o = p.geo && Number(p.geo.lng);
      if (!p.geo || !isFinite(a) || !isFinite(o)) return;
      pts.push({ lat: a, lng: o, c: TK[p.type] || "#16A34A", l1: p.nom, l2: TL[p.type] || p.type, l3: "" });
    });
    carte = mapbox3d(el, {
      centre: I.centre_lng != null && I.centre_lat != null ? [I.centre_lng, I.centre_lat] : null,
      zoom: I.zoom || 0,
      fitMax: 16,
      one: 15,
      pts
    });
  }
  const render0Av = render0;
  render0 = function () {
    render0Av();
    dechMap();
  };

  RP.dechets = ["maire", "adjoint", "secretariat", "technique", "agent"]; /* lecture : périmètre des politiques RLS */
  SPL.dechets = "Collecte des déchets";
  SUB.dechets = dechets;
  if (!SP.administration.subs.some(s => s[0] == "dechets")) SP.administration.subs.push(["dechets", "Collecte des déchets"]);

  /* Le secrétariat a sa propre navigation (SNAV) : entrée ajoutée ici pour qu'il accède à cet écran. */
  if (typeof SNAV != "undefined" && !SNAV.some(n => n[0] == "s_dech")) {
    SNAV.push(["s_dech", "Collecte des déchets", "tools"]);
    V.s_dech = () => page("Collecte des déchets", dechets());
  }

  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-m^=dc]"),
      m = t && t.dataset.m;
    if (!m || !ACTIONS.test(m) || S.sa || busy) return;
    /* L'agent n'a droit qu'au changement de statut ; tout le reste est réservé aux rôles de gestion (le serveur applique les mêmes règles). */
    if (m != "dctstat" ? !gere() : !gere() && !agent()) return;
    busy = true;
    S.err = "";
    try {
      const g = id => (($("#" + id) || {}).value || "").trim(),
        refus = r =>
          r.error.code == "42P01"
            ? "Module non disponible : migration 20261212000200 non appliquée."
            : "Opération refusée : " + r.error.message,
        maj = async (table, id, o, ok, libre) => {
          const r = await sb.from(table).update(o).eq("id", id).eq("commune_id", S.cid).select("id");
          if (r.error) throw new Error(refus(r));
          if (!(r.data || []).length) throw new Error("Modification refusée : " + (libre || "droits insuffisants") + ".");
          S.err = ok;
        };
      if (m == "dcpnew" || m == "dctnew") {
        ouvert = m == "dcpnew" ? "p" : "t";
        edit = null;
      } else if (m == "dcpcancel" || m == "dctcancel") ((ouvert = null), (edit = null));
      else if (m == "dcpedit") {
        ouvert = "p";
        edit = t.dataset.id;
      } else if (m == "dcpsave") {
        const nom = g("dcp_nm"),
          type = g("dcp_ty"),
          la = coord(g("dcp_la"), 90),
          lg = coord(g("dcp_lg"), 180);
        if (!nom) throw new Error("Le nom du point est obligatoire.");
        if (!TL[type]) throw new Error("Choisissez un type de point.");
        if ((la == null) != (lg == null)) throw new Error("Renseignez la latitude ET la longitude, ou aucune des deux.");
        const o = { nom, type, geo: la == null ? null : { lat: la, lng: lg } };
        if (edit) await maj("points_collecte", edit, o, "Point modifié.");
        else {
          const r = await sb.from("points_collecte").insert({ ...o, commune_id: S.cid });
          if (r.error) throw new Error(refus(r));
          S.err = "Point enregistré.";
        }
        ouvert = edit = null;
        await load(["points_collecte"]);
      } else if (m == "dcpdel") {
        const p = D().points_collecte.find(x => x.id == t.dataset.id);
        if (!p) throw new Error("Point introuvable.");
        if (!window.confirm("Supprimer définitivement le point « " + p.nom + " » ?")) {
          busy = false;
          return;
        }
        const r = await sb.from("points_collecte").delete().eq("id", p.id).eq("commune_id", S.cid).select("id");
        if (r.error)
          throw new Error(
            r.error.code == "23503" ? "Suppression impossible : des signalements y sont rattachés (détachez-les d’abord)." : refus(r)
          );
        if (!r.data || !r.data.length) throw new Error("Suppression refusée : aucun point supprimé (droits insuffisants).");
        await load(["points_collecte"]);
        S.err = "Point supprimé.";
      } else if (m == "dctsave") {
        const o = { jour: g("dct_jo"), agent_id: g("dct_ag") };
        if (!o.jour) throw new Error("Le jour est obligatoire.");
        if (!(D().an || []).some(a => a.user_id == o.agent_id)) throw new Error("Choisissez un agent.");
        const r = await sb.from("tournees").insert({ ...o, commune_id: S.cid });
        if (r.error) throw new Error(refus(r));
        ouvert = null;
        await load(["tournees"]);
        S.err = "Tournée planifiée.";
      } else if (m == "dctstat" || m == "dctann") {
        const x = D().tournees.find(y => y.id == t.dataset.id),
          v = m == "dctann" ? "annulee" : t.dataset.v;
        if (!x || !STS[v]) throw new Error("Tournée introuvable.");
        if (m == "dctstat" && !(SUIV[x.statut] && SUIV[x.statut][0] == v)) throw new Error("Changement de statut non autorisé.");
        await maj(
          "tournees",
          x.id,
          { statut: v },
          "Statut de la tournée : " + STS[v] + ".",
          "cette tournée ne vous est pas affectée ou son statut est définitif"
        );
        await load(["tournees"]);
      } else if (m == "dctdel") {
        if (!window.confirm("Supprimer cette tournée planifiée ?")) {
          busy = false;
          return;
        }
        const r = await sb.from("tournees").delete().eq("id", t.dataset.id).eq("commune_id", S.cid).eq("statut", "planifiee").select("id");
        if (r.error) throw new Error(refus(r));
        if (!r.data || !r.data.length) throw new Error("Suppression refusée : aucune tournée supprimée.");
        await load(["tournees"]);
        S.err = "Tournée supprimée.";
      } else if (m == "dclink") {
        const pt = g("dcl_" + t.dataset.id);
        if (!D().points_collecte.some(p => p.id == pt)) throw new Error("Choisissez un point de collecte.");
        const r = await sb.from("signalements_points").insert({ signalement_id: t.dataset.id, point_id: pt, commune_id: S.cid });
        if (r.error) throw new Error(r.error.code == "23505" ? "Ce signalement est déjà rattaché à un point." : refus(r));
        await load(["signalements_points"]);
        S.err = "Signalement rattaché au point.";
      } else {
        const r = await sb
          .from("signalements_points")
          .delete()
          .eq("signalement_id", t.dataset.id)
          .eq("commune_id", S.cid)
          .select("signalement_id");
        if (r.error) throw new Error(refus(r));
        if (!r.data || !r.data.length) throw new Error("Détachement refusé : aucun lien supprimé.");
        await load(["signalements_points"]);
        S.err = "Signalement détaché.";
      }
    } catch (x) {
      S.err = x && x.message ? x.message : "Erreur réseau. Réessayez.";
    }
    busy = false;
    render();
    window.scrollTo(0, 0);
  });
})();
