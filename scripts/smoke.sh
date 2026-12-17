#!/usr/bin/env sh
# Test de bout en bout : sh scripts/smoke.sh [url]
# (défaut : http://127.0.0.1:8000)
set -eu
URL="${1:-http://127.0.0.1:8000}"

# Attend que l'API réponde (démarrage du conteneur / des pods).
curl -fsS --retry 30 --retry-delay 1 --retry-all-errors "$URL/healthz"; echo
curl -fsS "$URL/readyz"; echo
curl -fsS "$URL/"; echo
curl -fsS -H 'Content-Type: application/json' \
  -d '{"values":[1,2,3]}' "$URL/api/v1/stats" | grep -q '"mean":2.0'
echo "Smoke test OK"
