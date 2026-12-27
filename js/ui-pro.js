/* Interface « pro » (mairie + SaaS, jamais le portail citoyen) : œil du mot de passe, connexion animée,
   menu latéral en verre repliable (Ctrl/⌘+B, infobulles, bascule clair/sombre) et barres d'onglets animées.
   Couche additive : aucun gabarit ni aucune logique de l'application n'est modifié. Comme l'application redessine
   tout #app à chaque action, chaque ajout est idempotent et reposé après chaque rendu (MutationObserver).
   Styles : css/ui-pro.css. Aucun style en ligne ni HTML dynamique (CSP) : DOM + CSSOM uniquement. */
(function () {
  "use strict";
  var NS = "http://www.w3.org/2000/svg",
    root = document.documentElement,
    KEY = "mc-rail",
    DESK = "(min-width:1024px)";

  /* ---------- utilitaires ---------- */
  function el(tag, cls) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    return e;
  }
  function svg(parts) {
    var s = document.createElementNS(NS, "svg");
    s.setAttribute("viewBox", "0 0 24 24");
    s.setAttribute("aria-hidden", "true");
    s.setAttribute("focusable", "false");
    parts.forEach(function (p) {
      var n = document.createElementNS(NS, p[0]);
      for (var k in p[1]) n.setAttribute(k, p[1][k]);
      s.appendChild(n);
    });
    return s;
  }
  var ICO = {
    eye: [
      ["path", { d: "M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z" }],
      ["circle", { cx: "12", cy: "12", r: "3" }],
      ["path", { d: "M3 3l18 18", class: "pwx-sl" }]
    ],
    user: [
      ["circle", { cx: "12", cy: "8", r: "4" }],
      ["path", { d: "M4 21c0-4.4 3.6-7 8-7s8 2.6 8 7" }]
    ],
    chev: [["path", { d: "M15 18l-6-6 6-6" }]],
    menu: [["path", { d: "M4 7h16M4 12h16M4 17h16" }]],
    moon: [["path", { d: "M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z" }]],
    sun: [
      ["circle", { cx: "12", cy: "12", r: "4" }],
      ["path", { d: "M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4" }]
    ]
  };
  function desk() {
    try {
      return window.matchMedia(DESK).matches;
    } catch (e) {
      return true;
    }
  }
  function txt(b) {
    var l = b.querySelector(".sx-nl") || b.querySelector("span");
    return ((l || b).textContent || "").replace(/\s+/g, " ").trim();
  }

  /* ---------- 1) Afficher / masquer le mot de passe ---------- */
  function place(inp, b) {
    /* champ non situé en dernière position de son conteneur : on ancre le bouton par le haut */
    if (b.classList.contains("pwx-b")) return;
    b.style.top = inp.offsetTop + Math.round((inp.offsetHeight - 40) / 2) + "px";
  }
  function eye(inp) {
    if (inp.dataset.pwx) return;
    var host = inp.parentNode;
    if (!host || host.nodeType !== 1) return;
    inp.dataset.pwx = "1";
    if (host.tagName === "LABEL") return; /* un bouton dans un <label> changerait le comportement du clic */
    host.classList.add("pwx");
    var b = el("button", "pwx-btn" + (inp.nextElementSibling ? "" : " pwx-b"));
    b.type = "button";
    b.setAttribute("aria-pressed", "false");
    b.setAttribute("aria-label", "Afficher le mot de passe");
    b.title = "Afficher le mot de passe";
    b.appendChild(svg(ICO.eye));
    /* garde le focus et la position du curseur dans le champ */
    b.addEventListener("mousedown", function (e) {
      e.preventDefault();
    });
    b.addEventListener("click", function () {
      var show = inp.type === "password",
        s = inp.selectionStart,
        e = inp.selectionEnd,
        focus = document.activeElement === inp;
      inp.type = show ? "text" : "password";
      b.setAttribute("aria-pressed", show ? "true" : "false");
      var l = show ? "Masquer le mot de passe" : "Afficher le mot de passe";
      b.setAttribute("aria-label", l);
      b.title = l;
      if (focus) {
        try {
          inp.focus({ preventScroll: true });
          inp.setSelectionRange(s, e);
        } catch (x) {}
      }
    });
    host.insertBefore(b, inp.nextSibling);
    place(inp, b);
    host.addEventListener("mouseenter", function () {
      place(inp, b);
    });
    inp.addEventListener("focus", function () {
      place(inp, b);
    });
  }
  function eyes() {
    var l = document.querySelectorAll("input[type=password]:not([data-pwx])");
    for (var i = 0; i < l.length; i++) eye(l[i]);
  }
  /* par prudence, un mot de passe affiché est remasqué dès que l'onglet passe en arrière-plan */
  document.addEventListener("visibilitychange", function () {
    if (!document.hidden) return;
    var l = document.querySelectorAll(".pwx-btn[aria-pressed=true]");
    for (var i = 0; i < l.length; i++) l[i].click();
  });

  /* ---------- 2) Connexion animée ---------- */
  var lastMode = null,
    sweepAt = 0;
  function login() {
    var lg = document.querySelector(".lg");
    if (!lg) {
      lastMode = null;
      return;
    }
    if (lg.dataset.mcx) return;
    lg.dataset.mcx = "1";
    var lh = lg.querySelector(".lh"),
      lb = lg.querySelector(".lb"),
      mode = lg.querySelector("#cd") ? "mfa" : lg.querySelector("#pw") ? "login" : "autre";
    if (lh) {
      var tag = el("p", "lgx-tag");
      tag.textContent = document.body.classList.contains("sa")
        ? "Pilotez toutes vos communes depuis un seul espace."
        : "Les services de votre commune, simples et connectés.";
      lh.appendChild(tag);
      ["lgx-o1", "lgx-o2", "lgx-o3", "lgx-w1", "lgx-w2", "lgx-w3"].forEach(function (c) {
        var o = el("span", (c.charAt(4) === "w" ? "lgx-drop " : "lgx-orb ") + c);
        o.setAttribute("aria-hidden", "true");
        lh.appendChild(o);
      });
    }
    if (lb && !lb.querySelector(".lgx-av")) {
      /* pastille « avatar » en verre, au-dessus du titre */
      var av = el("span", "lgx-av");
      av.setAttribute("aria-hidden", "true");
      av.appendChild(svg(ICO.user));
      lb.insertBefore(av, lb.firstChild);
    }
    if (lb && !lb.querySelector(".lgx-ttl")) {
      var t = el("p", "lgx-ttl");
      t.textContent = mode === "mfa" ? "Vérification" : mode === "login" ? "Connexion" : "Accès sécurisé";
      lb.insertBefore(t, lb.querySelector(".lgx-av").nextSibling);
    }
    /* balayage : à la première apparition et à chaque changement d'écran (connexion ↔ vérification) ; un rendu
       intermédiaire (ex. Turnstile prêt) reprend l'animation là où elle en était au lieu de la couper */
    if (mode !== lastMode) {
      sweepAt = Date.now();
      lastMode = mode;
    }
    var dt = Date.now() - sweepAt;
    if (dt < 1000) {
      lg.classList.add("lgx-go");
      lg.style.setProperty("--lgx-d", -dt + "ms");
    }
  }

  /* bouton de connexion : pastille de chargement dès l'envoi. Rien n'est désactivé ni intercepté : si l'écran est
     redessiné (erreur, succès) le bouton est remplacé et l'état disparaît seul ; sinon un délai de sécurité le retire */
  function busy(b) {
    if (!b || b.classList.contains("lgx-busy")) return;
    b.classList.add("lgx-busy");
    b.setAttribute("aria-busy", "true");
    setTimeout(function () {
      b.classList.remove("lgx-busy");
      b.removeAttribute("aria-busy");
    }, 8000);
  }
  document.addEventListener("click", function (e) {
    var b = e.target && e.target.closest ? e.target.closest(".lg .lb button.bt[data-a]") : null;
    if (b) busy(b);
  });
  document.addEventListener("keydown", function (e) {
    if (e.key !== "Enter" || !e.target || !e.target.closest || !e.target.closest(".lg .lb input")) return;
    busy(document.querySelector(".lg .lb button.bt[data-a]"));
  });

  /* ---------- 3) Menu latéral en verre : repli, infobulles, curseur glissant, thème ---------- */
  function rail() {
    return root.classList.contains("mcx-rail");
  }
  function setRail(on) {
    root.classList.toggle("mcx-rail", on);
    try {
      localStorage.setItem(KEY, on ? "1" : "0");
    } catch (e) {}
    syncFold();
    hideTip();
  }
  function syncFold() {
    var l = document.querySelectorAll(".mcx-fold"),
      on = rail();
    for (var i = 0; i < l.length; i++) {
      l[i].setAttribute("aria-expanded", on ? "false" : "true");
      l[i].setAttribute("aria-label", on ? "Déployer le menu" : "Réduire le menu");
      l[i].title = on ? "Déployer le menu (Ctrl+B)" : "Réduire le menu (Ctrl+B)";
    }
  }
  try {
    if (localStorage.getItem(KEY) === "1") root.classList.add("mcx-rail");
  } catch (e) {}

  var tip = null;
  function showTip(b) {
    if (!rail() || !desk()) return;
    var s = txt(b);
    if (!s) return;
    if (!tip) {
      tip = el("div", "mcx-tip");
      tip.setAttribute("role", "tooltip");
      document.body.appendChild(tip);
    }
    var r = b.getBoundingClientRect();
    tip.textContent = s;
    tip.style.left = Math.round(r.right + 14) + "px";
    tip.style.top = Math.round(r.top + r.height / 2) + "px";
    tip.classList.add("on");
  }
  function hideTip() {
    if (tip) tip.classList.remove("on");
  }
  var ITEM = ".sx-side .sx-nv, .sb .nvb, .sx-side .mcx-thb";
  document.addEventListener("mouseover", function (e) {
    var b = e.target.closest ? e.target.closest(ITEM) : null;
    if (b) showTip(b);
  });
  document.addEventListener("mouseout", function (e) {
    if (e.target.closest && e.target.closest(ITEM)) hideTip();
  });
  document.addEventListener("focusin", function (e) {
    var b = e.target.closest ? e.target.closest(ITEM) : null;
    if (b) showTip(b);
  });
  document.addEventListener("focusout", hideTip);
  document.addEventListener("scroll", hideTip, true);

  /* Ctrl/⌘+B : replier / déployer, sauf pendant une saisie (gras des éditeurs de texte, etc.) */
  document.addEventListener("keydown", function (e) {
    if (!(e.ctrlKey || e.metaKey) || e.altKey || e.shiftKey || (e.key || "").toLowerCase() !== "b") return;
    var t = e.target,
      tn = t && t.tagName;
    if (tn === "INPUT" || tn === "TEXTAREA" || tn === "SELECT" || (t && t.isContentEditable)) return;
    if (!desk() || !document.querySelector(".mcx-fold")) return;
    e.preventDefault();
    setRail(!rail());
  });

  function pill(nav) {
    var p = el("span", "mcx-pill"),
      sel = ".sx-nv, .nvb";
    p.setAttribute("aria-hidden", "true");
    nav.insertBefore(p, nav.firstChild);
    nav.classList.add("mcx-hp");
    function to(b) {
      if (!b) {
        p.classList.remove("on");
        return;
      }
      var first = !p.classList.contains("on");
      if (first) p.classList.add("nt");
      p.style.height = b.offsetHeight + "px";
      p.style.transform = "translateY(" + b.offsetTop + "px)";
      if (first) {
        void p.offsetWidth;
        p.classList.remove("nt");
        p.classList.add("on");
      }
    }
    nav.addEventListener("mouseover", function (e) {
      var b = e.target.closest(sel);
      if (b && nav.contains(b)) to(b);
    });
    nav.addEventListener("focusin", function (e) {
      var b = e.target.closest(sel);
      if (b && nav.contains(b)) to(b);
    });
    nav.addEventListener("mouseleave", function () {
      to(null);
    });
    nav.addEventListener("focusout", function (e) {
      if (!nav.contains(e.relatedTarget)) to(null);
    });
  }

  function theme(host, before) {
    var w = el("div", "mcx-th");
    w.setAttribute("role", "group");
    w.setAttribute("aria-label", "Thème de l'interface");
    ["light", "dark"].forEach(function (m) {
      var b = el("button", "mcx-thb");
      b.type = "button";
      b.setAttribute("data-mx", m);
      b.setAttribute("aria-label", m === "dark" ? "Mode sombre" : "Mode clair");
      b.appendChild(svg(m === "dark" ? ICO.moon : ICO.sun));
      b.addEventListener("click", function () {
        if (window.McTheme) window.McTheme.set(m);
        syncTheme();
      });
      w.appendChild(b);
    });
    host.insertBefore(w, before || null);
    document.body.classList.add("mcx-th-on");
    syncTheme();
  }
  function syncTheme() {
    var cur = root.getAttribute("data-theme") === "dark" ? "dark" : "light",
      l = document.querySelectorAll(".mcx-thb");
    for (var i = 0; i < l.length; i++) l[i].setAttribute("aria-pressed", l[i].getAttribute("data-mx") === cur ? "true" : "false");
  }
  new MutationObserver(syncTheme).observe(root, { attributes: true, attributeFilter: ["data-theme"] });

  function side() {
    var s = document.querySelector(".sx-side, .sb");
    if (!s) {
      document.body.classList.remove("mcx-th-on");
      return;
    }
    if (s.dataset.mcx) return;
    s.dataset.mcx = "1";
    var nav = s.querySelector("nav"),
      saas = s.classList.contains("sx-side");
    if (!nav) return;
    var f = el("button", "mcx-fold");
    f.type = "button";
    f.setAttribute("aria-keyshortcuts", "Control+B Meta+B");
    f.appendChild(svg(ICO.chev));
    f.addEventListener("click", function () {
      setRail(!rail());
    });
    s.insertBefore(f, nav);
    syncFold();
    pill(nav);
    if (saas) {
      var acc = s.querySelector(".sx-acc");
      if (acc) theme(acc, acc.firstChild);
    } else {
      theme(s, s.querySelector("hr"));
      var rb = el("button", "nvb mcx-rb");
      rb.type = "button";
      rb.textContent = "Signaler un problème";
      rb.addEventListener("click", function () {
        var f = document.getElementById("rb-btn");
        if (f) f.click();
      });
      s.insertBefore(rb, s.querySelector("hr"));
    }
  }

  /* ---------- 4) Onglets du bas animés (bulle qui glisse) : SaaS mobile + mairie mobile/tablette ---------- */
  var bubX = null,
    cur = null;
  function bubble(bar, animate) {
    var bub = bar.querySelector(".mcx-bub"),
      a = bar.querySelector('[aria-current="page"]');
    if (!bub) return;
    if (!a || !bar.offsetWidth) {
      bub.classList.add("off");
      return;
    }
    bub.classList.remove("off");
    var w = bub.offsetWidth || 54,
      x = Math.round(a.offsetLeft + a.offsetWidth / 2 - w / 2),
      from = animate && bubX !== null ? bubX : x;
    /* part de l'ancienne position (la barre a été recréée par le rendu) sans transition, puis glisse jusqu'à la nouvelle */
    bub.classList.add("nt");
    bub.style.transform = "translateX(" + from + "px)";
    void bub.offsetWidth;
    bub.classList.remove("nt");
    bub.style.transform = "translateX(" + x + "px)";
    bubX = x;
    cur = bar;
  }
  function bar() {
    var b = document.querySelector(".sx-bar");
    if (!b || b.dataset.mcx) return;
    b.dataset.mcx = "1";
    var bub = el("span", "mcx-bub");
    bub.setAttribute("aria-hidden", "true");
    b.insertBefore(bub, b.firstChild);
    b.classList.add("mcx-b");
    bubble(b, true);
  }

  var dockSig = "";
  function dock() {
    var sb = document.querySelector(".sb"),
      d = document.getElementById("mcx-dock");
    if (!sb || document.querySelector(".lg")) {
      if (d) d.hidden = true;
      document.body.classList.remove("mcx-dock-on");
      dockSig = "";
      return;
    }
    var items = [].slice.call(sb.querySelectorAll('nav .nvb[data-a="go"]'));
    if (!items.length) return;
    var act = -1;
    items.forEach(function (b, i) {
      if (b.classList.contains("on")) act = i;
    });
    var pick = items.slice(0, 4);
    if (act > 3) pick[3] = items[act];
    var sig = pick
      .map(function (b) {
        return b.getAttribute("data-v");
      })
      .join("|");
    if (!d) {
      d = el("nav", "mcx-dock");
      d.id = "mcx-dock";
      d.setAttribute("aria-label", "Navigation rapide");
      document.body.appendChild(d);
    }
    d.hidden = false;
    document.body.classList.add("mcx-dock-on");
    if (sig !== dockSig) {
      dockSig = sig;
      d.textContent = "";
      var bub = el("span", "mcx-bub");
      bub.setAttribute("aria-hidden", "true");
      d.appendChild(bub);
      pick.forEach(function (b) {
        var k = el("button", "mcx-dk"),
          ic = b.querySelector("svg"),
          l = el("span");
        k.type = "button";
        k.setAttribute("data-a", "go");
        k.setAttribute("data-v", b.getAttribute("data-v"));
        if (ic) k.appendChild(ic.cloneNode(true));
        l.textContent = txt(b);
        k.appendChild(l);
        d.appendChild(k);
      });
      var m = el("button", "mcx-dk");
      m.type = "button";
      m.setAttribute("data-a", "menu");
      m.setAttribute("aria-label", "Ouvrir le menu complet");
      m.appendChild(svg(ICO.menu));
      var ml = el("span");
      ml.textContent = "Menu";
      m.appendChild(ml);
      d.appendChild(m);
    }
    var cible = sb.querySelector('nav .nvb.on[data-a="go"]'),
      v = cible ? cible.getAttribute("data-v") : null,
      ks = d.querySelectorAll('.mcx-dk[data-a="go"]');
    for (var i = 0; i < ks.length; i++) {
      if (v && ks[i].getAttribute("data-v") === v) ks[i].setAttribute("aria-current", "page");
      else ks[i].removeAttribute("aria-current");
    }
    bubble(d, true);
  }

  /* ---------- pilotage : tout est reposé après chaque rendu ---------- */
  var pend = 0;
  function scan() {
    pend = 0;
    try {
      eyes();
      login();
      side();
      bar();
      dock();
    } catch (e) {}
  }
  function sched() {
    if (!pend) pend = requestAnimationFrame(scan);
  }
  new MutationObserver(sched).observe(document.body, { childList: true, subtree: true });
  window.addEventListener("resize", function () {
    if (cur && document.body.contains(cur)) bubble(cur, false);
    hideTip();
  });
  sched();
})();
