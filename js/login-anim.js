/* Animation d'accueil de l'écran de connexion (SaaS + Mairie) : un hélicoptère survole la page et déroule la carte de connexion.
   Purement décoratif et additif : aucune logique d'authentification, de MFA ou de captcha n'est touchée.
   - joue une seule fois par session d'onglet, jamais si « réduire les animations » est activé ;
   - un clic ou une touche pendant l'animation l'achève aussitôt ;
   - l'écran étant re-rendu en entier (innerHTML), l'animation reprend à l'instant écoulé au lieu de repartir de zéro. */
(function () {
  "use strict";
  var DUREE = 3400;
  var CLE = "lg-anim-vu";
  var NS = "http://www.w3.org/2000/svg";

  function reduit(win) {
    try {
      return !win.matchMedia || win.matchMedia("(prefers-reduced-motion: reduce)").matches;
    } catch (e) {
      return true;
    }
  }
  function dejaVu(win) {
    try {
      return win.sessionStorage.getItem(CLE) === "1";
    } catch (e) {
      return false;
    }
  }
  function marquerVu(win) {
    try {
      win.sessionStorage.setItem(CLE, "1");
    } catch (e) {}
  }
  function topHelico(topCarte, hauteurHelico) {
    return Math.max(6, Math.round(topCarte - hauteurHelico - 4));
  }
  function el(doc, nom, attrs) {
    var n = doc.createElementNS(NS, nom);
    for (var k in attrs) n.setAttribute(k, attrs[k]);
    return n;
  }
  function creerHelico(doc) {
    var svg = el(doc, "svg", {
      viewBox: "0 0 132 84",
      width: "132",
      height: "84",
      "aria-hidden": "true",
      focusable: "false",
      class: "lga-heli"
    });
    svg.appendChild(el(doc, "line", { x1: "52", y1: "52", x2: "52", y2: "80", class: "lga-cab" }));
    svg.appendChild(el(doc, "line", { x1: "84", y1: "52", x2: "84", y2: "80", class: "lga-cab" }));
    svg.appendChild(el(doc, "line", { x1: "6", y1: "14", x2: "98", y2: "14", class: "lga-rotor" }));
    svg.appendChild(el(doc, "line", { x1: "52", y1: "14", x2: "52", y2: "24", class: "lga-mast" }));
    svg.appendChild(el(doc, "rect", { x: "50", y: "22", width: "70", height: "6", rx: "3", class: "lga-tail" }));
    svg.appendChild(el(doc, "path", { d: "M112 22 L124 8 L128 8 L122 28 Z", class: "lga-fin" }));
    svg.appendChild(el(doc, "ellipse", { cx: "40", cy: "38", rx: "34", ry: "16", class: "lga-body" }));
    svg.appendChild(el(doc, "ellipse", { cx: "26", cy: "36", rx: "13", ry: "9", class: "lga-glass" }));
    svg.appendChild(el(doc, "line", { x1: "14", y1: "58", x2: "70", y2: "58", class: "lga-skid" }));
    svg.appendChild(el(doc, "line", { x1: "30", y1: "52", x2: "28", y2: "58", class: "lga-skid" }));
    svg.appendChild(el(doc, "line", { x1: "56", y1: "52", x2: "58", y2: "58", class: "lga-skid" }));
    return svg;
  }

  function init(opts) {
    opts = opts || {};
    var win = opts.win || window;
    var doc = win.document;
    var duree = opts.duree || DUREE;
    var racine = doc.getElementById("app");
    if (!racine || !win.MutationObserver) return null;
    if (reduit(win) || dejaVu(win)) return null;

    var debut = 0;
    var minuteur = null;
    var obs = null;

    function nettoyer() {
      var h = doc.querySelectorAll(".lga-heli");
      for (var i = 0; i < h.length; i++) h[i].parentNode && h[i].parentNode.removeChild(h[i]);
      var l = doc.querySelectorAll(".lg.lg-anim");
      for (var j = 0; j < l.length; j++) {
        l[j].classList.remove("lg-anim");
        l[j].style.removeProperty("--lga-t");
      }
    }
    function finir() {
      if (minuteur) win.clearTimeout(minuteur);
      minuteur = null;
      if (obs) obs.disconnect();
      obs = null;
      doc.removeEventListener("click", finir, true);
      doc.removeEventListener("keydown", finir, true);
      nettoyer();
    }
    function appliquer(lg) {
      var ecoule = debut ? win.Date.now() - debut : 0;
      if (ecoule >= duree) return finir();
      lg.classList.add("lg-anim");
      lg.style.setProperty("--lga-t", ecoule + "ms");
      var carte = lg.querySelector(".lc");
      var rl = lg.getBoundingClientRect();
      var rc = carte ? carte.getBoundingClientRect() : rl;
      var h = creerHelico(doc);
      h.style.setProperty("--lga-top", topHelico(rc.top - rl.top, 84) + "px");
      lg.appendChild(h);
    }
    function verifier() {
      var lg = racine.querySelector(".lg");
      if (!lg || lg.classList.contains("lg-anim")) return;
      if (!debut) {
        debut = win.Date.now();
        marquerVu(win);
        minuteur = win.setTimeout(finir, duree);
        doc.addEventListener("click", finir, true);
        doc.addEventListener("keydown", finir, true);
      }
      appliquer(lg);
    }
    obs = new win.MutationObserver(verifier);
    obs.observe(racine, { childList: true });
    verifier();
    return { finir: finir };
  }

  if (typeof module !== "undefined" && module.exports)
    module.exports = { init: init, topHelico: topHelico, creerHelico: creerHelico, DUREE: DUREE, CLE: CLE };
  else init();
})();
