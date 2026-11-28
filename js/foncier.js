/* Registre foncier communal (espace mairie > Développement > Territoire et foncier > onglet « Registre foncier ») :
   parcelles (référence, statut domanial, superficie, position, bien communal lié) et affectations foncières (bénéficiaire + délibération).
   Lecture : maire, adjoint, agent. Écriture : maire, adjoint (la RLS applique les mêmes rôles côté base).
   Une affectation exige une délibération adoptée de la commune : le formulaire ne propose que celles-là et la base refuse le reste (trigger).
   Les affectations ne sont jamais supprimées (traçabilité) : on les termine ou on les annule. Une seule affectation active par parcelle.
   Réutilise public.patrimoine_biens (parcelles.bien_id) et public.deliberations (affectations_foncieres.delib_id), déjà chargées par
   patrimoine.js et deliberations.js : aucune table dupliquée. Tables : migration 20261211000400_registre_foncier.sql.
   Hors périmètre : permis de construire (urbanisme.js), circuit des demandes citoyennes.
   Aucune donnée personnelle (bénéficiaire) dans une URL, un message d'erreur ou la console.
   Module encapsulé : seul registre_foncier() est exposée (window.registre_foncier), appelée par l'onglet de core.js.
   Dépend de core.js, core-ui.js (pn, rw, frm, sel, inp, emp, kp), adjoints.js (fdd), maire.js (st2) : à charger après maire.js. */
