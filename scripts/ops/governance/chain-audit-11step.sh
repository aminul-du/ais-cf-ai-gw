#!/usr/bin/env bash
# chain-audit-11step.sh — read-only 11-step chain audit for all hosts
set -uo pipefail
HOSTS=(
 pulse.mcoreai.com arena.mcoreai.com mcp.mcoreai.com console.shorbornoai.com
 ais-dev.mcoreacademy.com safely.shorbornoai.com mcoresec.com shorbornoai.com
 api.shorbornoai.com sandbox.shorbornoai.com voice.shorbornoai.com spoke.shorbornoai.com
 twin.shorbornoai.com voice.kotlinbrain.com api.kotlinbrain.com shorbornoai.live
 kotlinbrain.com www.kotlinbrain.com shorbornoai.kotlinbrain.com
)
OUT="/opt/mcore/AIS-ENG/governance/evidence/$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
for h in "${HOSTS[@]}"; do
  echo "=== $h ===" | tee -a "$OUT/chain-summary.txt"
  # 1 NS/whois
  dig +short NS "${h#*.}" 2>/dev/null | sed "s/^/NS: /" | tee -a "$OUT/chain-summary.txt"
  # 2 CF zone presence via dig NS cloudflare
  # 3 DNS records local + public resolvers
  echo "LOCAL: $(dig +short CNAME "$h" | paste -sd, -) | A $(dig +short A "$h" | paste -sd, -) | AAAA $(dig +short AAAA "$h" | paste -sd, -)" | tee -a "$OUT/chain-summary.txt"
  echo "PUBLIC_1.1.1.1: $(dig @1.1.1.1 +short A "$h" | paste -sd, -) | CNAME $(dig @1.1.1.1 +short CNAME "$h" | paste -sd, -)" | tee -a "$OUT/chain-summary.txt"
  echo "PUBLIC_8.8.8.8: $(dig @8.8.8.8 +short A "$h" | paste -sd, -)" | tee -a "$OUT/chain-summary.txt"
  # 4 DNSSEC
  dig +dnssec "$h" 2>/dev/null | awk '/flags:/{print "DNSSEC_FLAGS: "$0}' | tee -a "$OUT/chain-summary.txt"
  # 5 Proxied
  # 6 TLS
  echo | timeout 6 openssl s_client -servername "$h" -connect "${h}:443" 2>/dev/null | openssl x509 -noout -subject -issuer -dates 2>/dev/null | sed "s/^/TLS: /" | tee -a "$OUT/chain-summary.txt"
  # 7 HTTP
  curl -sS -o /dev/null -w "HTTP %{http_code}\n" --max-time 8 "https://${h}/" 2>/dev/null | tee -a "$OUT/chain-summary.txt"
  # 8-9 tunnel/ingress
  grep -rn "hostname: ${h}" "$HOME"/.cloudflared/*.yml 2>/dev/null | sed "s/^/INGRESS_CFG: /" | tee -a "$OUT/chain-summary.txt"
  # 10-11 local port
  PORT=$(grep -hA1 "hostname: ${h}" "$HOME"/.cloudflared/*.yml 2>/dev/null | grep -oE ':(8788|5176|5177|8090|3020|18411|18413|1808[89]|1809[0-9]|1908[0-9])' | tr -d ':' | head -1)
  if [ -n "$PORT" ]; then
    ss -tlnp 2>/dev/null | grep -E "[:.]${PORT}[[:space:]]" | sed "s/^/LISTENER: /" | tee -a "$OUT/chain-summary.txt"
    curl -sS --max-time 4 "http://127.0.0.1:${PORT}/api/health" 2>/dev/null | sed "s/^/ORIGIN_HEALTH: /" | tee -a "$OUT/chain-summary.txt"
  fi
done
echo "Summary: $OUT/chain-summary.txt"
