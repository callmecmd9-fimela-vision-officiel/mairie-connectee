/* Marchés et droits de place (espace mairie > Administration > Marchés et droits de place).
   Marchés de commerce de la commune (jours de tenue, adresse, position), leurs emplacements (numéro, occupant, statut) et les droits de place dus.
   Distinct des marchés PUBLICS (marches.js, « Marchés en cours »).
   AUCUNE NOUVELLE CAISSE : un droit de place est un rôle d'imposition ordinaire (RPC generer_droit_place -> generer_role_imposition, taxe de type « marche »).
   Le citoyen occupant le paie par « Mes taxes » (circuit existant) ; la mairie peut aussi l'encaisser au guichet (Finances > Fiscalité locale).
   Droits identiques côté base (RLS / RPC, migration 20261128124700_marches_droits_de_place.sql) :
   lecture maire / agent / finances ; marchés et emplacements : maire / agent ; émission et annulation d'un droit : finances.
   Données chargées à l'ouverture de l'écran (aucun effet au login tant que la migration n'est pas appliquée).
   Aucune donnée personnelle dans une URL ni dans la console. Module encapsulé. Dépend de core.js, core-ui.js, maire.js (st2) : à charger après maire.js. */
(() => {
  const ECRIRE = ["maire", "agent"],
    EMETTRE = ["finances"],
    JOURS = [
      ["lundi", "Lundi"],
      ["mardi", "Mardi"],
      ["mercredi", "Mercredi"],
      ["jeudi", "Jeudi"],
      ["vendredi", "Vendredi"],
      ["samedi", "Samedi"],
      ["dimanche", "Dimanche"]
    ],
    JL = Object.fromEntries(JOURS),
    ES = { libre: "Libre", occupe: "Occupé", suspendu: "Suspendu" },
    EC = { libre: "", occupe: "ok", suspendu: "or" },
    DS = { emis: "Émis", en_attente: "En attente de paiement", paye: "Payé", annule: "Annulé" },
    DC = { emis: "or", en_attente: "or", paye: "ok", annule: "rd" },
    ACTIONS = /^mkp_(new|cancel|save|det|back|ennew|encancel|ensave|enedit|drnew|drcancel|drsave|drannul)$/,
    peutE = () => !S.sa && ECRIRE.includes(S.pr),
    peutF = () => !S.sa && EMETTRE.includes(S.pr),
    coord = (v, max) => {
      if (v === "" || v == null) return null;
      const n = Number(String(v).replace(",", "."));
      if (!Number.isFinite(n) || Math.abs(n) > max) throw new Error("Coordonnée invalide (latitude ±90, longitude ±180).");
      return n;
    },
    carte = g =>
      g && g.lat != null && g.lng != null
        ? ` · <a href="https://www.openstreetmap.org/?mlat=${encodeURIComponent(g.lat)}&mlon=${encodeURIComponent(g.lng)}#map=17/${encodeURIComponent(g.lat)}/${encodeURIComponent(g.lng)}" target="_blank" rel="noopener noreferrer">Voir sur la carte</a>`
        : "",
    jours = a => (a || []).map(j => JL[j] || j).join(", "),
    argent = n => esc(fmt(n)) + " FCFA";
  let etat = "init" /* init | charge | ok | err */,
    errL = "",
    M = [],
    E = [],
    P = [],
    occ = [],
    sel_ = null /* marché dont les emplacements sont affichés */,
    ouvert = false /* formulaire de marché */,
    fE = false /* formulaire d'emplacement (ajout) */,
    edE = null /* emplacement en modification */,
    dr = null /* emplacement pour lequel un droit est en cours de saisie */,
    busy = false;

  const nomOcc = id => {
      const c = occ.find(o => o.id == id);
      return c ? ((c.prenom || "") + " " + c.nom).trim() : id ? "Occupant (fiche non lisible)" : "—";
    },
    manquant = e =>
      !!e && (e.code == "42P01" || e.code == "PGRST205" || /does not exist|schema cache|Could not find/i.test(e.message || ""));

  const charger = async () => {
    etat = "charge";
    errL = "";
    try {
      const q = t => sb.from(t).select("*").eq("commune_id", S.cid),
        R = await Promise.all([
          q("marches_communaux").order("nom"),
          q("emplacements").order("numero"),
          q("droits_place").order("created_at", { ascending: false })
        ]),
        er = R.find(r => r.error);
      if (er) {
        errL = manquant(er.error)
          ? "Module non disponible : migration 20261128124700_marches_droits_de_place.sql non appliquée."
          : "Chargement impossible : " + er.error.message;
        etat = "err";
        return;
      }
      M = R[0].data || [];
      E = R[1].data || [];
      P = R[2].data || [];
      const o = await sb.rpc("occupants_possibles");
      occ = o.error ? [] : o.data || [];
      etat = "ok";
    } catch (x) {
      errL = "Erreur réseau. Réessayez.";
      etat = "err";
    }
  };

  const formMarche = () =>
    pn(
      "Ajouter un marché",
      "brief",
      frm(
        inp("mk_nm", "Nom du marché", "text", "", "", 'maxlength="150"') +
          `<div><label>Jours de tenue</label><div>${JOURS.map(([v, l]) => `<label><input type="checkbox" class="mk_j" value="${v}"> ${l}</label>`).join(" ")}</div></div>` +
          inp("mk_ad", "Adresse", "text", "", "", 'maxlength="300"') +
          inp("mk_la", "Latitude (facultatif)", "number", "", "Ex. 14.3500", 'min="-90" max="90" step="any"') +
          inp("mk_lg", "Longitude (facultatif)", "number", "", "Ex. -16.5000", 'min="-180" max="180" step="any"')
      ) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="mkp_save">Enregistrer</button> <button class="bo" data-m="mkp_cancel">Annuler</button></p>`
    );

  const optOcc = v =>
    `<option value="">— Aucun —</option>` +
    occ
      .map(c => `<option value="${esc(c.id)}"${c.id == v ? " selected" : ""}>${esc(((c.prenom || "") + " " + c.nom).trim())}</option>`)
      .join("");

  const formEmpl = () => {
    const x = edE ? E.find(e => e.id == edE) || {} : {};
    return pn(
      edE ? "Modifier l’emplacement" : "Ajouter un emplacement",
      "brief",
      frm(
        (edE
          ? `<p class="mut">N° <b>${esc(x.numero)}</b></p>`
          : inp("mk_nu", "Numéro de l’emplacement", "text", "", "Ex. A-12", 'maxlength="30"')) +
          `<div><label for="mk_oc">Occupant (fiche contribuable)</label><select id="mk_oc">${optOcc(x.occupant)}</select></div>` +
          (edE
            ? `<div><label for="mk_es">Statut</label><select id="mk_es">${Object.entries(ES)
                .map(([k, l]) => `<option value="${k}"${k == x.statut ? " selected" : ""}>${l}</option>`)
                .join("")}</select></div>`
            : "")
      ) +
        (occ.length
          ? ""
          : emp("Aucun contribuable lisible : la fiche de l’occupant est créée par le secrétariat (Fiscalité locale > Contribuables).")) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="mkp_ensave">Enregistrer</button> <button class="bo" data-m="mkp_encancel">Annuler</button></p>`
    );
  };

  const formDroit = () => {
    const e = E.find(x => x.id == dr) || {};
    return pn(
      "Émettre un droit de place",
      "coins",
      `<p class="mut">Emplacement <b>${esc(e.numero)}</b> · occupant <b>${esc(nomOcc(e.occupant))}</b>. Le droit apparaît dans « Mes taxes » de l’occupant (paiement en ligne) ou s’encaisse au guichet.</p>` +
        frm(
          inp("mk_pe", "Période (AAAA-MM ou AAAA)", "text", T.slice(0, 7), "2026-12", 'maxlength="7"') +
            inp("mk_mo", "Montant (FCFA)", "number", "", "", 'min="1" step="1"')
        ) +
        `<p data-sty="margin-top:10px"><button class="bt" data-m="mkp_drsave">Émettre le droit</button> <button class="bo" data-m="mkp_drcancel">Annuler</button></p>`
    );
  };

  const detail = () => {
    const m = M.find(x => x.id == sel_);
    if (!m) {
      sel_ = null;
      return liste();
    }
    const L = E.filter(e => e.marche_id == m.id),
      ids = L.map(e => e.id),
      D_ = P.filter(d => ids.includes(d.emplacement_id)),
      dernier = id => D_.find(d => d.emplacement_id == id); /* P est trié du plus récent au plus ancien */
    return (
      `<p><button class="bo" data-m="mkp_back">← Retour aux marchés</button></p>` +
      (peutE() && (fE || edE) ? formEmpl() : "") +
      (peutF() && dr ? formDroit() : "") +
      pn(
        esc(m.nom),
        "brief",
        `<p class="mut">${esc(jours(m.jours))}${m.adresse ? " · " + esc(m.adresse) : ""}${carte(m.geo)}</p>` +
          (L.map(e => {
            const d = dernier(e.id);
            return rw(
              `<b>N° ${esc(e.numero)}</b><div class="mut" data-sty="font-size:13px">${esc(nomOcc(e.occupant))}${d ? " · dernier droit " + esc(d.periode) + " (" + esc(DS[d.statut] || d.statut) + ")" : ""}</div>`,
              `<div data-sty="display:grid;gap:4px;justify-items:end">${st2(ES[e.statut] || e.statut, EC[e.statut] || "")}<div>` +
                (peutE() ? `<button class="bo" data-m="mkp_enedit" data-id="${esc(e.id)}">Modifier</button> ` : "") +
                (peutF() && e.statut == "occupe"
                  ? `<button class="bt" data-m="mkp_drnew" data-id="${esc(e.id)}">Émettre un droit</button>`
                  : "") +
                `</div></div>`
            );
          }).join("") || emp("Aucun emplacement dans ce marché.")),
        peutE() && !fE && !edE ? `<button class="bt" data-m="mkp_ennew">Ajouter un emplacement</button>` : ""
      ) +
      pn(
        "Droits de place",
        "coins",
        D_.map(d => {
          const e = L.find(x => x.id == d.emplacement_id) || {};
          return rw(
            `<b>Emplacement ${esc(e.numero)}</b> · ${esc(d.periode)}<div class="mut" data-sty="font-size:13px">${esc(nomOcc(e.occupant))}</div>`,
            `<div data-sty="display:grid;gap:4px;justify-items:end"><b>${argent(d.montant)}</b>${st2(DS[d.statut] || d.statut, DC[d.statut] || "")}` +
              (peutF() && d.statut == "emis"
                ? `<div><button class="bo" data-m="mkp_drannul" data-id="${esc(d.id)}">Annuler</button></div>`
                : "") +
              `</div>`
          );
        }).join("") || emp("Aucun droit de place émis pour ce marché.")
      )
    );
  };

  function liste() {
    const dus = P.filter(d => d.statut == "emis" || d.statut == "en_attente");
    return (
      `<div class="kp">${kp("k2", "brief", "Marchés", M.length)}${kp("k3", "map", "Emplacements occupés", E.filter(e => e.statut == "occupe").length + " / " + E.length)}${kp("k4", "coins", "Droits à payer", dus.length)}</div>` +
      (peutE() && ouvert ? formMarche() : "") +
      pn(
        "Marchés communaux",
        "brief",
        M.map(m => {
          const L = E.filter(e => e.marche_id == m.id);
          return rw(
            `<b>${esc(m.nom)}</b><div class="mut" data-sty="font-size:13px">${esc(jours(m.jours))}${m.adresse ? " · " + esc(m.adresse) : ""}${carte(m.geo)}</div>`,
            `<div data-sty="display:grid;gap:4px;justify-items:end"><span class="mut">${L.filter(e => e.statut == "occupe").length} / ${L.length} emplacements occupés</span><div><button class="bo" data-m="mkp_det" data-id="${esc(m.id)}">Emplacements et droits</button></div></div>`
          );
        }).join("") || emp("Aucun marché enregistré."),
        peutE() && !ouvert ? `<button class="bt" data-m="mkp_new">Ajouter un marché</button>` : ""
      )
    );
  }

  const vue = () => {
    if (etat == "init") charger().then(() => render());
    return etat == "ok" ? (sel_ ? detail() : liste()) : emp(etat == "err" ? esc(errL) : "Chargement…");
  };

  RP.marchecom = ["maire", "agent", "finances"]; /* lecture : périmètre de la politique RLS des trois tables */
  SPL.marchecom = "Marchés et droits de place";
  SUB.marchecom = vue;

  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-m^=mkp_]"),
      m = t && t.dataset.m;
    if (!m || !ACTIONS.test(m) || busy) return;
    const lecture = /^mkp_(det|back)$/.test(m);
    if (!lecture && !(/^mkp_dr/.test(m) ? peutF() : peutE())) return;
    busy = true;
    S.err = "";
    try {
      const g = id => (($("#" + id) || {}).value || "").trim(),
        refus = r => {
          if (r.error) throw new Error(r.error.message);
          return r;
        };
      if (m == "mkp_new") ouvert = true;
      else if (m == "mkp_cancel") ouvert = false;
      else if (m == "mkp_det") {
        sel_ = t.dataset.id;
        fE = false;
        edE = null;
        dr = null;
      } else if (m == "mkp_back") {
        sel_ = null;
        fE = false;
        edE = null;
        dr = null;
      } else if (m == "mkp_ennew") {
        fE = true;
        edE = null;
      } else if (m == "mkp_enedit") {
        edE = t.dataset.id;
        fE = false;
      } else if (m == "mkp_encancel") {
        fE = false;
        edE = null;
      } else if (m == "mkp_drnew") dr = t.dataset.id;
      else if (m == "mkp_drcancel") dr = null;
      else if (m == "mkp_save") {
        const o = {
          commune_id: S.cid,
          nom: g("mk_nm"),
          jours: [...document.querySelectorAll(".mk_j")].filter(c => c.checked).map(c => c.value),
          adresse: g("mk_ad") || null
        };
        if (!o.nom) throw new Error("Le nom du marché est obligatoire.");
        if (!o.jours.length) throw new Error("Choisissez au moins un jour de tenue.");
        const la = coord(g("mk_la"), 90),
          lg = coord(g("mk_lg"), 180);
        if ((la == null) != (lg == null)) throw new Error("Renseignez la latitude ET la longitude, ou aucune des deux.");
        if (la != null) o.geo = { lat: la, lng: lg };
        const r = await sb.from("marches_communaux").insert(o);
        if (r.error)
          throw new Error(r.error.code == "23505" ? "Un marché porte déjà ce nom." : "Enregistrement refusé : " + r.error.message);
        ouvert = false;
        await charger();
        S.err = "Marché enregistré.";
      } else if (m == "mkp_ensave") {
        const oc = g("mk_oc") || null;
        let r;
        if (edE) {
          const es = g("mk_es") || (oc ? "occupe" : "libre");
          if (es == "occupe" && !oc) throw new Error("Un emplacement occupé doit avoir un occupant.");
          if (es == "libre" && oc)
            throw new Error("Un emplacement libre ne peut pas avoir d’occupant : choisissez « Occupé » ou « Suspendu ».");
          r = await sb.from("emplacements").update({ occupant: oc, statut: es }).eq("id", edE).eq("commune_id", S.cid).select("id");
          if (!r.error && !(r.data || []).length)
            throw new Error("Modification refusée : aucun emplacement modifié (droits insuffisants).");
        } else {
          const nu = g("mk_nu");
          if (!nu) throw new Error("Le numéro de l’emplacement est obligatoire.");
          r = await sb
            .from("emplacements")
            .insert({ commune_id: S.cid, marche_id: sel_, numero: nu, occupant: oc, statut: oc ? "occupe" : "libre" });
        }
        if (r.error)
          throw new Error(
            r.error.code == "23505" ? "Ce numéro d’emplacement existe déjà dans ce marché." : "Enregistrement refusé : " + r.error.message
          );
        const ed = !!edE;
        fE = false;
        edE = null;
        await charger();
        S.err = ed ? "Emplacement modifié." : "Emplacement enregistré.";
      } else if (m == "mkp_drsave") {
        const mo = Number(g("mk_mo")),
          pe = g("mk_pe");
        if (!/^[0-9]{4}(-(0[1-9]|1[0-2]))?$/.test(pe)) throw new Error("Période invalide : AAAA-MM (ex. 2026-12) ou AAAA.");
        if (!Number.isFinite(mo) || mo <= 0 || mo >= 1e13) throw new Error("Le montant doit être un nombre strictement positif.");
        refus(await sb.rpc("generer_droit_place", { p_emplacement_id: dr, p_periode: pe, p_montant: mo }));
        dr = null;
        await charger();
        S.err =
          "Droit de place émis. L’occupant le retrouve dans « Mes taxes » (paiement en ligne) ; il peut aussi être encaissé au guichet.";
      } else if (m == "mkp_drannul") {
        if (!window.confirm("Annuler ce droit de place ? Possible tant qu’aucun paiement n’est engagé.")) {
          busy = false;
          return;
        }
        refus(await sb.rpc("annuler_droit_place", { p_droit_id: t.dataset.id }));
        await charger();
        S.err = "Droit de place annulé.";
      }
    } catch (x) {
      S.err = x && x.message ? x.message : "Erreur réseau. Réessayez.";
    }
    busy = false;
    render();
    window.scrollTo(0, 0);
  });
})();
