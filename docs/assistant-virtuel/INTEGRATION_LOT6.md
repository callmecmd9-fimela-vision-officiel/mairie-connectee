# Assistant virtuel - Lot 6 : passage à un agent

Prérequis : lots 1 à 5 appliqués. Décompresser à la racine du dépôt (remplace `js/assistant.js`, `whatsapp-assistant` et `assistant-admin`, et deux fichiers de test).

## Ce que fait ce lot
- Entrée de menu d'action « Parler à un agent » : le citoyen est informé (conservation 30 jours), puis ses messages arrivent dans l'onglet Assistant, section « Demandes d'agent ».
- L'agent prend en charge, répond, clôt. La réponse est refusée au-delà de 24 h après le dernier message du citoyen (règle Meta : il faut alors le joindre autrement).
- « menu » (ou « 0 ») côté citoyen clôt l'échange. `STOP` efface la demande, les échanges et le numéro.
- Numéro chiffré (AES-GCM, même clé `ASSISTANT_ENC_KEY`), effacé à la clôture ; clôture automatique après 7 jours ; échanges supprimés 30 jours après clôture.
- Seul contenu conservé par l'assistant : les messages de l'échange avec l'agent.
- Un rôle « agent » sans droit de configuration voit uniquement les demandes.

## Mise en service
1. Ajouter `20261205092438_assistant_agent.sql` dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`.
2. ADAPTER dans la migration : `assistant_agent_roles` (valeur seed `agent` : rôle réel de `profiles.role` ; les rôles de `assistant_admin_roles` y ont aussi accès). Puis `supabase db push`.
3. Déployer : `supabase functions deploy whatsapp-assistant --no-verify-jwt` et `supabase functions deploy assistant-admin`. Aucun nouveau secret, aucun changement de `config.toml`.
4. S'assurer que le menu de chaque commune contient une entrée d'action « Parler à un agent » (présente par défaut).
5. Mettre à jour le texte de consentement/STOP avec le juriste (mention de la conservation des échanges).

## Tests
- `bash supabase/tests/edge/run.sh` : 10 scénarios agent ajoutés (ouverture, chiffrement, transmission, retour au menu, clôture par l'agent, STOP).
- Non exécuté ici : la migration et les droits SQL (pas de Postgres), l'interface sur navigateur réel, tout appel réel à Meta.
- À vérifier en base de développement : un utilisateur d'une autre commune ne lit aucune demande ; un utilisateur sans rôle agent non plus ; `msisdn_chiffre` n'est pas lisible côté client.

## Limites connues
- Pas de temps réel : bouton « Actualiser » (pas d'alerte sonore ni de notification à l'agent).
- Une demande prise par un agent ne peut être reprise par un autre qu'après clôture ou expiration (7 jours).
- Hors des horaires de la mairie, aucun message d'absence automatique.
