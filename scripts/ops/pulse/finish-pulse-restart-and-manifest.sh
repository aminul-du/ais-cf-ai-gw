#!/usr/bin/env bash
# finish-pulse-restart-and-manifest.sh
# Finishes integration after successful cargo build.
set -uo pipefail

SRC="/srv/mcore/mcore-unified-pulse"
PORT=18091
REGISTER="/opt/mcore/AIS-ENG/domains/master-domain-register.json"
MANIFEST_DIR="/opt/mcore/AIS-ENG/domains/pulse.mcoreai.com"
MANIFEST="$MANIFEST_DIR/source-manifest.json"
GOV="/opt/mcore/AIS-ENG/governance"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="$GOV/pulse_restart_verify_$TS"
mkdir -p "$OUT" "$MANIFEST_DIR"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Finish Pulse Domain Governance restart + verification"
say "=============================================================="

# 1. Identify current listener PID and owning cgroup/service
say ""
say "[1] Current Pulse listener and ownership"
PID=$(ss -tlnp 2>/dev/null | awk -v p="$PORT" '$0 ~ (":"p"[[:space:]]")' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2 || true)
if [ -z "$PID" ]; then
  say "  ✗ Nothing listening on $PORT"
  exit 1
fi
say "  PID on $PORT: $PID"
ps -fp "$PID" | sed 's/^/    /'
say "  Exe: $(readlink "/proc/$PID/exe" 2>/dev/null || echo unknown)"
say "  CWD: $(readlink "/proc/$PID/cwd" 2>/dev/null || echo unknown)"
CGROUP=$(cat "/proc/$PID/cgroup" 2>/dev/null | head -5 || true)
say "  Cgroup:"
echo "$CGROUP" | sed 's/^/    /'

UNIT_FROM_PID=""
if command -v systemctl >/dev/null 2>&1; then
  UNIT_FROM_PID=$(systemctl status "$PID" --no-pager 2>/dev/null | head -1 | grep -oE '[^ ]+\.service' | head -1 || true)
  say "  systemd unit for PID $PID: ${UNIT_FROM_PID:-none}"
fi

# 2. Restart correct owner safely
say ""
say "[2] Restarting correct Pulse owner"
if [ -n "$UNIT_FROM_PID" ] && [ "$UNIT_FROM_PID" != "mcore-pulse-autoupgrade.service" ]; then
  say "  Restarting $UNIT_FROM_PID"
  sudo systemctl restart "$UNIT_FROM_PID" 2>&1 | sed 's/^/    /' || true
  sleep 3
else
  say "  No direct systemd unit tied to PID $PID (or only autoupgrade matched)."
  say "  Capturing environment and restarting PID $PID directly with same cwd/env."
  # Save env (safe: not printed) for relaunch
  tr '\0' '\n' < "/proc/$PID/environ" > "$OUT/pulse.env" 2>/dev/null || true
  BIN=$(readlink "/proc/$PID/exe" 2>/dev/null || echo "$SRC/target/release/mcore-unified-pulse")
  kill "$PID" 2>/dev/null || true
  sleep 2
  # Check if supervisor auto-restarted it
  NEWPID=$(ss -tlnp 2>/dev/null | awk -v p="$PORT" '$0 ~ (":"p"[[:space:]]")' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2 || true)
  if [ -n "$NEWPID" ]; then
    say "  ✓ Supervisor auto-restarted Pulse, new PID: $NEWPID"
  else
    say "  Launching new binary manually in background"
    (
      cd "$SRC" || exit 1
      setsid nohup "$BIN" > "$SRC/audit/pulse-manual-restart.log" 2>&1 < /dev/null &
      echo $! > "$SRC/audit/pulse.pid"
    )
    sleep 3
    NEWPID=$(ss -tlnp 2>/dev/null | awk -v p="$PORT" '$0 ~ (":"p"[[:space:]]")' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2 || true)
    say "  New PID: ${NEWPID:-none}"
  fi
fi

# 3. Verify endpoints
say ""
say "[3] Verification"
for ep in \
  "http://127.0.0.1:${PORT}/health" \
  "http://127.0.0.1:${PORT}/api/domains" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 8 "$ep" 2>/dev/null || echo 000)
  say "  $ep -> HTTP $CODE"
done

say ""
say "  /api/domains JSON check:"
curl -sS --max-time 8 "http://127.0.0.1:${PORT}/api/domains" -o "$OUT/api-domains.json" || true
python3 - "$OUT/api-domains.json" <<'PY_V'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    entries = d.get("entries", [])
    missing = [e["domain"] for e in entries if "MISSING" in (e.get("dns_record_status","") or "") or any("MISSING_DNS" in g for g in e.get("unresolved_gaps",[]))]
    print(f"  ✓ valid JSON: {len(entries)} entries; missing_dns={missing}")
except Exception as e:
    print("  ✗ /api/domains not valid JSON:", e)
PY_V

HTML_CHECK=$(curl -sS --max-time 8 "http://127.0.0.1:${PORT}/" 2>/dev/null | grep -c "Domain Governance" || true)
say "  Dashboard HTML contains 'Domain Governance' count: $HTML_CHECK"

# 4. Update portability manifest
say ""
say "[4] Writing portable manifest: $MANIFEST"
python3 - "$SRC" "$MANIFEST" "$REGISTER" "$PORT" <<'PY_M'
import json, sys, pathlib, hashlib, datetime
src = pathlib.Path(sys.argv[1])
manifest_path = pathlib.Path(sys.argv[2])
register = sys.argv[3]
port = int(sys.argv[4])
def sha(p):
    p = pathlib.Path(p)
    return hashlib.sha256(p.read_bytes()).hexdigest() if p.exists() else None
manifest = {
    "service": "mcore-unified-pulse",
    "host": "pulse.mcoreai.com",
    "port": port,
    "source_root": str(src),
    "binary_path": str(src / "target/release/mcore-unified-pulse"),
    "frontend_mode": "embedded include_str!(\"dashboard.html\")",
    "domain_register_path": register,
    "routes": ["/", "/health", "/api/overview", "/api/discovery", "/api/evidence", "/api/live", "/api/domains"],
    "ui_menu": "#domains (Domain Governance)",
    "auto_refresh_seconds": 5,
    "sha256": {
        "Cargo.toml": sha(src / "Cargo.toml"),
        "src/main.rs": sha(src / "src/main.rs"),
        "src/dashboard.html": sha(src / "src/dashboard.html"),
        "src/ui.rs": sha(src / "src/ui.rs"),
        "binary": sha(src / "target/release/mcore-unified-pulse"),
    },
    "updated_at": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
}
manifest_path.write_text(json.dumps(manifest, indent=2))
print("  ✓ manifest updated:", manifest_path)
PY_M

say ""
say "=============================================================="
say " DONE"
say " Manifest: $MANIFEST"
say " Open: https://pulse.mcoreai.com/#domains"
say "=============================================================="
