#!/usr/bin/env bash
set -uo pipefail
PORT="${1:-8788}"
if command -v lsof >/dev/null 2>&1; then
  lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || echo "port $PORT free"
else
  ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" || echo "port $PORT free"
fi
