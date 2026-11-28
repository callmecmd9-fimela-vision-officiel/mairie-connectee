/* Transmission des délibérations au représentant de l'État (espace mairie > Conseil municipal > onglet « Transmission »).
   Table public.transmissions_legalite (migration 20261212000100_transmissions_legalite.sql) : maire et secrétariat uniquement.
   Une délibération n'est « exécutoire » qu'avec un accusé de réception (AR) enregistré : la base refuse le contraire (contrainte + garde-fou).
   Délai d'alerte : parametres_systeme, clé « transmission_legalite_delai_jours » (entier). AUCUNE valeur par défaut : à faire valider par un juriste.
   Périmètre : délibérations ; le budget et les arrêtés sont hors périmètre. Journal : trigger d'audit de la table (private.audit).
   Aucune donnée personnelle dans les URL ni les journaux. Module encapsulé : aucun identifiant global déclaré.
   Dépend de core.js (LG, load, RP), core-ui.js, adjoints.js (fdd, bg2), secretariat.js (V) : à charger après secretariat.js. */
(() => {
  const ROLES = ["maire", "secretariat"],
    CLE = "transmission_legalite_delai_jours",
    TL = { a_transmettre: "À transmettre", transmis: "Transmis", ar_recu: "AR reçu", executoire: "Exécutoire", refuse: "Refusé" },
    TC = { a_transmettre: "or", transmis: "bl", ar_recu: "ok", executoire: "ok", refuse: "rd" },
    peut = () => !S.sa && ROLES.includes(S.pr);
  let enCours = false; /* anti double clic */

  RP.transmission = ROLES;
  /* Chargement (maire, secrétariat seulement ; la RLS de la base reste l'autorité) */
  const vide = () => Promise.resolve({ data: [], error: null });
  LG.transmissions_legalite = [
    () => (peut() ? LQ("transmissions_legalite").order("created_at", DE) : vide()),
    r => {
      S.db.trl = r || [];
    }
  ];
  LG.transmission_delai = [
    () => (peut() ? sb.from("parametres_systeme").select("valeur").eq("commune_id", String(S.cid)).eq("cle", CLE).maybeSingle() : vide()),
    r => {
      const n = r && r.valeur != null ? Number(r.valeur) : NaN;
      S.db.trd = Number.isInteger(n) && n >= 0 ? n : null;
    }
  ];

  const lignes = () => (D().trl = D().trl || []),
    delai = () => (Number.isInteger(D().trd) ? D().trd : null),
    vivante = x => x.statut != "refuse",
    /* Jours écoulés depuis la date de la délibération */
    ecoule = j => (j ? Math.floor((new Date(T + "T00:00") - new Date(j + "T00:00")) / 86400000) : 0),
    /* Délibérations adoptées sans transmission effective (aucune ligne vivante, ou ligne encore « à transmettre ») */
    nonTransmises = () => {
      const tr = lignes();
      return D()
        .del.filter(x => x.statut == "adoptee")
        .filter(x => !tr.some(t => t.acte_type == "deliberation" && t.acte_id == x.id && vivante(t) && t.statut != "a_transmettre"));
    },
    aEnregistrer = () => {
      const tr = lignes();
      return nonTransmises().filter(x => !tr.some(t => t.acte_type == "deliberation" && t.acte_id == x.id && vivante(t)));
    },
    enRetard = x => {
      const n = delai();
      return n !== null && ecoule(x.jour) > n;
    },
    lib = id => {
      const x = D().del.find(d => d.id == id);
      return x ? "n° " + esc(x.numero) + " · " + esc(x.objet) : "Délibération";
    },
    alerte = () => {
      const n = delai(),
        l = nonTransmises().filter(enRetard);
      if (n === null)
        return `<div class="al" role="status">Délai d’alerte non paramétré : à faire valider par un juriste, puis à enregistrer pour la commune (clé ${esc(CLE)}). Aucune alerte de retard n’est émise d’ici là.</div>`;
      return l.length
        ? `<div class="al" role="alert"><b>${l.length} délibération(s) non transmise(s) au-delà de ${n} jour(s)</b> : ${l.map(x => "n° " + esc(x.numero)).join(", ")}.</div>`
        : "";
    },
    badge = s => bg2(TL[s] || s, TC[s] || ""),
    ligneNon = x =>
      rw(
        `<b>n° ${esc(x.numero)}</b> ${esc(x.objet)}<div class="mut" data-sty="font-size:13px">Adoptée le ${fdd(x.jour)}</div>`,
        enRetard(x) ? bg2("En retard : " + ecoule(x.jour) + " j", "rd") : ""
      ),
    actions = t => {
      if (!peut() || t.statut == "executoire" || t.statut == "refuse") return "";
      const i = esc(t.id);
      let h = "";
      if (t.statut == "a_transmettre")
        h += `<div class="fr">${inp("tl_dt_" + t.id, "Date de transmission", "date", T)}<button class="bo" data-m="tltr" data-id="${i}">Enregistrer la transmission</button></div>`;
      if (t.statut == "transmis")
        h += `<div class="fr">${inp("tl_ar_" + t.id, "Référence de l’AR", "text", "")}${inp("tl_ad_" + t.id, "Date de l’AR", "date", T)}<button class="bo" data-m="tlar" data-id="${i}">Enregistrer l’AR</button></div>`;
      if (t.statut == "ar_recu") h += `<button class="bt" data-m="tlex" data-id="${i}">Marquer exécutoire</button> `;
      return h + `<button class="tg" data-m="tlref" data-id="${i}">Marquer refusée</button>`;
    },
    carte = t =>
      `<div class="rw" data-sty="display:block"><div class="rl"><b>${lib(t.acte_id)}</b> ${badge(t.statut)}<div class="mut" data-sty="font-size:13px">Destinataire : ${esc(t.destinataire)} · transmis le ${fdd(t.date_transmission)}${t.ar_reference ? " · AR " + esc(t.ar_reference) + " du " + fdd(t.ar_date) : ""}</div></div>${actions(t)}</div>`,
    histo = t =>
      rw(
        `<b>${lib(t.acte_id)}</b><div class="mut" data-sty="font-size:13px">Créée le ${fdd((t.created_at || "").slice(0, 10))} · destinataire : ${esc(t.destinataire)}${t.date_transmission ? " · transmise le " + fdd(t.date_transmission) : ""}${t.ar_reference ? " · AR " + esc(t.ar_reference) + " du " + fdd(t.ar_date) : ""}</div>`,
        badge(t.statut)
      ),
    formulaire = () => {
      const l = aEnregistrer();
      if (!peut()) return "";
      if (!l.length) return emp("Aucune délibération adoptée en attente de transmission.");
      return frm(
        sel(
          "tl_ac",
          "Délibération adoptée",
          l.map(x => [x.id, "n° " + x.numero + " · " + x.objet])
        ) +
          inp("tl_de", "Destinataire (représentant de l’État)", "text", "") +
          inp("tl_dt", "Date de transmission (laisser vide si pas encore transmise)", "date", "") +
          `<button class="bt" data-m="tlsave">Enregistrer</button>`
      );
    },
    corps = () => {
      const tr = lignes(),
        vif = tr.filter(t => vivante(t) && t.statut != "executoire"),
        att = nonTransmises();
      return (
        alerte() +
        pn("Délibérations à transmettre", "doc", (att.map(ligneNon).join("") || emp("Aucune délibération en attente.")) + formulaire()) +
        pn("Suivi des transmissions", "check", vif.map(carte).join("") || emp("Aucune transmission en cours.")) +
        pn("Historique", "doc", tr.map(histo).join("") || emp("Aucune transmission enregistrée."))
      );
    };

  V.transmission_body = () => (peut() ? corps() : emp("Accès réservé au maire et au secrétariat."));
  SPL.transmission = "Transmission";
  SUB.transmission = () => page("Transmission des actes", V.transmission_body());

  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-m^=tl]"),
      m = t && t.dataset.m;
    if (!m || !["tlsave", "tltr", "tlar", "tlex", "tlref"].includes(m) || !peut() || enCours) return;
    const g = id => (($("#" + id) || {}).value || "").trim(),
      id = t.dataset.id,
      ligne = lignes().find(x => x.id == id);
    enCours = true;
    try {
      let r, msg;
      if (m == "tlsave") {
        const o = {
          commune_id: S.cid,
          acte_type: "deliberation",
          acte_id: g("tl_ac"),
          destinataire: g("tl_de"),
          date_transmission: g("tl_dt") || null
        };
        if (!o.acte_id || !o.destinataire) throw new Error("Délibération et destinataire obligatoires.");
        o.statut = o.date_transmission ? "transmis" : "a_transmettre";
        r = await sb.from("transmissions_legalite").insert(o);
        msg = "Transmission enregistrée.";
      } else if (!ligne) throw new Error("Transmission introuvable.");
      else if (m == "tltr") {
        const d = g("tl_dt_" + id);
        if (!d) throw new Error("Date de transmission obligatoire.");
        r = await sb.from("transmissions_legalite").update({ date_transmission: d, statut: "transmis" }).eq("id", id);
        msg = "Transmission enregistrée.";
      } else if (m == "tlar") {
        const o = { ar_reference: g("tl_ar_" + id), ar_date: g("tl_ad_" + id) };
        if (!o.ar_reference || !o.ar_date) throw new Error("Référence et date de l’AR obligatoires.");
        if (ligne.date_transmission && o.ar_date < ligne.date_transmission) throw new Error("La date de l’AR précède la transmission.");
        r = await sb
          .from("transmissions_legalite")
          .update({ ...o, statut: "ar_recu" })
          .eq("id", id);
        msg = "AR enregistré.";
      } else if (m == "tlex") {
        if (!ligne.ar_reference || !ligne.ar_date) throw new Error("Exécutoire impossible sans AR enregistré.");
        r = await sb.from("transmissions_legalite").update({ statut: "executoire" }).eq("id", id);
        msg = "Délibération marquée exécutoire.";
      } else {
        r = await sb.from("transmissions_legalite").update({ statut: "refuse" }).eq("id", id);
        msg = "Transmission marquée refusée ; elle peut être refaite.";
      }
      if (r.error) throw new Error("Enregistrement refusé : " + r.error.message);
      await load(["transmissions_legalite", "deliberations"]);
      S.err = msg;
    } catch (x) {
      S.err = x && x.message ? x.message : "Erreur réseau. Réessayez.";
    } finally {
      enCours = false;
    }
    render();
    window.scrollTo(0, 0);
  });
})();
