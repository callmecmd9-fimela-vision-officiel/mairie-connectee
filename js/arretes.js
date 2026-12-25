/* Registre des arrêtés municipaux (espace Mairie > Administration).
   Brouillon sans numéro ; le Maire signe via « À valider et à signer » (rpc arrete_signer : numéro attribué sous verrou, sans trou ni doublon).
   Arrêté signé : PDF imprimable (window.print) avec blason et QR Code local (js/qr-local.js) vérifiable sur /verifier.html?ref=AR-… ; publication (rpc arrete_publier) dans Publications.
   Aucune donnée personnelle dans l'URL du QR : la référence est dérivée de l'identifiant de l'arrêté. */
E0.arr = [];
LG.arretes = [
  () => LQ("arretes").order("annee", { ascending: false }).order("numero", { ascending: false, nullsFirst: true }),
  r => {
    S.db.arr = r || [];
  }
];
const AR = { ed: null, draft: {}, ft: "all" },
  ART = { arrete_reglementaire: "Arrêté réglementaire", arrete_individuel: "Arrêté individuel" },
  ARS = { brouillon: "Brouillon", signe: "Signé", publie: "Publié" },
  arE = x => esc(x == null ? "" : String(x)),
  arD = x => (x ? new Date(x + "T00:00").toLocaleDateString("fr-FR", { day: "2-digit", month: "long", year: "numeric" }) : "—"),
  arNum = a => (a.numero ? "N° " + a.numero + "/" + a.annee : "Brouillon"),
  arRef = a => "AR-" + String(a.id).replace(/-/g, "").toUpperCase(),
  arSigner = () => S.pr == "maire" && !S.sa;
