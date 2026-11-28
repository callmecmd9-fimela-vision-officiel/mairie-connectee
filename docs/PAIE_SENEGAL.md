# Paie municipale Sénégal : calcul automatique, manuel, Excel (2026-11-28)

- **Moteur** `js/paie-calc.js` (pur, testé) : IPRES 5,6 % / 8,4 % (plafond 432 000), régime cadres 2,4 % / 3,6 % (plafond 1 296 000), CSS 7 % + accidents 1/3/5 % (plafond 63 000), CFCE 3 %, IPM paramétrable, IR (déduction 30 % plafonnée à 900 000, barème 0 à 43 %, réduction pour charges de famille), TRIMF, traitement indiciaire (indice x point 56,43), indemnité non-fonctionnaires 70 000 (2026, exonérée). Cas de référence : net 304 000 (document) ; IR 44 950 et IPRES 23 072 (IziPaie).
- **Trois modes** sur chaque paie en brouillon : Automatique (aperçu puis « Adopter »), Manuel (saisie par ligne inchangée), Excel (modèle .xlsx, import .xlsx/.csv refusé en entier si une ligne est invalide).
- **Exports Excel (.xlsx réel, sans dépendance)** : état de paie + charges employeur + récapitulatif, toutes les paies, rémunérations. Le CSV existant est conservé.
- **Interface** `js/paie-ui.js` : profil de paie par agent, paramètres datés, détail par ligne. Branchée par encapsulation de `SUB.paie` et `SUB.remun` : `js/maire.js` n'est pas modifié ; sans ces fichiers l'écran Paie fonctionne comme avant.
- **SQL** `supabase/proposed/20261229_paie_calcul_senegal.sql` (additif, idempotent, rollback commenté) : colonnes de profil sur `remunerations`, `mode_calcul` / `detail` / `charges_employeur` sur `paie_lignes`, table `paie_parametres` (RLS maire/rh/finances, écriture par RPC), RPC `paie_appliquer_calcul` (transaction, brouillon uniquement) et `paie_parametres_enregistrer`. Non appliquée : sans elle le calcul s'applique via `paie_maj_ligne` (brut et retenues) et le détail n'est pas conservé.
- **Circuit inchangé** : préparation et validation RH, séparation des tâches (G2), ordonnancement Maire, paiement comptable.
- **Tests** : `tests/paie-calc.test.js`, `tests/paie-ui.test.js`.

## À faire
- [ ] Appliquer la migration (puis la copier dans `supabase/migrations/`) ; déployer `js/paie-calc.js`, `js/paie-ui.js`, `mairie.html`.
- [ ] Saisir le profil de paie des agents (Rémunérations > Modifier) et les paramètres (valeur du point, pension fonctionnaires, IPM).
- [ ] Formater `js/paie-calc.js` et `js/paie-ui.js` avec prettier@3.10.1 puis les retirer de `.prettierignore`.
- [ ] Faire confirmer : valeur du point (Direction de la Solde), retenue pension des fonctionnaires (taux 0 + alerte tant que non paramétré), taux IPM, assiette du régime cadres (IPRES), parts TRIMF et déduction de 30 % (DGID), exonération de l'indemnité 2026 (Finances).
