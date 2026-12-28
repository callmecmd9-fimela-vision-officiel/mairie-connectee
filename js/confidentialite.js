/* Page publique /confidentialite.html : affiche les durées de conservation réellement en vigueur (table durees_conservation).
   Si la lecture échoue ou qu'une durée n'existe pas en base, rien n'est annoncé : le texte général reste seul. */
(function () {
  var URL_SB = "https://aiqegpijisspankpkwfj.supabase.co",
    KEY = "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI",
    LIBELLES = [
      [
        "pieces_jointes",
        "Pièces jointes (carte d’identité, justificatifs) : supprimées",
        "après la fin du dossier (document retiré, dossier clôturé ou rejeté)"
      ],
      [
        "demande_cloturee",
        "Nom et contact d’un dossier terminé : effacés",
        "après la fin du dossier ; le numéro et le statut sont conservés"
      ],
      ["notification_citoyen", "Notifications : supprimées", "après leur envoi"],
      ["consentement", "Preuve de votre consentement : supprimée", "après son enregistrement"]
    ],
    zone = document.getElementById("durees");
  if (!zone) return;
  fetch(URL_SB + "/rest/v1/durees_conservation?select=type_donnee,mois", {
    headers: { apikey: KEY, Authorization: "Bearer " + KEY },
    cache: "no-store"
  })
    .then(function (r) {
      return r.ok ? r.json() : null;
    })
    .then(function (lignes) {
      if (!Array.isArray(lignes)) return;
      LIBELLES.forEach(function (l) {
        var d = lignes.filter(function (x) {
          return x.type_donnee === l[0];
        })[0];
        if (!d || !(d.mois > 0)) return;
        var li = document.createElement("li");
        li.textContent = l[1] + " " + d.mois + " mois " + l[2] + ".";
        zone.appendChild(li);
      });
      zone.hidden = !zone.children.length;
    })
    .catch(function () {});
})();
