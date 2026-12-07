/* Onglet « Assistant WhatsApp » de l'espace mairie : branche js/assistant.js (AssistantAdmin.mount) dans la navigation existante.
   Accès : maire, administrateur municipal (administration), secrétariat et état civil (réponses aux demandes « Parler à un agent »).
   Les droits réels sont contrôlés côté base et dans la fonction assistant-admin ; ce fichier ne fait que l'affichage. */
(function () {
  if (typeof SP == "undefined" || typeof RP == "undefined" || typeof SUB == "undefined") return;
  const TITRE = "Assistant WhatsApp";
  const corps = () =>
    S.sa ? `<p class="mut">Réservé aux mairies : connectez-vous avec un compte de mairie.</p>` : `<div id="asst-root" class="asst"></div>`;

  RP.assistant = ["maire", "secretariat", "etat_civil"];
  SPL.assistant = TITRE;
  SUB.assistant = corps;
  if (!SP.administration.subs.some(s => s[0] == "assistant")) SP.administration.subs.push(["assistant", TITRE]);

  /* Le secrétariat a sa propre navigation (SNAV) */
  if (typeof SNAV != "undefined" && !SNAV.some(n => n[0] == "s_assist")) {
    SNAV.push(["s_assist", TITRE, "mail"]);
    if (typeof V != "undefined" && typeof page == "function") V.s_assist = () => page(TITRE, corps());
  }

  /* L'administrateur municipal (admin_mairie) a sa propre navigation (AMNAV) : droits d'administration de l'assistant côté base */
  if (typeof AMNAV != "undefined" && !AMNAV.some(n => n[0] == "am_assist")) {
    AMNAV.push(["am_assist", TITRE, "mail"]);
    if (typeof V != "undefined" && typeof page == "function") V.am_assist = () => page(TITRE, corps());
  }

  /* Après chaque affichage : si le conteneur est présent et neuf, on y monte l'interface */
  const render0Av = render0;
  render0 = function () {
    render0Av();
    const r = document.getElementById("asst-root");
    if (r && !r.dataset.m && window.AssistantAdmin && typeof sb != "undefined") {
      r.dataset.m = "1";
      window.AssistantAdmin.mount(r, sb);
    }
  };
})();
