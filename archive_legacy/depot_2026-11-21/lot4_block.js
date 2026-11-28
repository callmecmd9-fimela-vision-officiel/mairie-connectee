/* Lot 4 : formulaires par modèle (identite, legalisation, foncier, social ; libre = formulaire générique) */
const MD = {
  identite: {
    f: [
      ["pn", "Nom complet de la personne concernée", "text", 1],
      ["dn", "Date de naissance", "date", 1],
      ["ln", "Lieu de naissance", "text", 1],
      ["ad", "Adresse ou village de résidence", "text", 1],
      ["mo", "Motif de la demande", "text", 0]
    ],
    fl: "Pièce d’identité (photo ou PDF, 3 maximum, 3 Mo)",
    fr: 0
  },
  legalisation: {
    f: [
      ["dc", "Document à légaliser", "text", 1],
      ["nx", "Nombre d’exemplaires", "number", 1],
      ["mo", "Motif ou destination", "text", 0]
    ],
    fl: "Document et pièce d’identité (photo ou PDF, 3 maximum, 3 Mo)",
    fr: 1
  },
  foncier: {
    f: [
      ["lo", "Localisation (village, quartier)", "text", 1],
      ["pa", "Référence de la parcelle, si connue", "text", 0],
      ["ds", "Description de la demande", "ta", 1]
    ],
    fl: "Justificatifs : plan, ancien titre, délibération… (3 maximum, 3 Mo)",
    fr: 0
  },
  social: {
    f: [
      ["nf", "Nombre de personnes dans le foyer", "number", 1],
      ["ad", "Adresse ou village", "text", 1],
      ["ds", "Description de la situation", "ta", 1]
    ],
    fl: "Justificatifs (3 maximum, 3 Mo)",
    fr: 0
  }
};
const modK = () => {
  if (ecK()) return "";
  const x = dmSel();
  return x && MD[x.modele] ? x.modele : "";
};
const frX = x => {
  const v = x.frais;
  if (v == null || v === "") return "";
  const s = String(v).trim();
  return s == "0" ? "Gratuit" : /^\d+$/.test(s) ? Number(s).toLocaleString("fr-FR") + " FCFA" : s;
};
const cat4 = r => {
  if (!r || ECK[r]) return "";
  const k = NZ(r.replace(/^Demander (un|une) /, "")),
    m = (S.dm || []).find(x => MD[x.modele] && NZ(x.titre).includes(k));
  return m ? m.id : "";
};
const modForm = () => {
  const x = dmSel(),
    m = MD[x.modele],
    d = S.d,
    v = d.mf || {},
    c = CATS.find(z => z[0] == S.cat) || CATS[0];
  return `${head()}<main id="mc" class="mn nh">${msgs()}<div class="cd"><button class="lk" style="color:var(--g)" data-a="back">${tr("back")}</button><h1>${ic(c[1], 26)} ${esc(x.titre)}</h1><div id="dmi">${dmInfo()}</div>${m.f
    .map(f => {
      const id = "mf_" + f[0],
        val = esc(v[f[0]] || (f[0] == "pn" && x.modele == "identite" ? fullName() : ""));
      return (
        `<label for="${id}">${esc(f[1])}${f[3] ? "" : " (facultatif)"}</label>` +
        (f[2] == "ta"
          ? `<textarea id="${id}" rows="4" maxlength="1000">${val}</textarea>`
          : `<input id="${id}" type="${f[2]}" maxlength="200" value="${val}"${f[2] == "number" ? ` min="1" inputmode="numeric"` : ""}>`)
      );
    })
    .join(
      ""
    )}<label for="ff">${esc(m.fl)}${m.fr ? "" : " (facultatif)"}</label><input id="ff" type="file" multiple accept="image/*,application/pdf">${(d.files || []).length ? `<p class="sm">Déjà choisi : ${esc(d.files.map(f => f.name).join(", "))}</p>` : ""}${idBlock(d)}<p><button class="bt" data-a="mrev">Vérifier ma demande</button></p></div></main>`;
};
function modRev() {
  const x = dmSel(),
    m = MD[x.modele],
    d = S.d;
  d.mf = d.mf || {};
  m.f.forEach(f => {
    if ($("#mf_" + f[0])) d.mf[f[0]] = val("mf_" + f[0]);
  });
  const fl = [...(($("#ff") || {}).files || [])].slice(0, 3);
  if (fl.length) d.files = fl;
  d.fn = known() ? fullName() : val("fn") || d.fn || "";
  d.ft = known() ? myTel() : val("ft") || d.ft || "";
  for (const f of m.f)
    if (f[3] && !d.mf[f[0]]) {
      S.err = "Remplissez : " + f[1] + ".";
      return;
    }
  if (m.fr && !(d.files || []).length) {
    S.err = "Joignez les pièces demandées.";
    return;
  }
  if (d.fn.length < 2) {
    S.err = "Indiquez votre nom complet.";
    return;
  }
  d.fo = x.titre;
  d.fm =
    x.titre +
    "\n" +
    m.f
      .filter(f => d.mf[f[0]])
      .map(f => f[1] + " : " + d.mf[f[0]])
      .join("\n") +
    ((d.files || []).length ? "\nPièces jointes : " + d.files.length : "");
  S.rec = true;
}
const modRec = () => {
  const x = dmSel(),
    m = MD[x.modele],
    d = S.d,
    row = (a, b) =>
      b ? `<div class="rw" style="cursor:default"><span class="mu">${esc(a)}</span><b style="text-align:right">${esc(b)}</b></div>` : "";
  return `${head()}<main id="mc" class="mn nh">${msgs()}<div class="cd"><button class="lk" style="color:var(--g)" data-a="medit">← Modifier</button><h1>Vérifiez votre demande</h1>${row("Démarche", x.titre)}${m.f.map(f => row(f[1], d.mf[f[0]])).join("")}${row("Pièces jointes", (d.files || []).map(f => f.name).join(", "))}${row("Frais", frX(x))}${row("Service", svOf(x))}${row("Demandeur", d.fn)}${row("Téléphone", d.ft)}${x.retrait ? `<p class="mu sm">${esc(x.retrait)}</p>` : ""}${S.user ? "" : '<div id="ts"></div>'}<p><button class="bt" id="sd" data-a="send">Envoyer ma demande</button> <button class="bo" data-a="medit">Modifier</button></p></div></main>`;
};
