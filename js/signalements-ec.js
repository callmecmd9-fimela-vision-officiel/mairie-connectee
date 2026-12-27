/* Naissances & décès signalés par les relais (chefs de village, délégués de quartier). Alerte seulement : aucun acte n'est créé.
   Tables : migration 20261215090000. Module encapsulé, à charger après maire.js. */
(() => {
  const GESTION = ["maire", "secretariat", "etat_civil"],
    SUIVI = GESTION.concat("agent"),
    ST = {
      signale: "Signalé",
      contacte: "Famille contactée",
      declare: "Déclaré",
      classe: "Classé"
    },
    FN = [
      ["chef_village", "Chef de village"],
      ["delegue_quartier", "Délégué de quartier"]
    ],
    peut = R => !S.sa && R.includes(S.pr),
    tard = x => {
      const d = new Date(x.date_fait + "T00:00");
      d.setMonth(d.getMonth() + 1);
      d.setDate(d.getDate() + 1);
      return new Date() > d && (x.statut == "signale" || x.statut == "contacte");
    };
  let code = "",
    fait = "",
    busy = false;
  /* « Déclaré » et « Classé » closent le signalement : consultation et rappel seulement. */
  const clos = x => x.statut == "declare" || x.statut == "classe",
    rappel = x => {
      let n = String(x.contact_tel || "").replace(/\D/g, "");
      if (n.length == 9) n = "221" + n;
      return n
        ? ` <a class="bo" target="_blank" rel="noopener noreferrer" href="https://wa.me/${n}?text=${encodeURIComponent(`Bonjour, rappel de la mairie de ${S.co || ""} au sujet du signalement de ${x.type == "deces" ? "décès" : "naissance"} du ${new Date(x.date_fait + "T00:00").toLocaleDateString("fr-FR")}.`)}">Envoyer un rappel</a>`
        : "";
    };
  E0.signalements_ec = [];
  E0.relais_ec = [];
  LG.signalements_ec = [() => LQ("signalements_ec").order("created_at", { ascending: false }), r => (S.db.signalements_ec = r || [])];
  LG.relais_ec = [
    () => sb.from("relais_etat_civil").select("id,nom,fonction,localite,telephone,actif").eq("commune_id", S.cid).order("localite"),
    r => (S.db.relais_ec = r || [])
  ];
  const ecran = () =>
    pn(
      "Naissances et décès signalés",
      "file",
      (fait ? `<div class="al ok" role="status">${esc(fait)}</div>` : "") +
        D()
          .signalements_ec.map(x => {
            const r = D().relais_ec.find(y => y.id == x.relais_id) || {};
            return rw(
              `<b>${x.type == "deces" ? "Décès" : "Naissance"} · ${esc(x.personne || "nom non précisé")}</b><div class="mut">${esc(new Date(x.date_fait + "T00:00").toLocaleDateString("fr-FR"))} · ${esc(x.lieu)} · contact : ${esc(x.contact_nom)} ${esc(x.contact_tel || "")}<br>Signalé par ${esc(r.nom || "—")}${tard(x) ? " · <b>⚠ délai d’un mois dépassé</b>" : ""}</div>`,
              clos(x)
                ? `<b>✓ ${esc(ST[x.statut])}</b>${x.statut_maj_le ? ` <span class="mut">le ${esc(new Date(x.statut_maj_le).toLocaleDateString("fr-FR"))}</span>` : ""}${peut(SUIVI) ? rappel(x) : ""}`
                : peut(SUIVI)
                  ? `<select id="se_${esc(x.id)}" aria-label="Statut">${Object.entries(ST)
                      .map(([k, l]) => `<option value="${k}"${k == x.statut ? " selected" : ""}>${l}</option>`)
                      .join("")}</select> <button class="bo" data-m="sestat" data-id="${esc(x.id)}">Valider</button>`
                  : esc(ST[x.statut])
            );
          })
          .join("") || emp("Aucun signalement.")
    ) +
    pn(
      "Relais communautaires",
      "users",
      (code ? `<div class="al ok" role="alert">${esc(code)}</div>` : "") +
        (peut(GESTION)
          ? frm(
              inp("se_nom", "Nom") + sel("se_fn", "Fonction", FN) + inp("se_loc", "Village ou quartier") + inp("se_tel", "Téléphone", "tel")
            ) +
            `<p><button class="bt" data-m="seadd">Ajouter le relais</button></p><p class="mut">Page mobile à lui communiquer : ${esc(location.origin)}/signaler</p><p><button class="bo" data-partage-relais="1">Partager le lien</button></p>`
          : "") +
        D()
          .relais_ec.map(r =>
            rw(
              `<b>${esc(r.nom)}</b><div class="mut">${esc(r.localite)} · ${esc(r.telephone)}${r.actif ? "" : " · désactivé"}</div>`,
              peut(GESTION)
                ? `<button class="bo" data-m="secode" data-id="${esc(r.id)}">Nouveau code</button> ${r.actif ? `<button class="bo" data-m="seoff" data-id="${esc(r.id)}">Désactiver</button>` : ""}`
                : ""
            )
          )
          .join("")
    );
  RP.sigec = ["maire", "adjoint", "secretariat", "etat_civil", "agent"];
  SPL.sigec = "Naissances et décès signalés";
  SUB.sigec = ecran;
  if (!SP.administration.subs.some(s => s[0] == "sigec")) SP.administration.subs.push(["sigec", "Naissances et décès signalés"]);
  if (typeof SNAV != "undefined" && !SNAV.some(n => n[0] == "s_sigec")) {
    SNAV.push(["s_sigec", "Naissances et décès", "file"]);
    V.s_sigec = () => page("Naissances et décès signalés", ecran());
  }
  document.addEventListener("click", async e => {
    if (e.target.closest("[data-partage-relais]")) {
      const url = location.origin + "/signaler";
      try {
        if (navigator.share) await navigator.share({ title: "Signaler une naissance ou un décès", url });
        else {
          await navigator.clipboard.writeText(url);
          fait = "Lien copié.";
          render();
        }
      } catch (x) {}
      return;
    }
    const t = e.target.closest("[data-m^=se]"),
      m = t && t.dataset.m;
    if (!m || !/^se(stat|add|code|off)$/.test(m) || busy || !peut(m == "sestat" ? SUIVI : GESTION)) return;
    busy = true;
    S.err = "";
    code = "";
    fait = "";
    const g = id => (($("#" + id) || {}).value || "").trim();
    try {
      let r;
      if (m == "sestat") {
        r = await sb
          .from("signalements_ec")
          .update({ statut: g("se_" + t.dataset.id) })
          .eq("id", t.dataset.id)
          .eq("commune_id", S.cid);
      } else {
        const add = m == "seadd";
        r = await sb.rpc("sigec_relais", {
          p_id: add ? null : t.dataset.id,
          p_nom: add ? g("se_nom") : null,
          p_fonction: add ? g("se_fn") : null,
          p_localite: add ? g("se_loc") : null,
          p_tel: add ? g("se_tel") : null,
          p_actif: m != "seoff"
        });
        if (r.data) code = "Code à remettre au relais (affiché une seule fois) : " + r.data;
      }
      if (r.error)
        throw new Error(
          r.error.code == "23505" ? "Ce téléphone est déjà enregistré." : "Opération refusée : vérifiez les champs et vos droits."
        );
      await load(["signalements_ec", "relais_ec"]);
      if (m == "sestat") fait = "Statut enregistré.";
    } catch (x) {
      S.err = x.message;
    }
    busy = false;
    render();
  });
})();
