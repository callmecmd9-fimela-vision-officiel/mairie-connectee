// Versionnage par contenu des /js/*.js et /css/*.css : ?v=<10 hex du SHA-256 du fichier>.
// Garantit qu'une URL versionnée ne change jamais de contenu → _headers peut servir /js/* et /css/* en « immutable » (1 an).
//   node scripts/versionner-assets.js           → vérifie (code 1 si une référence est périmée, absente ou sans ?v=)
//   node scripts/versionner-assets.js --write   → réécrit les références (pages *.html + chaînes "/js/x.js" des js/*.js)
// À relancer après toute modification d'un fichier de js/ ou css/ (la CI le vérifie : tests/assets-versions.test.js).
// Exclus : sw.js (épingle "/js/guard.js" sans version, clé de secours hors-ligne), js/supabase.js (bibliothèque embarquée), tests.
const fs = require("node:fs"), path = require("node:path"), crypto = require("node:crypto");

const root = process.env.VERSIONNER_ROOT ? path.resolve(process.env.VERSIONNER_ROOT) : path.join(__dirname, "..");
const ASSET = /(\/(?:js|css)\/[A-Za-z0-9_.-]+\.(?:js|css))(\?v=[A-Za-z0-9._-]+)?/;
const IGNORE_JS = new Set(["supabase.js", "smoke.js"]);

const lire = f => fs.readFileSync(path.join(root, f), "utf8");
const hash = f => crypto.createHash("sha256").update(fs.readFileSync(path.join(root, f))).digest("hex").slice(0, 10);
const existe = f => fs.existsSync(path.join(root, f));

// Fichiers qui CONTIENNENT des références : pages HTML (src= / href=) et js/*.js (chaînes entre guillemets).
const pages = fs.readdirSync(root).filter(f => f.endsWith(".html"));
const scripts = fs.existsSync(path.join(root, "js")) ? fs.readdirSync(path.join(root, "js")).filter(f => f.endsWith(".js") && !IGNORE_JS.has(f) && !f.endsWith(".test.js")).map(f => "js/" + f) : [];

const reHtml = new RegExp(`((?:src|href)=")${ASSET.source}(")`, "g");
const reJs = new RegExp(`(["'])${ASSET.source}(\\1)`, "g");

function reecrire(f, ecrire) {
  const html = f.endsWith(".html"), src = lire(f), problemes = [];
  const re = html ? reHtml : reJs;
  const out = src.replace(re, (m, ...g) => {
    const [pre, chemin, , post] = g;
    const rel = chemin.slice(1);
    if (!existe(rel)) { problemes.push(`${f} : fichier absent ${chemin}`); return m; }
    return `${pre}${chemin}?v=${hash(rel)}${post}`;
  });
  if (out !== src) { if (ecrire) fs.writeFileSync(path.join(root, f), out); else problemes.push(`${f} : référence périmée ou sans ?v=`); }
  return problemes;
}

const ecrire = process.argv.includes("--write");
let problemes = [];
// Les fichiers qui en référencent d'autres (pwa-init.js → enhance.js, a11y.js ; demarches.js → qr.js) changent de hash quand leurs cibles changent : point fixe.
for (let tour = 0; tour < 6; tour++) {
  problemes = [];
  let modifie = false;
  for (const f of [...scripts, ...pages]) {
    const avant = lire(f);
    problemes.push(...reecrire(f, ecrire));
    if (ecrire && lire(f) !== avant) modifie = true;
  }
  if (!ecrire || !modifie) break;
}
if (ecrire) { console.log(problemes.length ? "Réécrit, avec anomalies :\n" + problemes.join("\n") : "Références réécrites (point fixe atteint)."); process.exit(problemes.length ? 1 : 0); }
if (problemes.length) { console.error("ERREUR versionnage :\n" + [...new Set(problemes)].join("\n") + "\n→ node scripts/versionner-assets.js --write"); process.exit(1); }
console.log(`OK : références /js/ et /css/ de ${pages.length} pages et ${scripts.length} scripts alignées sur le contenu.`);
