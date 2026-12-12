/* Assistant de chat du portail citoyen (bulle en bas à droite). Additif et isolé : aucune dépendance au reste de l'application,
   toute erreur est absorbée. La bulle n'apparaît que si le serveur confirme que l'assistant est actif pour la commune affichée.
   Aucune question ni réponse n'est conservée : la conversation vit en mémoire et disparaît à la fermeture de la page.
   CSP : aucun style en ligne, tout passe par css/assistant-chat.css ; texte inséré uniquement par nœuds texte, liens https cliquables (rel noopener). */
(function () {
  "use strict";
  var URL_FN = "https://aiqegpijisspankpkwfj.supabase.co/functions/v1/assistant-chat";
  var BADGE = "Démo";
  var SUGGESTIONS = [
    "Combien coûte un certificat de résidence ?",
    "Quelles pièces faut-il fournir ?",
    "Quels sont les horaires ?",
    "Où en est ma demande ?"
  ];
  var etat = { slug: "", actif: {}, histo: [], occupe: false, ui: null, accueil: false };

  function slugCourant() {
    try {
      var c = new URLSearchParams(location.search).get("c") || "";
      return /^[a-z0-9-]{2,60}$/.test(c) ? c : "";
    } catch (e) {
      return "";
    }
  }
  function appeler(corps) {
    return fetch(URL_FN, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(corps),
      signal: typeof AbortSignal !== "undefined" && AbortSignal.timeout ? AbortSignal.timeout(40000) : undefined
    }).then(function (r) {
      return r.json().then(
        function (d) {
          return { status: r.status, data: d || {} };
        },
        function () {
          return { status: r.status, data: {} };
        }
      );
    });
  }
  function el(tag, cls, txt) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (txt) e.textContent = txt;
    return e;
  }
  /* Texte + liens https cliquables : le texte reste inséré par nœuds texte (jamais de HTML) ; seuls les liens https:// deviennent <a>. */
  function remplir(e, txt) {
    e.textContent = "";
    var re = /https:\/\/[^\s<>"')]+/g,
      i = 0,
      m;
    while ((m = re.exec(txt))) {
      var url = m[0].replace(/[.,;:!?]+$/, "");
      if (m.index > i) e.appendChild(document.createTextNode(txt.slice(i, m.index)));
      var a = document.createElement("a");
      a.href = url;
      a.target = "_blank";
      a.rel = "noopener noreferrer";
      a.textContent = url;
      e.appendChild(a);
      i = m.index + url.length;
      re.lastIndex = i;
    }
    if (i < txt.length) e.appendChild(document.createTextNode(txt.slice(i)));
  }
  function bulle(role, txt) {
    var d = el("div", "ac-m " + role);
    if (txt) remplir(d, txt);
    etat.ui.fil.appendChild(d);
    etat.ui.fil.scrollTop = etat.ui.fil.scrollHeight;
    return d;
  }
  function ouvrir(o) {
    var u = etat.ui;
    u.box.hidden = !o;
    u.fab.setAttribute("aria-expanded", String(o));
    if (o) {
      if (!etat.accueil) accueil();
      u.q.focus();
    } else u.fab.focus();
  }
  function accueil() {
    etat.accueil = true;
    bulle(
      "bot",
      "Bonjour et bienvenue. Je peux vous renseigner sur les démarches, les tarifs, les pièces à fournir et les horaires. Que souhaitez-vous savoir ?"
    );
    var ps = el("div", "ac-ps");
    SUGGESTIONS.forEach(function (s) {
      var b = el("button", "ac-pc", s);
      b.type = "button";
      b.addEventListener("click", function () {
        ps.remove();
        poser(s);
      });
      ps.appendChild(b);
    });
    etat.ui.fil.appendChild(ps);
  }
  function poser(txt) {
    txt = String(txt || "").trim();
    if (!txt || etat.occupe) return;
    etat.occupe = true;
    etat.ui.go.disabled = true;
    bulle("me", txt.slice(0, 600));
    etat.histo.push({ role: "user", content: txt.slice(0, 600) });
    var zone = bulle("bot", "…");
    appeler({ commune: etat.slug, messages: etat.histo.slice(-10) })
      .then(function (r) {
        if (r.status === 200 && r.data.reponse) {
          remplir(zone, r.data.reponse);
          etat.histo.push({ role: "assistant", content: r.data.reponse });
        } else {
          zone.remove();
          etat.histo.pop();
          bulle(
            "er",
            r.status === 429
              ? "Trop de questions pour le moment. Réessayez dans quelques minutes."
              : "L'assistant est indisponible. Réessayez plus tard ou appelez la mairie."
          );
        }
      })
      .catch(function () {
        zone.remove();
        etat.histo.pop();
        bulle("er", "Connexion impossible. Vérifiez votre réseau puis réessayez.");
      })
      .then(function () {
        etat.occupe = false;
        etat.ui.go.disabled = false;
        etat.ui.fil.scrollTop = etat.ui.fil.scrollHeight;
      });
  }
  function construire() {
    if (etat.ui) return;
    var NS = "http://www.w3.org/2000/svg";
    var fab = el("button", "ac-fab");
    fab.type = "button";
    fab.setAttribute("aria-label", "Ouvrir l'assistant de la mairie");
    fab.setAttribute("aria-expanded", "false");
    var svg = document.createElementNS(NS, "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("fill", "none");
    svg.setAttribute("stroke", "currentColor");
    svg.setAttribute("stroke-width", "2");
    svg.setAttribute("stroke-linecap", "round");
    svg.setAttribute("stroke-linejoin", "round");
    svg.setAttribute("aria-hidden", "true");
    var path = document.createElementNS(NS, "path");
    path.setAttribute("d", "M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12Z");
    svg.appendChild(path);
    fab.appendChild(svg);
    var box = el("section", "ac-box");
    box.hidden = true;
    box.setAttribute("role", "dialog");
    box.setAttribute("aria-label", "Assistant de la mairie");
    var hd = el("div", "ac-hd");
    var ti = el("div", "ac-ti");
    ti.appendChild(el("b", "", "Assistant de la mairie"));
    ti.appendChild(el("span", "", "Réponses sur les démarches"));
    hd.appendChild(ti);
    if (BADGE) hd.appendChild(el("span", "ac-bd", BADGE));
    var x = el("button", "ac-x", "×");
    x.type = "button";
    x.setAttribute("aria-label", "Fermer");
    hd.appendChild(x);
    var fil = el("div", "ac-fil");
    fil.setAttribute("aria-live", "polite");
    var fm = el("form", "ac-fm");
    var q = el("textarea", "ac-q");
    q.rows = 1;
    q.maxLength = 600;
    q.placeholder = "Posez votre question";
    q.setAttribute("aria-label", "Votre question");
    var go = el("button", "ac-go", "➤");
    go.type = "submit";
    go.setAttribute("aria-label", "Envoyer");
    fm.appendChild(q);
    fm.appendChild(go);
    var mn = el("div", "ac-mn", "Réponses générées par une IA à partir du contenu du portail. Ne saisissez pas de données personnelles.");
    box.appendChild(hd);
    box.appendChild(fil);
    box.appendChild(fm);
    box.appendChild(mn);
    document.body.appendChild(fab);
    document.body.appendChild(box);
    etat.ui = { fab: fab, box: box, fil: fil, q: q, go: go };
    fab.addEventListener("click", function () {
      ouvrir(box.hidden);
    });
    x.addEventListener("click", function () {
      ouvrir(false);
    });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape" && !box.hidden) ouvrir(false);
    });
    fm.addEventListener("submit", function (e) {
      e.preventDefault();
      var t = q.value;
      q.value = "";
      poser(t);
    });
    q.addEventListener("keydown", function (e) {
      if (e.key === "Enter" && !e.shiftKey) {
        e.preventDefault();
        fm.requestSubmit ? fm.requestSubmit() : go.click();
      }
    });
  }
  /* Le portail change de commune sans recharger la page : on revérifie le slug de l'adresse, sans appel réseau tant qu'il ne change pas. */
  function verifier() {
    var s = slugCourant();
    if (s === etat.slug) return;
    etat.slug = s;
    etat.histo = [];
    etat.accueil = false;
    if (etat.ui) {
      etat.ui.fil.textContent = "";
      etat.ui.box.hidden = true;
      etat.ui.fab.hidden = true;
    }
    if (!s) return;
    var montrer = function (ok) {
      if (s !== etat.slug || !ok) return;
      construire();
      etat.ui.fab.hidden = false;
    };
    if (s in etat.actif) return montrer(etat.actif[s]);
    appeler({ commune: s, ping: true })
      .then(function (r) {
        etat.actif[s] = r.status === 200 && r.data.actif === true;
        montrer(etat.actif[s]);
      })
      .catch(function () {});
  }
  try {
    verifier();
    setInterval(verifier, 2000);
  } catch (e) {}
})();
