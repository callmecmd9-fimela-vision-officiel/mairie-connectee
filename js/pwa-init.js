window.tsReady = function () {};
/* Service worker : enregistrement + mise à jour contrôlée (jamais de rechargement forcé).
   Un nouveau SW reste « en attente » : on affiche un bandeau « Actualiser ». Au clic, la page demande l'activation (mc-skip-waiting)
   puis recharge UNE seule fois quand le nouveau SW a pris la main (controllerchange). Procédure : docs/SW_MISE_A_JOUR.md */
(function () {
  if (!("serviceWorker" in navigator)) return;
  var sw = navigator.serviceWorker,
    avaitControleur = !!sw.controller,
    demande = false,
    recharge = false,
    dernierControle = 0,
    noop = function () {};
  function bandeau(attente) {
    if (document.getElementById("mc-maj") || !document.body) return;
    var d = document.createElement("div"),
      t = document.createElement("span"),
      b = document.createElement("button"),
      x = document.createElement("button");
    d.id = "mc-maj";
    d.setAttribute("role", "status");
    t.textContent = "Une nouvelle version est disponible.";
    b.type = x.type = "button";
    b.textContent = "Actualiser";
    x.textContent = "Plus tard";
    x.setAttribute("aria-label", "Fermer");
    /* cssText (CSSOM) : autorisé par la CSP, contrairement à l'attribut style="" */
    d.style.cssText =
      "position:fixed;left:12px;right:12px;bottom:calc(12px + env(safe-area-inset-bottom,0px));z-index:99999;background:#14532d;color:#fff;padding:10px 14px;border-radius:10px;font:14px system-ui,sans-serif;display:flex;gap:10px;align-items:center;justify-content:space-between;box-shadow:0 4px 16px rgba(0,0,0,.3)";
    b.style.cssText = "font:inherit;padding:6px 12px;border-radius:8px;border:1px solid #fff;cursor:pointer;background:#fff;color:#14532d";
    x.style.cssText =
      "font:inherit;padding:6px 12px;border-radius:8px;border:1px solid #fff;cursor:pointer;background:transparent;color:#fff";
    b.onclick = function () {
      b.disabled = true;
      if (attente) {
        demande = true;
        attente.postMessage({ type: "mc-skip-waiting" });
      } else location.reload();
    };
    x.onclick = function () {
      d.remove();
    };
    d.appendChild(t);
    d.appendChild(b);
    d.appendChild(x);
    document.body.appendChild(d);
  }
  /* Le nouveau SW a pris la main : premier contrôle (installation initiale) = rien à faire ; sinon recharger une seule fois si l'utilisateur l'a demandé. */
  sw.addEventListener("controllerchange", function () {
    if (!avaitControleur) {
      avaitControleur = true;
      return;
    }
    if (recharge) return;
    if (demande) {
      recharge = true;
      location.reload();
    } else bandeau(null);
  });
  addEventListener("load", function () {
    sw.register("/sw.js", { updateViaCache: "none" })
      .then(function (reg) {
        if (reg.waiting && sw.controller) bandeau(reg.waiting);
        reg.addEventListener("updatefound", function () {
          var n = reg.installing;
          if (n)
            n.addEventListener("statechange", function () {
              if (n.state === "installed" && sw.controller) bandeau(n);
            });
        });
        /* Recherche de mise à jour au retour sur l'onglet, au plus toutes les 30 minutes. */
        document.addEventListener("visibilitychange", function () {
          if (document.visibilityState === "visible" && Date.now() - dernierControle > 18e5) {
            dernierControle = Date.now();
            reg.update().catch(noop);
          }
        });
      })
      .catch(noop);
  });
})();
document.addEventListener("DOMContentLoaded", function () {
  var s = document.createElement("script");
  s.src = "/js/enhance.js?v=b5ab42a7cb";
  document.body.appendChild(s);
  var a = document.createElement("script");
  a.src = "/js/a11y.js?v=8bf171ba23";
  document.body.appendChild(a);
});
