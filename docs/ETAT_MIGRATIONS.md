# État des migrations de `supabase/proposed`

Contrôle en lecture seule de la production (projet `aiqegpijisspankpkwfj`) le 28/12/2026.

**Ce que « objets présents » veut dire :** les tables, vues, fonctions et colonnes créées par le fichier existent. Le contenu des fonctions, les règles d’accès, les déclencheurs, les index et les données ne sont pas comparés.

| Fichier | État |
|---|---|
| `20261121_drop_duplicate_communes_slug_index.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261121_push_notifications.sql` | objets présents |
| `20261121_sms_outbox.sql` | objets présents |
| `20261121_sms_triggers.sql` | objets présents |
| `20261123_agent_photo_badge.sql` | objets présents |
| `20261123_lot7_infos.sql` | objets présents |
| `20261124_paiements_taxes_portail_fiscal.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261124_signalements_back_office_mairie.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261124_signalements_insertion_multitenant.sql` | objets présents |
| `20261125_demarches_paiements_quittances.sql` | objets présents |
| `20261126_lot4_circuits_administratifs.sql` | objets présents |
| `20261127_lot5_etat_civil.sql` | objets présents |
| `20261128130000_p3_onboarding_communes_base.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261128130100_p3_onboarding_communes_catalogue.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261128131000_p4_regie_recettes.sql` | objets présents |
| `20261128132000_p5_durcissement_grants.sql` | objets présents |
| `20261128132100_p5_limitation_debit_signalement.sql` | objets présents |
| `20261128140000_p7_declencheurs_sms_push.sql` | objets présents |
| `20261128141000_p8_etat_civil_suivi.sql` | objets présents |
| `20261128_lot6_notifications.sql` | objets présents |
| `20261129_lot7_portail_fiscal.sql` | objets présents |
| `20261130000000_purge_donnees_test.sql` | objets présents |
| `20261130_lot8_paiements_rls_durcissement.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261201_demandes_vues_multi_appareils.sql` | objets présents |
| `20261202_signalements_carte_publique.sql` | objets présents |
| `20261206_export_lgec.sql` | objets présents |
| `20261207_budget_conseil.sql` | objets présents |
| `20261208_marches_fiscalite.sql` | objets présents |
| `20261209_urbanisme.sql` | objets présents |
| `20261210_fix_garde_demande_rpc_delivrance.sql` | objets présents |
| `20261220_assistant_chat_outils.sql` | objets présents |
| `20261225210000_suspension_telechargement_documents.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261225_comptes_annuels.sql` | objets présents |
| `20261225_securite_mdp_photos.sql` | objets présents |
| `20261225_types_taxes_locales.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261226_transparence.sql` | objets présents |
| `20261227_transparence_maire.sql` | objets présents |
| `20261229_paie_calcul_senegal.sql` | objets présents |
| `20261230_cdp_formalites.sql` | objets présents |
| `20261230_delivrance_en_ligne_suspendue.sql` | non vérifié (aucun objet contrôlable ici) |
| `20261231_delivrance_par_commune.sql` | objets présents |

Note : depuis le 27/12/2026, l’interrupteur `delivrance_en_ligne` est de nouveau suspendu à la main. Rejouer `20261231_delivrance_par_commune.sql` le rouvrirait.
