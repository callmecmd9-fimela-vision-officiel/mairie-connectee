/* Conformité (espace mairie) : B) veille juridique, C) suivi des formalités CDP.
   Additif : n'altère aucune donnée ni aucune règle. Les textes cités sont connus par la presse ; un juriste doit les confirmer
   (docs/CONFORMITE_2026.md). C s'appuie sur proposed/20261230_cdp_formalites.sql ; sans elle, l'écran l'indique sans rien casser. */
(() => {
  const MAJ = "28/12/2026";

  /* B) Veille juridique : liste fixe, sans accès à la base */
  const VEILLE = [
    [
      "Mandat des élus locaux",
      "Fin légale le 23/01/2027. Le scrutin annoncé pour le 17/01/2027 n’a pas été convoqué par décret dans le délai (report de fait selon la presse) ; nouvelle date non fixée.",
      "À surveiller",
      "Aucune loi de prorogation trouvée. Surveiller le Journal officiel et préparer la passation sans attendre."
    ],
    [
      "Nouveau Code général des impôts",
      "Projet de loi 45/2026, rejeté en commission le 27/12 et examiné en plénière le 28/12 ; résultat du vote non confirmé ici. Pas en vigueur.",
      "Projet",
      "Ne changer aucun taux avant publication au Journal officiel."
    ],
    [
      "Statut des officiers d’état civil",
      "En préparation (responsabilité pénale en cas de falsification, abandon progressif du papier). Texte non publié.",
      "Projet",
      "Attendre le texte avant d’adapter les rôles et la formation."
    ],
    [
      "Logiciels d’état civil",
      "Le ministre a demandé le 18/11/2025 aux communes de cesser d’utiliser des logiciels privés non certifiés ; le logiciel de l’ANEC est homologué.",
      "En vigueur (consigne)",
      "Garder la mention « outil d’aide » ; ne rien délivrer comme acte officiel depuis l’application."
    ],
    [
      "OBFILOC (finances locales)",
      "Lancé le 23/07/2026 pour les 601 collectivités ; aucune interface publiée aux éditeurs.",
      "En attente",
      "Garder l’export CSV neutre ; ne pas inventer de format."
    ],
    [
      "Acte IV de la décentralisation",
      "Passage de 9 à 13 compétences transférées et suppression des ARD envisagés, non adoptés.",
      "Projet",
      "Ne rien coder en dur avant l’adoption."
    ],
    [
      "Loi 2008-12 (données personnelles)",
      "Applicable ; une révision est annoncée pour l’adapter notamment à l’IA.",
      "En vigueur",
      "Suivre les formalités de la page « Formalités CDP »."
    ],
    [
      "Loi 2026-20 (sécurité numérique)",
      "En vigueur ; signalement sans délai des incidents graves, données publiques en principe au Sénégal.",
      "En vigueur",
      "Avis juridique sur l’hébergement (voir HEBERGEMENT.md)."
    ]
  ];
  const veille = () =>
    pn(
      "Veille juridique",
      "doc",
      `<p class="mut">Sources : presse et communiqués officiels, vérifiées le ${MAJ}. Les textes au Journal officiel n’ont pas été lus : faites confirmer par un juriste avant toute décision.</p>` +
        VEILLE.map(v =>
          rw(
            `<b>${esc(v[0])}</b><div class="sub">${esc(v[1])}</div><div class="sub">À faire : ${esc(v[3])}</div>`,
            `<span class="tg">${esc(v[2])}</span>`
          )
        ).join("")
    );

  /* C) Formalités CDP */
  const ETAPES = [
    ["responsable", "Désigner le responsable des données personnelles de la commune"],
    ["declaration", "Déclarer les traitements auprès de la CDP"],
    ["information", "Informer les habitants (page confidentialité)"],
    ["registre", "Tenir à jour le registre des traitements"]
  ];
  let liste = null,
    pour = null,
    erreur = "",
    absente = false,
    enCours = false;
  const maire = () => !S.sa && S.pr === "maire";

  async function appeler(nom, args) {
    if (enCours) return;
    enCours = true;
    try {
      const r = await sb.rpc(nom, args);
      if (r.error) throw r.error;
      if (nom === "cdp_formalites_lister") liste = Array.isArray(r.data) ? r.data : [];
      else liste = null;
      erreur = "";
      absente = false;
    } catch (x) {
      const m = (x && x.message) || "";
      if (x && (x.code === "PGRST202" || x.code === "42883" || /could not find the function|does not exist/i.test(m))) absente = true;
      else erreur = m || "Erreur réseau. Réessayez.";
      if (liste === null) liste = [];
    }
    enCours = false;
    render();
  }

  const cdp = () => {
    const uid = S.user && S.user.id;
    if (pour !== uid) {
      pour = uid;
      liste = null;
      erreur = "";
      absente = false;
    }
    if (absente) return emp("Cette fonction n’est pas encore installée sur la base. Le suivi sera disponible après son application.");
    if (liste === null) {
      appeler("cdp_formalites_lister");
      return emp("Chargement…");
    }
    const f = e => liste.find(x => x.etape === e);
    return pn(
      "Formalités de protection des données (CDP)",
      "doc",
      `<p class="mut">Suivi des démarches prévues par la loi 2008-12. Seul le maire enregistre ; le secrétariat et les adjoints consultent. Cela n’envoie rien à la CDP.</p>` +
        (erreur ? `<div class="al" role="alert">${esc(erreur)}</div>` : "") +
        ETAPES.map(([cle, libelle]) => {
          const x = f(cle);
          const etat = x
            ? `<span class="tg ok">Fait le ${esc(String(x.fait_le).slice(0, 10))}</span>${x.reference ? `<div class="sub">${esc(x.reference)}</div>` : ""}`
            : '<span class="tg">À faire</span>';
          const edit = maire()
            ? `<div class="fr">${inp("cdp_d_" + cle, "Date", "date", x ? String(x.fait_le).slice(0, 10) : "")}${inp("cdp_r_" + cle, "Référence (récépissé, courrier)", "text", x ? x.reference || "" : "")}</div><div class="sa-ac"><button class="bt" data-m="cdpsave" data-e="${cle}">Enregistrer</button>${x ? `<button class="bt" data-m="cdpdel" data-e="${cle}">Retirer</button>` : ""}</div>`
            : "";
          return rw(`<b>${esc(libelle)}</b>${edit}`, etat);
        }).join("")
    );
  };

  /* D) Délivrance en ligne : activation par l'admin de la mairie, commune par commune (fermée par défaut) */
  let dl = { uid: null, etat: null, err: "", occupe: false };
  const admin = () => !S.sa && S.pr === "admin_mairie";
  async function dlAppeler(nom, args) {
    if (dl.occupe) return;
    dl.occupe = true;
    try {
      const r = await sb.rpc(nom, args);
      if (r.error) throw r.error;
      dl.etat = nom === "delivrance_en_ligne_activer" ? (args.p_actif ? true : false) : r.data === true;
      S.dpel = dl.etat;
      dl.err = "";
    } catch (x) {
      dl.err = (x && x.message) || "Erreur réseau. Réessayez.";
      if (dl.etat === null) dl.etat = false;
    }
    dl.occupe = false;
    render();
  }
  const delivrance = () => {
    const uid = S.user && S.user.id;
    if (dl.uid !== uid) dl = { uid, etat: null, err: "", occupe: false };
    if (dl.etat === null) {
      dlAppeler("delivrance_en_ligne_etat");
      return emp("Chargement…");
    }
    const corps = dl.etat
      ? `<p><b>Délivrance en ligne activée pour votre mairie.</b> Les agents peuvent délivrer un PDF que le citoyen télécharge depuis son suivi.</p><p><button class="bt" data-m="dloff">Désactiver (retour au retrait en mairie)</button></p>`
      : `<p><b>Délivrance en ligne désactivée.</b> Les documents se retirent en mairie.</p><p class="mut">N’activez qu’avec l’accord écrit de l’État. La référence de cet accord est obligatoire et conservée dans le journal d’audit.</p><div class="fr">${inp("dl_ref", "Référence de l’accord de l’État (courrier, décision)", "text", "")}</div><p><button class="bt" data-m="dlon">Activer pour ma mairie</button></p>`;
    return pn("Délivrance en ligne des documents", "doc", (dl.err ? `<div class="al" role="alert">${esc(dl.err)}</div>` : "") + corps);
  };
  if (typeof AMNAV !== "undefined" && typeof V !== "undefined") {
    AMNAV.push(["am_deliv", "Délivrance en ligne", "doc"]);
    V.am_deliv = () => page("Délivrance en ligne", admin() ? delivrance() : emp("Accès réservé à l’admin de la mairie."));
  }

  /* Branchement dans le menu Administration */
  SP.administration.subs.push(["veille", "Veille juridique"], ["cdp", "Formalités CDP"]);
  RP.veille = ["maire", "adjoint", "secretariat"];
  RP.cdp = ["maire", "adjoint", "secretariat"];
  SUB.veille = () => page("Veille juridique", veille());
  SUB.cdp = () => page("Formalités CDP", cdp());

  document.addEventListener("click", e => {
    const b = e.target && e.target.closest && e.target.closest("[data-m=cdpsave],[data-m=cdpdel]");
    if (!b || !maire()) return;
    const cle = b.dataset.e;
    if (!ETAPES.some(x => x[0] === cle)) return;
    if (b.dataset.m === "cdpdel") return appeler("cdp_formalite_enregistrer", { p_etape: cle, p_fait_le: null, p_reference: null });
    const d = document.getElementById("cdp_d_" + cle),
      r = document.getElementById("cdp_r_" + cle);
    if (!d || !d.value) {
      erreur = "Indiquez la date.";
      return render();
    }
    appeler("cdp_formalite_enregistrer", { p_etape: cle, p_fait_le: d.value, p_reference: r ? r.value : null });
  });

  document.addEventListener("click", e => {
    const b = e.target && e.target.closest && e.target.closest("[data-m=dlon],[data-m=dloff]");
    if (!b || !admin()) return;
    if (b.dataset.m === "dloff") return dlAppeler("delivrance_en_ligne_activer", { p_actif: false, p_reference: null });
    const r = document.getElementById("dl_ref"),
      ref = r ? String(r.value || "").trim() : "";
    if (ref.length < 5) {
      dl.err = "Indiquez la référence de l’accord de l’État (5 caractères minimum).";
      return render();
    }
    if (
      !confirm(
        "Les documents seront délivrés en ligne et téléchargeables par les citoyens. Confirmez-vous l’accord de l’État (" + ref + ") ?"
      )
    )
      return;
    dlAppeler("delivrance_en_ligne_activer", { p_actif: true, p_reference: ref });
  });
})();
