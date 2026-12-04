# Audit de sécurité de la base, 04/12/2026

Périmètre : projet `aiqegpijisspankpkwfj`. Contrôles de Supabase, droits sur tables, vues, fonctions et stockage, règles RLS, fonctions appelables sans connexion.
Méthode : lecture de la base, puis chaque correctif testé en production dans une transaction annulée avant d'être appliqué.

## Corrigé le 03/12 (migration 20261203140000)
| Constat | Gravité | Correctif |
|---|---|---|
| `anon` et `authenticated` avaient TRUNCATE, TRIGGER, REFERENCES sur 21 tables. TRUNCATE ignore la RLS : tout utilisateur connecté (citoyens anonymes compris) pouvait vider ces tables | Haute | Droits retirés ; les tables futures ne les reçoivent pas (vérifié en production) |
| Budget : lignes modifiables après le vote, engagements modifiables à tout statut, pas de contrôle de crédit | Haute (module suspendu) | Gardes ajoutées, voir CHANGELOG |

## Corrigé le 04/12 (migration 20261204090000)
| Constat | Gravité | Correctif |
|---|---|---|
| `suivi_public(numéro, téléphone)` : numéro séquentiel et téléphone de 9 chiffres devinables ; seul un `pg_sleep` freinait chaque essai, et les essais parallèles ne sont pas freinés | Moyenne | 60 appels par dossier et par heure, vérifiés avant le test du téléphone (vérifié : bloqué même avec le bon téléphone une fois la limite atteinte) |
| Bucket public `signalements-photos` : `image/*` autorisé, donc un SVG pouvait être déposé sous un nom .jpg | Moyenne | `image/webp` et `image/jpeg` seulement (l'application n'envoie rien d'autre) |
| Envoi anonyme de photos sans quota : épuisement possible du stockage | Moyenne | 20 envois par heure et par adresse IP connue (vérifié : le 21e est refusé) |
| Tables de journal : droits UPDATE et DELETE présents (bloqués seulement par l'absence de politique) | Basse | Droits retirés ; journal en ajout seulement |

## Contrôlé, aucun problème
- Toutes les tables publiques ont la RLS ; les 7 tables sans politique sont volontairement fermées (service_role seul).
- `profiles`, `communes`, `platform_admins`, `citoyens` : écriture réservée aux bons rôles, comptes anonymes bloqués.
- Fonctions appelables sans connexion (23) : lecture publique de la commune ; références de paiement et de dossier de 128 bits (non devinables) ; `verifier_*` ne renvoient que des champs masqués ou publics.
- Fonctions réservées aux agents : chaque fonction vérifie le rôle (`_garde_am`, `org_gest`, `ec_acteur`, `mairie_role_ok`, `org_droit`).
- Vues : toutes en `security_invoker`, aucune lisible par `anon` sauf via les fonctions de suivi.
- Stockage : les buckets sont privés sauf `icones-pwa` et `signalements-photos` (publics par conception) ; politiques par commune et par rôle.

## Non corrigé, à décider
| Constat | Pourquoi |
|---|---|
| Protection contre les mots de passe compromis (HaveIBeenPwned) désactivée | Réglage Supabase Auth réservé au plan Pro ; à activer avec le passage en Pro |
| Connexions anonymes activées (129 politiques en tiennent compte) | Voulu : les citoyens se servent sans compte. Chaque politique bloque déjà les anonymes là où c'est nécessaire |
| `sante()` renvoie la version de migration à tout visiteur | Voulu : sert la page d'état et la surveillance. Information peu sensible |
| Lecture de `documents-delivres` par tout agent de la commune, y compris rh et finances | Choix métier : à restreindre seulement si la mairie le demande |
| Droits par défaut des tables créées par `supabase_admin` (tableau de bord) | Non couverts par la migration : créer les tables par migration, pas par le tableau de bord |
