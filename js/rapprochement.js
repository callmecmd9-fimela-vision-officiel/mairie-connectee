/* Rapprochement de caisse (espace mairie > Finances) — séparation ordonnateur / comptable.
   Migration 20261128124100_comptable_rapprochement_caisse.sql. Le comptable saisit le montant versé et valide ; le maire et les finances lisent.
   Le total attendu et l'écart sont calculés par le serveur (trigger + colonne générée) : l'interface ne les envoie jamais.
   Affichage seulement : RLS, droits colonne, triggers et RPC valider_rapprochement_caisse restent l'autorité. */
E0.rapprochements_caisse = [];
LG.rapprochements_caisse = [
  () => LQ("rapprochements_caisse").order("date", { ascending: false }),
  r => {
    S.db.rapprochements_caisse = r || [];
  }
];
const RCF = n => (+n || 0).toLocaleString("fr-FR") + " FCFA",
  RCD = x => {
    const d = x ? new Date(x + (String(x).length == 10 ? "T00:00:00" : "")) : null;
    return d && !isNaN(d) ? d.toLocaleDateString("fr-FR") : "—";
  },
  RC_SAISIE = () => S.pr == "comptable" && !S.sa;
let rcOuv = false; /* formulaire de saisie ouvert */
/* Messages clairs pour les refus du serveur (les contrôles réels sont côté base) */
const rcE = e => {
  const c = e && e.code,
    m = (e && e.message) || "";
  if (c === "PGRST202" || c === "42883" || c === "42P01" || c === "PGRST205")
    return "Le rapprochement de caisse n’est pas encore disponible sur le serveur (migration à appliquer).";
  if (c === "28000" || c === "PGRST301") return "Session expirée : reconnectez-vous puis réessayez.";
  if (c === "23505") return "Un rapprochement existe déjà pour cette date.";
  if (c === "23514") return "Un écart non nul ne se valide qu’avec un justificatif : renseignez-le puis revalidez.";
  if (c === "22023" || c === "42501" || c === "55000" || c === "P0002") return m || "Opération refusée.";
  return m || "Erreur réseau.";
};
const rapprochement = () => {
  const L = D().rapprochements_caisse,
    peut = RC_SAISIE(),
    form = rcOuv
      ? pn(
          "Nouveau rapprochement",
          "coins",
          `<p class="mut" data-sty="font-size:13px">Indiquez la date et le montant réellement versé. Le total attendu (paiements encaissés ce jour-là) et l’écart sont calculés par le serveur.</p>` +
            frm(
              inp("rc_dt", "Date de la caisse", "date", new Date().toISOString().slice(0, 10), "", "required") +
                inp("rc_tv", "Total versé (FCFA)", "number", "", "Ex. 20000", 'min="0" step="1" required') +
                inp("rc_ju", "Justificatif (n° de bordereau, référence)", "text", "", "Obligatoire si écart", 'maxlength="500"')
            ) +
            `<p data-sty="margin-top:10px"><button class="bt" data-m="rcsave">Enregistrer</button> <button class="bo" data-m="rccancel">Annuler</button></p>`
        )
      : "";
  return (
    form +
    pn(
      "Rapprochements de caisse",
      "coins",
      L.map(x => {
        const v = !!x.valide_par,
          z = +x.ecart || 0;
        return rw(
          `<b>${esc(RCD(x.date))}</b> · versé ${esc(RCF(x.total_verse))} / attendu ${esc(RCF(x.total_attendu))}<div class="mut" data-sty="font-size:13px">Écart : ${esc((z > 0 ? "+" : "") + RCF(z))}${x.justificatif ? " · Justificatif : " + esc(x.justificatif) : ""}${v ? " · Validé le " + esc(RCD(x.valide_le)) : ""}</div>`,
          `<span data-sty="display:grid;gap:6px;justify-items:end">${st2(v ? "Validé" : "Brouillon", v ? "ok" : "or")}${
            peut && !v
              ? `<button class="bo" data-m="rcedit" data-id="${esc(x.id)}">Modifier</button><button class="bt" data-m="rcval" data-id="${esc(x.id)}">Valider</button><button class="bo" data-m="rcdel" data-id="${esc(x.id)}">Supprimer</button>`
              : ""
          }</span>`
        );
      }).join("") || emp("Aucun rapprochement de caisse enregistré."),
      peut ? `<button class="bt" data-m="rcnew">Nouveau rapprochement</button>` : ""
    ) +
    emp(
      "Le maire (ordonnateur) et les finances consultent ces rapprochements ; seul le comptable les saisit et les valide. Un rapprochement validé ne peut plus être modifié ni supprimé."
    )
  );
};
SP.finances.subs.push(["rapprochement", "Rapprochement de caisse"]);
SPL.rapprochement = "Rapprochement de caisse";
SUB.rapprochement = rapprochement;
/* Le comptable lit les recettes (lecture seule : le bouton « Valider (espèces) » reste réservé aux finances) */
if (!RP.taxes.includes("comptable")) RP.taxes.push("comptable");
document.addEventListener("click", async e => {
  const t = e.target.closest("[data-m]"),
    m = t && t.dataset.m;
  if (!m || !/^rc(new|cancel|save|edit|val|del)$/.test(m)) return;
  if (!RC_SAISIE()) return;
  S.err = "";
  try {
    const g = id => (($("#" + id) || {}).value || "").trim(),
      x = t.dataset.id && D().rapprochements_caisse.find(y => y.id == t.dataset.id);
    if (m == "rcnew") rcOuv = true;
    else if (m == "rccancel") rcOuv = false;
    else if (m == "rcsave") {
      const dt = g("rc_dt"),
        tv = g("rc_tv");
      if (!/^\d{4}-\d{2}-\d{2}$/.test(dt)) throw new Error("La date est obligatoire.");
      if (tv === "" || !(+tv >= 0)) throw new Error("Le total versé est obligatoire (montant positif ou nul).");
      /* ni commune_id, ni total attendu, ni écart : posés par le serveur */
      const r = await sb.from("rapprochements_caisse").insert({ date: dt, total_verse: +tv, justificatif: g("rc_ju") || null });
      if (r.error) throw new Error(rcE(r.error));
      rcOuv = false;
      await load(["rapprochements_caisse"]);
      S.err = "Rapprochement enregistré (brouillon) : le total attendu et l’écart ont été calculés par le serveur.";
    } else if (m == "rcedit") {
      if (!x || x.valide_par) return;
      const v = prompt("Total versé (FCFA) :", String(x.total_verse));
      if (v === null) return;
      if (String(v).trim() === "" || !(+v >= 0)) throw new Error("Montant invalide.");
      const j = prompt("Justificatif (laisser vide pour aucun) :", x.justificatif || "");
      if (j === null) return;
      const r = await sb
        .from("rapprochements_caisse")
        .update({ total_verse: +v, justificatif: String(j).trim() || null })
        .eq("id", x.id);
      if (r.error) throw new Error(rcE(r.error));
      await load(["rapprochements_caisse"]);
      S.err = "Brouillon mis à jour : écart recalculé par le serveur.";
    } else if (m == "rcval") {
      if (!x || x.valide_par) return;
      if (!confirm("Valider ce rapprochement ? Il ne pourra plus être modifié ni supprimé.")) return;
      const r = await sb.rpc("valider_rapprochement_caisse", { p_id: x.id });
      if (r.error) throw new Error(rcE(r.error));
      await load(["rapprochements_caisse"]);
      S.err = "Rapprochement validé : il est désormais immuable.";
    } else if (m == "rcdel") {
      if (!x || x.valide_par) return;
      if (!confirm("Supprimer ce brouillon de rapprochement ?")) return;
      const r = await sb.from("rapprochements_caisse").delete().eq("id", x.id);
      if (r.error) throw new Error(rcE(r.error));
      await load(["rapprochements_caisse"]);
      S.err = "Brouillon supprimé.";
    }
  } catch (x) {
    S.err = x.message || "Erreur réseau.";
  }
  render();
  window.scrollTo(0, 0);
});