(() => {
  const ECRITURE = ["maire", "adjoint"],
    DOM = [
      ["domaine_national", "Domaine national"],
      ["domaine_communal_prive", "Domaine privé communal"],
      ["domaine_communal_public", "Domaine public communal"]
    ],
    DL = Object.fromEntries(DOM),
    AST = { active: "Active", terminee: "Terminée", annulee: "Annulée" },
    ASC = { active: "ok", terminee: "", annulee: "rd" },
    ACTIONS = /^fc(newp|editp|savep|delp|newa|savea|enda|cancel)$/,
    peut = () => !S.sa && ECRITURE.includes(S.pr),
    coord = (v, max) => {
      if (v === "" || v == null) return null;
      const n = Number(String(v).replace(",", "."));
      if (!Number.isFinite(n) || Math.abs(n) > max) throw new Error("Coordonnée invalide (latitude ±90, longitude ±180).");
      return n;
    },
    point = x => (x && x.geo && x.geo.type == "Point" && Array.isArray(x.geo.coordinates) ? x.geo.coordinates : null),
    lien = x => {
      const p = point(x);
      return p
        ? ` · <a href="https://www.openstreetmap.org/?mlat=${encodeURIComponent(p[1])}&mlon=${encodeURIComponent(p[0])}#map=17/${encodeURIComponent(p[1])}/${encodeURIComponent(p[0])}" target="_blank" rel="noopener noreferrer">Voir sur la carte</a>`
        : "";
    },
    court = (t, n) => (String(t || "").length > n ? String(t).slice(0, n - 1) + "…" : String(t || "")),
    manque = m => /42P01|PGRST205|does not exist|schema cache/.test((m && (m.code || "") + " " + (m.message || "")) || ""),
    refus = (e, defaut) =>
      manque(e)
        ? "Registre foncier non disponible : migration 20261211000400 non appliquée."
        : e.code == "23505"
          ? "Cette parcelle a déjà une affectation active, ou cette référence existe déjà."
          : defaut + e.message;
  let formP = false /* formulaire de parcelle ouvert */,
    edit = null /* id de la parcelle en cours de modification */,
    affP = null /* id de la parcelle pour laquelle le formulaire d'affectation est ouvert */,
    busy = false;

  E0.parcelles = [];
  E0.affectations_foncieres = [];
  LG.parcelles = [
    () => LQ("parcelles").order("reference"),
    r => {
      S.db.parcelles = r || [];
    }
  ];
  LG.affectations_foncieres = [
    () => LQ("affectations_foncieres").order("created_at", { ascending: false }),
    r => {
      S.db.affectations_foncieres = r || [];
    }
  ];

  const adoptees = () => (D().del || []).filter(x => x.statut == "adoptee"),
    delib = id => (D().del || []).find(x => x.id == id),
    terrains = () => (D().patrimoine_biens || []).filter(b => b.categorie == "terrain");

  const formParcelle = () => {
    const x = edit ? D().parcelles.find(p => p.id == edit) || {} : {},
      pt = point(x);
    return pn(
      edit ? "Modifier la parcelle" : "Ajouter une parcelle",
      "map",
      frm(
        inp("fc_ref", "Référence cadastrale / titre", "text", x.reference || "", "", 'maxlength="100"') +
          sel("fc_dom", "Statut domanial", DOM, x.statut_domanial || "domaine_national") +
          inp("fc_sup", "Superficie (m²)", "number", x.superficie ?? "", "", 'min="0" step="any"') +
          inp("fc_la", "Latitude (facultatif)", "number", pt ? pt[1] : "", "Ex. 14.3500", 'min="-90" max="90" step="any"') +
          inp("fc_lg", "Longitude (facultatif)", "number", pt ? pt[0] : "", "Ex. -16.5000", 'min="-180" max="180" step="any"') +
          sel("fc_bien", "Bien communal lié (terrain)", [["", "Aucun"]].concat(terrains().map(b => [b.id, b.nom])), x.bien_id || "")
      ) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="fcsavep">${edit ? "Enregistrer les modifications" : "Enregistrer"}</button> <button class="bo" data-m="fccancel">Annuler</button></p>`
    );
  };

  const formAffectation = () => {
    const p = D().parcelles.find(x => x.id == affP),
      L = adoptees();
    if (!p) return "";
    return pn(
      "Affecter la parcelle " + esc(p.reference),
      "file",
      L.length
        ? frm(
            inp("fc_ben", "Bénéficiaire", "text", "", "", 'maxlength="200"') +
              sel(
                "fc_del",
                "Délibération (adoptée)",
                [["", "— Choisir —"]].concat(L.map(d => [d.id, "N° " + d.numero + " · " + fdd(d.jour) + " · " + court(d.objet, 70)]))
              )
          ) +
            `<p data-sty="margin-top:10px"><button class="bt" data-m="fcsavea">Enregistrer l’affectation</button> <button class="bo" data-m="fccancel">Annuler</button></p>`
        : emp("Aucune délibération adoptée : une affectation exige une délibération adoptée par le Conseil.") +
            `<p><button class="bo" data-m="fccancel">Fermer</button></p>`
    );
  };

  const ligneAff = (a, ecriture) => {
    const d = delib(a.delib_id);
    return rw(
      `<b>${esc(a.beneficiaire)}</b><div class="mut" data-sty="font-size:13px">Délibération ${d ? "n° " + esc(d.numero) + " · " : ""}${esc(fdd(a.date_deliberation))}</div>`,
      `<div data-sty="display:grid;gap:4px;justify-items:end">${st2(AST[a.statut] || a.statut || "—", ASC[a.statut] || "")}${
        ecriture && a.statut == "active"
          ? `<div><button class="bo" data-m="fcenda" data-id="${esc(a.id)}" data-s="terminee">Terminer</button> <button class="bo" data-m="fcenda" data-id="${esc(a.id)}" data-s="annulee">Annuler</button></div>`
          : ""
      }</div>`
    );
  };

  function registre_foncier() {
    const d = D(),
      P = d.parcelles,
      A = d.affectations_foncieres,
      p = peut(),
      actives = A.filter(a => a.statut == "active"),
      sup = P.reduce((s, x) => s + (+x.superficie || 0), 0),
      bien = id => (d.patrimoine_biens || []).find(b => b.id == id);
    return (
      `<div class="kp">${kp("k3", "map", "Parcelles", P.length)}${kp("k2", "coins", "Superficie", fmt(sup) + " m²")}${kp("k4", "file", "Affectations actives", actives.length)}</div>` +
      (p ? "" : emp("Consultation seule : la saisie est réservée au maire et aux adjoints.")) +
      (p && formP ? formParcelle() : "") +
      (p && affP ? formAffectation() : "") +
      pn(
        "Parcelles",
        "map",
        (P.map(x => {
          const mine = A.filter(a => a.parcelle_id == x.id),
            b = x.bien_id ? bien(x.bien_id) : null;
          return (
            rw(
              `<b>${esc(x.reference)}</b><div class="mut" data-sty="font-size:13px">${esc(DL[x.statut_domanial] || x.statut_domanial)} · ${x.superficie != null ? esc(fmt(x.superficie)) + " m²" : "superficie non précisée"}${b ? " · bien : " + esc(b.nom) : ""}${lien(x)}</div>`,
              p
                ? `<div><button class="bo" data-m="fcnewa" data-id="${esc(x.id)}">Affecter</button> <button class="bo" data-m="fceditp" data-id="${esc(x.id)}">Modifier</button> <button class="bo" data-m="fcdelp" data-id="${esc(x.id)}">Supprimer</button></div>`
                : ""
            ) + mine.map(a => ligneAff(a, p)).join("")
          );
        }).join("") || emp("Aucune parcelle enregistrée.")),
        p && !formP && !edit ? `<button class="bt" data-m="fcnewp">Ajouter une parcelle</button>` : ""
      )
    );
  }
  window.registre_foncier = registre_foncier;

  RP.foncier = ["maire", "adjoint", "agent"]; /* lecture : périmètre de la politique RLS (parcelles, affectations_foncieres) */

  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-m^=fc]"),
      m = t && t.dataset.m;
    if (!m || !ACTIONS.test(m) || !peut() || busy) return;
    busy = true;
    S.err = "";
    try {
      const g = id => (($("#" + id) || {}).value || "").trim();
      if (m == "fcnewp") {
        formP = true;
        edit = null;
        affP = null;
      } else if (m == "fceditp") {
        edit = t.dataset.id;
        formP = true;
        affP = null;
      } else if (m == "fcnewa") {
        affP = t.dataset.id;
        formP = false;
        edit = null;
      } else if (m == "fccancel") {
        formP = false;
        edit = null;
        affP = null;
      } else if (m == "fcsavep") {
        const ex = edit ? D().parcelles.find(x => x.id == edit) || {} : {},
          o = {
            reference: g("fc_ref"),
            statut_domanial: g("fc_dom"),
            superficie: g("fc_sup") === "" ? null : Number(g("fc_sup")),
            bien_id: g("fc_bien") || null
          };
        if (!o.reference) throw new Error("La référence de la parcelle est obligatoire.");
        if (!DL[o.statut_domanial]) throw new Error("Choisissez un statut domanial.");
        if (o.superficie != null && (!Number.isFinite(o.superficie) || o.superficie < 0 || o.superficie >= 1e13))
          throw new Error("La superficie est invalide.");
        const la = coord(g("fc_la"), 90),
          lg = coord(g("fc_lg"), 180);
        if ((la == null) != (lg == null)) throw new Error("Renseignez la latitude ET la longitude, ou aucune des deux.");
        if (la != null) o.geo = { type: "Point", coordinates: [lg, la] };
        /* une géométrie importée (polygone) n'est jamais écrasée */
        else if (edit && (!ex.geo || ex.geo.type == "Point")) o.geo = null;
        let r;
        if (edit) {
          r = await sb.from("parcelles").update(o).eq("id", edit).eq("commune_id", S.cid).select("id");
          if (!r.error && !(r.data || []).length)
            throw new Error("Modification refusée : aucune parcelle modifiée (droits insuffisants).");
        } else r = await sb.from("parcelles").insert(Object.assign({ commune_id: S.cid }, o));
        if (r.error) throw new Error(refus(r.error, "Enregistrement refusé : "));
        S.err = edit ? "Parcelle modifiée." : "Parcelle enregistrée.";
        formP = false;
        edit = null;
        await load(["parcelles"]);
      } else if (m == "fcdelp") {
        const x = D().parcelles.find(q => q.id == t.dataset.id);
        if (!x) throw new Error("Parcelle introuvable.");
        if (!window.confirm("Supprimer définitivement la parcelle « " + x.reference + " » ? Cette action est irréversible.")) {
          busy = false;
          return;
        }
        const r = await sb.from("parcelles").delete().eq("id", x.id).eq("commune_id", S.cid).select("id");
        if (r.error)
          throw new Error(
            r.error.code == "23503"
              ? "Suppression impossible : cette parcelle a un historique d’affectations."
              : refus(r.error, "Suppression refusée : ")
          );
        if (!r.data || !r.data.length) throw new Error("Suppression refusée : aucune parcelle supprimée (droits insuffisants).");
        await load(["parcelles"]);
        S.err = "Parcelle supprimée.";
      } else if (m == "fcsavea") {
        const dl = delib(g("fc_del")),
          o = {
            commune_id: S.cid,
            parcelle_id: affP,
            beneficiaire: g("fc_ben"),
            delib_id: dl ? dl.id : null,
            date_deliberation: dl ? dl.jour : null
          };
        if (!o.beneficiaire) throw new Error("Le bénéficiaire est obligatoire.");
        if (!dl) throw new Error("Une affectation exige une délibération liée.");
        if (dl.statut != "adoptee") throw new Error("La délibération liée doit être adoptée.");
        const r = await sb.from("affectations_foncieres").insert(o);
        if (r.error) throw new Error(refus(r.error, "Affectation refusée : "));
        affP = null;
        S.err = "Affectation enregistrée.";
        await load(["affectations_foncieres"]);
      } else if (m == "fcenda") {
        const s = t.dataset.s;
        if (s != "terminee" && s != "annulee") throw new Error("Statut invalide.");
        if (!window.confirm((s == "terminee" ? "Terminer" : "Annuler") + " cette affectation ?")) {
          busy = false;
          return;
        }
        const r = await sb.from("affectations_foncieres").update({ statut: s }).eq("id", t.dataset.id).eq("commune_id", S.cid).select("id");
        if (r.error) throw new Error(refus(r.error, "Modification refusée : "));
        if (!(r.data || []).length) throw new Error("Modification refusée : aucune affectation modifiée (droits insuffisants).");
        S.err = s == "terminee" ? "Affectation terminée." : "Affectation annulée.";
        await load(["affectations_foncieres"]);
      }
    } catch (x) {
      S.err = x && x.message ? x.message : "Erreur réseau. Réessayez.";
    }
    busy = false;
    render();
    window.scrollTo(0, 0);
  });
})();
