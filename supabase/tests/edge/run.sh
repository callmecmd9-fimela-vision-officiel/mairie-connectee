#!/usr/bin/env bash
# Tests des Edge Functions sans Supabase ni Meta (faux client en mémoire, faux appels HTTP).
# Prérequis : Node 20+ (npx télécharge esbuild). Usage : bash supabase/tests/edge/run.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
F="$HERE/../../functions"
OUT="$(mktemp -d)"
cp "$HERE"/*.cjs "$OUT"/
cd "$OUT"
npx -y esbuild "$F/_shared/assistant-crypto.ts" --bundle --format=cjs --platform=node --outfile=crypto.cjs --log-level=error
npx -y esbuild "$F/whatsapp-assistant/index.ts" --bundle --format=cjs --platform=node --outfile=webhook.cjs \
  --alias:npm:@supabase/supabase-js@2.45.4=./mock-sb.cjs --log-level=error
npx -y esbuild "$F/assistant-notify/index.ts" --bundle --format=cjs --platform=node --outfile=notify-bundle.cjs \
  --alias:npm:@supabase/supabase-js@2.45.4=./mock-sb2.cjs --log-level=error
echo "== Webhook : consentement, STOP, abonnement =="; node flow.cjs 2>/dev/null
echo; echo "== Rendez-vous (lot 11) =="; node rdv.cjs 2>/dev/null
echo; echo "== Démarrer une demande (lot 14) =="; node dem.cjs 2>/dev/null
echo; echo "== Consultation des taxes (lot 15) =="; node taxes.cjs 2>/dev/null
echo; echo "== Langues (lot 13) =="; node langue.cjs 2>/dev/null
echo; echo "== Worker : envoi des notifications =="; node notify.cjs 2>/dev/null
