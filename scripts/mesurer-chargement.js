// Mesure statique du chargement d'une page (défaut : mairie.html) : requêtes, octets bruts / gzip / brotli, scripts bloquant le parseur,
// et requêtes d'une 2e visite selon les en-têtes de _headers (no-cache = 1 requête conditionnelle ; max-age>0 = 0 requête).
//   node scripts/mesurer-chargement.js [--dir <racine>] [--page mairie.html]
const fs = require("node:fs"), path = require("node:path"), zlib = require("node:zlib");
const arg = (n, d) => { const i = process.argv.indexOf(n); return i > 0 ? process.argv[i + 1] : d; };
const root = path.resolve(arg("--dir", path.join(__dirname, "..")));
const page = arg("--page", "mairie.html");
const html = fs.readFileSync(path.join(root, page), "utf8");

// Règles _headers (blocs « chemin » + lignes indentées) → Cache-Control du dernier bloc correspondant ; « ! En-tête » retire la valeur héritée.
function regles() {
  const r = []; let cur = null;
  for (const l of fs.readFileSync(path.join(root, "_headers"), "utf8").split("\n")) {
    if (/^\S/.test(l)) { cur = { motif: l.trim(), cc: undefined }; r.push(cur); }
    else if (cur && /^\s+Cache-Control:/i.test(l)) cur.cc = l.split(":").slice(1).join(":").trim();
    else if (cur && /^\s+!\s*Cache-Control/i.test(l)) cur.cc = null;
  }
  return r;
}
const re = m => new RegExp("^" + m.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*") + "$");
const R = regles();
const cacheControl = p => { let cc = null; for (const r of R) if (r.cc !== undefined && re(r.motif).test(p)) cc = r.cc; return cc; };

const res = [];
const balises = html.match(/<(script|link)\b[^>]*>/g) || [];
for (const b of balises) {
  const m = /\b(?:src|href)="([^"]+)"/.exec(b); if (!m) continue;
  const u = m[1];
  if (/<link/.test(b) && !/rel="stylesheet"/.test(b)) continue;
  const local = u.startsWith("/");
  const p = u.split("?")[0], f = path.join(root, p);
  const o = { u, type: /<script/.test(b) ? "js" : "css", local, defer: /\b(defer|async)\b/.test(b) || /type="module"/.test(b) };
  if (local && fs.existsSync(f)) {
    const buf = fs.readFileSync(f);
    o.raw = buf.length; o.gz = zlib.gzipSync(buf, { level: 9 }).length; o.br = zlib.brotliCompressSync(buf).length;
    const cc = cacheControl(p) || "";
    o.cc = cc; o.revisite = /max-age=([1-9]\d*)/.test(cc) ? 0 : 1;
  } else o.ext = true;
  res.push(o);
}
const L = res.filter(x => x.local && x.raw != null), E = res.filter(x => x.ext);
const somme = (a, k) => a.reduce((s, x) => s + (x[k] || 0), 0);
const kb = n => (n / 1024).toFixed(1) + " Ko";
console.log(`Page : ${page}   (${root})`);
console.log(`| Mesure | Valeur |\n|---|---|`);
console.log(`| Requêtes JS locales | ${L.filter(x => x.type === "js").length} |`);
console.log(`| Requêtes CSS locales | ${L.filter(x => x.type === "css").length} |`);
console.log(`| Ressources externes (hors fichiers locaux) | ${E.length} |`);
console.log(`| Octets locaux bruts | ${kb(somme(L, "raw"))} |`);
console.log(`| Octets locaux gzip / brotli | ${kb(somme(L, "gz"))} / ${kb(somme(L, "br"))} |`);
console.log(`| Scripts bloquant le parseur (sans defer/async) | ${res.filter(x => x.type === "js" && !x.defer).length} |`);
console.log(`| Scripts différés | ${res.filter(x => x.type === "js" && x.defer).length} |`);
console.log(`| Requêtes réseau à la 2e visite (JS+CSS locaux) | ${somme(L, "revisite")} |`);
console.log(`| Cache-Control /js/* | ${cacheControl("/js/core.js")} |`);
console.log(`| Cache-Control /css/* | ${cacheControl("/css/mairie.css")} |`);
