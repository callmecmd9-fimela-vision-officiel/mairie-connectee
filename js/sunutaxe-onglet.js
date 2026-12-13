/* Entrée « SunuTaxe » de l'espace mairie : visible seulement si le module est activé pour la commune (RPC module_actif) ET si le rôle y a droit.
   Maire, finances, comptable, agent : espace Finances. Adjoint (ANAV) et administrateur municipal (AMNAV) : leur propre navigation.
   Ce fichier ne fait que l'affichage : les droits réels sont contrôlés côté base (RLS + RPC st_*). La console est /sunutaxe.html. */
(function () {
  if (typeof SP == "undefined" || typeof RP == "undefined" || typeof SUB == "undefined" || typeof SPL == "undefined") return;
  const TITRE = "SunuTaxe",
    ROLES = ["maire", "finances", "comptable", "agent"],
    corps = () =>
      S.sa
        ? `<p class="mut">Réservé aux mairies : connectez-vous avec un compte de mairie.</p>`
        : `<div class="mut">Collecte terrain des taxes sur les commerces : commerces, échéances, encaissements, reçus à QR vérifiable, annulations et versements.</div><p><a class="bt" href="/sunutaxe.html" target="_blank" rel="noopener noreferrer">Ouvrir SunuTaxe</a></p>`,
    page2 = () => (typeof page == "function" ? page(TITRE, corps()) : corps());

  SPL.sunutaxe = TITRE;
  SUB.sunutaxe = corps;

  function appliquer(on) {
    RP.sunutaxe = on ? ROLES : [];
    const sf = SP.finances.subs,
      i = sf.findIndex(s => s[0] == "sunutaxe");
    if (on && i < 0) sf.push(["sunutaxe", TITRE]);
    if (!on && i >= 0) sf.splice(i, 1);
    [
      [typeof AMNAV != "undefined" ? AMNAV : null, "am_sunutaxe"],
      [typeof ANAV != "undefined" ? ANAV : null, "a_sunutaxe"]
    ].forEach(([nav, k]) => {
      if (!nav) return;
      const j = nav.findIndex(n => n[0] == k);
      if (on && j < 0) nav.push([k, TITRE, "coins"]);
      if (!on && j >= 0) nav.splice(j, 1);
      if (typeof V != "undefined") V[k] = page2;
    });
  }

  let cid = null;
  const render0Av = render0;
  render0 = function () {
    if (S.pr && S.cid && !S.sa && S.cid !== cid && typeof sb != "undefined") {
      cid = S.cid;
      const c = cid;
      sb.rpc("module_actif", { p_code: "sunutaxe" }).then(
        r => {
          if (c !== cid) return;
          appliquer(!r.error && r.data === true);
          render0Av();
        },
        () => {}
      );
    }
    render0Av();
  };
})();
