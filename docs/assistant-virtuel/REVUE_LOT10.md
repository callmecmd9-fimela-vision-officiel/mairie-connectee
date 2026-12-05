# Assistant virtuel : revue d'expert et lot 10

Revue complète du zip (8 migrations, 3 Edge Functions, interface, tests) face à la vidéo (menu « switch case », WhatsApp, n8n en 3 workflows) et à la documentation Meta / Supabase en vigueur au 5 décembre 2026.

Verdict : la base est solide (isolation par commune, Vault, signature HMAC, consentement, STOP, droits de colonnes, tests). Quatre sujets étaient bloquants pour la production ; trois sont corrigés dans ce lot, un demande votre code.

## 0. Appliqué sur Supabase (projet fimela-vision-officiel) le 5 décembre 2026

- 9 migrations appliquées dans l'ordre (versions 20261205092333 à 20261205092519 ; les fichiers du dépôt portent désormais ces versions). Ajoutives : aucune table existante modifiée.
- **Idempotence prouvée** : la chaîne complète rejouée deux fois de suite dans une transaction annulée, sans erreur.
- Adaptées à votre schéma réel : commune via `private.my_commune()`, rôles gestionnaires `maire` et `admin_mairie`, rôles agents `etat_civil` et `secretariat`, profil actif exigé.
- Tests réels annulés après coup : un maire ne voit et ne modifie que sa commune ; `actif`, le token et les messages bruts sont refusés au client ; un secrétariat ne peut rien configurer ; `anon` n'a aucun accès. Aucune donnée de test conservée.
- `assistant_suivi` : bonne commune et bon numéro = réponse ; autre commune, mauvais numéro ou référence inconnue = rien. Le webhook l'appelle désormais.
- Écart corrigé au passage : le suivi appelait `suivi_public` avec de mauvais noms de paramètres (la vraie fonction attend `p_num`, `p_tel`) et la table des tarifs a pour colonne `type_service`.
- Vérifié : un utilisateur ne peut pas changer le rôle d'un collègue (test annulé), donc le point 2 ci-dessous est levé.
- Trigger `trg_demandes_notifier_assistant` posé sur `demandes` (migration 20261205154026) : testé, la file reçoit [commune, numéro, statut lisible] ; sans effet tant qu'aucune commune n'active les notifications. Les triggers existants (SMS, historique, audit) sont intacts.
- Pas encore fait (besoin de vos secrets) : déploiement des 3 Edge Functions et création du premier assistant (`assistant_provisionner`).

## 0 bis. Revue idempotence (migration 20261205171454, appliquée)

Failles trouvées et corrigées :

