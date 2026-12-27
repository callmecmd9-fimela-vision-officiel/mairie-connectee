/* Page des relais : partage du lien et installation comme application. Le lien partagé ne contient ni téléphone ni code. */
(() => {
  const $ = id => document.getElementById(id),
    lien = location.origin + "/signaler",
    dire = t => ($("app-msg").textContent = t),
    installee = matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;
  let invite = null;
  $("partager").addEventListener("click", async () => {
    try {
      if (navigator.share) await navigator.share({ title: "Signaler une naissance ou un décès", url: lien });
      else {
        await navigator.clipboard.writeText(lien);
        dire("Lien copié.");
      }
    } catch (e) {
      if (e.name != "AbortError") dire("Copiez ce lien : " + lien);
    }
  });
  $("installer").hidden = installee;
  addEventListener("beforeinstallprompt", e => {
    e.preventDefault();
    invite = e;
  });
  $("installer").addEventListener("click", async () => {
    if (!invite)
      return dire("Ouvrez le menu du navigateur puis « Installer l’application » ou « Sur l’écran d’accueil » (iPhone : bouton Partager).");
    invite.prompt();
    await invite.userChoice;
    invite = null;
  });
  addEventListener("appinstalled", () => ($("installer").hidden = true));
})();