const arFormHtml = () => {
  const d = AR.draft || {};
  return pn(
    AR.ed && AR.ed != "new" ? "Modifier le brouillon" : "Nouvel arrêté",
    "doc",
    frm(
      sel(
        "ar_ty",
        "Type d’acte",
        Object.keys(ART).map(k => [k, ART[k]]),
        d.acte_type || "arrete_reglementaire"
      ) + inp("ar_ob", "Objet", "text", d.objet || "", "Ex. portant règlementation de la circulation")
    ) +
      `<label for="ar_tx">Texte de l’arrêté</label><textarea id="ar_tx" rows="10" maxlength="20000">${arE(d.texte || "")}</textarea>` +
      `<p class="mut">Le numéro est attribué automatiquement à la signature du Maire.</p>` +
      `<p><button class="bt" data-m="arsave">Enregistrer le brouillon</button> <button class="bo" data-m="arcancel">Annuler</button></p>`
  );
};
const arRow = a => {
  const sg = a.statut == "brouillon",
    mine = !S.sa,
    b = [];
  if (mine && sg) {
    b.push(`<button class="tg" data-m="aredit" data-id="${arE(a.id)}">Modifier</button>`);
    if (arSigner()) b.push(`<button class="tg ok" data-m="arsign" data-id="${arE(a.id)}">Signer</button>`);
    b.push(`<button class="tg" data-m="ardel" data-id="${arE(a.id)}">Supprimer</button>`);
  }
  if (!sg) b.push(`<button class="tg" data-m="arprint" data-id="${arE(a.id)}">Imprimer / PDF</button>`);
  if (mine && a.statut == "signe") b.push(`<button class="tg ok" data-m="arpub" data-id="${arE(a.id)}">Publier</button>`);
  return rw(
    `<div><b>${arE(arNum(a))}</b> · ${arE(a.objet)}</div><div class="mut">${arE(ART[a.acte_type] || a.acte_type)}${a.date_signature ? " · signé le " + arE(arD(a.date_signature)) : ""}</div><div>${b.join(" ")}</div>`,
    `<span class="tg ${a.statut == "publie" ? "ok" : a.statut == "signe" ? "bl" : "or"}">${arE(ARS[a.statut] || a.statut)}</span>`
  );
};
const arView = () => {
  const L = D().arr.filter(a => AR.ft == "all" || a.statut == AR.ft),
    n = D().arr.filter(a => a.statut == "brouillon").length;
  return (
    (AR.ed ? arFormHtml() : `<p><button class="bt" data-m="arnew">Nouvel arrêté</button></p>`) +
    pn(
      "Registre des arrêtés",
      "doc",
      `<div class="tabs">${[
        ["all", "Tous"],
        ["brouillon", "Brouillons" + (n ? " (" + n + ")" : "")],
        ["signe", "Signés"],
        ["publie", "Publiés"]
      ]
        .map(x => `<button class="tb2${AR.ft == x[0] ? " on" : ""}" data-m="arft" data-v="${x[0]}">${arE(x[1])}</button>`)
        .join("")}</div>` + (L.map(arRow).join("") || emp("Aucun arrêté."))
    ) +
    emp("Un arrêté signé n’est plus modifiable ni supprimable. La signature se fait aussi depuis Espace du Maire > À valider et à signer.")
  );
};
const arDoc = a => {
  const bl = typeof url == "function" && S.ind && S.ind.blason ? url("blason") : "",
    com = S.co || "",
    ref = arRef(a),
    qr = (() => {
      try {
        return window.qrSvg(location.origin + "/verifier.html?ref=" + encodeURIComponent(ref), {
          size: 130,
          label: "QR Code de vérification de l’arrêté"
        });
      } catch (e) {
        return "";
      }
    })();
  return (
    `<article class="ecd ard" aria-label="Arrêté municipal"><header class="ecd-h">${bl ? `<img class="ecd-bl" src="${arE(bl)}" alt="Blason de la commune de ${arE(com)}">` : `<span class="ecd-bl ecd-sh">${ic("shield", 64)}</span>`}<div><b>MAIRIE DE ${arE(com.toUpperCase())}</b><span>Cabinet du Maire</span></div></header>` +
    `<h1 class="ecd-t">Arrêté n° ${arE(a.numero)}/${arE(a.annee)}</h1><p class="ecd-s">${arE(ART[a.acte_type] || "Arrêté")}</p>` +
    `<p class="ard-o">${arE(a.objet)}</p><div class="ard-x">${arE(a.texte)}</div>` +
    `<footer class="ecd-f"><div class="ecd-g"><p>Fait à ${arE(com)}, le ${arE(arD(a.date_signature))}</p><p class="ecd-o">Le Maire</p><p class="ecd-sg"></p></div>` +
    `<div class="ecd-q">${qr}<p>Vérifier l’arrêté.<br><b>${arE(ref)}</b></p></div></footer>` +
    `<p class="ecd-n">Authenticité vérifiable en ligne sur ${arE(location.origin)}/verifier.html avec la référence ci-dessus.</p></article>`
  );
};
const arPrint = a => {
  const p = $("#prt");
  if (!p) throw new Error("Zone d’impression introuvable.");
  if (!a || a.statut == "brouillon") throw new Error("Seul un arrêté signé peut être imprimé.");
  p.innerHTML = arDoc(a);
  const clear = () => {
    p.innerHTML = "";
    window.removeEventListener("afterprint", clear);
  };
  window.addEventListener("afterprint", clear);
  const wait = Array.from(p.querySelectorAll("img")).map(
    i =>
      new Promise(ok => {
        if (i.complete) return ok();
        i.addEventListener("load", ok);
        i.addEventListener("error", ok);
      })
  );
  Promise.race([Promise.all(wait), new Promise(ok => setTimeout(ok, 3000))]).then(() => {
    setTimeout(() => window.print(), 100);
  });
};
const arSignerId = async id => {
  const a = D().arr.find(x => x.id == id);
  if (!a || a.statut != "brouillon") throw new Error("Arrêté introuvable ou déjà signé.");
  if (!confirm("Signer cet arrêté ? Un numéro lui sera attribué et il ne sera plus modifiable.")) return;
  const r = await sb.rpc("arrete_signer", { p_id: id });
  if (r.error) throw new Error(r.error.message);
  const s = r.data || {};
  await dec(
    "Décision",
    "Signature de l’arrêté n° " + s.numero + "/" + s.annee + " : " + (s.objet || a.objet),
    "ARR-" + s.annee + "-" + s.numero
  );
  await load(["arretes", "decisions"]);
  S.err = "Arrêté signé : n° " + s.numero + "/" + s.annee + ".";
};
if (!SP.administration.subs.some(s => s[0] == "arretes"))
  SP.administration.subs.splice(
    Math.max(
      0,
      SP.administration.subs.findIndex(x => x[0] == "actes")
    ) + 1,
    0,
    ["arretes", "Registre des arrêtés"]
  );