| # | Faille | Correctif |
|---|--------|-----------|
| 1 | Un message Meta livré deux fois : le STOP renvoyait la confirmation (jusqu'à 3 fois), et les doublons consommaient limite et quota avant d'être détectés | Le `wa_message_id` est réservé avant toute action (STOP, limites, quota, réponse) |
| 2 | `assistant_opt_in` rejoué réécrivait la date du consentement (perte de la preuve) | La date du premier consentement est conservée ; elle ne change qu'après un retrait puis un nouveau consentement |
| 3 | `assistant_provisionner` rejoué remettait les quotas à 2000 / 500 | Sans valeur passée, les quotas existants sont conservés |
| 4 | Un résultat tardif d'envoi (`retry`) pouvait ressusciter une notification déjà envoyée : double alerte | Seul un envoi « en cours » accepte un résultat |
| 5 | Envoi interrompu à répétition : reprise sans fin | Abandon (`echec` / `abandon`) après 4 tentatives |
| 6 | Deux changements de statut simultanés pouvaient créer deux alertes identiques | Verrou consultatif par commune, référence et usage |
| 7 | Double appui sur « Répondre » : deux messages au citoyen | Identifiant unique par réponse composée, réservé avant l'envoi, libéré si l'envoi échoue |
| 8 | Message réservé mais jamais traité (fonction interrompue) : perte silencieuse | Compteur `bloques` dans les statistiques ; `limite` / `quota` distingués des échecs |

Preuves : les 5 scénarios base sont passés dans une transaction annulée ; la chaîne des 11 migrations a été rejouée deux fois sans erreur ; 69 contrôles Edge Functions dont 3 nouveaux qui échouent sur l'ancien ordre de déduplication.

**Limites connues, à connaître** : (a) un envoi WhatsApp n'a pas de clé d'idempotence côté Meta : si la fonction s'arrête exactement entre l'envoi et son enregistrement, l'alerte repart une fois après 10 minutes (doublon rare, préféré à une alerte perdue) ; (b) un message réservé puis interrompu n'est pas rejoué (Meta ne le renverra pas, la réponse est déjà acquittée) : le citoyen peut réécrire, et le compteur `bloques` le signale.

## 0 ter. Revue idempotence n°2 (migration 20261205212451, appliquée)

**Constat important : deux migrations ont été appliquées à ce projet en dehors de ce dépôt** (`assistant_set_updated_at_search_path` et `assistant_rdv`, versions 20261205172241 et 20261205172846, ajout de la prise de rendez-vous par l'assistant). Elles ne figurent pas dans le zip : à versionner dans votre dépôt. Elles passent le rejeu double, mais :

| # | Faille | Correctif |
|---|--------|-----------|
| 1 | `assistant_rdv` avait recréé la contrainte des actions de menu **sans `NOTIFICATIONS`** : l'option « alertes de suivi » du menu était refusée par la base | Contrainte = union de toutes les actions (`NOTIFICATIONS` et `RDV` comprises), rejouable |
| 2 | `assistant_rdv_creer` : un envoi répété créait un second rendez-vous (numéro aléatoire à chaque appel) | Verrou par créneau, puis reprise du rendez-vous identique déjà en attente (même numéro renvoyé) |
| 3 | `assistant_set_token` : deux appels simultanés tentaient de créer deux secrets du même nom (erreur) | Verrou sur la ligne de configuration |
| 4 | Clore deux fois une demande d'agent (double appui) affichait une erreur 404 | La seconde clôture réussit (`deja_close`) |

Autre vérification : les 11 fichiers de migration du dépôt sont maintenant **identiques** (hors commentaires) à ce qui est appliqué en base ; deux écarts (140 et 190) ont été corrigés. Rejeu de la chaîne complète (14 migrations) deux fois de suite : aucune erreur.

À savoir sans correction : `assistant_rdv_annuler` renvoie `false` au second appel (rendez-vous déjà annulé) ; l'appelant doit l'afficher comme « déjà annulé » et non comme une erreur.

## 0 quater. Revue idempotence n°3 (migration 20261205212714, appliquée)

Aucune nouvelle migration étrangère depuis la précédente revue. Deux failles trouvées par test réel (annulé) sur le cycle de vie du token WhatsApp :

| # | Faille | Correctif |
|---|--------|-----------|
| 1 | Supprimer la configuration d'une commune **laissait le token WhatsApp dans le Vault** (secret orphelin, donnée sensible conservée) | Déclencheur : le secret est supprimé avec la configuration (y compris en cascade) |
| 2 | Après suppression puis recréation de la configuration, `assistant_set_token` échouait (`secrets_name_idx` : nom déjà pris) | `set_token` reprend le secret existant au lieu d'en créer un second |

Preuves : 2 appels successifs = 1 seul secret ; config supprimée = 0 secret ; reprovision + nouveau token = lecture correcte ; rejeu de la chaîne (15 migrations) deux fois sans erreur ; aucun secret ni configuration résiduels.

Points examinés sans faille : réservation du message avant tout effet, double livraison Meta, STOP répété, consentement et abonnements (`on conflict`), file de notifications (verrou, état « en cours » exigé, abandon après 4 essais), prise en charge d'un agent (atomique), création des modèles Meta (reprise si déjà créés), purge quotidienne et planification (`unschedule` puis `schedule`), approvisionnement et révocation, audit (aucune ligne si rien n'a changé).

Limite qui reste : une alerte peut partir deux fois si la fonction s'interrompt entre l'envoi à Meta et l'enregistrement (Meta n'offre pas de clé d'idempotence). Autre cas rare : un statut qui revient à la même valeur en moins de 10 minutes (A, B, A, B) ne renvoie pas d'alerte pour le second B.

## 0 quinquies. Audit exhaustif base de données (migration 20261205213108, appliquée)

Méthode : inventaire par introspection de la base réelle (33 fonctions, 15 tables, 12 politiques, 8 déclencheurs, droits, index, publication Realtime, cron), conseillers de sécurité Supabase, puis exercice complet de toutes les fonctions dans une transaction annulée.

| # | Constat | Correctif |
|---|---------|-----------|
| 1 | 24 fonctions SECURITY DEFINER avaient `search_path = public` ; le rôle `authenticated` peut créer des objets temporaires (cherchés en premier) : voie de détournement possible si une référence n'était pas qualifiée | `search_path` vide sur les 33 fonctions et déclencheurs ; chaque fonction a été exécutée ensuite (provisionnement, jeton, menu, audit, alertes, agent, suivi, STOP, purge, statistiques en tant que maire, suppression) : aucune erreur |
| 2 | Deux politiques de lecture (`assistant_conversations`, `assistant_messages`) sans aucun droit sous-jacent : inertes mais trompeuses (un futur GRANT les aurait activées) | Supprimées : refus par défaut |
| 3 | Les gestionnaires pouvaient modifier `id`, `commune_id` et les dates d'un élément de menu (le RLS bloquait le changement de commune, pas le reste) | Droits de modification limités aux 7 colonnes éditables |

Confirmé sans faille : aucune fonction exécutable par `anon` ni par PUBLIC ; seules 4 fonctions d'aide sont appelables par un utilisateur connecté (par conception : politiques RLS et statistiques) ; aucune table sans RLS ; aucun droit `anon` ; aucune clé étrangère sans index ; aucune table dans la publication Realtime ; un seul job cron, rejouable.

Avertissements du conseiller Supabase qui **ne concernent pas l'assistant** (plateforme existante, à traiter séparément) : 23 fonctions SECURITY DEFINER exécutables sans connexion (`suivi_public`, `suivre_demande`, `paiement_demande`, etc.), 183 exécutables par tout utilisateur connecté, protection contre les mots de passe compromis désactivée. À revoir fonction par fonction : certaines sont publiques par conception (portail citoyen).

## 1. À traiter avant la production

1. **(Corrigé) `suivi_public` n'était pas filtré par commune.** Le webhook appelle `suivi_public(p_reference, p_msisdn)` sans commune. Si la référence `FIM-AAAA-NNNNNN` n'est pas unique entre communes, ou si la RPC ne filtre pas, l'assistant de la commune A peut répondre sur une demande de la commune B. Ajoutez `p_commune uuid` à la RPC, filtrez dessus, puis passez `p_commune: cfg.commune_id` dans `suiviPublic()` (un seul point d'appel, marqué ADAPTER). Envoyez-moi le SQL de la RPC et je l'écris.
2. **(Vérifié, sans faille) `profiles` : un utilisateur peut-il modifier son propre `role` ou `commune_id` ?** Toute l'isolation repose sur ces deux colonnes. Si la politique UPDATE de `profiles` est permissive, un agent peut se déclarer maire d'une autre commune. À vérifier :
   `select policyname, cmd, qual, with_check from pg_policies where tablename = 'profiles';`
   `select column_name, privilege_type from information_schema.column_privileges where table_name = 'profiles' and grantee = 'authenticated';`
   Les colonnes `role` et `commune_id` ne doivent pas être modifiables par `authenticated`.
