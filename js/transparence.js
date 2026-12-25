/* Publication citoyenne (espace mairie > Finances > Transparence). Réservé au maire ; la base reste l'autorité
   (proposed/20261227_transparence_maire.sql). */
(() => {
  const maire = () => !S.sa && S.pr === "maire";
  let actif = null,
    pour = null,
    erreur = "",
    enCours = false;

  async function appeler(nom, args) {
    if (enCours) return;
    enCours = true;
    try {
      const r = await sb.rpc(nom, args);
      if (r.error) throw r.error;
      actif = r.data === true;
      erreur = "";
    } catch (x) {
      erreur = (x && x.message) || "Erreur réseau. Réessayez.";
    }
    enCours = false;
    render();
  }

  const corps = () => {
    const uid = S.user && S.user.id;
    if (pour !== uid) {
      pour = uid;
      actif = null;
      erreur = "";
    }
    if (erreur) return emp(esc(erreur)) + '<p><button class="bt" data-m="trpre">Réessayer</button></p>';
    if (actif === null) {
      appeler("transparence_etat");
      return emp("Chargement…");
    }
    const L = (D().del || []).filter(x => x.statut === "adoptee").slice(0, 30);
    return pn(
      "Portail citoyen",
      "doc",
      `<p><b>Publication ${actif ? "activée" : "désactivée"}.</b></p>
<p class="mut">Une fois activée, tout visiteur du portail voit les délibérations adoptées, les totaux des budgets approuvés et les comptes administratifs arrêtés.</p>
<p><button class="bt" data-m="trpub" data-v="${actif ? "0" : "1"}">${actif ? "Désactiver la publication" : "Activer la publication"}</button></p>
<h3>Objets à relire (noms de personnes)</h3>` +
        (L.map(x => rw(`N° ${esc(x.numero)} — ${esc(x.objet)}`, "")).join("") || '<p class="mut">Aucune délibération adoptée.</p>')
    );
  };

  RP.transparence = ["maire"];
  SP.finances.subs.push(["transparence", "Transparence"]);
  SUB.transparence = () => page("Transparence", maire() ? corps() : emp("Accès réservé au maire."));

  document.addEventListener("click", e => {
    const b = e.target.closest("[data-m=trpub],[data-m=trpre]");
    if (!b || !maire()) return;
    if (b.dataset.m === "trpre") {
      erreur = "";
      actif = null;
      return render();
    }
    const oui = b.dataset.v === "1";
    if (oui && !confirm("Publier ces actes sur le portail citoyen ? Vérifiez qu’aucun objet ne cite une personne à tort.")) return;
    appeler("transparence_activer", { p_actif: oui });
  });
})();
