/* Visite guidée de première connexion : présentation de la mission du poste et de l'interface, adaptée au rôle.
   Les rubriques présentées sont lues dans le menu réellement accessible à l'utilisateur (NAV, SP, can) : la présentation reste exacte quand les droits changent.
   Lecture à voix haute facultative (synthèse vocale du navigateur, français). Mémorisation côté serveur (table visite_guidee, RPC visite_guidee_marquer), repli local.
   Les textes sont posés avec textContent (jamais de HTML brut). */
(function () {
  if (
    typeof S == "undefined" ||
    typeof NAV == "undefined" ||
    typeof SP == "undefined" ||
    typeof RLH == "undefined"
  )
    return;
  const VERSION = 1,
    MISSIONS = {
      maire: {
        mission:
          "Vous dirigez la commune : vous décidez, signez et suivez l'action de toute l'équipe municipale.",
        taches: [
          "Suivre les demandes des citoyens, les finances et les projets depuis l'accueil.",
          "Donner des instructions aux adjoints et recevoir leurs rapports.",
          "Signer les actes, arrêtés et délibérations.",
          "Écrire à un agent ou à tout le personnel par la messagerie interne.",
        ],
      },
      adjoint: {
        mission:
          "Vous exercez les délégations que le maire vous a confiées et lui rendez compte.",
        taches: [
          "Consulter vos délégations, projets et réunions.",
          "Suivre les instructions du maire et y répondre.",
          "Rédiger vos rapports et comptes rendus.",
          "Échanger avec le maire par la messagerie.",
        ],
      },
      cabinet: {
        mission:
          "Vous préparez l'agenda du maire et gérez le courrier et les relations avec les citoyens.",
        taches: [
          "Tenir l'agenda et les rendez-vous.",
          "Enregistrer et orienter le courrier.",
          "Suivre les demandes sensibles.",
          "Écrire au maire par la messagerie interne.",
        ],
      },
      secretariat: {
        mission:
          "Vous êtes le point d'entrée administratif de la mairie : courrier, demandes, actes et conseil municipal.",
        taches: [
          "Enregistrer et affecter le courrier.",
          "Traiter les demandes des citoyens.",
          "Préparer les actes et les sessions du conseil.",
          "Répondre aux citoyens qui demandent un agent.",
        ],
      },
      finances: {
        mission:
          "Vous gérez les recettes, les dépenses et le suivi budgétaire de la commune.",
        taches: [
          "Suivre les recettes et les paiements.",
          "Contrôler les marchés et leur conformité.",
          "Préparer les états financiers et exports.",
          "Garder les justificatifs : tout est tracé.",
        ],
      },
      comptable: {
        mission:
          "Vous sécurisez les encaissements, le rapprochement de caisse et les versements.",
        taches: [
          "Contrôler les encaissements du jour.",
          "Rapprocher la caisse et les relevés.",
          "Valider les annulations et verser au Trésor.",
          "Signaler tout écart sans attendre.",
        ],
      },
      rh: {
        mission: "Vous gérez le personnel : dossiers, congés et paie.",
        taches: [
          "Tenir les dossiers du personnel.",
          "Suivre congés et présences.",
          "Préparer la paie.",
          "Protéger les données personnelles des agents.",
        ],
      },
      etat_civil: {
        mission:
          "Vous établissez et délivrez les actes d'état civil : naissances, mariages, décès.",
        taches: [
          "Traiter les demandes d'actes.",
          "Saisir les actes avec exactitude.",
          "Délivrer les copies aux ayants droit.",
          "Garder la confidentialité des registres.",
        ],
      },
      technique: {
        mission:
          "Vous suivez les projets, les travaux et le patrimoine de la commune.",
        taches: [
          "Suivre l'avancement des projets et chantiers.",
          "Traiter les signalements des citoyens.",
          "Tenir à jour le patrimoine et le foncier.",
          "Rendre compte au maire.",
        ],
      },
      agent: {
        mission:
          "Vous traitez les demandes des citoyens et appuyez les services de la mairie.",
        taches: [
          "Traiter les demandes qui vous sont affectées.",
          "Mettre à jour leur statut.",
          "Orienter le citoyen vers le bon service.",
          "Écrire au maire si un point bloque.",
        ],
      },
      conseiller: {
        mission:
          "Vous participez au conseil municipal et suivez les décisions de la commune.",
        taches: [
          "Consulter les sessions et délibérations.",
          "Suivre les décisions et leurs suites.",
          "Préparer vos interventions.",
        ],
      },
      admin_mairie: {
        mission:
          "Vous administrez les comptes et les paramètres de votre mairie.",
        taches: [
          "Gérer les utilisateurs de la mairie.",
          "Régler les paramètres de la commune.",
          "Consulter le journal d'audit.",
          "Ne jamais partager un compte.",
        ],
      },
      super_admin: {
        mission:
          "Vous administrez la plateforme de votre commune et ses utilisateurs.",
        taches: [
          "Gérer les comptes et les accès.",
          "Vérifier le journal d'audit.",
          "Veiller à la sécurité des données.",
        ],
      },
    },
    el = (t, txt, cls) => {
      const e = document.createElement(t);
      if (txt != null) e.textContent = txt;
      if (cls) e.className = cls;
      return e;
    };

  function diapos() {
    const role = S.sa ? "super_admin" : S.pr,
      M = MISSIONS[role] || {
        mission: "Vous participez au service public de la commune.",
        taches: [
          "Utiliser les rubriques de votre menu.",
          "Écrire au maire par la messagerie interne si besoin.",
        ],
      },
      D = [];
    D.push({
      t: "Bienvenue, " + (RLH[role] || "") + (S.co ? " · " + S.co : ""),
      p: M.mission,
      l: [],
      c: [],
    });
    D.push({
      t: "Vos responsabilités",
      p: "Voici l'essentiel de votre poste.",
      l: M.taches,
      c: [],
    });
    let nav = [];
    try {
      nav = NAV() || [];
    } catch (e) {
      nav = [];
    }
    const espaces = Object.values(SP);
    nav.forEach((n) => {
      if (n[0] == "dash" || /^(a|s|am|sa)_dash$/.test(n[0])) return;
      const sp = espaces.find((x) => x.v == n[0]);
      if (sp) {
        const subs = (sp.subs || [])
          .filter((s) => typeof can == "function" && can(s[0]))
          .map((s) => s[1]);
        D.push({
          t: sp.n,
          p: sp.d || "",
          l: [],
          c: subs,
          aide: "Dans cette rubrique : " + subs.join(", ") + ".",
        });
      }
    });
    const libres = nav
      .filter(
        (n) =>
          n[0] != "dash" &&
          !/_dash$/.test(n[0]) &&
          !espaces.some((x) => x.v == n[0]),
      )
      .map((n) => n[1]);
    if (libres.length)
      D.push({
        t: "Votre menu",
        p: "Les rubriques à votre disposition, dans le menu à gauche :",
        l: [],
        c: libres,
        aide: libres.join(", ") + ".",
      });
    D.push({
      t: "Messagerie, recherche et notifications",
      p: "Vous restez en lien avec l'équipe.",
      l: [
        "La cloche affiche vos notifications.",
        "La recherche retrouve un dossier ou une personne.",
        "La messagerie interne permet d'écrire au maire" +
          (role == "maire" ? ", à un agent ou à un groupe." : "."),
      ],
      c: [],
    });
    D.push({
      t: "Sécurité et confidentialité",
      p: "Les données des citoyens sont protégées par la loi.",
      l: [
        "Votre mot de passe est personnel : ne le partagez jamais.",
        "Fermez votre session en quittant le poste.",
        "Vos actions sont enregistrées dans un journal.",
        "Vous retrouvez cette présentation à tout moment avec le bouton « Visite guidée ».",
      ],
      c: [],
    });
    return D;
  }

  const clef = () => "mc-visite-v" + VERSION + "-" + S.uid;
  function marquer() {
    try {
      localStorage.setItem(clef(), "1");
    } catch (e) {}
    if (typeof sb != "undefined")
      sb.rpc("visite_guidee_marquer", { p_version: VERSION }).then(
        () => {},
        () => {},
      );
  }

  function ouvrir() {
    if (document.querySelector(".vg-fond")) return;
    const D = diapos(),
      fond = el("div", "", "vg-fond"),
      box = el("div", "", "vg"),
      haut = el("div", "", "vg-haut"),
      cpt = el("span"),
      barre = el("div", "", "vg-bar"),
      prog = el("i"),
      titre = el("h2"),
      corps = el("div"),
      act = el("div", "", "vg-act"),
      gauche = el("div"),
      droite = el("div"),
      bPrec = el("button", "Précédent", "bo"),
      bSuiv = el("button", "Suivant", "bt"),
      bVoix = el("button", "Écouter", "bo"),
      bPasser = el("button", "Passer", "tg"),
      synth = window.speechSynthesis || null;
    let i = 0,
      voix = false,
      avant = document.activeElement;
    titre.id = "vg-titre";
    fond.setAttribute("role", "dialog");
    fond.setAttribute("aria-modal", "true");
    fond.setAttribute("aria-labelledby", "vg-titre");
    [bPrec, bSuiv, bVoix, bPasser].forEach((b) => (b.type = "button"));
    if (!synth) bVoix.hidden = true;
    barre.append(prog);
    haut.append(cpt, bPasser);
    gauche.append(bPrec, bVoix);
    droite.append(bSuiv);
    act.append(gauche, droite);
    box.append(haut, barre, titre, corps, act);
    fond.append(box);
    document.body.append(fond);

    function parler() {
      if (!synth) return;
      synth.cancel();
      if (!voix) return;
      const d = D[i],
        u = new SpeechSynthesisUtterance(
          [d.t, d.p].concat(d.l, d.aide ? [d.aide] : []).join(". "),
        );
      u.lang = "fr-FR";
      u.rate = 0.95;
      const v = (synth.getVoices() || []).find((x) => /^fr/i.test(x.lang));
      if (v) u.voice = v;
      u.onend = () => {
        if (voix && i < D.length - 1) {
          i++;
          montrer();
        }
      };
      synth.speak(u);
    }
    function montrer() {
      const d = D[i];
      cpt.textContent = "Étape " + (i + 1) + " sur " + D.length;
      prog.style.width = Math.round(((i + 1) / D.length) * 100) + "%";
      titre.textContent = d.t;
      corps.replaceChildren();
      if (d.p) corps.append(el("p", d.p));
      if (d.l.length) {
        const ul = el("ul");
        d.l.forEach((x) => ul.append(el("li", x)));
        corps.append(ul);
      }
      if (d.c.length) {
        const w = el("div", "", "vg-sub");
        d.c.forEach((x) => w.append(el("span", x)));
        corps.append(w);
      }
      bPrec.disabled = i == 0;
      bSuiv.textContent = i == D.length - 1 ? "Terminer" : "Suivant";
      bVoix.textContent = voix ? "Arrêter la voix" : "Écouter";
      parler();
    }
    function fermer() {
      if (synth) synth.cancel();
      marquer();
      fond.remove();
      document.removeEventListener("keydown", clavier, true);
      if (avant && avant.focus) avant.focus();
    }
    function clavier(e) {
      if (e.key == "Escape") fermer();
      else if (e.key == "ArrowRight" && i < D.length - 1) {
        i++;
        montrer();
      } else if (e.key == "ArrowLeft" && i > 0) {
        i--;
        montrer();
      } else if (e.key == "Tab") {
        const f = [...box.querySelectorAll("button")].filter(
          (b) => !b.disabled && !b.hidden,
        );
        if (!f.length) return;
        const a = f.indexOf(document.activeElement);
        if (e.shiftKey && a <= 0) {
          e.preventDefault();
          f[f.length - 1].focus();
        } else if (!e.shiftKey && a == f.length - 1) {
          e.preventDefault();
          f[0].focus();
        }
      }
    }
    bPrec.onclick = () => {
      if (i > 0) i--;
      montrer();
    };
    bSuiv.onclick = () => {
      if (i < D.length - 1) {
        i++;
        montrer();
      } else fermer();
    };
    bVoix.onclick = () => {
      voix = !voix;
      montrer();
    };
    bPasser.onclick = fermer;
    document.addEventListener("keydown", clavier, true);
    montrer();
    bSuiv.focus();
  }

  /* Bouton « Visite guidée » du menu, juste au-dessus de « Mon mot de passe » (recréé après chaque affichage du menu). */
  function placerBouton() {
    const mdp = document.querySelector("aside [data-mdp]");
    if (!mdp || document.querySelector("aside [data-vg]")) return;
    const b = mdp.cloneNode(false);
    b.removeAttribute("data-mdp");
    b.setAttribute("data-vg", "1");
    b.type = "button";
    b.setAttribute("aria-label", "Revoir la visite guidée de votre espace");
    if (typeof ic == "function") {
      const svg = new DOMParser().parseFromString(ic("info", 22), "text/html")
        .body.firstElementChild;
      if (svg) b.append(svg);
    }
    b.append(el("span", "Visite guidée"));
    mdp.before(b);
  }
  document.addEventListener("click", (e) => {
    if (e.target && e.target.closest && e.target.closest("[data-vg]")) ouvrir();
  });

  let verifie = null;
  function verifier() {
    if (!S.uid || !S.pr || typeof sb == "undefined") return;
    /* Navigateur piloté par un robot (tests automatiques) : ni fenêtre ni bouton, pour ne pas masquer l'interface testée. */
    if (navigator.webdriver) return;
    placerBouton();
    if (verifie === S.uid) return;
    verifie = S.uid;
    try {
      if (localStorage.getItem(clef())) return;
    } catch (e) {}
    const u = S.uid;
    sb.from("visite_guidee")
      .select("version")
      .eq("user_id", u)
      .eq("version", VERSION)
      .maybeSingle()
      .then(
        (r) => {
          if (r.error || u !== S.uid) return;
          if (r.data) {
            try {
              localStorage.setItem(clef(), "1");
            } catch (e) {}
          } else ouvrir();
        },
        () => {},
      );
  }

  const render0Av = render0;
  render0 = function () {
    render0Av();
    verifier();
  };
})();
