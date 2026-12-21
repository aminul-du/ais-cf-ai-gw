#!/usr/bin/env bash
set -uo pipefail
PORT="${1:-8788}"
PROJECT="/opt/mcore/AIS-ENG/engine"

PIDS=""
if command -v lsof >/dev/null 2>&1; then
  PIDS=$(lsof -ti :"$PORT" 2>/dev/null || true)
else
  LINE=$(ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" | head -1 || true)
  if [ -n "$LINE" ]; then
    PIDS=$(echo "$LINE" | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u | tr '\n' ' ')
  fi
fi

if [ -z "$PIDS" ]; then
  echo "port $PORT free"
  exit 0
fi

for pid in $PIDS; do
  [ -r "/proc/$pid/cmdline" ] || continue
  CMD=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
  if echo "$CMD" | grep -q "$PROJECT" && (echo "$CMD" | grep -q "workerd" || echo "$CMD" | grep -q "wrangler"); then
    echo "Killing AIS-ENG PID $pid"
    kill "$pid" 2>/dev/null || true
  else
    echo "SKIP PID $pid (not AIS-ENG wrangler/workerd)"
  fi
done

sleep 1
if command -v lsof >/dev/null 2>&1; then
  lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || echo "port $PORT free"
else
  ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" || echo "port $PORT free"
fi