RP.arretes = ["maire", "cabinet", "secretariat"];
SPL.arretes = "Registre des arrêtés";
SUB.arretes = arView;
/* Circuit « À valider et à signer » (Espace du Maire) : le bouton Signer de la tâche passe par la même RPC. */
MAC.arsign = async t => {
  await arSignerId(t.dataset.id);
};
document.addEventListener("click", async e => {
  const t = e.target && e.target.closest && e.target.closest("[data-m^=ar]");
  if (!t || S.sa) return;
  const m = t.dataset.m;
  if (!/^ar(new|edit|cancel|save|del|pub|print|ft)$/.test(m)) return;
  S.err = "";
  try {
    if (m == "arnew") {
      AR.ed = "new";
      AR.draft = {};
    } else if (m == "aredit") {
      const a = D().arr.find(x => x.id == t.dataset.id);
      if (!a || a.statut != "brouillon") return;
      AR.ed = a.id;
      AR.draft = { acte_type: a.acte_type, objet: a.objet, texte: a.texte };
    } else if (m == "arcancel") {
      AR.ed = null;
      AR.draft = {};
    } else if (m == "arft") {
      AR.ft = t.dataset.v || "all";
    } else if (m == "arsave") {
      const g = id => (($("#" + id) || {}).value || "").trim(),
        o = { acte_type: g("ar_ty") || "arrete_reglementaire", objet: g("ar_ob"), texte: g("ar_tx") };
      AR.draft = o;
      if (o.objet.length < 3) throw new Error("L’objet est obligatoire (3 caractères minimum).");
      if (!o.texte) throw new Error("Le texte de l’arrêté est obligatoire.");
      const r =
        AR.ed && AR.ed != "new"
          ? await sb.from("arretes").update(o).eq("id", AR.ed).eq("commune_id", S.cid)
          : await sb.from("arretes").insert({ ...o, commune_id: S.cid });
      if (r.error) throw new Error(r.error.message);
      AR.ed = null;
      AR.draft = {};
      await load(["arretes"]);
      S.err = "Brouillon enregistré.";
    } else if (m == "ardel") {
      const a = D().arr.find(x => x.id == t.dataset.id);
      if (!a || a.statut != "brouillon" || !confirm("Supprimer ce brouillon ?")) return;
      const r = await sb.from("arretes").delete().eq("id", a.id).eq("commune_id", S.cid);
      if (r.error) throw new Error(r.error.message);
      await load(["arretes"]);
    } else if (m == "arpub") {
      const a = D().arr.find(x => x.id == t.dataset.id);
      if (!a || a.statut != "signe") return;
      const r = await sb.rpc("arrete_publier", { p_id: a.id });
      if (r.error) throw new Error(r.error.message);
      await load(["arretes", "publications"]);
      S.err = "Arrêté publié dans Publications.";
    } else if (m == "arprint") {
      arPrint(D().arr.find(x => x.id == t.dataset.id));
      return;
    }
  } catch (x) {
    S.err = x && x.message && !/fetch|network|Failed/i.test(x.message) ? x.message : "Erreur réseau. Réessayez.";
  }
  render();
});
