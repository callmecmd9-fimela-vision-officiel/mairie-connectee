# Correspondance dépôt ↔ historique de production (relevé en lecture seule le 2026-11-22, projet aiqegpijisspankpkwfj)
Les migrations du dépôt sont **appliquées en production** (le ZIP MAJ16 les croyait en attente), y compris 20261202001600 à 20261202002000 (appliquées le 2026-11-26 ; relevé complété le 2026-11-26). Ne rien rejouer.

| Fichier du dépôt | Version en production | État |
|---|---|---|
| 20261119070000_security_null_mfa_guards.sql | 20261120225404 (+ 20261121054301, même nom) | appliquée |
| 20261119090000_ia_usage_atomic_reservations.sql | 20261120225413 | appliquée |
| proposed/20261121_drop_duplicate_communes_slug_index.sql | 20261121070621 | appliquée |
| 20261120100000_roles_admin_mairie_separation.sql | 20261121071218 | appliquée |
| 20261121090000_org_role_droit_set_admin_mairie.sql | 20261121075006 | appliquée |
| 20261121091000_org_kpi_v2.sql | 20261121075015 | appliquée |
| 20261121100000_saas_modifier_commune.sql | 20261121102045 | appliquée |
| 20261121110000_saas_archiver_supprimer_commune.sql | 20261121111607 | appliquée |
| 20261121120000_admin_mairie_perimetre.sql | 20261121191340 | appliquée |
| 20261121130228_org_modele_toutes_mairies.sql | 20261121130228 | appliquée (récupérée de la production le 2026-11-22, absente du ZIP MAJ16) |
| 20261121130836_nettoyage_doublon_trigger_org_seed.sql | 20261121130836 | appliquée (idem) |
| proposed/20261121_push_notifications.sql | 20261121130610 | appliquée (code d'envoi non déployé : `push-send` absent) |
| proposed/20261121_sms_outbox.sql | 20261121130621 | appliquée (SMS inactifs par commune) |
| proposed/20261121_sms_triggers.sql | 20261121130628 | appliquée |
| 20261122081303_perf_fk_indexes_et_initplan_restrictives.sql | 20261122081303 | **appliquée le 2026-11-22** (7 index de clés étrangères, 2 policies RESTRICTIVE en `(select auth.jwt())`) |
| 20261123090000_politique_mot_de_passe_30_jours.sql | 20261122214824 | **appliquée le 2026-11-22** après test en transaction annulée (17 comptes suivis, RLS active, `anon` sans accès ; `js/mdp-policy.js` à déployer pour activer l'alerte) |
| 20261123120000_admin_mairie_actif_vers_admin_commune.sql | 20261123084211 | **appliquée le 2026-11-23** (déclencheur : admin_mairie activé avec commune → super_admin de sa commune ; testé en transaction annulée) |
| proposed/20261123_agent_photo_badge.sql | 20261123125215 | **appliquée le 2026-11-23** (colonne `personnel.photo`, bucket privé `agents-photos` + 4 politiques, RPC `org_sa_agent_photo_set`, `org_sa_organigramme` expose la photo ; vérifiée : `anon` sans accès) |
| 20261128120100_communes_geo.sql | 20261202000000 | **appliquée** (objets vérifiés en lecture seule le 2026-11-25 : colonnes géographiques, `communes_geo_chk` ; 5 communes sur 6 renseignées) ; inscrite a posteriori dans l'historique |
| 20261128120200_lot9_budget.sql | 20261202000100 | **appliquée** (tables `budgets`, `budget_lignes`, `engagements`, RLS et politiques vérifiées) ; inscrite a posteriori |
| 20261128120300_lot10_marches.sql | 20261202000200 | **appliquée** (`plan_passation`, `marches_avenants`, `ordres_service`, colonnes `marches.plan_id/reference/type_marche`) ; inscrite a posteriori |
| 20261128120400_lot11_gouvernance.sql | 20261202000300 | **appliquée** (`votes_deliberations`, statuts conseillers/présences, trigger `sync_statut_presence`) ; inscrite a posteriori |
| 20261128120500_lot12_patrimoine.sql | 20261202000400 | **appliquée** (`patrimoine_biens`, `patrimoine_entretiens`, `patrimoine_inventaires`) ; inscrite a posteriori |
| 20261128120600_lot13_services_territoriaux.sql | 20261202000500 | **appliquée** (`territoire_infrastructures`, `territoire_actions`) ; inscrite a posteriori |
| 20261128120700_p0_rpc_valider_paiement.sql | 20261202000600 | **appliquée le 2026-11-25 en SQL direct** (RPC `valider_paiement_especes` + table `paiements_validations` + étape 2 : politique `ptx_staff_upd` supprimée et droit UPDATE direct retiré à `authenticated`). Version inscrite dans l'historique Supabase le 2026-11-25. |
| 20261128120800_p0_rls_paiements.sql | 20261202000700 | **appliquée le 2026-11-25 en SQL direct** (garde-fou : politique restrictive `ptx_update_interdit_api`, retrait des droits UPDATE niveau colonne, contrôle final). Version inscrite dans l'historique Supabase le 2026-11-25. |
| 20261128120900_p0_revoke_paiements.sql | 20261202000800 | **appliquée le 2026-11-25 en SQL direct** (`paiements_taxes` : DELETE, TRUNCATE, REFERENCES, TRIGGER retirés à `authenticated`, tout retiré à `anon` ; mêmes retraits d'écriture sur les autres tables financières si elles existent ; contrôle final). Version inscrite dans l'historique Supabase le 2026-11-25. |
| 20261128121000_p0_triggers_machines_etats.sql | 20261202000900 | **appliquée (constaté le 2026-11-25 : triggers `trg_p0_*` actifs ; la version en production laisse passer tout rôle autre que anon / authenticated)** (triggers BEFORE sur `votes_deliberations`, `deliberations`, `budgets`, `marches` : machines à états verrouillées côté base). À appliquer après adaptation des écrans qui insèrent des délibérations en `adoptee` (`js/deliberations.js`, `js/actions.js`) et des écrans marchés qui changent le statut librement. |
| 20261128121100_p1_rls_engagements_secretariat.sql | 20261202001000 | **appliquée le 2026-11-25** (vérifiée en base) (politique `engagements_creation` : INSERT étendu de `maire`, `finances` à `maire`, `finances`, `secretariat` ; idempotente, update/delete inchangés). Alignée sur le bouton « Nouvel engagement » de `js/budget.js`. |
| 20261128121200_p1_gouvernance_fixes.sql | 20261202001100 | **appliquée le 2026-11-25** (vérifiée en base) (`conseillers.user_id` + index unique par commune ; rôle `conseiller` dans `profiles_role_check` ; lecture RLS `conseillers` (maire, adjoint, conseiller) ; lecture `deliberations` / `sessions_conseil` pour `conseiller` ; `votes_deliberations` : lecture et INSERT ouverts à `adjoint` et `conseiller` (sa propre fiche uniquement) ; table ajoutée à la publication `supabase_realtime`). Alignée sur `js/deliberations.js` v20261125.2. |
| 20261128121300_p1_rpc_cloture_deliberation.sql | 20261202001200 | **appliquée le 2026-11-25** (vérifiée en base) (RPC `public.cloturer_deliberation(p_id uuid)` SECURITY DEFINER, propriétaire `postgres` : maire actif de la commune, statut `projet`, décompte recalculé en base, `adoptee` si Pour > Contre sinon `rejetee`, exception si aucun vote ; passe le trigger de `20261202000900` sans `session_replication_role` ; EXECUTE réservé à `authenticated`). Utilisée par `js/deliberations.js` v20261125.4. |
| 20261128121400_p1_patrimoine_geolocalisation.sql | 20261202001300 | **appliquée le 2026-11-25** (vérifiée en base) (colonnes facultatives `patrimoine_biens.latitude` / `longitude` numeric(9,6) + CHECK de bornes WGS84 ; idempotente). Utilisée par `js/patrimoine.js` v20261125.2 (le front fonctionne sans : coordonnées envoyées seulement si saisies). |
| 20261128121500_p1_services_geo.sql | 20261202001400 | **appliquée le 2026-11-25** (vérifiée en base : PostgreSQL 17, colonnes et contraintes présentes) (`territoire_infrastructures.latitude` / `longitude` + CHECK WGS84 ; `budget_ligne_id` sur `territoire_infrastructures` et `territoire_actions`, FK composite `(budget_ligne_id, commune_id)` → `budget_lignes`, `ON DELETE SET NULL (budget_ligne_id)` (PostgreSQL 15+) ; idempotente). Utilisée par `js/services_territoire.js` v20261205.2 (front compatible sans : champs envoyés seulement si saisis). |
| 20261128121600_p1_fix_paiements_taxes_citoyen_fk.sql | 20261202001500 | **appliquée le 2026-11-25** (vérifiée en base) (FK `paiements_taxes.citoyen_id` : `profiles(id)` → `auth.users(id)` ON DELETE SET NULL ; corrige l'échec d'`encaisser_demande` pour les citoyens à compte anonyme sans profil). |
| 20261128121700_p1_suivi_demandes.sql | 20261126002748 | **appliquée le 2026-11-26** (vérifiée en base, `VERIFY_ALL.sql`) (`num_suivi` (trigger + séquence), `montant_du`, `lieu_retrait`, table `suivi_tokens`, vue `v_suivi_public`, RPC `suivi_public`). Enregistrée dans l'historique Supabase sous la version `20261126002748` (horodatage d'application), et non sous la version du dépôt. |
| 20261128121800_p1_workflow_demandes.sql | 20261126003110 | **appliquée le 2026-11-26** (vérifiée en base, `VERIFY_ALL.sql`) (statuts du circuit, table `registre_retraits`, triggers `trg_demandes_paye_check` et `trg_demandes_retire_check` ; aucune table `demandes_historique` : l'historique reste `demande_historique` (trigger `hist_demande`, non modifié)). Enregistrée dans l'historique Supabase sous la version `20261126003110` (horodatage d'application), et non sous la version du dépôt. |
| 20261128121900_p1_rpc_encaisser_demande.sql | 20261126003242 | **appliquée le 2026-11-26** (vérifiée en base, `VERIFY_ALL.sql`) (colonnes `paiements_taxes.num_quittance` / `agent_id` / `ref_recu`, table `quittances`, RPC `encaisser_demande(uuid, numeric, text, text)` (surcharge ; l'ancienne `encaisser_demande(uuid)` est conservée) ; dépend de 001600 et 001700). Enregistrée dans l'historique Supabase sous la version `20261126003242` (horodatage d'application), et non sous la version du dépôt. |
| 20261128122000_p1_rpc_retirer_demande.sql | 20261126003342 | **appliquée le 2026-11-26** (vérifiée en base, `VERIFY_ALL.sql`) (RPC `retirer_demande(uuid, text, text)` ; dépend de 001700). Enregistrée dans l'historique Supabase sous la version `20261126003342` (horodatage d'application), et non sous la version du dépôt. |
| 20261128122100_p1_rls_demandes_guichet.sql | 20261126003436 | **appliquée le 2026-11-26** (vérifiée en base, `VERIFY_ALL.sql`) (politique SELECT `demandes_guichet` sur `demandes` (finances, secretariat, agent, maire, toute la commune) ; `demandes_personnel` inchangée ; pas de politique sur `demande_historique` (couverte par `hist_lecture`) ; dépend de 001700). Enregistrée dans l'historique Supabase sous la version `20261126003436` (horodatage d'application), et non sous la version du dépôt. |
| 20261128122200_lot15_fiscalite_locale.sql | 20261126205349 | **appliquée le 2026-11-26** (tables `contribuables`, `taxes_locales`, `roles_imposition`, `occupations_domaine_public` avec RLS ; `quittances.role_id` ; RPC `generer_role_imposition`, `payer_role_imposition`). Enregistrée sous l'horodatage d'application. |
| 20261128122300_fix_rls_demandes_citoyen.sql | 20261126205357 | **appliquée le 2026-11-26** (`demandes_citoyen` : citoyen = ses propres demandes ; `anon` sans accès ; politique restrictive `demandes_select_non_anonyme` ; purge des lectures permissives non prévues). Contrôlé : `anon` ne lit pas `demandes`. |
| 20261128122400_lot16_citoyen_taxes.sql | 20261126205415 | **appliquée le 2026-11-26** (`contribuables.user_id` + garde, `reference_avis`, séquence `avis_taxe_num_seq`, `private.mes_contribuables`, RPC `mes_roles_imposition`, `initier_paiement_taxe`, `payer_role_imposition` étendue). |
| 20261128122500_lot17_paiement_mobile.sql | 20261126205505 | **appliquée le 2026-11-26** (`parametres_paiement_communes` sans accès API, RPC citoyen `initier_paiement_en_ligne` / `statut_paiement_en_ligne` / `modes_paiement_commune`, RPC `service_role` `confirmer_paiement_mobile` / `echouer_paiement_mobile` / `definir_parametres_paiement` / `lire_parametres_paiement` / `resoudre_reference_taxe`). Contrôlé : `authenticated` et `anon` ne peuvent pas confirmer un paiement. **Reste à faire** : déployer l'Edge Function `paiement-webhook`, définir le secret `PAIEMENT_ENC_KEY`, enregistrer les paramètres de chaque commune. |
| 20261128122600_lot18_citoyen_rpc_par_tel.sql | — | **PROPOSÉE, non appliquée** (RPC `mes_roles_imposition_par_tel`, `mes_demandes_par_tel`, helpers `private.tel_verifie_hash` / `tel_est_le_mien`) ; prérequis lots 16 et RLS demandes |
| proposed/20261124_signalements_insertion_multitenant.sql | 20261127093004 | **appliquée le 2026-11-27** (RPC `creer_signalement` SECURITY DEFINER ; politique INSERT directe de `signalements_citoyens` supprimée et INSERT retiré à `anon`/`authenticated` ; politique restrictive `signalements_photos_commune_active` sur `storage.objects`). Contrôlé en base : 0 politique INSERT, EXECUTE `anon`/`authenticated`. |
| proposed/20261202_signalements_carte_publique.sql | 20261127093009 | **appliquée le 2026-11-27** (RPC `signalements_carte`, sans description ni photo ; EXECUTE `anon`/`authenticated`). |
| proposed/20261123_admin_mairie_mfa_serveur.sql | — | **NON appliquée volontairement** (`_garde_am` sans exigence aal2 en production) : conditionnée au déploiement du front MFA et à l'enrôlement de chaque admin municipal. |
| 20261128122600_lot18_citoyen_rpc_par_tel.sql, 20261128122700_photo_profil_utilisateur.sql | absentes de l'historique | Objets présents en base au 2026-11-27 (`mes_demandes_par_tel`, `mes_roles_imposition_par_tel`, `private.tel_est_le_mien`, `mon_profil_photo`, `sa_profils_photos`, `sa_set_profil_photo`, `profiles.photo`) : ne pas rejouer. |
| 20261207 / 20261208 / 20261209 (proposed/) | 20261207 / 20261208 / 20261209 | **appliquées le 2026-11-27** : voir docs/migrations/LOT2.md. |

Les instructions des migrations appliquées ont été compactées par l'outil d'application (tailles différentes) : ne pas comparer octet par octet.

## Edge Functions en production (relevé 2026-11-22)
admin-comptes v10, bright-worker v4 (inerte, conservé), ia-texte v9, purge-pieces v2 (`verify_jwt=false`, secret vérifié par RPC), **sa-admin v18** (activation : e-mail confirmé par le super admin ; rôle `conseiller` autorisé, redéployée le 2026-11-25), **saas-admin v4**. `push-send` et `sms-dispatch` : non déployées. Les sources du dépôt de `sa-admin` et `saas-admin` portent les mêmes marqueurs fonctionnels que les versions déployées (admin_mairie, `affecter_admin_mairie`, `saas_preparer_admin_mairie`, `org_sync_user_affectations`).


| 20261128123300_interrupteur_fonctionnalites.sql | — | **objets constatés en production le 2026-11-28 (absente de l'historique ; ne pas rejouer sans comparaison)** (suspension registre état civil [lecture seule] et budget ; OBFiLoc/GFILOC, ANEC). |
| 20261128123400_demandes_presence_requise.sql | — | **objets constatés en production le 2026-11-28 (absente de l'historique ; ne pas rejouer sans comparaison)** (présence requise + documents à apporter ; suivre_demande, v_suivi_public). |
| 20261128122800_export_lgec_registre_ec.sql | — | **Rejouable** (export_registre_ec, identifiant_national ; objets déjà appliqués en production le 2026-11-27 via « export_lgec_registre_ec » ; prérequis signature/rectification vérifiés à l'application). |
| 20261128123500_historique_acteur_role.sql | 20261128102621 | **appliquée le 2026-11-28** (`demande_historique.acteur_role`, `hist_demande`, `suivre_demande`, `suivi_public_historique`). |
| 20261128123600_conformite_donnees_personnelles.sql | — | **PROPOSÉE, non appliquée** (consentements, exporter_mes_donnees / supprimer_mes_donnees, durees_conservation + purge-conservation). |
| 20261128123700_demarches_renvoi_esenegal.sql | 20261128102628 | **appliquée le 2026-11-28** (`demarches.relevee_etat` false par défaut, `lien_externe` limité à https://…e-senegal.sn ; `demarches_commune` expose les 2 colonnes, lien seulement si activé) ; test `tests/postgres/demarches-esenegal-lien.sh`. |
| 20261128123800_cimetieres_concessions.sql | — | **PROPOSÉE, non appliquée** (cimetières et concessions, RLS par commune ; état « expirée » dérivé de date_fin). |
| 20261128123900_registre_foncier.sql | — | **PROPOSÉE, non appliquée** (tables `parcelles`, `affectations_foncieres` ; FK vers `patrimoine_biens` et `deliberations` ; trigger : délibération adoptée obligatoire ; RLS lecture maire/adjoint/agent, écriture maire/adjoint). |
| 20261128124000_registre_arretes.sql | — | **PROPOSÉE, non appliquée** (table `arretes` + `acte_type`, numérotation par commune et année sous verrou `private.arrete_prochain_numero`, RPC `arrete_signer` / `arrete_publier` / `verifier_arrete`, réseau « Mairie » ajouté à `publications_reseau_check`) ; test `tests/postgres/arretes-numerotation-concurrence.sh`. |
| 20261128124100_comptable_rapprochement_caisse.sql | — | **PROPOSÉE, non appliquée** (rôle `comptable` dans `profiles_role_check` ; table `rapprochements_caisse` (écart et total attendu calculés par le serveur, validation par RPC `valider_rapprochement_caisse` réservée au comptable, validé = immuable) ; lecture des encaissements par le comptable ; politiques restrictives d'écriture sur demandes / taxes ; retrait de la branche `comptable` de `encaisser_demande`). Redéployer `sa-admin` (rôle `comptable`). Test : `tests/postgres/comptable-rapprochement-integration.sh`. |
| 20261128124200_sante_publique.sql | 20261128102630 | **appliquée le 2026-11-28** (RPC publique `sante()` → `{ok, version}` pour `status.html` ; réutilise les gardes de 20261118161657). |
| 20261128124300_transmissions_legalite.sql | — | **PROPOSÉE, non appliquée** (transmissions_legalite : délibérations → représentant de l'État, AR, exécutoire seulement avec AR ; délai d'alerte dans parametres_systeme, valeur à valider par un juriste ; budget et arrêtés exclus). |
| 20261128124400_collecte_dechets.sql | — | **PROPOSÉE, non appliquée** (points de collecte, tournées, lien signalement → point ; RLS par commune, statut de tournée par l'agent). |
| 20261128124500_export_finances_locales.sql | — | **PROPOSÉE, non appliquée** (export_finances_locales JSON + CSV en lecture seule, mapping_comptable, marches_engagements ; engagements non lus tant que budget_local est suspendu). |
| 20261128124600_ussd_limite_debit.sql | 20261128102633 | **appliquée le 2026-11-28** (Edge Function `ussd` : `ussd_limite` compteur par empreinte de MSISDN, `ussd_info_mairie` ; `service_role` uniquement ; `suivi_public` inchangée). **Reste à faire** : appliquer, déployer `ussd` (`--no-verify-jwt`), définir `USSD_GATEWAY_SECRET` et `USSD_COMMUNES`. |
| 20261128124700_marches_droits_de_place.sql | — | **PROPOSÉE, non appliquée** (marches_communaux, emplacements, droits_place ; RLS commune maire/agent/finances ; RPC generer_droit_place / annuler_droit_place / occupants_possibles ; le droit est un rôle d'imposition (taxe « marche »), paiement citoyen existant inchangé). |
| 20261128124800_securite_revoke_fonctions_internes.sql | 20261128102029 | **appliquée le 2026-11-28** (correctif de sécurité ; ne pas rejouer en production). |
| 20261128124900_securite_comptes_desactives.sql | 20261128102329 | **appliquée le 2026-11-28** (correctif de sécurité ; ne pas rejouer en production). |

## Renumérotation P1 (2026-11-28) — versions futures ramenées au 28/11
Historique réaligné en lecture/écriture sur supabase_migrations uniquement (aucune structure SQL modifiée). Les noms de fichiers ci-dessus utilisent déjà la nouvelle version ; la colonne « Version en production » d'origine peut afficher l'ancienne.

| Ancienne version prod | Nouvelle version prod | Nom |
|---|---|---|
| 20261202000000 | 20261128120100 | communes_geo |
| 20261202000100 | 20261128120200 | lot9_budget |
| 20261202000200 | 20261128120300 | lot10_marches |
| 20261202000300 | 20261128120400 | lot11_gouvernance |
| 20261202000400 | 20261128120500 | lot12_patrimoine |
| 20261202000500 | 20261128120600 | lot13_services_territoriaux |
| 20261202000600 | 20261128120700 | p0_rpc_valider_paiement |
| 20261202000700 | 20261128120800 | p0_rls_paiements |
| 20261202000800 | 20261128120900 | p0_revoke_paiements |
| 20261202000900 | 20261128121000 | p0_triggers_machines_etats |
| 20261202001000 | 20261128121100 | p1_rls_engagements_secretariat |
| 20261202001100 | 20261128121200 | p1_gouvernance_fixes |
| 20261202001200 | 20261128121300 | p1_rpc_cloture_deliberation |
| 20261202001300 | 20261128121400 | p1_patrimoine_geolocalisation |
| 20261202001400 | 20261128121500 | p1_services_geo |
| 20261202001500 | 20261128121600 | p1_fix_paiements_taxes_citoyen_fk |
| 20261202001600 | 20261128121700 | p1_suivi_demandes |
| 20261202001700 | 20261128121800 | p1_workflow_demandes |
| 20261202001800 | 20261128121900 | p1_rpc_encaisser_demande |
| 20261202001900 | 20261128122000 | p1_rpc_retirer_demande |
| 20261202002000 | 20261128122100 | p1_rls_demandes_guichet |
| 20261203000200 | 20261128122200 | lot15_fiscalite_locale |
| 20261203000300 | 20261128122300 | fix_rls_demandes_citoyen |
| 20261203000400 | 20261128122400 | lot16_citoyen_taxes |
| 20261203000500 | 20261128122500 | lot17_paiement_mobile |
| 20261204000100 | 20261128122600 | lot18_citoyen_rpc_par_tel |
| 20261204000200 | 20261128122700 | photo_profil_utilisateur |
| 20261206000100 | 20261128122800 | export_lgec_registre_ec |
| 20261207 | 20261128122900 | budget_conseil |
| 20261208 | 20261128123000 | marches_fiscalite |
| 20261209 | 20261128123100 | urbanisme |
| 20261209000100 | 20261128123200 | notifications_realtime |
| 20261210000100 | 20261128123300 | interrupteur_fonctionnalites |
| 20261210000200 | 20261128123400 | demandes_presence_requise |
| 20261210000300 | 20261128123500 | historique_acteur_role |
| 20261211000100 | 20261128123600 | conformite_donnees_personnelles |
| 20261211000200 | 20261128123700 | demarches_renvoi_esenegal |
| 20261211000300 | 20261128123800 | cimetieres_concessions |
| 20261211000400 | 20261128123900 | registre_foncier |
| 20261211000500 | 20261128124000 | registre_arretes |
| 20261211000600 | 20261128124100 | comptable_rapprochement_caisse |
| 20261211000700 | 20261128124200 | sante_publique |
| 20261212000100 | 20261128124300 | transmissions_legalite |
| 20261212000200 | 20261128124400 | collecte_dechets |
| 20261213000100 | 20261128124500 | export_finances_locales |
| 20261214000100 | 20261128124600 | ussd_limite_debit |
| 20261215000100 | 20261128124700 | marches_droits_de_place |
| 20261216000100 | 20261128124800 | securite_revoke_fonctions_internes |
| 20261216000200 | 20261128124900 | securite_comptes_desactives |

## Lots P3 à P8 (appliqués le 2026-11-29, voir docs/APPLICATION_MIGRATIONS_2026-11-29.md)

| Fichier du dépôt | Version en production | État |
|---|---|---|
| 20261128130000_p3_onboarding_communes_base.sql | 20261128130000 | **appliquée le 2026-11-29** (fiche + 2 paramètres pour 4 communes) |
| 20261128130100_p3_onboarding_communes_catalogue.sql | 20261128130100 | **appliquée le 2026-11-29** (16 démarches inactives par commune ; Fimela inchangée) |
| 20261128131000_p4_regie_recettes.sql | 20261128131000 | **appliquée le 2026-11-29** (régie ; garde inactive tant que `regie_obligatoire` n'est pas activée) |
| 20261128132000_p5_durcissement_grants.sql | 20261128132000 | **appliquée le 2026-11-29** (privilèges par défaut + limiteur de débit ; 22 RPC `anon` inchangées) |
| proposed/20261128132100_p5_limitation_debit_signalement.sql | — | **PROPOSÉE, non appliquée volontairement** (P5b : décision requise sur la clé du limiteur si l'en-tête IP est absent) ; reste dans proposed/ |
| 20261128140000_p7_declencheurs_sms_push.sql | 20261128140000 | **appliquée le 2026-11-29** (cron sms-dispatch + trigger push, inertes : aucun secret Vault) |
| 20261128141000_p8_etat_civil_suivi.sql | 20261128141000 | **appliquée le 2026-11-29** (4 tables en RLS, alertes désactivées) |
| 20261205092333_assistant_virtuel_commune.sql | 20261205092333 | **appliquée le 2026-12-05** (assistant virtuel : socle (tables, RLS, Vault, purge)) |
| 20261205092344_assistant_virtuel_durcissement.sql | 20261205092344 | **appliquée le 2026-12-05** (assistant virtuel : durcissement (droits de colonnes, quota, journal d'erreurs, pg_cron)) |
| 20261205092350_assistant_virtuel_corrections.sql | 20261205092350 | **appliquée le 2026-12-05** (assistant virtuel : corrections) |
| 20261205092356_assistant_menu_code_reserve.sql | 20261205092356 | **appliquée le 2026-12-05** (assistant virtuel : code de menu réservé) |
| 20261205092419_assistant_consentement_notifications.sql | 20261205092419 | **appliquée le 2026-12-05** (assistant virtuel : consentement et notifications) |
| 20261205092438_assistant_agent.sql | 20261205092438 | **appliquée le 2026-12-05** (assistant virtuel : reprise par un agent) |
| 20261205092444_assistant_stats.sql | 20261205092444 | **appliquée le 2026-12-05** (assistant virtuel : statistiques) |
| 20261205092447_assistant_droits_minimaux.sql | 20261205092447 | **appliquée le 2026-12-05** (assistant virtuel : droits minimaux) |
| 20261205092519_assistant_lot10_revue.sql | 20261205092519 | **appliquée le 2026-12-05** (assistant virtuel : revue d'expert (autorisation éditeur, contraintes, index, audit)) |
| 20261205154026_assistant_trigger_demandes.sql | 20261205154026 | **appliquée le 2026-12-05** (assistant virtuel : déclencheur sur demandes (file de notifications ; inerte tant qu'aucune commune n'active)) |
| 20261205171454_assistant_idempotence.sql | 20261205171454 | **appliquée le 2026-12-05** (assistant virtuel : idempotence (messages Meta rejoués, envois, quotas)) |
| 20261205180000_assistant_set_updated_at_search_path.sql | (version attribuée à l'application) | **appliquée le 2026-12-05** (assistant virtuel : chemin de recherche fixé sur le déclencheur d'horodatage) |
| 20261205190000_assistant_rdv.sql | (version attribuée à l'application) | **appliquée le 2026-12-05** (assistant virtuel lot 11 : prise de rendez-vous par WhatsApp, RPC serveur) |
| 20261205190100_assistant_menu_action_check_complete.sql | (version attribuée à l'application) | **appliquée le 2026-12-05** (assistant virtuel lot 11 : contrainte des actions complète + nettoyage des brouillons) |
| 20261205212451_assistant_idempotence_2.sql | 20261205212451 | **appliquée le 2026-12-05** (assistant virtuel lot 12 : idempotence (suite)) |
| 20261205212714_assistant_idempotence_3_vault.sql | 20261205212714 | **appliquée le 2026-12-05** (assistant virtuel lot 12 : idempotence : secrets du Vault) |
| 20261205213108_assistant_durcissement_final.sql | 20261205213108 | **appliquée le 2026-12-05** (assistant virtuel lot 12 : durcissement final) |
| 20261205214557_assistant_hash_versionne.sql | 20261205214557 | **appliquée le 2026-12-05** (assistant virtuel lot 12 : empreinte versionnée (rotation de la clé sans perte de consentement)) |
| 20261205214804_suivi_public_limite_telephone.sql | 20261205214804 | **appliquée le 2026-12-05** (assistant virtuel lot 12 : suivi public : plafond par téléphone) |
| 20261206090000_assistant_langues_wolof.sql | (version attribuée à l'application) | **appliquée le 2026-12-06** (assistant virtuel lot 13 : langue par conversation, colonnes wolof, wolof désactivé par défaut) |
| 20261206100000_assistant_demarrer_demande.sql | (version attribuée à l'application) | **appliquée le 2026-12-06** (assistant virtuel lot 14 : démarrer une demande par WhatsApp, 3 RPC serveur, action DEMANDE, purge des brouillons) |
| 20261206120000_assistant_consultation_taxes.sql | (version attribuée à l'application) | **appliquée le 2026-12-06** (assistant virtuel lot 15 : consultation des taxes à payer, lecture seule, action TAXES) |
| 20261211090000_numero_suivi_court_citoyen.sql | — | **appliquée le 2026-12-11 en production (fimela-vision-officiel)** : numéro de suivi court FIM-AAAA-NNNNNN affiché au citoyen (dépôt, « Mes demandes », notifications, SMS) ; rétro-remplissage des num_suivi manquants ; RPC demande_num_court et demande_numero_par_suivi. `numero` (secret long) inchangé |
| 20261211120000_revoke_fonctions_trigger_private.sql | 20261211011447 | **appliquée le 2026-12-11 en production (fimela-vision-officiel)** : retire EXECUTE (public, anon, authenticated) sur les fonctions de trigger du schéma private (10 étaient ouvertes ; contrôle après application : 0) ; idempotente |
| 20261211150000_suivi_public_telephone_contact.sql | 20261211040218 | **appliquée le 2026-12-11 en production (fimela-vision-officiel)** : suivi_public accepte aussi le téléphone saisi au dépôt (demandes.contact, s'il ressemble à un numéro) en plus de demandes.telephone ; mêmes plafonds de débit ; idempotente. Testée en transaction annulée avant application (numéro de contact accepté, faux numéro et e-mail refusés) ; SECURITY DEFINER, search_path vide et droits conservés |
| 20261211160000_demande_telephone_obligatoire.sql | 20261211031611 | **appliquée le 2026-12-11 en production (fimela-vision-officiel)** : creer_demande refuse toute demande sans téléphone valide (9 à 15 chiffres, erreur « Téléphone requis ») ; signature et droits inchangés ; idempotente |
| 20261211170000_rdv_telephone_obligatoire.sql | 20261211031619 | **appliquée le 2026-12-11 en production (fimela-vision-officiel)** : creer_rdv refuse toute demande de rendez-vous sans téléphone valide (9 à 15 chiffres, erreur « Téléphone requis ») ; signature et droits inchangés ; idempotente |
| 20261211180000_demande_telephone_guichet.sql | 20261211031623 | **appliquée le 2026-12-11 en production (fimela-vision-officiel)** : déclencheur AFTER INSERT trg_demandes_telephone_obligatoire sur demandes ; refuse une insertion DIRECTE (rôles authenticated/anon, ex. guichet) sans téléphone valide dans contact ou telephone (« Téléphone requis », 23514) ; RPC SECURITY DEFINER, service_role et mises à jour non concernés ; idempotente |
| 20261211190000_assistant_chat_limiter.sql | 20261212004236 | **appliquée le 2026-12-12 en production (fimela-vision-officiel)** : public.assistant_chat_limiter (service_role uniquement) → private.limiter, pour l'Edge Function assistant-chat ; aucune table, aucune donnée. |
| 20261211200000_securite_audit_immuable_et_finances.sql | 20261212004311 | **appliquée le 2026-12-12 en production (fimela-vision-officiel)** : plus d'écriture directe dans audit_log/journal_audit/platform_audit ; ces journaux et paiements_validations en ajout seul (UPDATE/DELETE direct/TRUNCATE refusés, cascade permise) ; limitation de débit sur valider_paiement_especes (20/min) et encaisser_especes (30/min) ; séparation des tâches optionnelle (parametres_systeme « separation_taches_paiements », désactivée). |
| 20261212010000_numero_suivi_sans_depassement.sql | 20261212063554 | **appliquée le 2026-12-12 en production (fimela-vision-officiel)** : le numéro de suivi FIM-AAAA-NNNNNN ne tronque plus au-delà de 999 999 (lpad coupait à 6 caractères => doublons => création de demandes impossible) ; format inchangé jusqu'à 999 999, puis 7 chiffres ou plus ; suivi_public et assistant_suivi acceptent 6 à 9 chiffres. |
| 20261212020000_numeros_sans_troncature.sql | 20261212071546 | **appliquée le 2026-12-12 en production** : quittances, avis de taxe, régie, factures SaaS, actes, courriers, documents, dossiers, sessions, instructions, projets utilisent `private.num_fmt` (plus de troncature au-delà de la largeur du lpad). Formats inchangés sous la limite. |
| 20261213100000_module_sunutaxe.sql | 20261213185246 | **appliquée le 2026-12-13 en production, module activé sur Fimela** : module optionnel SunuTaxe (tables `commune_modules`, `st_*`, RPC `st_*`, `saas_module_set`). |
| 20261213200000_saas_modules_liste.sql | appliquée | **appliquée en production le 2026-12-13** : `saas_modules_liste()` (lecture des modules par commune, compte plateforme + MFA), pour le bouton SunuTaxe de l'espace SaaS. |
| 20261213300000_marches_conformite.sql | appliquée | **appliquée en production le 2026-12-14** : `marches_plan_publication`, `marches_plan_publication_set`, `marches_controle_conformite` (arrêté 7119). Testée en transaction annulée. |
| 20261214100000_messagerie_interne.sql | appliquée | **appliquée en production le 2026-12-14** : colonnes `groupe_id`/`groupe_libelle` sur `messages`, RPC `messagerie_annuaire` et `messagerie_envoyer`, politique d'insertion resserrée, notification adaptée. Testée en transaction annulée. |
| 20261214200000_visite_guidee.sql | appliquée | **appliquée en production le 2026-12-14** : table `visite_guidee` (lecture de sa propre ligne) et RPC `visite_guidee_marquer`, pour la visite guidée de première connexion. |

- `20261215090000_signalements_naissances_deces.sql` : appliquée en production le 2026-12-14 (migration `signalements_naissances_deces`).
- `20261215100000_signalements_ec_multicommune_statut.sql` : appliquée en production le 2026-12-14 : unicité des relais par (commune, téléphone) au lieu de globale, connexion mobile par numéro + code, refus des signalements pour les communes suspendues ou résiliées. Testée en transaction annulée.
- `20261215110000_signalements_ec_durcissement.sql` : appliquée en production le 2026-12-14 : « Ajouter le relais » réactive un relais désactivé de la même commune avec un nouveau code, et connexion mobile à temps de réponse constant (plus de déduction des numéros enregistrés). Testée en transaction annulée.
- `20261215120000_signalements_ec_suivi_alertes.sql` : **proposée, en attente de « applique »** : notification du personnel de l'état civil à chaque signalement, journal d'audit, statut sans retour en arrière (sauf maire) avec auteur et date, téléphone du contact contrôlé. Testée en transaction annulée.
- `20261215144652_mairie_lexicon_role_management.sql` : **appliquée en production le 2026-12-15** : hiérarchie stricte `lex_admin` / `lex_manager`, contrôle du rattachement du profil à la commune, répertoire des profils exposé par RPC au seul administrateur de la commune, affectations immuables avec révocation logique et protection du dernier administrateur actif.
- `20261215144707_mairie_lexicon_security_hardening.sql` : **appliquée en production le 2026-12-15** : exigence AAL2 pour `lex_admin`, compteur transactionnel atomique par commune, garde-fous de désactivation/transfert des profils, `search_path` vide pour les fonctions privilégiées et refus des sessions anonymes.
- `20261215150947_mairie_lexicon_contribution_status_serialization.sql` : **appliquée en production le 2026-12-15** : recalcul des anciennes et nouvelles cibles sur INSERT/UPDATE/DELETE, verrou transactionnel `FOR NO KEY UPDATE` compatible avec les verrous de clé étrangère, et sérialisation des validations concurrentes sans interblocage.

## MAIRIE LEXICON — migration 1/5 : appliquée en production le 2026-12-16

| Fichier | Version enregistrée en production |
| --- | --- |
| `20261216090000_lexicon_variant_kind_inflected.sql` | `20261216070029` |
| `20261216090100_lexicon_scope_model.sql` | `20261216070125` |

Ne pas lancer `supabase db push` : ces fichiers seraient considérés comme non appliqués.
Retour arrière : `supabase/rollback/20261216090100_lexicon_scope_model.down.sql`.

## MAIRIE LEXICON — migration 2/5 : PROPOSÉE, non appliquée

`20261217000000_lexicon_governance_circuit.sql`.
Retour arrière : `supabase/rollback/20261217000000_lexicon_governance_circuit.down.sql`.
À faire avant application : sauvegarde dont la restauration a été testée, autorisation explicite du propriétaire.
- `20261216093155_ai_runtime_rls.sql` : **appliquée en production le 2026-12-16 sur demande explicite** : 6 tables `ai_*` vides, RLS, anonymes bloqués, tables service sans droit client, purge pg_cron des sessions. Testée sur PostgreSQL jetable.
- `20261217010000_lexicon_lookup_search.sql` : **appliquée en production le 2026-12-17** (active pg_trgm et unaccent). Testée sur PostgreSQL jetable et rejouée en transaction annulée en production.
- `20261217020000_ai_eval_test_split_lock.sql` : **appliquée en production le 2026-12-17**. Testée sur PostgreSQL jetable.
- `20261218090000_kb_articles.sql` : **appliquée en production le 2026-12-18** (base de connaissances kb_*). Testée sur PostgreSQL jetable.

## Relevé du 2026-12-25 (lecture seule)

- `20261220061111_assistant_chat_outils.sql` : **appliquée en production**. Copie placée dans `migrations/` ; la proposition reste dans `proposed/`.
- `20261225015004_assistant_voix_interrupteur.sql` : **appliquée en production** (interrupteur `assistant_voix`, suspendu). SQL recopié depuis l'historique Supabase. Lu par `js/assistant-voix.js` (bouton « Parler » masqué tant que suspendu), à partir de la prochaine publication du front.
- `20261225030433_lexicon_interrupteur.sql` : **appliquée le 2026-12-25** (interrupteur `lexicon`, suspendu). Retour arrière dans `rollback/`.
- `20261225130000_encaisser_demande_finances_seules.sql` : **appliquée en production le 2026-12-25** par l’éditeur SQL, sans ligne dans l’historique Supabase (encaissement réservé aux finances).
- `20261226061505_actes_delivres_organigramme_personnel_seul.sql` : **appliquée en production le 2026-12-26** (version `20261226061505`). Actes délivrés et organigramme fermés aux citoyens. Retour arrière : supabase/rollback/.
- `20261227002836_dossiers_clos_lecture_seule.sql` : **appliquée en production le 2026-12-27** (version `20261227002836`). Retour arrière dans `rollback/`.

## Relevé du 2026-12-28 (lecture seule)

Comparaison de l'historique Supabase (244 versions) avec supabase/migrations/. Rien n'a été appliqué ni modifié en base.

- Copies ajoutées, déjà appliquées en production : `20261225205333_delivrance_en_ligne_suspendue.sql`, `20261225205346_cdp_formalites.sql`, `20261225215304_securite_mdp_statuts_aal2_photos_personnel.sql`, `20261227234524_delivrance_par_commune.sql`, `20261216120000_lex_has_role_aal2_admin_only.sql`, `20261216121000_lex_retirer_lecture_anon.sql`.
- `20261227234524_delivrance_par_commune.sql` : appliquée le 2026-12-27 avec l'interrupteur plateforme ouvert et **aucune commune activée** (chaque admin de mairie active la sienne, avec double authentification et la référence de l'accord de l'État).
- 41 fichiers portent la même migration que la base sous un autre horodatage (date prévue dans le fichier, date réelle d'application dans la base) : ils sont appliqués. Ne pas lancer `supabase db push`.
- Les lots marqués « PROPOSÉE, non appliquée » plus haut sont en réalité présents en base (objets vérifiés le 2026-12-28) : conformité des données personnelles (consentements, durées de conservation, export et suppression), cimetières et concessions, registre foncier, arrêtés, rapprochement de caisse, transmissions au contrôle de légalité, collecte des déchets, export des finances locales, droits de place, accès par téléphone (lot 18) et MFA serveur de l'admin de mairie.
- Seule non-application volontaire : `proposed/20261128132100_p5_limitation_debit_signalement.sql` (décision requise sur la clé du limiteur).
