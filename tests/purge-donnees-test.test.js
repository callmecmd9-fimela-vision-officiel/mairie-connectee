// Purge des données de test (préproduction) : contrat statique SQL + Edge Function + interface Super Admin.
// Le comportement réel (suppression, gardes, compteurs, mot de passe) est vérifié par tests/postgres/purge-donnees-test-integration.sh.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const root = path.join(__dirname, "..");
const read = f => fs.readFileSync(path.join(root, f), "utf8");
const sql = read("supabase/proposed/20261130000000_purge_donnees_test.sql");
const edge = read("supabase/functions/saas-admin/index.ts");
const ui = read("js/saas.js");
let n = 0;
const ok = (msg, cond) => {
  assert.ok(cond, msg);
  n++;
  console.log("PASS: " + msg);
};

// --- SQL ---
const bloc = (re, txt = sql) => (txt.match(re) || [""])[0];
const liste = [...bloc(/v_liste constant text\[\] := array\[[\s\S]*?\n  \];/).matchAll(/'([a-z_]+)'/g)].map(m => m[1]);
const buckets = [...bloc(/v_buckets constant text\[\] := array\[[^\]]*\]/).matchAll(/'([a-z-]+)'/g)].map(m => m[1]);
ok("la liste des tables purgées est lue (au moins 80 tables, sans doublon)", liste.length >= 80 && new Set(liste).size === liste.length);

const gardees = [
  "communes", "plans", "abonnements", "profiles", "platform_admins", "personnel", "adjoints", "services", "demarches", "tarifs_demarches",
  "taxes_locales", "parametres_systeme", "parametres_paiement_communes", "paiement_mobile_config", "sms_parametres", "paie_parametres",
  "fonctionnalites_plateforme", "durees_conservation", "centres_etat_civil", "ec_parametres", "regisseurs", "marches_communaux",
  "points_collecte", "rdv_planning", "remunerations", "conges_droits", "user_password_policy", "indicateurs", "mapping_comptable",
  "sauvegardes", "medias", "permissions_roles", "permissions_utilisateurs"
];
ok("aucune table de configuration, de comptes ou d'organigramme n'est dans la liste", gardees.every(t => !liste.includes(t)) && !liste.some(t => t.startsWith("org_")));
ok("les tables de données de test attendues sont dans la liste", ["demandes", "demande_historique", "paiements_taxes", "signalements_citoyens", "audit_log", "journal_audit", "compteurs", "rdv", "courrier", "actes_etat_civil"].every(t => liste.includes(t)));
ok("fichiers purgés : pieces, signalements-photos, documents-delivres, archives (identité, icônes, agents, médias conservés)",
  JSON.stringify(buckets) === JSON.stringify(["pieces", "signalements-photos", "documents-delivres", "archives"]));
ok("aucun CASCADE : un oubli de table fait échouer la purge au lieu d'effacer en silence", !/truncate[^;]*cascade/i.test(sql) && /restart identity/.test(sql));
ok("garde-fou des clés étrangères avant toute suppression", /pg_constraint[\s\S]*not \(k\.conrelid = any\(v_oids\)\)/.test(sql));
ok("aperçu par défaut : la suppression exige p_execute = true", /p_execute boolean default false/.test(sql) && /if p_execute and cardinality\(v_oids\) > 0 then/.test(sql));
ok("les gardes anti-TRUNCATE sont réactivées dans la même transaction", /disable trigger/.test(sql) && /enable trigger/.test(sql) && !/commit/i.test(sql));
ok("interrupteur verrouillé par défaut et testé avant toute opération", /'purge_donnees_test', 'Purge[^']*', true,/.test(sql) && /not f\.suspendue\)/.test(sql));
ok("réservé aux administrateurs plateforme actifs", (sql.match(/platform_admins pa where pa\.user_id = p_admin and pa\.actif/g) || []).length >= 2);
ok("fonctions : retirées à public / anon / authenticated, accordées à service_role seul",
  /revoke all on function public\.purger_donnees_test\(uuid, boolean\) from public, anon, authenticated;/.test(sql) &&
  /grant execute on function public\.purger_donnees_test\(uuid, boolean\) to service_role;/.test(sql) &&
  /revoke all on function public\.purge_verifier_mdp\(uuid, text\) from public, anon, authenticated;/.test(sql) &&
  /grant execute on function public\.purge_verifier_mdp\(uuid, text\) to service_role;/.test(sql) && !/\bto (anon|authenticated|public)\b/.test(sql));
