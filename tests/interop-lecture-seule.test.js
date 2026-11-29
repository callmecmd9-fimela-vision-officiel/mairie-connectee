// node tests/interop-lecture-seule.test.js : contrat statique de l'interopérabilité en lecture seule (export_finances_locales, export_registre_ec).
// L'exécution réelle (droits, isolation, totaux, CSV, reproductibilité) est dans tests/postgres/interop-lecture-seule-integration.sh (PostgreSQL 17, CI).
const fs = require("fs"),
  path = require("path"),
  assert = require("assert");
const R = path.join(__dirname, "..");
const rd = f => fs.readFileSync(path.join(R, f), "utf8");
let f = 0;
const ok = (n, fn) => {
  try {
    fn();
    console.log("OK  ", n);
  } catch (e) {
    f++;
    console.log("FAIL", n, "-", e.message.split("\n")[0]);
  }
};
const fin = rd("supabase/migrations/20261128124500_export_finances_locales.sql"),
  lgec = rd("supabase/migrations/20261128122800_export_lgec_registre_ec.sql");
const sansCommentaires = s => s.replace(/--[^\n]*/g, "");
const finSql = sansCommentaires(fin),
  lgecSql = sansCommentaires(lgec);

ok("migrations déclarées (pendingFiles) et dans PRODUCTION_VERSION_MAP", () => {
  const h = rd("tests/migration-history-integrity.test.js"),
    m = rd("supabase/PRODUCTION_VERSION_MAP.md");
  ["20261128122800_export_lgec_registre_ec.sql", "20261128124500_export_finances_locales.sql"].forEach(x => {
    assert.ok(h.includes("'" + x + "'"), "pendingFiles : " + x);
    assert.ok(m.includes(x), "PRODUCTION_VERSION_MAP : " + x);
  });
});
ok("export_finances_locales : réservée finances/maire, anonymes et maintenance refusés, anon sans EXECUTE", () => {
  assert.match(finSql, /function public\.export_finances_locales\(p_annee integer\) returns jsonb/);
  assert.match(finSql, /security definer set search_path = ''/);
  assert.match(finSql, /not \(v_role in \('finances', 'maire'\)\)/);
  assert.match(finSql, /is_anonymous/);
  assert.match(finSql, /hors_maintenance/);
  assert.match(finSql, /revoke all on function public\.export_finances_locales\(integer\) from public, anon;/);
  assert.match(finSql, /grant execute on function public\.export_finances_locales\(integer\) to authenticated;/);
});
ok("lecture seule : aucune écriture dans budgets, budget_lignes, engagements", () => {
  assert.doesNotMatch(
    finSql,
    /\b(insert\s+into|update|delete\s+from|truncate|alter\s+table)\s+(only\s+)?public\.(budgets|budget_lignes|engagements)\b/i
  );
  assert.doesNotMatch(finSql, /\b(create|drop)\s+(trigger|policy)[^;]*\bon\s+public\.(budgets|budget_lignes|engagements)\b/i);
  assert.doesNotMatch(finSql, /grant[^;]*on\s+public\.(budgets|budget_lignes|engagements)\b/i);
  assert.match(finSql, /insert into public\.audit_log/);
  assert.equal((finSql.match(/insert\s+into/gi) || []).length, 1, "un seul INSERT : audit_log");
});
ok("budget suspendu respecté : engagements lus seulement si fonctionnalite_active('budget_local')", () => {
  assert.match(finSql, /fonctionnalite_active\('budget_local'\)/);
  assert.match(finSql, /engagements_suspendus/);
  assert.match(finSql, /where p_eng and/);
});
ok("mapping_comptable : RLS par commune_id, écriture maire/finances, anonymes bloqués, code_nature immuable", () => {
  assert.match(finSql, /create table if not exists public\.mapping_comptable/);
  assert.match(finSql, /unique \(commune_id, code_nature\)/);
  assert.match(finSql, /alter table public\.mapping_comptable enable row level security/);
  assert.match(finSql, /isolation_commune on public\.mapping_comptable as restrictive/);
  assert.match(finSql, /bloque_anonymes_mapping_comptable/);
  assert.match(finSql, /grant update \(compte, libelle\) on public\.mapping_comptable/);
  assert.match(finSql, /alter table public\.marches_engagements enable row level security/);
  assert.doesNotMatch(finSql, /grant[^;]*\bto anon\b/);
});
ok("CSV : séparateur « ; », CRLF, champs échappés, injection de formule neutralisée", () => {
  assert.match(finSql, /'section;reference;date;code_nature;compte;libelle;statut;montant'/);
  assert.match(finSql, /concat_ws\(';'/);
  assert.match(finSql, /chr\(13\) \|\| chr\(10\)/);
  assert.match(finSql, /left\(p, 1\) in \('=', '\+', '-', '@'/);
});
ok("reproductible : tri total + empreinte SHA-256 hors horodatage", () => {
  assert.match(finSql, /order by ord, date_ligne, reference, cle/);
  assert.match(finSql, /sha256\(convert_to\(v_donnees::text/);
  const bloc = finSql.slice(finSql.indexOf("v_donnees := jsonb_build_object"), finSql.indexOf("insert into public.audit_log"));
  assert.ok(bloc.length > 50);
  assert.doesNotMatch(bloc, /now\(\)|clock_timestamp|random/i);
});
ok("minimisation : l'export ne lit ni nom, ni citoyen_id, ni téléphone", () => {
  const corps = finSql.slice(finSql.indexOf("create or replace function private.finances_locales_lignes"));
  assert.doesNotMatch(corps, /\b[pdm]\.(nom|citoyen_id|telephone|email)\b/);
});
ok("LGEC : prérequis vérifiés à l'application, rôles, tri total, lecture seule", () => {
  assert.match(lgecSql, /prérequis absents/);
  assert.match(lgecSql, /actes_mentions_marginales/);
  assert.match(lgecSql, /signe_le/);
  assert.match(lgecSql, /v_role in\('maire','adjoint','etat_civil'\)/);
  assert.match(lgecSql, /private\.my_role\(\)/);
  assert.match(lgecSql, /is_anonymous/);
  assert.match(lgecSql, /order by a\.type_acte,a\.numero_acte,a\.id\) filter \(where a\.signe_le is not null\)/);
  assert.equal((lgecSql.match(/insert\s+into/gi) || []).length, 1, "un seul INSERT : audit_log");
  assert.doesNotMatch(lgecSql, /\b(update|delete\s+from)\s+public\./i);
  assert.match(lgecSql, /revoke all on function public\.export_registre_ec[^;]*from public,anon/);
});
ok("LGEC : identifiant_national sans GRANT colonne", () => assert.doesNotMatch(lgecSql, /grant[^;]*identifiant_national/i));
ok("registre suspendu : le bloc d'export reste cliquable (lecture seule), sans écriture", () => {
  const ec = rd("js/etat-civil.js");
  assert.match(ec, /<div class="ec-q" data-sty="pointer-events:auto"><label for="ec_xa">/);
  const i = ec.indexOf('m == "ecexp"'),
    j = ec.indexOf('m == "ecgen"', i),
    bloc = ec.slice(i, j);
  assert.match(bloc, /sb\.rpc\("export_registre_ec"/);
  assert.doesNotMatch(bloc, /\.(insert|update|delete|upsert)\(|queueAction|sb\.rpc\("(?!export_registre_ec)/);
  assert.match(ec, /\["maire", "adjoint", "etat_civil"\]\.includes\(S\.pr\)/);
});
ok("socle : fonctionnalites.js et circuit des demandes non touchés par l'export", () => {
  assert.doesNotMatch(finSql + lgecSql, /\bpublic\.(demandes|demandes_historique|suivi_tokens)\b[^;]*\b(update|insert|delete)\b/i);
});
process.exit(f ? 1 : 0);
