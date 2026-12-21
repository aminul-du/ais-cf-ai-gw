#!/usr/bin/env bash
# verify.sh — run AFTER `npx wrangler dev` is up in another terminal
set -uo pipefail
BASE="${1:-http://localhost:8787}"

echo "═══ VERIFY — $BASE ═══"; echo ""

echo "[1/4] GET / (Next.js via OpenNext)"
BODY=$(mktemp); CODE=$(curl -s -o "$BODY" -w "%{http_code}" "$BASE/" || echo 000)
CT=$(curl -s -o /dev/null -w "%{content_type}" "$BASE/" 2>/dev/null || echo "?")
echo "  HTTP $CODE  ($CT)"
head -c 200 "$BODY" | sed 's/^/    /'; echo ""

echo "[2/4] GET /api/health"
curl -s "$BASE/api/health" | sed 's/^/    /'; echo ""

echo "[3/4] POST /api/chat"
curl -s -X POST "$BASE/api/chat" -H "content-type: application/json" \
  -d '{"prompt":"ping"}' | sed 's/^/    /'; echo ""
rm -f "$BODY"
echo "═══ Done ═══"
