# P11 — Conformité, langues, paiement (28–29/11/2026)

Lecture seule (prod interrogée via `information_schema` uniquement, aucun .md du projet lu, aucun code modifié). Références juridiques : à faire valider par la CDP ou un juriste.

---
## (a) Registre des traitements + déclaration CDP (loi 2008-12)

### 1. Tables personnelles en prod (41 sur 123)
| Traitement | Tables | Données | Personnes | Base légale à confirmer | Sensibilité |
|---|---|---|---|---|---|
| T1 Comptes citoyens et demandes | citoyens, profiles, demandes, rdv_demandes, signalements_citoyens, suivi_tokens | nom, prénom, téléphone, photo, géoloc signalement, hash téléphone | Citoyens | Mission de service public / consentement | Courante |
| T2 État civil | actes_etat_civil, actes | nom, prénoms, date/lieu de naissance, parents, conjoint, profession, sexe, déclarant, identifiant national | Citoyens + tiers (parents, conjoints) | Obligation légale | **Élevée** (identité, filiation) |
| T3 Fiscalité locale | contribuables, paiements_taxes | nom, prénom, adresse, téléphone, montants | Contribuables | Obligation légale | Financière |
| T4 Foncier et urbanisme | affectations_foncieres, permis_construire, concessions, patrimoine_biens | bénéficiaire, titulaire, téléphone, coordonnées | Citoyens | Mission de service public | Courante |
| T5 Cimetières et retraits | registre_retraits, concessions | nom et **CNI** du retirant, signature | Citoyens | Obligation légale | **Élevée** (n° pièce d'identité) |
| T6 Personnel et paie | personnel, remunerations, conges | nom, email, tél, matricule, photo, salaire de base, motifs de congé | Agents | Contrat / obligation légale | **Élevée** (financier, motifs) |
| T7 Élus | adjoints, conseillers | nom, prénom, email, tél, photo | Élus | Mission de service public | Courante |
| T8 Marchés publics | marches_communaux, marches_avenants | nom, adresse du titulaire | Fournisseurs | Obligation légale | Courante |
| T9 Notifications | sms_outbox, notifications_whatsapp, push_subscriptions | téléphone, endpoint push, user agent | Citoyens, agents | Consentement | Courante |
| T10 Administration, audit, SaaS | journal_audit, platform_audit, platform_admins, sauvegardes, incidents | emails, actions | Agents, admins | Intérêt légitime / sécurité | Courante |
| T11 Communication institutionnelle | indicateurs | contact mairie, photo du maire | Maire | Mission de service public | Faible |

Non personnelles (nom d'objet, pas de personne) : services, org_postes, org_roles, plans, commissions, communes, cimetieres, points_collecte, territoire_infrastructures, projets, arretes, org_*.

### 2. Points à traiter avant déclaration
| # | Constat | Action |
|---|---|---|
| 1 | Durées de conservation non définies en base (seulement 3 purges cron) | Fixer une durée par traitement (à valider) |
| 2 | Données sensibles : CNI (T5), filiation (T2), salaire (T6) | Vérifier si régime d'autorisation (et non simple déclaration) |
| 3 | Hébergement Supabase / Cloudflare hors Sénégal | Vérifier les règles de transfert hors du pays |
| 4 | Sous-traitants : Supabase, Cloudflare, Wave, Orange, Mapbox, IA texte | Lister, contrat de sous-traitance |
| 5 | Droits (accès, rectification, suppression) | Pas de procédure outillée : définir un point de contact par commune |
| 6 | Responsable du traitement = chaque commune ; Fimela Vision = sous-traitant | À faire confirmer par juriste |

### 3. Modèle de déclaration (une par traitement, à remplir par commune)
| Rubrique | Contenu |
|---|---|
| Responsable | Commune de ___ (maire), adresse, contact |
| Sous-traitant | Fimela Vision (contrat à signer) |
| Finalité | (cf. tableau) |
| Catégories de personnes | (cf. tableau) |
| Données | (cf. tableau) |
| Destinataires | Services de la commune, comptable public, État civil central… (à préciser) |
| Transferts hors Sénégal | Oui : hébergement Supabase / Cloudflare (région à confirmer) |
| Durée de conservation | ___ (à valider) |
| Mesures de sécurité | RLS sur 123/123 tables, MFA admin, journal d'audit, chiffrement des clés de paiement, CSP |
| Droits des personnes | Modalités et contact |

Un registre interne existe déjà (`docs/registre-traitements.md`) : **non lu**, à rapprocher de ce tableau.

---
## (b) Wolof — couverture

| Mesure | Valeur |
|---|---|
| Clés FR (TX.fr, citoyen.js) | 300 |
| Clés wolof (MC_TX.wo) | 300 (0 manquante, 0 en trop) |
| Identiques au français | 2 (`u_menu`, `u_e_mail`) : normal |
| Variables `{x}` cohérentes FR/WO | oui |
| Statut `MC_LANGS.wo` | **valide** (validé par le propriétaire le 29/11/2026) → wolof proposé aux citoyens |
| CSV de validation | 300 lignes, toutes passées à « valide » le 29/11/2026 |
| Sereer | 0 clé, hors périmètre |

### Texte hors couverture (français en dur, aucun `tr()`)
| Écran | Fichier | Remarque |
|---|---|---|
| Suivi public | suivi.html, js/suivi.js | Page citoyenne : **à traduire en priorité** |
| Vérification quittance / acte | verifier.html, js/verifier.js, quittance.html, js/quittance.js | Page citoyenne : priorité |
| Confidentialité | confidentialite.html | Texte juridique : traduction à faire valider |
| Messages SMS / push | sms-dispatch, push-send, ussd | Modèles de messages à traduire |
| Messages d'erreur serveur (RPC) | migrations SQL | Affichés tels quels au citoyen |
| Back-office mairie, SaaS, super-admin | mairie.html, js/*.js | Hors périmètre (agents francophones) |

### Plan
1. FAIT : statut « valide » (relecture par un second locuteur toujours recommandée).
2. Étendre `tr()` à suivi, verifier, quittance (≈ textes à extraire : à chiffrer après lecture des pages).
3. Traduire les modèles SMS / USSD / push.
4. Aucune traduction inventée : tout passe par un locuteur (règle déjà posée dans i18n.js).

---
## (c) Free Money — plan d'ajout (sans toucher à Wave / Orange Money)

Pré-requis non vérifiés : contrat marchand Free Money et documentation API / webhook officielle (signature, format). **Rien n'est supposé ici.**

### Points de couplage au code existant
| # | Où | Aujourd'hui | Changement |
|---|---|---|---|
| 1 | `paiements_taxes_provider_check` | `('wave','orange_money')` | Ajouter `'free_money'` |
| 2 | `parametres_paiement_communes.fournisseur` (check) | idem | Ajouter `'free_money'` |
| 3 | RPC `initier_paiement_en_ligne`, `confirmer_paiement_mobile`, `echouer_paiement_mobile` | liste codée en dur (×3) | Remplacer par une table de référence `fournisseurs_paiement(code, nom, actif)` |
| 4 | `modes_paiement_commune` | lit la config commune | Aucun changement si #2 fait |
| 5 | Webhook `lib.mjs` : `providerFrom`, `parseEvent`, `verify*` | 2 fournisseurs | Ajouter `verifyFree`, `parseEvent` « free_money » |
| 6 | `index.ts` | branche `wave` / sinon OM | Dispatch par table de fonctions |
| 7 | `citoyen.js` : `TXP`, `TX_URL_OK` (liste blanche de domaines) | Wave, Orange | Ajouter nom et domaine **officiel** Free |
| 8 | `citoyen.js` `PAYCFG` (id `om`, ≠ `orange_money`) | incohérence d'identifiant | Aligner sur les codes base |
| 9 | `saas.js` `MD` (modes de paiement abonnement) | wave, orange_money… | Ajouter Free Money |
| 10 | Tests `paiement-webhook.test.js`, `citoyen-taxes.test.js` | 2 fournisseurs | Ajouter cas Free |

### Plan en lots
| Lot | Contenu | Risque |
|---|---|---|
| L1 | Migration additive idempotente : table `fournisseurs_paiement` (seed wave, orange_money, free_money inactif), contraintes élargies. Test PostgreSQL local | Faible |
| L2 | RPC : validation via la table, comportement inchangé pour Wave / OM (tests de non-régression) | Moyen |
| L3 | Webhook : registre de fournisseurs, mode sandbox d'abord (jeton commune) | Moyen |
| L4 | UI : bouton Free Money affiché seulement si activé pour la commune | Faible |
| L5 | Passage en production après contrat et clés, commune pilote Fimela | À valider |

Règles : aucune suppression, Wave / OM continuent de fonctionner à chaque lot, aucun déploiement sans accord.

Accord requis pour passer au code : **oui / non** (indiquer les lots).
