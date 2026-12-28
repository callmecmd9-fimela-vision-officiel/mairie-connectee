#!/usr/bin/env bash
# Supprime les branches listées « nom sha » dans le fichier donné. Essai à blanc sauf EXECUTER=true.
# Une branche est laissée en place si elle a bougé, si elle porte une demande de fusion ouverte, ou si c'est main.
set -euo pipefail
LISTE="${1:?fichier liste}"
# Branches ayant une demande de fusion ouverte : une par ligne. Sans cette liste, on ne supprime rien.
OUVERTES="${2:?fichier des branches avec demande de fusion ouverte}"
[ -r "$OUVERTES" ] || { echo "Liste des demandes de fusion illisible : arrêt."; exit 1; }
supprimees=0 prevues=0 laissees=0 absentes=0 echecs=0
while read -r b sha; do
  [ -n "$b" ] || continue
  if [ "$b" = main ] || ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then echo "LAISSEE (ligne refusée) : $b"; laissees=$((laissees+1)); continue; fi
  actuel=$(git ls-remote origin "refs/heads/$b" | awk -v r="refs/heads/$b" '$2==r{print $1}')
  if [ -z "$actuel" ]; then echo "déjà absente : $b"; absentes=$((absentes+1)); continue; fi
  if [ "$actuel" != "$sha" ]; then echo "LAISSEE (a bougé depuis l'inventaire) : $b"; laissees=$((laissees+1)); continue; fi
  if grep -qxF -- "$b" "$OUVERTES"; then echo "LAISSEE (demande de fusion ouverte) : $b"; laissees=$((laissees+1)); continue; fi
  if [ "${EXECUTER:-false}" != true ]; then echo "à supprimer : $b ($sha)"; prevues=$((prevues+1)); continue; fi
  if git push -q --force-with-lease="refs/heads/$b:$sha" origin ":refs/heads/$b" </dev/null; then
    echo "supprimée : $b ($sha)"; supprimees=$((supprimees+1))
  else echo "ECHEC : $b"; echecs=$((echecs+1)); fi
done < "$LISTE"
echo "BILAN : prévues=$prevues supprimées=$supprimees laissées=$laissees absentes=$absentes échecs=$echecs"
[ "$echecs" = 0 ]
