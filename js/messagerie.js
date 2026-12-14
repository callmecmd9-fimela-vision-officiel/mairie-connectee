/* Messagerie interne de la mairie : le maire écrit à un agent, à un groupe (tous, adjoints, un rôle, un service) ; chaque agent répond au maire.
   Envoi et annuaire : RPC messagerie_envoyer / messagerie_annuaire (migration 20261214100000). Lecture : table messages, limitée par RLS à l'expéditeur et au destinataire.
   Les textes saisis sont toujours posés avec textContent (jamais de HTML brut). Les droits réels sont contrôlés côté base. */
(function () {
  if (typeof SP == "undefined" || typeof RP == "undefined" || typeof SUB == "undefined" || typeof SPL == "undefined") return;
  const TITRE = "Messagerie interne",
    corps = () => (S.sa ? `<p class="mut">Réservé aux mairies : connectez-vous avec un compte de mairie.</p>` : `<div id="mi-root"></div>`);
  /* Secrétariat et admin de la mairie ont leur propre navigation ; les autres passent par l'espace Administration. */
  RP.messagerie = ["maire", "cabinet", "finances", "rh", "etat_civil", "technique", "agent", "conseiller", "comptable"];
  SPL.messagerie = TITRE;
  SUB.messagerie = corps;
  if (!SP.administration.subs.some(s => s[0] == "messagerie")) SP.administration.subs.push(["messagerie", TITRE]);
  if (typeof SNAV != "undefined" && !SNAV.some(n => n[0] == "s_msgi")) {
    SNAV.push(["s_msgi", TITRE, "mail"]);
    if (typeof V != "undefined" && typeof page == "function") V.s_msgi = () => page(TITRE, corps());
  }
  if (typeof AMNAV != "undefined" && !AMNAV.some(n => n[0] == "am_msgi")) {
    AMNAV.push(["am_msgi", TITRE, "mail"]);
    if (typeof V != "undefined" && typeof page == "function") V.am_msgi = () => page(TITRE, corps());
  }

  const el = (t, txt, cls) => {
      const e = document.createElement(t);
      if (txt != null) e.textContent = txt;
      if (cls) e.className = cls;
      return e;
    },
    RL = {
      maire: "maire",
      adjoint: "adjoint",
      cabinet: "cabinet",
      secretariat: "secrétariat",
      finances: "finances",
      rh: "RH",
      etat_civil: "état civil",
      technique: "technique",
      agent: "agent",
      admin_mairie: "admin. mairie",
      conseiller: "conseiller",
      comptable: "comptable"
    },
    fdt = s => {
      try {
        return new Date(s).toLocaleString("fr-FR", { dateStyle: "short", timeStyle: "short" });
      } catch (e) {
        return "";
      }
    };

  function monter(root) {
    let ann = [],
      onglet = "recus",
      ouvert = null,
      liste = [];
    const noms = {},
      estMaire = () => S.pr == "maire",
      sel = el("select"),
      su = el("input"),
      co = el("textarea"),
      go = el("button", "Envoyer", "bt"),
      etat = el("p", "", "mut"),
      zone = el("div"),
      tabs = el("p");
    sel.id = "mi-dest";
    su.id = "mi-su";
    su.maxLength = 200;
    su.placeholder = "Sujet";
    co.id = "mi-co";
    co.rows = 5;
    co.maxLength = 5000;
    co.placeholder = "Message";
    go.type = "button";
    const nom = id => noms[id] || (id == S.uid ? "Moi" : "—");

    function options() {
      sel.replaceChildren();
      const add = (v, t) => {
        const o = el("option", t);
        o.value = v;
        sel.append(o);
      };
      if (estMaire()) {
        add("g:tous", "Tous les agents (groupe)");
        add("g:adjoints", "Les adjoints (groupe)");
        [...new Set(ann.filter(x => x.role != "maire" && x.role != "adjoint").map(x => x.role))]
          .sort()
          .forEach(r => add("g:role:" + r, "Rôle : " + (RL[r] || r) + " (groupe)"));
        [...new Set(ann.map(x => (x.service || "").trim()).filter(Boolean))]
          .sort()
          .forEach(s => add("g:service:" + s, "Service : " + s + " (groupe)"));
      }
      ann.forEach(x => add("u:" + x.id, x.nom + " (" + (RL[x.role] || x.role) + (x.service ? ", " + x.service : "") + ")"));
    }

    function dessinerListe() {
      const vus = new Set(),
        L = liste.filter(m => {
          if (onglet == "recus") return m.a == S.uid;
          if (m.de != S.uid) return false;
          if (m.groupe_id) {
            if (vus.has(m.groupe_id)) return false;
            vus.add(m.groupe_id);
          }
          return true;
        });
      zone.replaceChildren();
      if (!L.length) zone.append(el("p", onglet == "recus" ? "Aucun message reçu." : "Aucun message envoyé.", "mut"));
      L.forEach(m => {
        const non = onglet == "recus" && !m.lu,
          b = el("button", "", "rw"),
          rl = el("div", "", "rl"),
          t = el("b", (non ? "● " : "") + m.sujet),
          meta = el(
            "div",
            (onglet == "recus" ? "De : " + nom(m.de) : "À : " + (m.groupe_libelle || nom(m.a))) + " · " + fdt(m.created_at),
            "mut"
          );
        b.type = "button";
        rl.append(t, meta);
        if (ouvert == m.id) {
          const c = el("div", m.corps);
          c.style.whiteSpace = "pre-wrap";
          rl.append(c);
          if (onglet == "recus" && ann.some(x => x.id == m.de)) {
            const r = el("button", "Répondre", "bo");
            r.type = "button";
            r.onclick = ev => {
              ev.stopPropagation();
              sel.value = "u:" + m.de;
              su.value = /^Re:/i.test(m.sujet) ? m.sujet : "Re: " + m.sujet;
              co.focus();
            };
            rl.append(r);
          }
        }
        b.append(rl);
        b.onclick = () => {
          ouvert = ouvert == m.id ? null : m.id;
          if (onglet == "recus" && !m.lu) {
            m.lu = true;
            sb.from("messages")
              .update({ lu: true })
              .eq("id", m.id)
              .then(
                () => {},
                () => {}
              );
          }
          dessinerListe();
        };
        zone.append(b);
      });
    }

    function charger() {
      sb.from("messages")
        .select("id,de,a,sujet,corps,lu,created_at,groupe_id,groupe_libelle")
        .order("created_at", { ascending: false })
        .limit(200)
        .then(
          r => {
            if (r.error) return zone.replaceChildren(el("p", "Chargement impossible : " + r.error.message, "mut"));
            liste = r.data || [];
            dessinerListe();
          },
          () => zone.replaceChildren(el("p", "Réseau indisponible.", "mut"))
        );
    }

    function boutonsOnglets() {
      tabs.replaceChildren();
      [
        ["recus", "Reçus"],
        ["envoyes", "Envoyés"]
      ].forEach(([k, t]) => {
        const b = el("button", t, onglet == k ? "bt" : "bo");
        b.type = "button";
        b.onclick = () => {
          onglet = k;
          ouvert = null;
          boutonsOnglets();
          dessinerListe();
        };
        tabs.append(b, document.createTextNode(" "));
      });
    }

    go.onclick = () => {
      const v = sel.value || "",
        args = { p_dest: null, p_groupe: null, p_sujet: su.value, p_corps: co.value };
      if (v.startsWith("g:")) args.p_groupe = v.slice(2);
      else if (v.startsWith("u:")) args.p_dest = v.slice(2);
      else return (etat.textContent = "Choisissez un destinataire.");
      go.disabled = true;
      etat.textContent = "Envoi…";
      sb.rpc("messagerie_envoyer", args).then(
        r => {
          go.disabled = false;
          if (r.error) return (etat.textContent = r.error.message);
          etat.textContent = r.data > 1 ? "Message envoyé à " + r.data + " personnes." : "Message envoyé.";
          su.value = "";
          co.value = "";
          charger();
        },
        () => {
          go.disabled = false;
          etat.textContent = "Réseau indisponible.";
        }
      );
    };

    root.replaceChildren(
      el(
        "p",
        estMaire()
          ? "Écrivez à un agent ou à un groupe. Chacun reçoit son propre message et ne voit pas celui des autres."
          : "Écrivez au maire. Vos messages ne sont visibles que par vous et lui.",
        "mut"
      ),
      el("label", "Destinataire"),
      sel,
      el("label", "Sujet"),
      su,
      el("label", "Message"),
      co,
      el("p"),
      go,
      etat,
      tabs,
      zone
    );
    boutonsOnglets();
    sb.rpc("messagerie_annuaire").then(
      r => {
        if (r.error) return (etat.textContent = "Annuaire indisponible : " + r.error.message);
        ann = r.data || [];
        ann.forEach(x => (noms[x.id] = x.nom));
        options();
        charger();
      },
      () => (etat.textContent = "Réseau indisponible.")
    );
  }

  const render0Av = render0;
  render0 = function () {
    render0Av();
    const r = document.getElementById("mi-root");
    if (r && !r.dataset.m && typeof sb != "undefined") {
      r.dataset.m = "1";
      monter(r);
    }
  };
})();
