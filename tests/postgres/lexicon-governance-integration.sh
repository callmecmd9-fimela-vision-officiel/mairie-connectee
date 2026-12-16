#!/usr/bin/env bash
set -euo pipefail

# MAIRIE LEXICON — test d'intégration de la gouvernance (failles F1 à F6, double validation,
# proposition IA, isolation entre communes, surface RPC). Isolé : aucun accès à Supabase de production.
#
# ÉTAT : SQUELETTE (Phase 1). Les 18 tests sont en « skip » et NE VÉRIFIENT RIEN pour l'instant.
# Phase 2 : après les migrations 1 et 2, retirer chaque `skip`, écrire l'assertion psql correspondante
# et obtenir 18 tests verts. Un test ne doit jamais être supprimé ni affaibli pour passer.
# Chaque test de faille doit d'abord ÉCHOUER sur le schéma actuel, puis réussir après la migration 2.
#
# Source des 18 tests : Dossier d'architecture §13 (SPEC_MAIRIE_AI.md §8.1 n'existe pas).
# Reconstruction du schéma : voir supabase/baseline/lexicon_v1_as_deployed.sql (NE JAMAIS REJOUER en production).

passed=0
failed=0
skipped=0

skip() {
  skipped=$((skipped + 1))
  echo "SKIP: $1 — $2"
}

check() {
  # check "<id> <titre>" <commande...> : réservé à la Phase 2 (retirer alors le skip correspondant).
  local nom="$1"
  shift
  if "$@"; then
    passed=$((passed + 1))
    echo "PASS: $nom"
  else
    failed=$((failed + 1))
    echo "ASSERTION_FAILED: $nom"
  fi
}

# --- Failles F1 à F6 (écrites pour échouer avant la migration 2) -----------------------------
skip "T01 F1 le statut d'une contribution ne se modifie pas directement" "migration 2 absente"
skip "T02 F2 une traduction, variante ou un exemple ne passe pas à validated par un seul validateur, y compris le sien" "migration 2 absente"
skip "T03 F3 un lex_manager ou lex_admin ne crée ni ne passe une entrée à published directement" "migration 2 absente"
skip "T04 F4 les sens d'une entrée publiée sont immuables pour un contributeur" "migration 2 absente"
skip "T05 F5 lex_publish est la seule porte de publication ; un payload mal structuré est refusé" "migration 2 absente"
skip "T06 F6 un validateur sans compétence dans la langue, l'auteur et le demandeur IA sont refusés" "migration 2 absente"

# --- Double validation -------------------------------------------------------------------------
skip "T07 une approbation ne publie pas" "migration 2 absente"
skip "T08 deux approbations de validateurs distincts et compétents (ni auteur ni demandeur) publient" "migration 2 absente"
skip "T09 un rejet ouvre l'arbitrage" "migration 2 absente"
skip "T10 un arbitre qui a validé ce tour est refusé" "migration 2 absente"
skip "T11 deux validations concurrentes ne provoquent ni interblocage ni double publication" "migration 2 absente"

# --- Proposition issue d'une IA ----------------------------------------------------------------
skip "T12 l'insertion ai_generated par un client est refusée" "migration 2 absente"
skip "T13 l'insertion ai_generated par service_role est acceptée (fournisseur, modèle, version du prompt)" "migration 2 absente"
skip "T14 aucune entrée publiée sans deux validations humaines (contrôle sur lex_audit_log)" "migration 2 absente"

# --- Isolation et surface -----------------------------------------------------------------------
skip "T15 commune A contre commune B sur chaque table lex_* : lecture, insertion, modification, suppression, RPC" "migrations 1 et 2 absentes"
skip "T16 anon et jeton anonyme refusés sur chaque nouvelle policy d'écriture" "migrations 1 et 2 absentes"
skip "T17 fonctions exécutables par anon et authenticated = liste autorisée (écart nul)" "migrations 1 et 2 absentes"
skip "T18 chaque nouvelle fonction SECURITY DEFINER : search_path vide, REVOKE explicite pour anon et PUBLIC" "migrations 1 et 2 absentes"

total=$((passed + failed + skipped))
echo "gouvernance Lexicon : ${total} tests — ${passed} réussi(s), ${failed} échec(s), ${skipped} ignoré(s) (skip)"
if [ "$total" -ne 18 ]; then
  echo "ASSERTION_FAILED: le squelette doit contenir exactement 18 tests (trouvé ${total})"
  exit 1
fi
[ "$failed" -eq 0 ]
