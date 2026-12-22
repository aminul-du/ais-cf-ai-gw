#!/usr/bin/env bash
# public-reachability-debian.sh — compare Debian local resolver vs public resolvers
set -uo pipefail
HOSTS=(pulse.mcoreai.com arena.mcoreai.com mcp.mcoreai.com console.shorbornoai.com ais-dev.mcoreacademy.com safely.shorbornoai.com mcoresec.com shorbornoai.com twin.shorbornoai.com)
OUT="/opt/mcore/AIS-ENG" # replaced below
OUT="/opt/mcore/AIS-ENG/governance/evidence/$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
for h in "${HOSTS[@]}"; do
  {
  echo "=== $h ==="
  echo "etc_hosts: $(grep -E "[[:space:]]${h}([[:space:]]|$)" /etc/hosts 2>/dev/null || echo none)"
  echo "getent: $(getent ahosts "$h" 2>/dev/null | awk '{print $1}' | sort -u | paste -sd, - || echo none)"
  echo "local_resolver_A: $(dig +short A "$h" 2>/dev/null | paste -sd, - || echo none)"
  echo "public_1.1.1.1_A: $(dig @1.1.1.1 +short A "$h" 2>/dev/null | paste -sd, - || echo none)"
  echo "public_8.8.8.8_A: $(dig @8.8.8.8 +short A "$h" 2>/dev/null | paste -sd, - || echo none)"
  echo "tcp443: $(timeout 3 bash -c "cat < /dev/null > /dev/tcp/${h}/443" 2>/dev/null && echo OPEN || echo CLOSED_OR_UNREACHABLE)"
  echo "curl: $(curl -sS -o /dev/null -w '%{http_code}' --max-time 6 "https://${h}/" 2>/dev/null || echo 000)"
  } | tee "$OUT/reachability-summary.txt" >/dev/null
done
echo "Written: $OUT/reachability-summary.txt"
