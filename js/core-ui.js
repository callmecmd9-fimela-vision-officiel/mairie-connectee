/* Composants d'interface (constructeurs HTML) extraits de core.js : aucun changement de comportement.
   Chargé juste après core.js ; dépend de S, ic et esc (core.js), résolus à l'appel. */
const pn = (t, i, b, r = "") =>
  `<section class="pn"><header class="ph">${ic(i, 22)}<h2>${t}</h2>${r}</header><div class="pb">${b}</div></section>`;
const emp = m => `<p class="mut">${m}</p>`;
const tag = (t, a, i, c = "") => `<button class="tg ${c}" data-a="${a}" data-i="${i}">${esc(t)}</button>`;
const fl = (id, l, x) => `<div><label for="${id}">${l}</label>${x}</div>`;
const inp = (id, l, ty = "text", v = "", ph = "", ex = "") =>
  fl(id, l, `<input id="${id}" type="${ty}" value="${esc(v)}" placeholder="${esc(ph)}" ${ex}>`);
const sel = (id, l, o, v) =>
  fl(
    id,
    l,
    `<select id="${id}">${o
      .map(x => {
        const a = Array.isArray(x) ? x : [x, x];
        return `<option value="${esc(a[0])}"${a[0] == v ? " selected" : ""}>${esc(a[1])}</option>`;
      })
      .join("")}</select>`
  );
const frm = b => `<div class="fr">${b}</div>`;
const rw = (a, b) => `<div class="rw"><div class="rl">${a}</div><div>${b}</div></div>`;
const onglet = (g, v, label, on) => `<button class="tb2${on ? " on" : ""}" data-a="tab" data-g="${g}" data-v="${v}">${label}</button>`;
/* Finances : quatre familles, puis les seuls onglets de la famille ouverte. Un onglet non listé va dans la dernière. */
const FAMILLES = [
  ["Budget", ["Budget et recettes", "Budgets", "Rapports budgétaires"]],
  ["Recettes", ["Recettes / Taxes", "Fiscalité locale", "Tarifs", "Demandes payantes"]],
  ["Dépenses et paie", ["Marchés publics", "Paie du personnel", "Rémunérations"]],
  ["Contrôle et transparence", []]
];
const tabs = (g, l) => {
  const rang = x => {
      const i = FAMILLES.findIndex(f => f[1].includes(x[1]));
      return i < 0 ? FAMILLES.length - 1 : i;
    },
    liste = L => `<div class="tabs">${L.map(x => onglet(g, x[0], x[1], S.tab[g] == x[0])).join("")}</div>`;
  if (g !== "finances") return liste(l);
  const courant = l.find(x => S.tab[g] == x[0]) || l[0],
    familles = FAMILLES.map((f, i) => {
      const L = l.filter(x => rang(x) === i);
      return L.length ? onglet(g, L[0][0], f[0], rang(courant) === i) : "";
    }).join("");
  return `<div class="tabs familles">${familles}</div>${liste(l.filter(x => rang(x) === rang(courant)))}`;
};
const kp = (c, i, l, v, s) =>
  `<div class="kc ${c}${v === "Non renseigné" ? " vide" : ""}"><div class="ki">${ic(i, 34)}</div><div class="kl">${l}</div><div class="kv">${v}</div>${s ? `<div class="ks">${s}</div>` : ""}</div>`;
