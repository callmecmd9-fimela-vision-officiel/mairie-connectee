// Rapports de bug : erreurs automatiques (3 applications) + bouton « Signaler un problème » (agents de mairie uniquement).
// Envoie vers l'Edge Function signaler-bug. Aucun cookie, aucun jeton, aucun identifiant : l'URL est réduite au chemin (sans ?query ni #hash).
// CSP stricte : aucun style en ligne (propriétés CSSOM uniquement), aucune injection de HTML.
(function () {
  "use strict";
  var cs = document.currentScript;
  var APP = cs && cs.getAttribute("data-app");
  if (["citoyen", "mairie", "saas"].indexOf(APP) < 0) return;
  var URL_FN = "https://aiqegpijisspankpkwfj.supabase.co/functions/v1/signaler-bug";
  var MAX_AUTO = 5;
  var vus = {};
  var recents = [];
  var envoyes = 0;

  function contexte() {
    var c = { vp: window.innerWidth + "x" + window.innerHeight, lang: navigator.language || "", online: navigator.onLine !== false };
    try {
      var slug = new URLSearchParams(location.search).get("c");
      if (slug && /^[a-z0-9-]{1,40}$/.test(slug)) c.commune = slug;
    } catch (_) {}
    if (recents.length) c.recents = recents.slice(-3);
    return c;
  }
  function envoyer(source, message, stack, contact) {
    var corps = JSON.stringify({
      source: source,
      app: APP,
      page: location.pathname,
      message: String(message || "").slice(0, 1000),
      stack: String(stack || "").slice(0, 3000),
      contexte: contexte(),
      contact: contact || "",
      ua: (navigator.userAgent || "").slice(0, 300)
    });
    if (corps.length > 8000)
      corps = JSON.stringify({
        source: source,
        app: APP,
        page: location.pathname,
        message: String(message || "").slice(0, 500),
        contexte: {},
        ua: ""
      });
    return fetch(URL_FN, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: corps,
      keepalive: corps.length < 60000,
      credentials: "omit"
    });
  }
  function auto(message, stack, fichier) {
    try {
      message = String(message || "");
      if (!message || /^Script error\.?$/i.test(message) || /ResizeObserver loop/i.test(message)) return;
      if (fichier && fichier.indexOf(location.origin) !== 0) return; // extension du navigateur ou script tiers
      var cle = message.slice(0, 120);
      recents.push(cle.slice(0, 200));
      if (vus[cle] || envoyes >= MAX_AUTO) return;
      vus[cle] = 1;
      envoyes++;
      envoyer("auto", message, stack).catch(function () {});
    } catch (_) {}
  }
  window.addEventListener("error", function (e) {
    auto(e.message, e.error && e.error.stack, e.filename);
  });
  window.addEventListener("unhandledrejection", function (e) {
    var r = e.reason;
    auto("Promesse rejetée : " + (r && r.message ? r.message : String(r)), r && r.stack, "");
  });

  if (APP !== "mairie") return; // bouton réservé aux agents de mairie : ni citoyens, ni Super Admin (qui traite les signalements)
  function el(tag, props, style) {
    var n = document.createElement(tag);
    if (props)
      Object.keys(props).forEach(function (k) {
        n[k] = props[k];
      });
    if (style) Object.assign(n.style, style);
    return n;
  }
  function ouvrir() {
    if (document.getElementById("rb-fond")) return;
    var fond = el(
      "div",
      { id: "rb-fond" },
      {
        position: "fixed",
        inset: "0",
        background: "rgba(0,0,0,.5)",
        zIndex: "2147483000",
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        padding: "16px"
      }
    );
    var boite = el(
      "div",
      { role: "dialog", ariaModal: "true" },
      {
        background: "#fff",
        color: "#111",
        borderRadius: "12px",
        padding: "16px",
        width: "100%",
        maxWidth: "420px",
        boxShadow: "0 10px 30px rgba(0,0,0,.3)",
        font: "14px system-ui,sans-serif"
      }
    );
    var titre = el("h2", { textContent: "Signaler un problème" }, { margin: "0 0 8px", fontSize: "18px" });
    var aide = el(
      "p",
      {
        textContent:
          "Décrivez ce qui ne marche pas (sans mot de passe ni donnée de citoyen). Le chemin de la page est joint automatiquement."
      },
      { margin: "0 0 8px" }
    );
    var zone = el(
      "textarea",
      { rows: 5, maxLength: 800, placeholder: "Ce que vous faisiez, ce qui s'est passé…" },
      { width: "100%", boxSizing: "border-box", padding: "8px", border: "1px solid #999", borderRadius: "8px", font: "inherit" }
    );
    var contact = el(
      "input",
      { type: "text", maxLength: 100, placeholder: "Votre nom ou numéro pour vous rappeler (facultatif)" },
      {
        width: "100%",
        boxSizing: "border-box",
        padding: "8px",
        border: "1px solid #999",
        borderRadius: "8px",
        margin: "8px 0",
        font: "inherit"
      }
    );
    var etat = el("p", { textContent: "" }, { margin: "0 0 8px", minHeight: "18px" });
    var ligne = el("div", null, { display: "flex", gap: "8px", justifyContent: "flex-end" });
    var annuler = el(
      "button",
      { type: "button", textContent: "Annuler" },
      { padding: "8px 14px", borderRadius: "8px", border: "1px solid #999", background: "#fff", color: "#111", cursor: "pointer" }
    );
    var ok = el(
      "button",
      { type: "button", textContent: "Envoyer" },
      { padding: "8px 14px", borderRadius: "8px", border: "0", background: "#0b6b3a", color: "#fff", cursor: "pointer" }
    );
    function fermer() {
      if (fond.parentNode) fond.parentNode.removeChild(fond);
    }
    annuler.addEventListener("click", fermer);
    fond.addEventListener("click", function (e) {
      if (e.target === fond) fermer();
    });
    ok.addEventListener("click", function () {
      var texte = zone.value.trim();
      if (texte.length < 5) {
        etat.textContent = "Décrivez le problème en quelques mots.";
        return;
      }
      ok.disabled = true;
      etat.textContent = "Envoi…";
      envoyer("agent", texte, "", contact.value.trim())
        .then(function (r) {
          if (r.ok) {
            etat.textContent = "Merci, le signalement est envoyé.";
            setTimeout(fermer, 1500);
          } else {
            etat.textContent = r.status === 429 ? "Trop de signalements, réessayez plus tard." : "Envoi impossible, réessayez.";
            ok.disabled = false;
          }
        })
        .catch(function () {
          etat.textContent = "Pas de connexion : réessayez plus tard.";
          ok.disabled = false;
        });
    });
    ligne.appendChild(annuler);
    ligne.appendChild(ok);
    [titre, aide, zone, contact, etat, ligne].forEach(function (n) {
      boite.appendChild(n);
    });
    fond.appendChild(boite);
    document.body.appendChild(fond);
    zone.focus();
  }
  function bouton() {
    if (document.getElementById("rb-btn")) return;
    var b = el(
      "button",
      { id: "rb-btn", type: "button", textContent: "!", title: "Signaler un problème", ariaLabel: "Signaler un problème" },
      {
        position: "fixed",
        left: "8px",
        bottom: "8px",
        zIndex: "2147482000",
        width: "26px",
        height: "26px",
        padding: "0",
        borderRadius: "13px",
        border: "1px solid #999",
        background: "#fff",
        color: "#555",
        font: "bold 13px system-ui,sans-serif",
        lineHeight: "24px",
        opacity: ".45",
        cursor: "pointer"
      }
    );
    b.addEventListener("click", ouvrir);
    document.body.appendChild(b);
  }
  if (document.body) bouton();
  else document.addEventListener("DOMContentLoaded", bouton);
})();