3. **Identifiants WhatsApp (BSUID) : corrigé.** Depuis 2026, un utilisateur qui adopte un nom d'utilisateur n'envoie plus son numéro : `from` peut être vide et un identifiant `user_id` (BSUID) apparaît. L'ancien code aurait ignoré ces citoyens ou planté. Désormais : identité de conversation = BSUID s'il existe, réponse par `recipient` quand il n'y a pas de numéro, et pas de suivi de demande sans numéro vérifiable (message explicatif). Vérifiez les noms de champs sur la référence du webhook `messages` de Meta avant de déployer.
4. **Clés Supabase : corrigé.** Les clés `anon` / `service_role` sont dépréciées fin 2026. Les fonctions lisent `SUPABASE_SECRET_KEYS` / `SUPABASE_PUBLISHABLE_KEYS` si elles existent, sinon les anciennes. `assistant-admin` passe en `verify_jwt = false` (le contrôle de plateforme ne comprend pas les nouvelles clés) ; il authentifie déjà l'appelant par `auth.getUser()` : ne retirez pas ce contrôle.

## 2. Ce que change le lot 10

**Migration `20261205092519_assistant_lot10_revue.sql`**
- Autorisation par l'éditeur : colonne `autorise_editeur`, fonctions `assistant_provisionner(commune, quota, quota_notifs)` et `assistant_revoquer(commune)` (service_role). Une commune ne peut plus s'ouvrir seule le service (contrat, facturation). Les communes déjà actives sont autorisées à la migration.
- RLS plus rapide : `(select fonction())` évalué une fois par requête au lieu d'une fois par ligne.
- Contraintes de contenu alignées sur WhatsApp (1000 caractères, code de menu numérique, réponse obligatoire pour l'action REPONSE) et garde-fous du menu (10 lignes en racine, 9 en sous-menu, parent existant). Avant, la liste était tronquée en silence.
- 7 index manquants (suppressions en cascade et purge quotidienne faisaient des lectures complètes de table).
- Traçabilité : `assistant_handoff_messages.agent_id` (qui a répondu au citoyen) et `assistant_audit` (colonnes modifiées dans la config et le menu, jamais les valeurs ; lisible par les gestionnaires ; 12 mois).

**Webhook** : BSUID, messages `system` ignorés (un changement de numéro relançait le menu), « oui » / « non merci » tapés pendant la question de consentement, message au citoyen en cas d'incident (Meta ne rejoue pas), échecs de livraison journalisés (`livraison_<code>`), contexte réinitialisé à l'expiration, token lu une fois par échange, délai maximal de 10 s sur les appels Meta, corps limité à 256 Ko, refus explicite si un secret manque, Graph v27.0 par défaut.
**Worker** : erreur OAuth 190 traitée comme token révoqué (Meta ne renvoie pas toujours 401), envoi par `recipient` pour un BSUID.
**Administration** : `set_token` exige l'autorisation éditeur ; la réponse d'un agent est tracée et ne peut plus écraser la prise en charge d'un autre agent.

## 3. Mise en service (ordre)

1. Migrations 120000 à 190000 (voir `LISEZ_MOI_ORDRE.md`), puis `20261205090000`. Déclarer chacune dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`.
2. Secrets : ceux des lots 1 à 9 ; `WA_GRAPH_VERSION` seulement si vous voulez figer une version.
3. Ajouter `supabase/config.toml.assistant` à `config.toml`. Déployer : `whatsapp-assistant --no-verify-jwt`, `assistant-admin --no-verify-jwt`, `assistant-notify --no-verify-jwt`.
4. Ouvrir le service pour une commune : `select public.assistant_provisionner('<uuid commune>');` puis la mairie saisit numéro, WABA et token dans l'onglet Assistant.
5. Meta : application Business, produit WhatsApp, vérification d'entreprise, utilisateur système avec token permanent, webhook sur le champ `messages`.
6. Tests : `bash supabase/tests/edge/run.sh` (66 contrôles), puis les 3 scripts SQL sur une base de développement.

## 4. Vérifié, non vérifié

Vérifié ici : les 66 contrôles des Edge Functions passent ; 12 sont nouveaux et 8 échouent sur l'ancien code ; contrôle de types TypeScript sans erreur ; syntaxe de l'interface.
**Non vérifié** : la migration du lot 10 n'a pas été exécutée (pas de PostgreSQL ici) : à jouer sur une base de développement, puis rejouer les trois scripts SQL de test. Aucun appel réel à Meta ni à Supabase.

## 5. Restes, par priorité

- Déclaration CDP (Sénégal) et information des citoyens : le transfert de données vers Meta (hors du pays) est à traiter avec votre juriste.
- Clé `ASSISTANT_HASH_KEY` : prévoir une version dans le hash avant toute rotation (sinon tous les consentements deviennent introuvables).
- Worker de notifications : envois en série (50 par minute). Passer à 5 envois en parallèle si une commune alerte des centaines de citoyens à la fois.
- Statuts de livraison : seuls les échecs sont journalisés ; un tableau de suivi par notification reste à faire.
- Alerte agent en temps réel : l'interface interroge toutes les 30 s ; Supabase Realtime (avec RLS) serait plus réactif.
- Tarifs : `select("*")` sur `tarifs_demarches` limité à 8 lignes sans tri ; fixer les colonnes et l'ordre une fois le schéma confirmé.
- Coûts Meta : refaire le calcul avec la grille tarifaire en vigueur avant de fixer le prix du SaaS.
