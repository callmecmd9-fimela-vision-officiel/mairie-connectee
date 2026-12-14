# Signalements de naissances et décès par les relais de terrain

**But** : les chefs de village et délégués de quartier alertent, depuis leur téléphone, le centre d'état civil de la commune sur une naissance ou un décès, pour que la famille soit relancée et déclare.
**Ce que ce n'est pas** : un signalement n'est ni une déclaration ni un acte. Il ne touche pas au registre d'état civil (suspendu, souveraineté ANEC). La déclaration légale reste faite par la famille auprès de l'officier d'état civil.

## Cadre
- Délai de déclaration : 1 mois pour une naissance (art. 51) et pour un décès (art. 67), selon la fiche UNICEF « CRVS Sénégal » (https://data.unicef.org/crvs/senegal/). Toute personne présente à la naissance peut déclarer. **À faire confirmer par l'officier d'état civil de la commune** avant tout affichage officiel.
- Données : loi 2008-12. Données minimales : type, date, lieu, nom (si connu), sexe, contact de la famille. **Jamais de cause de décès.**

## Fonctionnement
1. Le maire, le secrétariat ou l'état civil ajoute un relais (nom, fonction, village ou quartier, téléphone) : l'application affiche **un code à 8 chiffres, une seule fois**. Le remettre au relais en main propre.
2. Le relais ouvre `/signaler.html` sur son téléphone, saisit son numéro et son code, puis le formulaire. Aucun compte à créer.
3. Le personnel (état civil, secrétariat, maire) reçoit une notification (sans donnée personnelle) et suit le dossier dans Administration > « Naissances et décès signalés » : Signalé → Famille contactée → Déclaré ou Classé.
4. Sans réseau, le signalement reste sur le téléphone (sans le code) et part automatiquement au retour du réseau, sans doublon.

## Sécurité
- Code stocké chiffré (bcrypt), jamais lisible. 5 essais ratés = blocage 15 minutes ; temps de réponse constant (impossible de savoir quels numéros existent) ; 30 signalements par jour et par relais.
- La page n'a aucun accès en lecture : un relais ne voit jamais les signalements. Le personnel ne voit que ceux de sa commune ; seul le personnel d'état civil modifie le statut (jamais en arrière, sauf le maire) ; auteur et date conservés ; journal d'audit.
- Un code perdu ou compromis : « Nouveau code » (l'ancien cesse de fonctionner) ou « Désactiver ».

## Limites connues
- Le centre compétent est la **commune** du relais (pas de routage vers un centre secondaire).
- Durée de conservation des signalements à fixer par la commune (aucune purge automatique pour l'instant).
- Un relais dont on connaît le numéro peut être bloqué 15 minutes par des essais volontairement faux (compromis assumé).
