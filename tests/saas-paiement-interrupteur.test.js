// Interrupteur du paiement en ligne par mairie : SQL réservé plateforme, UI du Super Admin. node tests/saas-paiement-interrupteur.test.js
const assert = require("node:assert/strict"),
  fs = require("node:fs"),
  path = require("node:path");
const root = path.join(__dirname, "..");
const lire = f => fs.readFileSync(path.join(root, f), "utf8");
const sql = lire("supabase/migrations/20261130210000_saas_paiement_interrupteur.sql").replace(/--.*$/gm, "");
const ui = lire("js/saas.js");

const ok = (m, fn) => {
  fn();
  console.log("OK  " + m);
};

ok("les deux fonctions sont gardées par pgarde (plateforme, MFA) et security definer sans search_path ouvert", () => {
  for (const nom of ["saas_paiements_communes", "saas_paiement_set"]) {
    const bloc = sql.slice(sql.indexOf("function public." + nom), sql.indexOf("$$;", sql.indexOf("function public." + nom) + 20));
    assert.match(bloc, /security definer set search_path = ''/, nom);
    assert.match(bloc, /private\.pgarde\(array\['proprietaire','admin'\]\)/, nom);
  }
});

ok("seule la colonne actif change : clés, secrets, mode et lien ne sont jamais écrits", () => {
  const maj = sql.slice(sql.indexOf("update public.parametres_paiement_communes"), sql.indexOf("returning"));
  assert.match(maj, /set actif = p_actif, updated_at = now\(\)/);
  assert.doesNotMatch(maj, /api_key|api_secret|mode\s*=|url_paiement/);
});

ok("la liste n'expose aucun secret (seulement des indicateurs booléens)", () => {
  const liste = sql.slice(sql.indexOf("function public.saas_paiements_communes"), sql.indexOf("function public.saas_paiement_set"));
  assert.match(liste, /coalesce\(p\.api_secret_encrypted is not null, false\)/);
  assert.doesNotMatch(
    liste.replace(/coalesce\(p\.api_secret_encrypted is not null, false\)/, ""),
    /api_secret_encrypted|api_key_encrypted/
  );
  assert.match(
    liste,
    /from public\.communes c\s+left join public\.parametres_paiement_communes p/,
    "toutes les mairies listées, y compris sans paiement"
  );
});

ok("chaque bascule est journalisée et un secret manquant donne un message clair", () => {
  assert.match(sql, /private\.paudit\(case when p_actif then 'paiement_en_ligne_on' else 'paiement_en_ligne_off' end/);
  assert.match(sql, /when check_violation then/);
  assert.match(sql, /clés ou lien de paiement manquants/);
});

ok("droits : fermés à public et anon, ouverts à authenticated (le garde fait foi)", () => {
  assert.match(sql, /revoke all on function public\.saas_paiements_communes\(\) from public, anon/);
  assert.match(sql, /revoke all on function public\.saas_paiement_set\(uuid,text,boolean\) from public, anon/);
  assert.match(sql, /grant execute on function public\.saas_paiements_communes\(\) to authenticated/);
  assert.match(sql, /grant execute on function public\.saas_paiement_set\(uuid,text,boolean\) to authenticated/);
});

ok("interface : panneau dans Modules, confirmation, appel RPC, libellés d'audit, valeurs échappées", () => {
  assert.match(ui, /saas_paiements_communes/);
  assert.match(ui, /rpc\("saas_paiement_set", \{ p_commune: x\.commune_id, p_fournisseur: x\.fournisseur, p_actif: on \}\)/);
  assert.match(ui, /async pc_toggle\(t\)/);
  assert.match(ui, /paiementPanel\(\) \+\s*connecteursPanel\(\) \+\s*sauvegardePanel\(\) \+\s*purgePanel\(\)/);
  assert.match(ui, /paiement_en_ligne_on: "Paiement en ligne activé"/);
  assert.match(ui, /paiement_en_ligne_off: "Paiement en ligne désactivé"/);
  const panneau = ui.slice(ui.indexOf("const paiementPanel"), ui.indexOf("const V = {"));
  assert.match(panneau, /esc\(x\.commune_nom\)/);
  assert.match(panneau, /esc\(x\.commune_slug\)/);
  assert.match(ui, /if \(!confirm\(msg\)\) return;/);
  assert.match(panneau, /!x\.fournisseur/);
  assert.match(panneau, /Non utilisé/);
  assert.doesNotMatch(panneau, /api_key|api_secret|mot_de_passe/);
});