ok("fonctions SECURITY DEFINER avec search_path vide", (sql.match(/security definer set search_path = ''/g) || []).length === 2);
ok("mot de passe : limitation à 5 essais / 15 minutes et comparaison bcrypt", /private\.limiter\('purge:mdp:' \|\| p_admin::text, 5, interval '15 minutes'\)/.test(sql) && /extensions\.crypt\(p_mdp, h\)/.test(sql));
ok("la purge est journalisée dans platform_audit après la suppression", sql.indexOf("insert into public.platform_audit") > sql.indexOf("truncate table"));
ok("les administrateurs plateforme et l'appelant ne sont jamais listés comme comptes à supprimer", /p\.id <> p_admin and not exists \(select 1 from public\.platform_admins/.test(sql));

// --- Edge Function ---
const phrase = (edge.match(/PURGE_PHRASE="([^"]+)"/) || [])[1];
const edgeBuckets = [...bloc(/PURGE_BUCKETS=\[[^\]]*\]/, edge).matchAll(/"([a-z-]+)"/g)].map(m => m[1]);
ok("la phrase de confirmation est la même côté serveur et côté interface", phrase === "SUPPRIMER LES DONNEES DE TEST" && ui.includes('PU_PHRASE = "' + phrase + '"'));
ok("les fichiers vidés côté Edge Function correspondent à la liste SQL", JSON.stringify(edgeBuckets) === JSON.stringify(buckets));
const iEx = edge.indexOf('b.action==="purge_executer"');
const bExec = edge.slice(iEx, edge.indexOf('return J({error:"Action inconnue"}'));
ok("purge_executer : phrase, puis mot de passe vérifié, puis seulement la purge réelle",
  bExec.indexOf("PURGE_PHRASE") > -1 && bExec.indexOf("purge_verifier_mdp") > bExec.indexOf("PURGE_PHRASE") &&
  bExec.indexOf("p_execute:true") > bExec.indexOf("purge_verifier_mdp") && /v\.data!==true/.test(bExec));
ok("mot de passe refusé : événement journalisé, aucune suppression, code 403 ; trop d'essais : 429", /purge_mdp_refuse/.test(bExec) && /"54000"\?429:403/.test(bExec));
ok("l'aperçu ne supprime rien (p_execute:false) et ne renvoie que le nombre de comptes citoyens", /p_execute:false/.test(edge) && /citoyens:\(r\.data\?\.citoyens\?\?\[\]\)\.length/.test(edge));
ok("accès plateforme AAL2 exigé avant toute action (saas_stats)", edge.indexOf('caller.rpc("saas_stats")') > -1 && edge.indexOf('caller.rpc("saas_stats")') < edge.indexOf('b.action==="purge_apercu"'));
ok("comptes citoyens supprimés par l'API Auth et fichiers par l'API Storage (pas de SQL direct)", /auth\.admin\.deleteUser\(String\(id\)\)/.test(edge) && /storage\.from\(bucket\)\.remove/.test(edge));

// --- Interface ---
ok("panneau de purge ajouté à la vue Modules, verrouillé tant que l'interrupteur est suspendu", /\) \+\s*purgePanel\(\),\s*audit:/.test(ui) && /if \(ff\.suspendue\)/.test(ui));
ok("simulation d'abord : aucun bouton de suppression sans aperçu", /data-a="pu_apercu"/.test(ui) && /if \(!p\)/.test(ui));
ok("champ mot de passe de type password, non pré-rempli", /inp\("pu_pw", "Votre mot de passe", "", "password"/.test(ui));
ok("suppression : phrase et mot de passe exigés côté client avant l'appel", /ph !== PU_PHRASE/.test(ui) && /if \(!pw\) throw/.test(ui) && /action: "purge_executer", confirmation: ph, mot_de_passe: pw/.test(ui));
ok("noms de tables échappés dans l'interface", /esc\(t\.table\)/.test(ui));
ok("l'état de purge est remis à zéro à la déconnexion", /S\.au = \[\];\s*S\.pu = null;/.test(ui));
console.log("OK : " + n + " contrôles purge des données de test");
