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
