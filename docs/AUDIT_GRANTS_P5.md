# Audit des grants SECURITY DEFINER — P5 (29/11/2026)

Lecture seule sur la prod (`aiqegpijisspankpkwfj`) : uniquement des SELECT sur les catalogues. **Rien n'a été appliqué.**
Contrôles rejouables : `supabase/VERIFY_GRANTS_P5.sql`. SQL proposé : `supabase/proposed/20261128132000_p5_durcissement_grants.sql` et `…132100_p5_limitation_debit_signalement.sql`. Test : `tests/postgres/p5-grants-integration.sh` (PostgreSQL 16 jetable, 19 contrôles OK).

## 1. Répartition (205 fonctions SECURITY DEFINER du schéma public)

| Exposition | Nb | Constat |
|---|---|---|
| exécutables par `anon` | 22 | détail § 2 |
| `authenticated` seul | 140 | gardes présents partout (§ 3), 1 exception réelle |
| `service_role` / interne seul | 43 | OK |
| via pseudo-rôle PUBLIC | 0 | OK |
| sans `search_path` figé | 0 | OK |

## 2. Les 22 RPC `anon`

| RPC | Écrit ? | Portée commune | Fuite de données | Débit | Verdict |
|---|---|---|---|---|---|
| actualites, demarches_commune, identite_commune, infos_commune, portail_commune, projets_publics, tarifs_commune, planning_rdv, creneaux_rdv, commune_par_slug, commune_par_hote | non | slug + statut essai/actif (+ `limit` sur 2) | contenu public uniquement | aucune | OK |
| signalements_carte | non | slug + statut | id, catégorie, GPS, date (pas de description) ; 1000 lignes max | aucune | OK, volontairement public |
| suivre_demande, suivre_demandes, paiement_demande | non | slug + jeton 32 hex (128 bits) ou propriétaire (`auth.uid`) | statut, réponse, montant ; énumération impossible | aucune | OK |
| verifier_acte | non | référence 10-60 car. | nom masqué (initiales) | aucune | OK |
| verifier_arrete | non | UUID complet | objet de l'arrêté signé/publié | aucune | OK |
| **verifier_quittance** | non | référence `QT-` + 32 hex (128 bits) | **nom complet du payeur + montant** | aucune | Acceptable, à masquer comme `verifier_acte` (P5 lot 2) |
| suivi_public, suivi_public_historique | non | n° `FIM-AAAA-NNNNNN` (10^6) + hash 9 chiffres du tél. | statut du dossier | `pg_sleep(0,5)` seulement, contournable en parallèle | **Risque moyen** : pas de plafond par dossier |
| **creer_signalement** | **oui** | slug + statut ; photo limitée au dossier de la commune | — | **aucune** | **Risque moyen : spam illimité** |
| sante | non | — | version max des migrations | aucune | Faible ; utilisée par `js/status.js`, à conserver |

## 3. Les 183 autres

| Constat | Détail | Action |
|---|---|---|
| Garde-fou présent | Les 140 `authenticated` passent par `private.pgarde`, `_garde_am`, `org_gest`, `mairie_role_ok`, `my_role/my_commune` ou un contrôle `profiles` inline (relus : `arrete_publier`, `signer_acte`, `rectifier_acte`, `generer_copie_acte`, `definir_tarif`, `supprimer_tarif`) | rien |
| Sans contrôle de rôle, bénin | `fonctionnalite_active`, `fonctionnalites_suspendues` (drapeaux de la plateforme) | rien |
| **Ancienne surcharge `encaisser_demande(p_demande uuid)`** | Exécutable par `authenticated` : rôles maire / finances / secretariat / agent, **pas de contrôle du montant, ni du statut `a_payer`, ni quittance `QUIT-`**. **Contourne le plafond de la régie (P4).** Encore appelée par `js/paiements-demandes.js` (l. 146 et 202) | Migrer le JS vers la surcharge à 4 arguments (ou `encaisser_especes`), puis `REVOKE` (bloc C commenté) |
| Défaut dangereux | `pg_default_acl` donne EXECUTE à `anon` + PUBLIC sur toute nouvelle fonction créée par `postgres` | SQL A : défauts durcis |
| Anonymes connectés | `creer_demande`, `creer_rdv`, `choisir_paiement_demande`, `completer_demande` exigent `auth.uid()` mais aucun plafond par utilisateur ; une session anonyme suffit | limiteur (SQL B) à brancher, lot suivant |
| À confirmer hors SQL | 33 fonctions `private` exécutables par `authenticated` : sans risque tant que `private` n'est pas dans « Exposed schemas » (Réglages → API) | vérification dans le tableau de bord |

## 4. SQL proposé (non appliqué)

| Fichier | Contenu | Destructif ? |
|---|---|---|
| `…132000_p5_durcissement_grants.sql` | A : défauts `postgres` sans anon/PUBLIC (existantes inchangées) · B : `private.limites_debit`, `private.limiter()`, `private.cle_appelant()`, `private.purger_limites_debit()` · C : REVOKE de l'ancienne surcharge, **commenté** | non |
| `…132100_p5_limitation_debit_signalement.sql` | `creer_signalement` : corps identique à la prod + 10/h par IP, 200/h par commune | non (CREATE OR REPLACE) |

REVOKE proposé (bloc C, après migration JS) :
```sql
revoke execute on function public.encaisser_demande(uuid) from authenticated;
```

## 5. Points d'attention

- **Défauts** : ne couvre que le rôle `postgres`. Une fonction créée depuis l'éditeur SQL du tableau de bord (rôle `supabase_admin`) garde l'ancien comportement.
- **Futures RPC anon** : un `grant execute … to anon` explicite deviendra obligatoire dans la migration.
- **IP** : lue dans `cf-connecting-ip` puis `x-real-ip`. Sans en-tête, la clé est `inconnu` et la limite devient globale : à vérifier sur la passerelle réelle avant application.
- **`suivi_public` non modifié** : la fonction est `STABLE`, y écrire un compteur la rendrait `VOLATILE` et casserait `suivi_public_historique` (qui l'appelle en `STABLE`). Le plafond par dossier (ex. 20 essais/h sur le numéro) demande de passer les deux en `VOLATILE` : lot séparé.
- **Compromis du plafond par dossier** : un tiers peut bloquer le suivi d'un citoyen en martelant son numéro. Seuils à valider.
- **Purge** : brancher `private.purger_limites_debit()` aux 3 crons de purge existants après accord.
