// Rapports de bug par e-mail : nettoyage, validation, SQL, configuration. node tests/rapports-bug.test.js
const assert = require("node:assert/strict"),
  fs = require("node:fs"),
  path = require("node:path"),
  { pathToFileURL } = require("node:url");
const root = path.join(__dirname, "..");
const lire = f => fs.readFileSync(path.join(root, f), "utf8");
const ok = async (m, fn) => {
  await fn();
  console.log("OK  " + m);
};

(async () => {
  const lib = await import(pathToFileURL(path.join(root, "supabase/functions/signaler-bug/lib.mjs")).href);
  const sql = lire("supabase/migrations/20261201120000_rapports_bug.sql").replace(/--.*$/gm, "");
  const index = lire("supabase/functions/signaler-bug/index.ts");
  const client = lire("js/rapport-bug.js");

  await ok("nettoyer masque jetons, secrets, e-mails et numéros", () => {
    const t = lib.nettoyer(
      "jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghij mail a.b@ex.sn tel +221 77 123 45 67 password=hunter22 apikey: ABCDEF123"
    );
    assert.doesNotMatch(t, /eyJ|a\.b@|77 123|hunter22|ABCDEF123/);
    assert.match(t, /\[jeton\]/);
    assert.match(t, /\[email\]/);
    assert.match(t, /\[numéro\]/);
  });
  await ok("parseRapport refuse corps trop grand, JSON invalide, app/source inconnues, message vide", () => {
    assert.equal(lib.parseRapport("x".repeat(lib.MAX_BODY + 1)).status, 413);
    assert.equal(lib.parseRapport("{").status, 400);
    assert.equal(lib.parseRapport(JSON.stringify({ source: "x", app: "mairie", message: "a" })).ok, false);
    assert.equal(lib.parseRapport(JSON.stringify({ source: "auto", app: "x", message: "a" })).ok, false);
    assert.equal(lib.parseRapport(JSON.stringify({ source: "auto", app: "mairie", message: "  " })).ok, false);
  });
  await ok("parseRapport : page sans query, contact réservé aux agents, contexte filtré", () => {
    const r = lib.parseRapport(
      JSON.stringify({
        source: "auto",
        app: "citoyen",
        message: "boom",
        page: "/suivi?token=abc#x",
        contact: "moi",
        contexte: { commune: "Bad Slug!", vp: "1x2", extra: "z", recents: ["a", "b", "c", "d"] }
      })
    );
    assert.equal(r.ok, true);
    assert.equal(r.rapport.page, "/suivi");
    assert.equal(r.rapport.contact, "");
    assert.deepEqual(Object.keys(r.rapport.contexte).sort(), ["recents", "vp"]);
    assert.equal(r.rapport.contexte.recents.length, 3);
    const a = lib.parseRapport(JSON.stringify({ source: "agent", app: "mairie", message: "bug", contact: "Awa" }));
    assert.equal(a.rapport.contact, "Awa");
  });
  await ok("cleAppelant : empreinte de 16 hex, jamais l'IP", async () => {
    const k = await lib.cleAppelant(new Headers({ "cf-connecting-ip": "203.0.113.9" }));
    assert.match(k, /^[0-9a-f]{16}$/);
    assert.doesNotMatch(k, /203/);
    assert.equal(await lib.cleAppelant(new Headers()), "inconnu");
  });
  await ok("construireMail : texte brut, objet borné", () => {
    const m = lib.construireMail(
      { source: "agent", app: "saas", page: "/saas", message: "x".repeat(300), stack: "", contexte: {}, contact: "Awa", ua: "UA" },
      7
    );
    assert.ok(m.objet.length < 110);
    assert.match(m.objet, /^\[Bug saas\] Signalement #7/);
    assert.match(m.texte, /Contact laissé : Awa/);
  });
  await ok("SQL : service_role seulement, RLS sans policy, limiteur, dédoublonnage, plafond d'e-mails", () => {
    assert.match(sql, /enable row level security/);
    assert.doesNotMatch(sql, /create policy/);
    assert.match(sql, /revoke all on public\.rapports_bug from public, anon, authenticated/);
    assert.match(sql, /grant execute on function public\.rapport_bug_enregistrer\([^)]*\) to service_role/);
    assert.match(sql, /grant execute on function public\.rapport_bug_marquer\([^)]*\) to service_role/);
    assert.doesNotMatch(sql, /to (anon|authenticated|public)\s*;/);
    assert.equal((sql.match(/security definer set search_path = ''/g) || []).length, 3);
    assert.match(sql, /private\.limiter\('bug:'/);
    assert.match(sql, /private\.limiter\('bug:courriel', 30/);
    assert.match(sql, /interval '1 hour'/);
  });
  await ok("Edge Function : origine imposée, secrets en variables, journaux sans contenu, pas d'IP stockée", () => {
    assert.match(index, /ALLOWED_ORIGIN/);
    assert.match(index, /Origine refusée/);
    assert.match(index, /Deno\.env\.get\("BREVO_API_KEY"\)/);
    assert.match(index, /api\.brevo\.com\/v3\/smtp\/email/);
    assert.doesNotMatch(index, /console\.(log|error)\([^)]*(r\.message|r\.stack|r\.contact)/);
    assert.doesNotMatch(index, /p_ip|x-forwarded-for.*rpc/);
    assert.doesNotMatch(index, /\bhtmlContent\b/);
  });
  await ok("client : pas d'innerHTML ni de style en ligne, URL réduite au chemin, bouton réservé aux agents", () => {
    assert.doesNotMatch(client, /innerHTML|outerHTML|insertAdjacentHTML|setAttribute\(["']style/);
    assert.match(client, /location\.pathname/);
    assert.doesNotMatch(client, /location\.href|location\.hash/);
    assert.match(client, /APP === "citoyen"\) return/);
    for (const [f, app] of [
      ["index.html", "citoyen"],
      ["mairie.html", "mairie"],
      ["saas.html", "saas"]
    ])
      assert.match(lire(f), new RegExp(`/js/rapport-bug\\.js\\?v=[0-9a-f]{10}" data-app="${app}"`), f);
  });
})().catch(e => {
  console.error(e);
  process.exit(1);
});
