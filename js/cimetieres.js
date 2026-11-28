/* Cimetières (espace mairie > Administration > Cimetières) : liste ou plan des concessions par cimetière, filtre par état,
   alerte d'expiration (concession expirée = signalée en tête d'écran ; « bientôt » = fin dans les 90 jours), ajout / modification des
   cimetières et des concessions, résiliation (jamais de suppression d'une concession : traçabilité).
   Écriture : maire, secrétariat (RLS identique côté base) ; lecture : + adjoint, technique.
   Tables public.cimetieres et public.concessions (migration 20261211000300_cimetieres_concessions.sql), chargées par load() (E0 / LG).
   État « expirée » DÉRIVÉ de date_fin (statut active / renouvelee et date_fin < aujourd'hui), jamais stocké.
   Aucun lien avec le registre d'état civil (suspendu) : « n° d'acte » = texte libre.
   Données personnelles (titulaire) : affichées à l'écran seulement ; jamais dans une URL, un message de confirmation ou la console.
   Module encapsulé : seul window.cimetieres_etat (fonction pure, utilisée par les tests) est exposé.
   Dépend de core.js, core-ui.js (pn, rw, tabs, frm, sel, inp, emp, kp), maire.js (st2) : à charger après maire.js. */
(() => {
  const ROLES = ["maire", "secretariat"],
    TYPES = [
      ["temporaire", "Temporaire"],
      ["trentenaire", "Trentenaire"],
      ["cinquantenaire", "Cinquantenaire"],
      ["perpetuelle", "Perpétuelle"]
    ],
    TL = Object.fromEntries(TYPES),
    STS = [
      ["active", "Active"],
      ["renouvelee", "Renouvelée"],
      ["resiliee", "Résiliée"]
    ],
    EL = { active: "Active", bientot: "Expire bientôt", expiree: "Expirée", resiliee: "Résiliée" },
    EC = { active: "ok", bientot: "or", expiree: "rd", resiliee: "" },
    FILTRES = [
      ["tous", "Toutes"],
      ["expiree", "Expirées"],
      ["bientot", "Expirent bientôt"],
      ["active", "Actives"],
      ["resiliee", "Résiliées"]
    ],
    PREAVIS = 90 /* jours : seuil « expire bientôt » */,
    ACTIONS = /^cm(knew|kcancel|ksave|kedit|kdel|cnew|ccancel|csave|cedit|cres)$/,
    peut = () => !S.sa && ROLES.includes(S.pr),
    jour = () => new Date().toISOString().slice(0, 10),
    fdate = d => (d ? new Date(d + "T00:00").toLocaleDateString("fr-FR") : "—");

  /* État d'une concession à la date « auj » (AAAA-MM-JJ). Expirée : date_fin strictement avant aujourd'hui. */
  const etat = (c, auj) => {
    if (c.statut == "resiliee") return "resiliee";
    if (c.type == "perpetuelle" || !c.date_fin) return "active";
    if (c.date_fin < auj) return "expiree";
    const lim = new Date(auj + "T00:00:00Z");
    lim.setUTCDate(lim.getUTCDate() + PREAVIS);
    return c.date_fin <= lim.toISOString().slice(0, 10) ? "bientot" : "active";
  };
  window.cimetieres_etat = etat;

  let ouvert = null /* "k" (cimetière) ou "c" (concession) : formulaire ouvert */,
    edit = null /* id en cours de modification */,
    busy = false;

  E0.cimetieres = [];
  E0.concessions = [];
  LG.cimetieres = [
    () => LQ("cimetieres").order("nom"),
    r => {
      S.db.cimetieres = r || [];
    }
  ];
  LG.concessions = [
    () => LQ("concessions").order("numero"),
    r => {
      S.db.concessions = r || [];
    }
  ];

  const coord = (v, max) => {
    if (v === "" || v == null) return null;
    const n = Number(String(v).replace(",", "."));
    if (!Number.isFinite(n) || Math.abs(n) > max) throw new Error("Coordonnée invalide (latitude ±90, longitude ±180).");
    return n;
  };
  const lien = k => {
    const g = k.geo;
    return g && typeof g.lat == "number" && typeof g.lng == "number"
      ? ` · <a href="https://www.openstreetmap.org/?mlat=${encodeURIComponent(g.lat)}&mlon=${encodeURIComponent(g.lng)}#map=17/${encodeURIComponent(g.lat)}/${encodeURIComponent(g.lng)}" target="_blank" rel="noopener noreferrer">Voir sur la carte</a>`
      : "";
  };

  const formCimetiere = () => {
    const x = edit ? D().cimetieres.find(k => k.id == edit) || {} : {},
      g = x.geo || {};
    return pn(
      edit ? "Modifier le cimetière" : "Ajouter un cimetière",
      "tools",
      frm(
        inp("cmk_nm", "Nom", "text", x.nom || "", "", 'maxlength="200"') +
          inp("cmk_la", "Latitude (facultatif)", "number", g.lat ?? "", "Ex. 14.3500", 'min="-90" max="90" step="any"') +
          inp("cmk_lg", "Longitude (facultatif)", "number", g.lng ?? "", "Ex. -16.5000", 'min="-180" max="180" step="any"')
      ) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="cmksave">${edit ? "Enregistrer" : "Ajouter"}</button> <button class="bo" data-m="cmkcancel">Annuler</button></p>`
    );
  };

  const formConcession = () => {
    const x = edit ? D().concessions.find(c => c.id == edit) || {} : {},
      K = D().cimetieres;
    return pn(
      edit ? "Modifier la concession" : "Ajouter une concession",
      "tools",
      frm(
        sel(
          "cmc_ci",
          "Cimetière",
          K.map(k => [k.id, k.nom]),
          x.cimetiere_id || (K[0] || {}).id
        ) +
          inp("cmc_nu", "Numéro de concession", "text", x.numero || "", "", 'maxlength="60"') +
          inp("cmc_ti", "Titulaire", "text", x.titulaire || "", "", 'maxlength="200" autocomplete="off"') +
          sel("cmc_ty", "Type", TYPES, x.type || "temporaire") +
          inp("cmc_db", "Date de début", "date", x.date_debut || jour()) +
          inp("cmc_df", "Date de fin (sauf perpétuelle)", "date", x.date_fin || "") +
          sel("cmc_st", "Statut", STS, x.statut || "active") +
          inp("cmc_ac", "N° d’acte (texte libre, facultatif)", "text", x.numero_acte || "", "", 'maxlength="60"')
      ) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="cmcsave">${edit ? "Enregistrer" : "Ajouter"}</button> <button class="bo" data-m="cmccancel">Annuler</button></p>`
    );
  };

  /* Plan schématique : une pastille par concession, colorée selon son état. */
  const plan = L => L.map(c => `<span title="${esc(EL[c.e])}">${st2(c.numero, EC[c.e])}</span>`).join(" ");

  function cimetieres() {
    const K = D().cimetieres,
      auj = jour(),
      C = D().concessions.map(c => ({ ...c, e: etat(c, auj) })),
      n = e => C.filter(c => c.e == e).length,
      fk = K.some(k => k.id == S.tab.cim_k) ? S.tab.cim_k : "tous",
      fe = FILTRES.some(f => f[0] == S.tab.cim_e) ? S.tab.cim_e : "tous",
      vue = S.tab.cim_v == "plan" ? "plan" : "liste",
      L = C.filter(c => (fk == "tous" || c.cimetiere_id == fk) && (fe == "tous" || c.e == fe)),
      nom = id => (K.find(k => k.id == id) || {}).nom || "—",
      p = peut(),
      exp = C.filter(c => c.e == "expiree"),
      bien = C.filter(c => c.e == "bientot");
    return (
      (exp.length
        ? `<div class="al" role="alert">${exp.length} concession${exp.length > 1 ? "s expirées" : " expirée"} à régulariser (renouvellement ou résiliation) : ${exp
            .slice(0, 8)
            .map(c => esc(nom(c.cimetiere_id) + " n° " + c.numero))
            .join(", ")}${exp.length > 8 ? "…" : ""}.</div>`
        : "") +
      (bien.length ? emp(`${bien.length} concession${bien.length > 1 ? "s expirent" : " expire"} dans les ${PREAVIS} jours.`) : "") +
      `<div class="kp">${kp("k2", "tools", "Cimetières", K.length)}${kp("k3", "ok", "Concessions actives", n("active") + n("bientot"))}${kp("k4", "alert", "Expirées", n("expiree"))}${kp("k5", "cal", "Expirent bientôt", n("bientot"))}</div>` +
      (p && ouvert == "k" ? formCimetiere() : "") +
      (p && ouvert == "c" ? formConcession() : "") +
      pn(
        "Cimetières",
        "tools",
        K.map(k =>
          rw(
            `<b>${esc(k.nom)}</b><div class="mut" data-sty="font-size:13px">${C.filter(c => c.cimetiere_id == k.id).length} concession(s)${lien(k)}</div>`,
            p
              ? `<button class="bo" data-m="cmkedit" data-id="${esc(k.id)}">Modifier</button> <button class="bo" data-m="cmkdel" data-id="${esc(k.id)}">Supprimer</button>`
              : ""
          )
        ).join("") || emp("Aucun cimetière enregistré."),
        p && !ouvert ? `<button class="bt" data-m="cmknew">Ajouter un cimetière</button>` : ""
      ) +
      pn(
        "Concessions",
        "tools",
        tabs("cim_v", [
          ["liste", "Liste"],
          ["plan", "Plan"]
        ]) +
          tabs(
            "cim_e",
            FILTRES.map(f => [f[0], f[1] + " (" + (f[0] == "tous" ? C.length : n(f[0])) + ")"])
          ) +
          (K.length > 1 ? tabs("cim_k", [["tous", "Tous les cimetières"]].concat(K.map(k => [k.id, esc(k.nom)]))) : "") +
          (vue == "plan"
            ? K.filter(k => fk == "tous" || k.id == fk)
                .map(k => `<h3>${esc(k.nom)}</h3><p>${plan(L.filter(c => c.cimetiere_id == k.id)) || emp("Aucune concession.")}</p>`)
                .join("") || emp("Aucun cimetière.")
            : L.map(c =>
                rw(
                  `<b>n° ${esc(c.numero)}</b> · ${esc(c.titulaire)}<div class="mut" data-sty="font-size:13px">${esc(nom(c.cimetiere_id))} · ${esc(TL[c.type] || c.type)} · du ${esc(fdate(c.date_debut))} au ${esc(c.type == "perpetuelle" ? "perpétuité" : fdate(c.date_fin))}${c.numero_acte ? " · acte " + esc(c.numero_acte) : ""}</div>`,
                  `<div data-sty="display:grid;gap:4px;justify-items:end">${st2(EL[c.e], EC[c.e])}${
                    p
                      ? `<div><button class="bo" data-m="cmcedit" data-id="${esc(c.id)}">Modifier</button>${c.statut == "resiliee" ? "" : ` <button class="bo" data-m="cmcres" data-id="${esc(c.id)}">Résilier</button>`}</div>`
                      : ""
                  }</div>`
                )
              ).join("") || emp("Aucune concession pour ce filtre.")),
        p && !ouvert && K.length ? `<button class="bt" data-m="cmcnew">Ajouter une concession</button>` : ""
      )
    );
  }

  RP.cimetieres = ["maire", "adjoint", "secretariat", "technique"]; /* lecture : périmètre de la politique RLS */
  SPL.cimetieres = "Cimetières";
  SUB.cimetieres = cimetieres;
  if (!SP.administration.subs.some(s => s[0] == "cimetieres")) SP.administration.subs.push(["cimetieres", "Cimetières"]);

  /* Le secrétariat a sa propre navigation (SNAV) : entrée ajoutée ici pour qu'il accède à cet écran. */
  if (typeof SNAV != "undefined" && !SNAV.some(n => n[0] == "s_cim")) {
    SNAV.push(["s_cim", "Cimetières", "tools"]);
    V.s_cim = () => page("Cimetières", cimetieres());
  }

  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-m^=cm]"),
      m = t && t.dataset.m;
    if (!m || !ACTIONS.test(m) || !peut() || busy) return;
    busy = true;
    S.err = "";
    try {
      const g = id => (($("#" + id) || {}).value || "").trim(),
        refus = r =>
          r.error.code == "42P01"
            ? "Module non disponible : migration 20261211000300 non appliquée."
            : "Opération refusée : " + r.error.message;
      if (m == "cmknew" || m == "cmcnew") {
        ouvert = m == "cmknew" ? "k" : "c";
        edit = null;
      } else if (m == "cmkcancel" || m == "cmccancel") ((ouvert = null), (edit = null));
      else if (m == "cmkedit" || m == "cmcedit") {
        ouvert = m == "cmkedit" ? "k" : "c";
        edit = t.dataset.id;
      } else if (m == "cmksave") {
        const nom = g("cmk_nm"),
          la = coord(g("cmk_la"), 90),
          lg = coord(g("cmk_lg"), 180);
        if (!nom) throw new Error("Le nom du cimetière est obligatoire.");
        if ((la == null) != (lg == null)) throw new Error("Renseignez la latitude ET la longitude, ou aucune des deux.");
        const o = { nom, geo: la == null ? null : { lat: la, lng: lg } };
        let r;
        if (edit) {
          r = await sb.from("cimetieres").update(o).eq("id", edit).eq("commune_id", S.cid).select("id");
          if (!r.error && !(r.data || []).length) throw new Error("Modification refusée : aucun cimetière modifié (droits insuffisants).");
        } else r = await sb.from("cimetieres").insert({ ...o, commune_id: S.cid });
        if (r.error) throw new Error(refus(r));
        S.err = edit ? "Cimetière modifié." : "Cimetière enregistré.";
        ouvert = edit = null;
        await load(["cimetieres"]);
      } else if (m == "cmkdel") {
        const k = D().cimetieres.find(x => x.id == t.dataset.id);
        if (!k) throw new Error("Cimetière introuvable.");
        if (!window.confirm("Supprimer définitivement le cimetière « " + k.nom + " » ? Cette action est irréversible.")) {
          busy = false;
          return;
        }
        const r = await sb.from("cimetieres").delete().eq("id", k.id).eq("commune_id", S.cid).select("id");
        if (r.error)
          throw new Error(
            r.error.code == "23503"
              ? "Suppression impossible : ce cimetière a des concessions (résiliez-les, elles sont conservées)."
              : refus(r)
          );
        if (!r.data || !r.data.length) throw new Error("Suppression refusée : aucun cimetière supprimé (droits insuffisants).");
        await load(["cimetieres"]);
        S.err = "Cimetière supprimé.";
      } else if (m == "cmcres") {
        const c = D().concessions.find(x => x.id == t.dataset.id);
        if (!c) throw new Error("Concession introuvable.");
        if (!window.confirm("Résilier la concession n° " + c.numero + " ? Elle sera conservée dans l’historique.")) {
          busy = false;
          return;
        }
        const r = await sb.from("concessions").update({ statut: "resiliee" }).eq("id", c.id).eq("commune_id", S.cid).select("id");
        if (r.error) throw new Error(refus(r));
        if (!(r.data || []).length) throw new Error("Résiliation refusée : aucune concession modifiée (droits insuffisants).");
        await load(["concessions"]);
        S.err = "Concession résiliée.";
      } else {
        const o = {
          cimetiere_id: g("cmc_ci"),
          numero: g("cmc_nu"),
          titulaire: g("cmc_ti"),
          type: g("cmc_ty"),
          date_debut: g("cmc_db"),
          date_fin: g("cmc_df") || null,
          statut: g("cmc_st") || "active",
          numero_acte: g("cmc_ac") || null
        };
        if (!D().cimetieres.some(k => k.id == o.cimetiere_id)) throw new Error("Choisissez un cimetière.");
        if (!o.numero) throw new Error("Le numéro de concession est obligatoire.");
        if (!o.titulaire) throw new Error("Le titulaire est obligatoire.");
        if (!TL[o.type]) throw new Error("Choisissez un type de concession.");
        if (!o.date_debut) throw new Error("La date de début est obligatoire.");
        if (o.type == "perpetuelle") o.date_fin = null;
        else if (!o.date_fin) throw new Error("La date de fin est obligatoire sauf pour une concession perpétuelle.");
        if (o.date_fin && o.date_fin < o.date_debut) throw new Error("La date de fin doit suivre la date de début.");
        let r;
        if (edit) {
          r = await sb.from("concessions").update(o).eq("id", edit).eq("commune_id", S.cid).select("id");
          if (!r.error && !(r.data || []).length)
            throw new Error("Modification refusée : aucune concession modifiée (droits insuffisants).");
        } else r = await sb.from("concessions").insert({ ...o, commune_id: S.cid });
        if (r.error) throw new Error(r.error.code == "23505" ? "Ce numéro de concession existe déjà dans ce cimetière." : refus(r));
        S.err = edit ? "Concession modifiée." : "Concession enregistrée.";
        ouvert = edit = null;
        await load(["concessions"]);
      }
    } catch (x) {
      S.err = x && x.message ? x.message : "Erreur réseau. Réessayez.";
    }
    busy = false;
    render();
    window.scrollTo(0, 0);
  });
})();
