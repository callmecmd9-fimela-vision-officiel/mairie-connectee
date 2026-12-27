/* Page publique /verifier.html?ref=… : lit la référence dans l'URL et interroge Supabase (aucune connexion requise). Quittances de paiement et copies d'actes (EC-…). */
(function () {
  var sb = supabase.createClient("https://aiqegpijisspankpkwfj.supabase.co", "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI", {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
  });
  var box = document.getElementById("r");
  function msg(cls, t) {
    box.textContent = "";
    var d = document.createElement("div");
    d.className = cls;
    d.textContent = t;
    box.appendChild(d);
    return d;
  }
  var ref = (new URLSearchParams(location.search).get("ref") || "").trim().toUpperCase();
  if (!/^[A-Z0-9-]{10,60}$/.test(ref))
    return msg("ko", ref ? "Faux reçu : référence invalide." : "Aucune référence à vérifier : scannez le code QR imprimé sur le document.");
  /* Arrêtés municipaux : références « AR-… » (aucune donnée personnelle) */
  if (/^AR-/.test(ref)) {
    return sb.rpc("verifier_arrete", { p_ref: ref }).then(
      function (r) {
        var x = r && !r.error && r.data && r.data[0];
        if (!x) return msg("ko", r && r.error ? "Vérification impossible pour le moment. Réessayez." : "Faux document");
        var d = new Date(x.date_signature + "T00:00"),
          ds = isNaN(d) ? "—" : d.toLocaleDateString("fr-FR");
        msg("ok", "Arrêté authentique : arrêté n° " + x.numero + "/" + x.annee + ", signé le " + ds);
        var p = document.createElement("p");
        p.className = "mut";
        p.textContent = (x.commune || "") + " · " + (x.objet || "") + " · Réf. " + ref;
        box.appendChild(p);
      },
      function () {
        msg("ko", "Vérification impossible pour le moment. Réessayez.");
      }
    );
  }
  /* Copies d'actes d'état civil (LOT 5) : références « EC-AAAA-… », identité masquée */
  if (/^EC-/.test(ref)) {
    var TY = { naissance: "naissance", mariage: "mariage", deces: "décès" };
    return sb.rpc("verifier_acte", { p_ref: ref }).then(
      function (r) {
        var x = r && !r.error && r.data && r.data[0];
        if (!x) return msg("ko", r && r.error ? "Vérification impossible pour le moment. Réessayez." : "Faux document");
        var d = new Date(x.date_delivrance),
          ds = isNaN(d) ? "—" : d.toLocaleDateString("fr-FR");
        msg(
          "ok",
          "Copie d’acte authentique : acte de " +
            (TY[x.type_acte] || x.type_acte) +
            " n° " +
            x.numero_acte +
            "/" +
            x.annee_acte +
            ", délivrée le " +
            ds
        );
        var p = document.createElement("p");
        p.className = "mut";
        p.textContent = (x.commune || "") + " · Titulaire : " + (x.titulaire || "—") + " · Réf. " + ref;
        box.appendChild(p);
      },
      function () {
        msg("ko", "Vérification impossible pour le moment. Réessayez.");
      }
    );
  }
  sb.rpc("verifier_quittance", { p_ref: ref }).then(
    function (r) {
      var x = r && !r.error && r.data && r.data[0];
      if (!x) return msg("ko", r && r.error ? "Vérification impossible pour le moment. Réessayez." : "Faux reçu");
      var m = (+x.montant || 0).toLocaleString("fr-FR") + " FCFA",
        d = new Date(x.date_paiement),
        ds = isNaN(d) ? "—" : d.toLocaleDateString("fr-FR");
      msg("ok", "Quittance Valide : " + (x.nom || "—") + ", " + m + ", " + ds);
      var p = document.createElement("p");
      p.className = "mut";
      p.textContent =
        (x.commune || "") +
        (x.objet ? " · " + x.objet : "") +
        " · Réf. " +
        ref +
        (x.source == "en_ligne_simule" ? " · paiement en ligne simulé (démonstration)" : "");
      box.appendChild(p);
    },
    function () {
      msg("ko", "Vérification impossible pour le moment. Réessayez.");
    }
  );
})();
