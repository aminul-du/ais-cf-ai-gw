#!/usr/bin/env bash
# deep-audit-chain.sh — full chain audit for MCore domains
set -uo pipefail

HOSTS=(
  "pulse.mcoreai.com"
  "arena.mcoreai.com"
  "mcp.mcoreai.com"
  "console.shorbornoai.com"
  "ais-dev.mcoreacademy.com"
  "safely.shorbornoai.com"
  "mcoresec.com"
  "shorbornoai.com"
)

say() { printf '%s\n' "$*"; }
line() { printf '%s\n' "──────────────────────────────────────────────────────────────"; }

say "=============================================================="
say " MCore full chain audit"
say " Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "=============================================================="

for h in "${HOSTS[@]}"; do
  line
  say "HOST: $h"
  line

  # 1. NS / zone delegation
  say "[1] NS delegation"
  dig +short NS "$(echo "$h" | awk -F. '{print $(NF-1)"."$NF}')" 2>/dev/null | sed 's/^/    /' || say "    (none)"

  # 2. CNAME chain
  say "[2] CNAME chain (full)"
  dig +short CNAME "$h" 2>/dev/null | sed 's/^/    /' || say "    (none)"

  # 3. A / AAAA
  say "[3] A / AAAA records"
  A=$(dig +short A "$h" 2>/dev/null | head -3)
  AAAA=$(dig +short AAAA "$h" 2>/dev/null | head -3)
  say "    A:    ${A:-(none)}"
  say "    AAAA: ${AAAA:-(none)}"

  # 4. DNSSEC / validation flags
  say "[4] DNSSEC validation (dig +dnssec)"
  dig +dnssec +short "$h" 2>/dev/null | sed 's/^/    /' || true
  dig "$h" 2>/dev/null | awk '/flags:/{print "    "$0}' | head -2

  # 5. Proxied? (proxied → CF edge IPs 104.x / 172.67.x / 173.245.x)
  if echo "$A" | grep -qE '^(104\.|172\.6[4-9]\.|172\.7[0-1]\.|173\.245\.|103\.2[12]\.|141\.101\.|108\.162\.)'; then
    say "    → Cloudflare edge IP (Proxied = ON)"
  else
    say "    → Not proxied, or no record"
  fi

  # 6. TLS certificate (SNI)
  say "[5] TLS certificate"
  echo | timeout 6 openssl s_client -servername "$h" -connect "${h}:443" 2>/dev/null \
    | openssl x509 -noout -subject -issuer -dates 2>/dev/null | sed 's/^/    /' \
    || say "    (no TLS response)"

  # 7. HTTP edge response
  say "[6] HTTP response (HEAD)"
  curl -sS -o /dev/null -D - --max-time 8 -I "https://${h}/" 2>/dev/null \
    | awk 'NR<=15{print "    "$0}' || say "    (no response)"

  # 8. Tunnel ingress check for this hostname
  say "[7] Tunnel ingress match (reads all configs under ~/.cloudflared)"
  for cfg in "$HOME"/.cloudflared/*.yml "$HOME"/.cloudflared/*.yaml; do
    [ -f "$cfg" ] || continue
    if grep -q "hostname: ${h}" "$cfg" 2>/dev/null; then
      say "    config: $cfg"
      awk -v h="$h" '/hostname:/{c=$0} /service:/{if(c ~ h){print "    "c; print "    "$0; c=""}}' "$cfg"
    fi
  done

  # 9. Local port from ingress, check listener
  say "[8] Local origin listener"
  PORT=$(grep -hA1 "hostname: ${h}" "$HOME"/.cloudflared/*.yml 2>/dev/null \
         | grep -oE 'localhost:[0-9]+|127\.0\.0\.1:[0-9]+' | head -1 | cut -d: -f2 || true)
  if [ -n "$PORT" ]; then
    say "    mapped port: $PORT"
    if ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]"; then
      say "    ✓ listener present on $PORT"
    else
      say "    ✗ nothing listening on $PORT"
    fi
  else
    say "    (no ingress mapping found for this host)"
  fi

  # 10. Origin health (if we have a port)
  if [ -n "${PORT:-}" ]; then
    say "[9] Origin /api/health"
    curl -sS --max-time 4 "http://localhost:${PORT}/api/health" 2>/dev/null | sed 's/^/    /' || say "    (no response)"
  fi

  say ""
done

line
say "TUNNELS (all configs on this machine)"
line
cloudflared tunnel list 2>/dev/null | sed 's/^/  /' || say "  (cloudflared list failed)"

line
say "RUNNING CONNECTORS (all users)"
line
ps -eo user,pid,etime,cmd | grep -E '[c]loudflared tunnel' | sed 's/^/  /' || true

line
say "DONE"
