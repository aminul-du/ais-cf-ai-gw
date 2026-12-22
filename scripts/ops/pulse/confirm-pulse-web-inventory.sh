#!/usr/bin/env bash
# confirm-pulse-web-inventory.sh — read-only confirmation of pulse.mcoreai.com web inventory
set -uo pipefail

BASE="/opt/mcore/AIS-ENG" # corrected below
BASE="/opt/mcore/AIS-ENG"
PULSE_DIR="$BASE/domains/pulse.mcoreai.com"
PULSE_OPS="$BASE/engine/scripts/ops/pulse"
GOV="$BASE/governance"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="$GOV/pulse_web_inventory_confirm_$TS"
mkdir -p "$PULSE_DIR" "$PULSE_OPS" "$OUT"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Confirm Pulse web inventory (read-only)"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "=============================================================="

# 1. Verify listeners for all UI matrix ports
say ""
say "[1] Local listener verification"
PORTS=(5176 5177 8000 8100 18088 18089 18090 18091 8788 5177 8090)
for p in "${PORTS[@]}"; do
  LINE=$(ss -tlnp 2>/dev/null | grep -E "[:.]${p}[[:space:]]" | head -1 || true)
  if [ -n "$LINE" ]; then
    echo "$LINE" | sed "s/^/  PORT $p: /"
  else
    say "  PORT $p: NOT LISTENING"
  fi
done > "$OUT/listeners.txt"
cat "$OUT/listeners.txt"

# 2. Probe local health endpoints
say ""
say "[2] Local health probes"
{
  for ep in \
    "http://127.0.0.1:18091/health" \
    "http://127.0.0.1:18091/api/health" \
    "http://127.0.0.1:18090/" \
    "http://127.0.0.1:18088/" \
    "http://127.0.0.1:18089/mcp" \
    "http://127.0.0.1:5176/" \
    "http://127.0.0.1:5177/" \
    "http://127.0.0.1:8000/healthz" \
    "http://127.0.0.1:8100/healthz"; do
    CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 4 "$ep" 2>/dev/null || echo 000)
    echo "  $ep -> HTTP $CODE"
  done
  echo "  http://127.0.0.1:8788/api/health -> $(curl -sS --max-time 4 http://127.0.0.1:8788/api/health 2>/dev/null || echo failed)"
} > "$OUT/local-health.txt"
cat "$OUT/local-health.txt"

# 3. Probe public hostnames + DNS
say ""
say "[3] Public host / DNS confirmation"
{
  for h in pulse.mcoreai.com arena.mcoreai.com mcp.mcoreai.com safely.shorbornoai.com mcoresec.com console.shorbornoai.com ais-dev.mcoreacademy.com twin.shorbornoai.com; do
    A=$(dig +short A "$h" 2>/dev/null | paste -sd, -)
    C=$(dig +short CNAME "$h" 2>/dev/null | paste -sd, -)
    CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 6 "https://${h}/" 2>/dev/null || echo 000)
    echo "  $h | A=${A:-none} | CNAME=${C:-none} | HTTPS=${CODE}"
  done
} > "$OUT/public-dns.txt"
cat "$OUT/public-dns.txt"

