'use strict';

const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const migrationDir = path.join(root, 'supabase', 'migrations');
const manifestPath = path.join(migrationDir, 'recovered-history-manifest.json');
const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

assert.equal(manifest.count, 81, 'the captured Supabase history must contain 81 migrations');
assert.equal(manifest.migrations.length, manifest.count, 'manifest count mismatch');

const versions = new Set();
const historicalFiles = new Set();

for (const item of manifest.migrations) {
  assert.ok(item.version.length === 14 && [...item.version].every(c => c >= '0' && c <= '9'), `invalid migration version: ${item.version}`);
  assert.equal(item.file, `${item.version}_${item.name}.sql`);
  assert.ok(!versions.has(item.version), `duplicate migration version: ${item.version}`);
  versions.add(item.version);
  historicalFiles.add(item.file);

  const filePath = path.join(migrationDir, item.file);
  assert.ok(fs.existsSync(filePath), `missing recovered migration: ${item.file}`);
  const bytes = fs.readFileSync(filePath);
  assert.equal(bytes.length, item.bytes, `byte length mismatch: ${item.file}`);
  assert.equal(
    crypto.createHash('md5').update(bytes).digest('hex'),
    item.md5,
    `database-history checksum mismatch: ${item.file}`
  );
}

const pendingFiles = [
  // Droits du lexique : appliqués en production hors historique le 2026-12-16 (état revérifié le 2026-12-28).
  '20261216120000_lex_has_role_aal2_admin_only.sql',
  '20261216121000_lex_retirer_lecture_anon.sql',
  // Délivrance en ligne par commune : appliquée en production le 2026-12-27.
  '20261227234524_delivrance_par_commune.sql',
  // Sécurité mots de passe, statuts, aal2, photos du personnel : appliquée en production le 2026-12-25.
  '20261225215304_securite_mdp_statuts_aal2_photos_personnel.sql',
  // Suivi des formalités CDP : appliquée en production le 2026-12-25.
  '20261225205346_cdp_formalites.sql',
  // Délivrance en ligne suspendue par défaut : appliquée en production le 2026-12-25.
  '20261225205333_delivrance_en_ligne_suspendue.sql',
  // Durée propre aux pièces jointes (3 mois) : appliquée en production le 2026-12-28.
  '20261228113824_conservation_pieces_jointes.sql',
  // Dossiers clos en lecture seule : appliquée en production le 2026-12-27.
  '20261227002836_dossiers_clos_lecture_seule.sql',
  // Actes délivrés et organigramme fermés aux citoyens : appliquée en production le 2026-12-26.
  '20261226061505_actes_delivres_organigramme_personnel_seul.sql',
  '20261218090000_kb_articles.sql',
  '20261217010000_lexicon_lookup_search.sql',
  '20261217020000_ai_eval_test_split_lock.sql',
  '20261216093155_ai_runtime_rls.sql',
  '20261119070000_security_null_mfa_guards.sql',
  '20261119090000_ia_usage_atomic_reservations.sql',
  '20261120100000_roles_admin_mairie_separation.sql',
  '20261121090000_org_role_droit_set_admin_mairie.sql',
  '20261121091000_org_kpi_v2.sql',
  '20261121100000_saas_modifier_commune.sql',
  '20261121110000_saas_archiver_supprimer_commune.sql',
  '20261121120000_admin_mairie_perimetre.sql',
  // Appliquées en production et récupérées en lecture seule le 2026-11-22 (absentes du ZIP MAJ16) :
  '20261121130228_org_modele_toutes_mairies.sql',
  '20261121130836_nettoyage_doublon_trigger_org_seed.sql',
  '20261122081303_perf_fk_indexes_et_initplan_restrictives.sql',
  '20261122135230_bucket_icones_pwa_public.sql',
  // Politique de mot de passe 30 jours (2026-11-23) : appliquée en production le 2026-11-22 (version 20261122214824).
  '20261123090000_politique_mot_de_passe_30_jours.sql',
  // Admins de mairie activés = super_admin de leur commune (2026-11-23) : appliquée en production (version 20261123084211).
  '20261123120000_admin_mairie_actif_vers_admin_commune.sql',
  // LOT A (2026-12-02) : socle géographique des communes — appliquée en production (objets vérifiés), enregistrée dans l'historique sous cette version.
  '20261128120100_communes_geo.sql',
  // P3, P4, P5, P7, P8 (2026-11-29) : appliquées en production, enregistrées dans l'historique Supabase sous ces mêmes versions.
  '20261128130000_p3_onboarding_communes_base.sql',
  '20261128130100_p3_onboarding_communes_catalogue.sql',
  '20261128131000_p4_regie_recettes.sql',
  '20261128132000_p5_durcissement_grants.sql',
  '20261128140000_p7_declencheurs_sms_push.sql',
  '20261128141000_p8_etat_civil_suivi.sql',
  '20261128132100_p5_limitation_debit_signalement.sql',
  '20261129181505_signalements_photos_policy_via_fonction.sql',
  '20261129190523_purge_limites_debit_cron.sql',
  // LOTS 9 à 13 (2026-12-02) : appliquées en production (objets vérifiés) et enregistrées dans l'historique Supabase sous ces mêmes versions.
  '20261128120200_lot9_budget.sql',
  '20261128120300_lot10_marches.sql',
  '20261128120400_lot11_gouvernance.sql',
  '20261128120500_lot12_patrimoine.sql',
  '20261128120600_lot13_services_territoriaux.sql',
  // P0 paiements (2026-11-25) : RPC valider_paiement_especes — appliquée en production en SQL direct, version inscrite dans l'historique.
  '20261128120700_p0_rpc_valider_paiement.sql',
  // P0 paiements (2026-11-25) : garde-fou RLS (UPDATE direct interdit à l'API) — appliquée en production en SQL direct.
  '20261128120800_p0_rls_paiements.sql',
  // P0 paiements (2026-11-25) : retrait DELETE/TRUNCATE/REFERENCES/TRIGGER (authenticated) et de tout droit (anon) — appliquée en production en SQL direct.
  '20261128120900_p0_revoke_paiements.sql',
  // P0 machines à états (2026-11-25) : triggers votes_deliberations / deliberations / budgets / marches — PROPOSÉE, non appliquée en production.
  '20261128121000_p0_triggers_machines_etats.sql',
  // P1 budget (2026-11-25) : politique RLS engagements_creation étendue au rôle secretariat — PROPOSÉE, non appliquée en production.
  '20261128121100_p1_rls_engagements_secretariat.sql',
  // P1 gouvernance (2026-11-25) : conseillers.user_id, rôle conseiller, RLS vote adjoint/conseiller, Realtime — PROPOSÉE, non appliquée en production.
  '20261128121200_p1_gouvernance_fixes.sql',
  // P1 gouvernance (2026-11-25) : RPC cloturer_deliberation (SECURITY DEFINER) — PROPOSÉE, non appliquée en production.
  '20261128121300_p1_rpc_cloture_deliberation.sql',
  // P1 patrimoine (2026-11-25) : biens.latitude / longitude — appliquée en production le 2026-11-25.
  '20261128121400_p1_patrimoine_geolocalisation.sql',
  // P1 services territoriaux (2026-11-25) : latitude / longitude + budget_ligne_id — appliquée en production le 2026-11-25.
  '20261128121500_p1_services_geo.sql',
  // P1 paiements (2026-11-25) : FK paiements_taxes.citoyen_id -> auth.users (encaissement guichet) — appliquée en production le 2026-11-25.
  '20261128121600_p1_fix_paiements_taxes_citoyen_fk.sql',
  // P1 suivi anonyme des demandes (2026-11-25) : num_suivi, suivi_tokens, v_suivi_public, RPC suivi_public — proposed (PROPOSÉE, non appliquée).
  '20261128121700_p1_suivi_demandes.sql',
  // P1 circuit des demandes (2026-11-25) : statuts, demandes_historique, registre_retraits, gardes de transition — proposed (PROPOSÉE, non appliquée).
  '20261128121800_p1_workflow_demandes.sql',
  // P1 circuit des demandes (2026-11-25) : RPC encaisser_demande (quittance QUIT-YYYY-NNNNNN) — proposed (PROPOSÉE, non appliquée).
  '20261128121900_p1_rpc_encaisser_demande.sql',
  // P1 circuit des demandes (2026-11-25) : RPC retirer_demande (registre des retraits) — proposed (PROPOSÉE, non appliquée).
  '20261128122000_p1_rpc_retirer_demande.sql',
  // P1 guichet (2026-11-25) : politiques SELECT demandes_guichet / demandes_historique_guichet (finances, secretariat, agent, maire) — proposed (PROPOSÉE, non appliquée).
  '20261128122100_p1_rls_demandes_guichet.sql',
  // LOT 15 : fiscalité locale et domaine public — appliquée en production le 2026-11-26.
  '20261128122200_lot15_fiscalite_locale.sql',
  // P0 sécurité (2026-11-26) : RLS demandes — demandes_citoyen (citoyen_id = auth.uid()), anon sans accès, purge des politiques de lecture non prévues — appliquée en production le 2026-11-26.
  '20261128122300_fix_rls_demandes_citoyen.sql',
  // LOT 16 : « Mes Taxes » citoyen — appliquée en production le 2026-11-26.
  '20261128122400_lot16_citoyen_taxes.sql',
  // LOT 17 : paiement mobile Wave / Orange Money (webhook, RPC confirmer_paiement_mobile) — appliquée en production le 2026-11-26.
  '20261128122500_lot17_paiement_mobile.sql',
  // LOT 18 : « Mon Espace » — RPC mes_roles_imposition_par_tel / mes_demandes_par_tel (téléphone vérifié par SMS) — PROPOSÉE, non appliquée.
  '20261128122600_lot18_citoyen_rpc_par_tel.sql',
  // Photo par utilisateur (profiles.photo, RPC sa_set_profil_photo / sa_profils_photos / mon_profil_photo) — PROPOSÉE, non appliquée.
  '20261128122700_photo_profil_utilisateur.sql',
  // Realtime des notifications (2026-11-27) : publication notifications / citoyen_notifications — PROPOSÉE, non appliquée.
  '20261128123200_notifications_realtime.sql',
  // Interrupteur réversible de fonctionnalités (registre état civil, budget) — PROPOSÉE, non appliquée.
  '20261128123300_interrupteur_fonctionnalites.sql',
  // Présence requise en mairie + documents à apporter — PROPOSÉE, non appliquée.
  '20261128123400_demandes_presence_requise.sql',
  // Interopérabilité en lecture seule (2026-11-28) : export du registre pour l'ANEC (reprise corrigée de proposed/20261206_export_lgec.sql, déjà appliquée en production le 2026-11-27) — rejouable.
  '20261128122800_export_lgec_registre_ec.sql',
  // Historique citoyen : acteur (rôle ou service) — PROPOSÉE, non appliquée.
  '20261128123500_historique_acteur_role.sql',
  // Conformité données personnelles (consentements, export / suppression du compte, durées de conservation + purge) — PROPOSÉE, non appliquée.
  '20261128123600_conformite_donnees_personnelles.sql',
  // Renvoi optionnel vers e-senegal.sn (demarches.relevee_etat, lien_externe) — PROPOSÉE, non appliquée.
  '20261128123700_demarches_renvoi_esenegal.sql',
  // Module Cimetières (cimetieres, concessions, RLS commune) — PROPOSÉE, non appliquée.
  '20261128123800_cimetieres_concessions.sql',
  // Registre foncier communal (parcelles, affectations_foncieres ; FK patrimoine_biens et deliberations) — PROPOSÉE, non appliquée.
  '20261128123900_registre_foncier.sql',
  // Registre des arrêtés (table arretes, numérotation sous verrou, RPC signer/publier/vérifier) — PROPOSÉE, non appliquée.
  '20261128124000_registre_arretes.sql',
  // Séparation ordonnateur / comptable (2026-11-28) : rôle comptable, rapprochements_caisse, gardes — PROPOSÉE, non appliquée.
  '20261128124100_comptable_rapprochement_caisse.sql',
  // Exploitation : RPC publique sante() {ok, version} pour status.html — PROPOSÉE, non appliquée.
  '20261128124200_sante_publique.sql',
  // Transmission des délibérations au représentant de l'État (contrôle de légalité) — PROPOSÉE, non appliquée.
  '20261128124300_transmissions_legalite.sql',
  // Module Collecte des déchets (points_collecte, tournees, signalements_points, RLS commune) — PROPOSÉE, non appliquée.
  '20261128124400_collecte_dechets.sql',
  // Interopérabilité en lecture seule : export_finances_locales (recettes, marchés, engagements issus des marchés), mapping_comptable, marches_engagements — PROPOSÉE, non appliquée.
  '20261128124500_export_finances_locales.sql',
  // Suivi de demande par USSD (Edge Function ussd) : limitation de débit par MSISDN (ussd_limite) + coordonnées de la mairie (ussd_info_mairie) — PROPOSÉE, non appliquée.
  '20261128124600_ussd_limite_debit.sql',
  // Marchés communaux, emplacements et droits de place (droit = rôle d'imposition existant, aucune nouvelle caisse) — PROPOSÉE, non appliquée.
  '20261128124700_marches_droits_de_place.sql',
  // Sécurité (2026-11-28) : fonctions internes fermées à l'API — appliquée en production (version 20261128102029).
  '20261128124800_securite_revoke_fonctions_internes.sql',
  // Sécurité (2026-11-28) : comptes désactivés bloqués — appliquée en production (version 20261128102329).
  '20261128124900_securite_comptes_desactives.sql',
  // Historique réaligné (P1, 2026-11-28) : versions prod sans fichier jusque-là, récupérées (sources proposed/, production-ready/ ou export prod).
  '20261121054301_security_null_mfa_guards.sql',
  '20261121070621_drop_duplicate_communes_slug_index.sql',
  '20261121130610_push_notifications.sql',
  '20261121130621_sms_outbox.sql',
  '20261121130628_sms_triggers.sql',
  '20261123125215_agent_photo_badge.sql',
  '20261127093004_signalements_insertion_multitenant.sql',
  '20261127093009_signalements_carte_publique.sql',
  '20261128104554_perf_rls_initplan_auth_et_index_doublon.sql',
  '20261128104602_perf_index_cles_etrangeres_manquants.sql',
  '20261128111655_encaisser_demande_message_finances.sql',
  '20261128122900_budget_conseil.sql',
  '20261128123000_marches_fiscalite.sql',
  '20261128123100_urbanisme.sql',
  // Interrupteur du paiement en ligne par mairie (saas_paiements_communes, saas_paiement_set) — PROPOSÉE, non appliquée.
  '20261130210000_saas_paiement_interrupteur.sql',
  '20261201120000_rapports_bug.sql',
  '20261202090000_rapports_bug_purge_planifiee.sql',
  '20261202150000_saas_paliers_tarifaires.sql',
  '20261203100000_connecteurs_etat.sql',
  '20261203120000_corriger_accents_fonctions_purge.sql',
  '20261203140000_budget_integrite_et_droits_truncate.sql',
  '20261204090000_audit_securite_durcissement.sql',
  '20261204100000_retirer_droits_dangereux_nouvelles_tables.sql',
  '20261205090000_suivi_public_message_mairie.sql',
  '20261205092333_assistant_virtuel_commune.sql',
  '20261205092344_assistant_virtuel_durcissement.sql',
  '20261205092350_assistant_virtuel_corrections.sql',
  '20261205092356_assistant_menu_code_reserve.sql',
  '20261205092419_assistant_consentement_notifications.sql',
  '20261205092438_assistant_agent.sql',
  '20261205092444_assistant_stats.sql',
  '20261205092447_assistant_droits_minimaux.sql',
  '20261205092519_assistant_lot10_revue.sql',
  '20261205154026_assistant_trigger_demandes.sql',
  '20261205171454_assistant_idempotence.sql',
  '20261205180000_assistant_set_updated_at_search_path.sql',
  '20261205190000_assistant_rdv.sql',
  '20261205190100_assistant_menu_action_check_complete.sql',
  '20261205212451_assistant_idempotence_2.sql',
  '20261205212714_assistant_idempotence_3_vault.sql',
  '20261205213108_assistant_durcissement_final.sql',
  '20261205214557_assistant_hash_versionne.sql',
  '20261205214804_suivi_public_limite_telephone.sql',
  '20261206090000_assistant_langues_wolof.sql',
  '20261206100000_assistant_demarrer_demande.sql',
  '20261206120000_assistant_consultation_taxes.sql',
  '20261211090000_numero_suivi_court_citoyen.sql',
  '20261211120000_revoke_fonctions_trigger_private.sql',
  '20261211150000_suivi_public_telephone_contact.sql',
  '20261211160000_demande_telephone_obligatoire.sql',
  '20261211170000_rdv_telephone_obligatoire.sql',
  '20261211180000_demande_telephone_guichet.sql',
  '20261211190000_assistant_chat_limiter.sql',
  '20261211200000_securite_audit_immuable_et_finances.sql',
  '20261212010000_numero_suivi_sans_depassement.sql',
  '20261212020000_numeros_sans_troncature.sql',
  '20261213100000_module_sunutaxe.sql',
  '20261213200000_saas_modules_liste.sql',
  '20261213300000_marches_conformite.sql',
  '20261214100000_messagerie_interne.sql',
  '20261214200000_visite_guidee.sql',
  '20261215090000_signalements_naissances_deces.sql',
  '20261215100000_signalements_ec_multicommune_statut.sql',
  '20261215110000_signalements_ec_durcissement.sql',
  '20261215120000_signalements_ec_suivi_alertes.sql',
  // MAIRIE LEXICON — migrations appliquées en production ; versions exactes du journal Supabase.
  '20261215144652_mairie_lexicon_role_management.sql',
  '20261215144707_mairie_lexicon_security_hardening.sql',
  // MAIRIE LEXICON — recalcul concurrent des validations, appliquée en production sous la version 20261215150947.
  '20261215150947_mairie_lexicon_contribution_status_serialization.sql',
  // MAIRIE LEXICON — migration 1/5 (portée globale/communale, localités, relations, règles) — PROPOSÉE, non appliquée.
  '20261216090000_lexicon_variant_kind_inflected.sql',
  '20261216090100_lexicon_scope_model.sql',
  // MAIRIE LEXICON — circuit de gouvernance, PROPOSÉE, non appliquée.
  '20261217000000_lexicon_governance_circuit.sql',
  // Appliquées en production, SQL relu dans le journal Supabase le 2026-12-25.
  '20261220061111_assistant_chat_outils.sql',
  '20261225015004_assistant_voix_interrupteur.sql',
  '20261225030433_lexicon_interrupteur.sql',
  // Appliquées en production le 2026-12-25 (SQL relu avant application).
  '20261225105335_transparence.sql',
  '20261225105341_transparence_maire.sql',
  '20261225110001_comptes_annuels.sql',
  '20261225110002_types_taxes_locales.sql',
  '20261225110003_paie_calcul_senegal.sql',
  // Durcissement des RPC publiques (relais, transparence) — appliquée en production le 2026-12-25.
  '20261225115713_durcissement_rpc_publiques.sql',
  // Double authentification exigée côté serveur pour admin_mairie — appliquée en production le 2026-12-25.
  '20261225121906_admin_mairie_mfa_serveur.sql',
  // Encaissement des demandes réservé aux finances — appliquée en production le 2026-12-25 (éditeur SQL).
  '20261225130000_encaisser_demande_finances_seules.sql',
  '20261229011948_rdv_etat_civil_et_alertes_personnel.sql',
  '20261229012221_alertes_mairie.sql',
  '20261229084010_alertes_encaissement_et_courrier_secretariat.sql',
];
const actualSqlFiles = fs.readdirSync(migrationDir).filter(name => name.endsWith('.sql')).sort();
const expectedSqlFiles = [...historicalFiles, ...pendingFiles].sort();
assert.deepEqual(actualSqlFiles, expectedSqlFiles, 'unexpected or missing SQL migration files');

console.log(`PASS: ${manifest.count} recovered migration sources match Supabase history checksums; ${pendingFiles.length} post-capture migrations (applied in production or proposed, see PRODUCTION_VERSION_MAP.md) remain separate.`);
