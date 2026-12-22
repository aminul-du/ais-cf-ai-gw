#!/usr/bin/env bash
set -uo pipefail
TS=$(date -u +%Y%m%d-%H%M%S)
OUT="/opt/mcore/AIS-ENG/governance/pulse_ui_audit_${TS}"
mkdir -p "$OUT"
BASE_LOCAL="http://127.0.0.1:18091"
BASE_PUBLIC="https://pulse.mcoreai.com"
for name in local public; do
  if [ "$name" = "local" ]; then URL="$BASE_LOCAL"; else URL="$BASE_PUBLIC"; fi
  curl -sS --max-time 10 -D "$OUT/${name}_headers.txt" "$URL/" -o "$OUT/${name}_index.html" 2>/dev/null || true
  echo "== $name $URL ==" >> "$OUT/summary.txt"
  grep -iE '^(http/|server:|content-type:|strict-transport-security:|content-security-policy:|x-frame-options:|x-content-type-options:|referrer-policy:|cf-ray:)' "$OUT/${name}_headers.txt" 2>/dev/null >> "$OUT/summary.txt" || true
  grep -oE '(src|href)="[^"]+"' "$OUT/${name}_index.html" 2>/dev/null | sort -u >> "$OUT/${name}_assets.txt" || true
  grep -oE 'https?://[^"'\''[:space:]]+' "$OUT/${name}_index.html" 2>/dev/null | sort -u >> "$OUT/${name}_external_hosts.txt" || true
done
echo "Pulse UI read-only snapshot written to $OUT"
