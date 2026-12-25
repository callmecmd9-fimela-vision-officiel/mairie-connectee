/* Animations d'envoi et de suppression. Observe fetch sans modifier requêtes ni réponses. */
(function () {
  "use strict";
  const f = window.fetch;
  if (!f) return;
  const el = (c, t) => {
    const e = document.createElement("div");
    e.className = c;
    if (t) e.textContent = t;
    return e;
  };
  const fin = (e, ms) => setTimeout(() => e.remove(), ms);
  function pile() {
    let p = document.querySelector(".fx-pile");
    if (!p) {
      p = el("fx-pile");
      p.setAttribute("role", "status");
      document.body.appendChild(p);
    }
    return p;
  }
  function envoi(body) {
    let n = body.name;
    if (!n && body instanceof FormData) for (const v of body.values()) if (v && v.name && v.name !== "blob") n = v.name;
    const e = el("fx-up"),
      t = el("fx-txt", "Envoi de " + (n || "votre fichier") + "…");
    e.append(el("fx-bar"), t);
    pile().appendChild(e);
    return ok => {
      e.classList.add(ok ? "ok" : "ko");
      t.textContent = ok ? "✓ Envoyé" : "✕ Échec de l’envoi";
      fin(e, ok ? 2000 : 4000);
    };
  }
  function corbeille() {
    const e = el("fx-del");
    e.setAttribute("aria-hidden", "true");
    e.append(el("fx-papier"), el("fx-bac"));
    document.body.appendChild(e);
    fin(e, 1400);
  }
  window.fetch = function (i, o) {
    let done,
      sup = false;
    try {
      const u = String((i && i.url) || i),
        m = String((o && o.method) || (i && i.method) || "GET").toUpperCase(),
        b = o && o.body;
      if (/\/storage\/v1\/object\//.test(u) && (m === "POST" || m === "PUT") && (b instanceof Blob || b instanceof FormData))
        done = envoi(b);
      sup = m === "DELETE" && /\/(rest|storage)\/v1\//.test(u);
    } catch (_) {
      /* l'effet ne doit jamais bloquer la requête */
    }
    const p = f.apply(this, arguments);
    if (done || sup)
      p.then(
        r => {
          if (done) done(r.ok);
          else if (r.ok) corbeille();
        },
        () => {
          if (done) done(false);
        }
      );
    return p;
  };
})();
