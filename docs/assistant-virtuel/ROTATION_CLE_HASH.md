# Rotation de la clé d'empreinte (ASSISTANT_HASH_KEY)

## À quoi sert cette clé
Elle transforme l'identité d'un citoyen (numéro ou BSUID WhatsApp) en empreinte (`contact_hash`) : la base ne contient jamais le numéro en clair.
Les numéros sont peu nombreux : **si la clé et la base fuient ensemble, on retrouve les numéros par force brute**. D'où la rotation.
Le numéro lui-même (pour envoyer les alertes) est chiffré à part, avec `ASSISTANT_ENC_KEY` : cette rotation ne touche pas à cette clé.

## Règles
- Chaque clé : 32 caractères minimum, jamais partagée entre deux versions. Sinon le webhook répond 500 et ne traite rien (volontaire).
- `ASSISTANT_HASH_KEY` est la **version 1** (elle existe déjà : rien à migrer au départ). Les suivantes : `ASSISTANT_HASH_KEY_V2` … `_V9`.
- `ASSISTANT_HASH_VERSION` = version utilisée pour les nouvelles empreintes (1 par défaut).

## Procédure
1. Générer et ajouter la nouvelle clé, **sans retirer l'ancienne** :

        supabase secrets set ASSISTANT_HASH_KEY_V2="$(openssl rand -base64 48)"
        supabase secrets set ASSISTANT_HASH_VERSION=2
        supabase functions deploy whatsapp-assistant --no-verify-jwt

2. Dès lors, à chaque message d'un citoyen, ses lignes (consentement, demande d'agent, conversation) passent de la v1 à la v2 de façon atomique, **avant** tout autre traitement : un STOP trouve donc toujours son consentement. Le numéro stocké est rechiffré au passage.
3. Suivre l'avancement (éditeur SQL ou service_role) :

        select * from public.assistant_hash_versions();   -- version | contacts | demandes_agent

4. Retirer l'ancienne clé :
   - quand la v1 est à 0 ; ou
   - quand vous acceptez de supprimer les lignes restées en v1 (citoyens inactifs, qui devront reconsentir) :

        select public.assistant_hash_retirer(1, 2);       -- (version à retirer, version courante)
        supabase secrets unset ASSISTANT_HASH_KEY

**Fuite avérée de la clé** : faites 1 à 4 sans attendre. Les empreintes v1 restent exploitables tant qu'elles existent : le retrait (étape 4) les détruit.

## Retour arrière
Remettre `ASSISTANT_HASH_VERSION=1` (clés v1 et v2 toujours configurées) : les lignes repassent en v1 au fil des messages.

## À savoir
- Les compteurs de limite (anti-spam) sont recréés sous la nouvelle empreinte : un citoyen peut bénéficier d'une fenêtre neuve, une fois. Sans conséquence.
- Pendant la rotation, chaque message ajoute un appel `assistant_rekey_contact` par ancienne clé configurée : retirez les clés devenues inutiles.
- Ne supprimez jamais la clé d'une version tant que `assistant_hash_versions()` y montre des lignes que vous voulez conserver : elles deviendraient introuvables.
- Tests : `bash supabase/tests/edge/run.sh` (rotation, STOP après rotation, configurations refusées) et `supabase/tests/assistant_hash.sql`.