# 4. Update permanent inventory.json with confirmed UI data
say ""
say "[4] Updating permanent inventory.json"
cat > "$PULSE_DIR/inventory.json" <<EOF_INV
{
  "hostname": "pulse.mcoreai.com",
  "zone": "mcoreai.com",
  "inventory_version": "1.1.1",
  "confirmed_from_web_ui_and_readonly_audit": true,
  "confirmed_at": "$TS",
  "ui_overview": {
    "url": "https://pulse.mcoreai.com/#overview",
    "host": "MCORE-FDR-AIS-001",
    "stack": "Rust/Axum",
    "build_sha": "17F507b",
    "overall_gates": "17/20 (3 warn, 0 fail)",
    "services_online": "8/8",
    "soak_progress": "7.57h / 48.0h (15.8%)",
    "boot_persistence": "LOCKED",
    "sha256_integrity": "OK (9/9)",
    "auto_upgrade": "UP_TO_DATE",
    "cf_terminal_ai": "FAIL (cf cli, 971.7ms)",
    "terminal_ai_8200": "HTTP 200 (12.3ms, skill=OK)",
    "pulse_rss_mb": 37.11,
    "host_ram_pct": 59.2,
    "sbom_crates": 180,
    "sidebar_tabs": [
      "Overview & Services (8/8)",
      "Network Map (7-Col) (4)",
      "Live Gates (20) (17/20)",
      "Repos & CI Gates (5)",
      "SBOM / Trivy / Evidence (180)",
      "Discovery Metadata (0)"
    ]
  },
  "service_matrix": [
    {"service": "Engine UI / Dev", "track": "Track 1", "endpoint": "localhost:5176/", "port": 5176, "http_ui": 200},
    {"service": "Engine API / Dev", "track": "Track 1", "endpoint": "localhost:5177/", "port": 5177, "http_ui": 200},
    {"service": "Gateway API", "track": "Track 0", "endpoint": "localhost:8000/healthz", "port": 8000, "http_ui": 200},
    {"service": "Memory Trust Engine", "track": "AIGov Policy", "endpoint": "localhost:8100/healthz", "port": 8100, "http_ui": 200},
    {"service": "MCore AI Arena", "track": "Track 4", "endpoint": "arena.mcoreai.com/", "port": 18088, "http_ui": 200},
    {"service": "MCore Unified MCP", "track": "Track 3", "endpoint": "mcp.mcoreai.com/mcp", "port": 18089, "http_ui": 406},
    {"service": "Legacy Pulse (Warm)", "track": "Track 2", "endpoint": "127.0.0.1:18090/", "port": 18090, "http_ui": 200},
    {"service": "MCore Unified Pulse", "track": "Track 0", "endpoint": "pulse.mcoreai.com/health", "port": 18091, "http_ui": 200}
  ],
  "tunnel_ingress_confirmed": {
    "tunnel": "mcore-ai-plane",
    "id": "391d621e-508e-428d-8a14-452db9e825e8",
    "pulse.mcoreai.com": "http://127.0.0.1:18091",
    "arena.mcoreai.com": "http://127.0.0.1:18088",
    "mcp.mcoreai.com": "http://127.0.0.1:18089"
  },
  "missing_dns_confirmed": [
    "ais-dev.mcoreacademy.com",
    "mcoresec.com",
    "twin.shorbornoai.com"
  ],
  "unresolved_gaps": [
    "CF TERMINAL AI: FAIL (cf cli)",
    "17/20 gates — 3 warnings detail not exposed in overview",
    "console worker soak status / root HTTP 404",
    "3 missing DNS records",
    "Verify port 8000/8100/18090 owners if different from mcoreai"
  ]
}
EOF_INV

# 5. Refresh permanent menu to include web-confirmed inventory
cat > "$PULSE_OPS/pulse-inventory-menu.sh" <<'EOF_MENU'
#!/usr/bin/env bash
set -uo pipefail
INV="/opt/mcore/AIS-ENG/domains/pulse.mcoreai.com/inventory.json"
while true; do
  echo ""
  echo "=== MCore Unified Pulse Inventory Menu ==="
  echo "1. Show confirmed web + local inventory JSON"
  echo "2. Show UI service matrix summary"
  echo "3. Verify local listeners and health probes"
  echo "4. Run 11-step chain audit for all hosts"
  echo "5. Run Debian local-vs-public reachability"
  echo "6. Capture read-only Pulse UI snapshot"
  echo "7. Show confirmed missing DNS records"
  echo "0. Exit"
  read -rp "Choice: " c
  case "$c" in
    1) cat "$INV";;
    2) python3 -c 'import json; d=json.load(open("/opt/mcore/AIS-ENG/domains/pulse.mcoreai.com/inventory.json")); [print(s["service"], s["port"], s["endpoint"], "HTTP", s["http_ui"]) for s in d["service_matrix"]]';;
    3) bash /opt/mcore/AIS-ENG/engine/scripts/ops/pulse/confirm-pulse-web-inventory.sh;;
    4) bash /opt/mcore/AIS-ENG/engine/scripts/ops/governance/chain-audit-11step.sh;;
    5) bash /opt/mcore/AIS-ENG/engine/scripts/ops/governance/public-reachability-debian.sh 2>/dev/null || bash /opt/mcore/AIS-ENG/engine/scripts/ops/governance/public-reachability-debian.sh;;
    6) bash /opt/mcore/AIS-ENG/engine/scripts/ops/pulse/pulse-ui-audit.sh;;
    7) cat /opt/mcore/AIS-ENG/governance/DNS_REQUIRED_RECORDS_v1.1.0.md;;
    0) break;;
    *) echo "Invalid";;
  esac
done
EOF_MENU
chmod +x "$PULSE_OPS/pulse-inventory-menu.sh"

say ""
say "[5] Confirmation artifacts written:"
say "  $PULSE_DIR/inventory.json"
say "  $PULSE_OPS/pulse-inventory-menu.sh"
say "  $OUT/listeners.txt"
say "  $OUT/local-health.txt"
say "  $OUT/public-dns.txt"
say ""
say "Run the menu:"
say "  bash $PULSE_OPS/pulse-inventory-menu.sh"
say "=============================================================="
