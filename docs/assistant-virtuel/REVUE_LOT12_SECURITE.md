# Lot 12 : sécurité (empreinte versionnée, fonctions publiques)

Appliqué sur Supabase (projet fimela-vision-officiel) le 5 décembre 2026. Deux migrations, ajoutives, testées dans des transactions annulées puis appliquées.

## 1. Empreinte versionnée : rotation de la clé sans perte de consentement

Problème : une seule clé `ASSISTANT_HASH_KEY`, sans version. En cas de fuite, la changer rendait tous les consentements et demandes d'agent introuvables (le STOP d'un citoyen n'aurait plus effacé son consentement : manquement RGPD / loi sénégalaise).

| Élément | Changement |
|---|---|
| Migration `20261205214557_assistant_hash_versionne.sql` | colonne `hash_version` (contacts, demandes d'agent) ; `assistant_rekey_contact` (migration atomique, numéro rechiffré, date du consentement conservée) ; `assistant_hash_versions` (suivi) ; `assistant_hash_retirer` (retrait d'une ancienne version) |
| `_shared/assistant-hash.ts` | clés `ASSISTANT_HASH_KEY` (v1) et `_V2…_V9`, version courante `ASSISTANT_HASH_VERSION` |
| Webhook | migration des lignes du citoyen **avant** STOP, limites et réponse ; en cas d'échec de migration, rien n'est traité et le citoyen est prévenu |
| Clés | 32 caractères minimum, deux versions ne peuvent pas partager la même clé : sinon réponse 500, aucune empreinte faible n'est calculée |

Aucune donnée existante modifiée (toutes les lignes sont en version 1 ; la base ne contenait aucun contact réel). Procédure : `ROTATION_CLE_HASH.md`.

Preuves : 17 contrôles SQL réels (annulés), rejeu de la migration par-dessus elle-même sans erreur, `supabase/tests/assistant_hash.sql` rejoué sur la base ; 13 contrôles Edge Functions nouveaux (rotation v1→v2, STOP après rotation, retour arrière, deux anciennes clés, échec de migration, 4 configurations refusées), tous les anciens scénarios passent toujours.

Écart relevé pendant les tests : `assistant_hash_retirer` suivi d'un contrôle dans la **même** expression SQL semblait échouer (la sous-requête lit l'instantané d'avant la suppression). Ce n'était pas un défaut de la fonction ; les tests séparent désormais les deux étapes.

## 2. Fonctions publiques (exécutables sans connexion)

Les 23 fonctions SECURITY DEFINER exécutables par `anon` ont été lues une à une pour les 9 qui touchent des données personnelles, des écritures ou l'état du système. Toutes ont `search_path` vide.

| Fonction | Constat | Décision |
|---|---|---|
| `suivi_public` | plafond seulement par référence (60/h) : avec un téléphone connu, balayage possible des ~1 million de références `FIM-AAAA-NNNNNN` | **Corrigé** (migration `20261205214804_suivi_public_limite_telephone.sql`) : 60 essais/h par téléphone, contrôlés avant la recherche. Un suivi réel avec le bon téléphone fonctionne toujours |
| `suivi_public_historique` | appelle `suivi_public` | protégé par le même correctif |
| `suivre_demande`, `suivre_demandes`, `paiement_demande` | accès par jeton aléatoire de 128 bits, ou par compte connecté propriétaire pour les anciens numéros courts | sans faille |
| `verifier_quittance`, `verifier_acte` | références aléatoires longues ; l'acte ne renvoie que les initiales | sans faille |
| `creer_signalement` | limité (10/h par IP si connue, 200/h par commune), photo vérifiée | sans faille |
| `sante` | renvoie la dernière version de migration à n'importe qui | **À décider** : utile au contrôle de déploiement, mais indique la version de votre base à un attaquant. Si aucun outil externe ne l'appelle, la retirer à `anon` |
| 13 autres (communes, tarifs, horaires, créneaux…) | informations publiques par conception | sans objet |

Sur les 160 fonctions accessibles aux seuls utilisateurs connectés, un tri automatique a isolé 20 fonctions sans contrôle apparent : toutes ont en fait un garde (`org_droit`, `org_gest`, `_garde`, `_garde_am`) hors de ce que le tri reconnaissait ; 2 sont des indicateurs publics de fonctionnalités.

## 3. Reste à faire (non traité ici)

- **Protection contre les mots de passe compromis** : à activer dans le tableau de bord Supabase (Authentication, Providers, Email) ; non modifiable par SQL.
- **Revue fonction par fonction des ~140 autres fonctions pour connectés** : le tri automatique ne prouve pas que chaque garde est correct. À faire avec un jeu de tests par rôle.
- **Empreintes de téléphone dans les compteurs** (`private.limites_debit`, comme `suivi_tokens`) : SHA-256 non salé de 9 chiffres, donc retrouvable par force brute si cette table fuit. Elle est purgée chaque nuit (03h50) et n'est pas exposée par l'API. Pour aller plus loin : HMAC avec une clé en Vault.
- **Rotation de `ASSISTANT_ENC_KEY`** : le format `v1:` la permet, aucun outil de migration n'est écrit.
- **Non vérifié** : aucun déploiement des Edge Functions, aucun appel réel à Meta ; les tests Edge Functions tournent sur un faux client Supabase.
