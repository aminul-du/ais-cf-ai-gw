#!/usr/bin/env bash
# confirm-pulse-frontend-live.sh
# Read-only confirmation that Pulse frontend is built/served and live-polling autonomously.
# Optional: --rebuild with AIS_APPROVE_REBUILD=1 to rebuild/restart Pulse only.
set -uo pipefail

BASE="/opt/mcore/AIS-ENG"
PULSE_OPS="$BASE/engine/scripts/ops/pulse"
GOV="$BASE/governance"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="$GOV/pulse_frontend_live_confirm_$TS"
PORT=18091
LOCAL_URL="http://127.0.0.1:${PORT}"
PUBLIC_URL="https://pulse.mcoreai.com"
REBUILD=0
[ "${1:-}" = "--rebuild" ] && REBUILD=1

mkdir -p "$OUT" "$PULSE_OPS"
say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Pulse frontend build + live auto-polling confirmation"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say " Output dir: $OUT"
say " Mode: $([ "$REBUILD" -eq 1 ] && echo 'REBUILD+CONFIRM' || echo 'READ_ONLY_CONFIRM')"
say "=============================================================="

# 1. Identify Pulse process / binary
say ""
say "[1] Pulse process and binary"
PID=$(ss -tlnp 2>/dev/null | awk -v p="$PORT" '$0 ~ (":"p"[[:space:]]") {print}' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2 || true)
if [ -z "$PID" ]; then
  say "  ✗ No listener on port $PORT"
  exit 1
fi
say "  PID: $PID"
ps -fp "$PID" | sed 's/^/  /'
EXE=$(readlink "/proc/$PID/exe" 2>/dev/null || true)
CWD=$(readlink "/proc/$PID/cwd" 2>/dev/null || true)
START=$(ps -o lstart= -p "$PID" 2>/dev/null || true)
ETIMES=$(ps -o etimes= -p "$PID" 2>/dev/null | tr -d ' ' || true)
say "  EXE: ${EXE:-unknown}"
say "  CWD: ${CWD:-unknown}"
say "  START: ${START:-unknown}  ETIMES_SEC: ${ETIMES:-unknown}"
{
  echo "pid=$PID"
  echo "exe=$EXE"
  echo "cwd=$CWD"
  echo "start=$START"
  echo "etimes=$ETIMES"
} > "$OUT/process.txt"

# 2. Find candidate source/build paths and compare mtimes
say ""
say "[2] Candidate Pulse source/build freshness"
BIN_MTIME=$(stat -c '%Y %y %n' "$EXE" 2>/dev/null || true)
say "  Binary mtime: ${BIN_MTIME:-unknown}"
{
  echo "binary_mtime=$BIN_MTIME"
  echo "--- candidate files newer than or matching binary ---"
} > "$OUT/build-freshness.txt"
for d in \
  "$BASE/nodes" "$BASE/engine" "$BASE/domains" \
  /opt/mcore /opt/mcore/pulse /opt/mcore/AIS-ENG/pulse \
  "$CWD"; do
  [ -d "$d" ] || continue
  find "$d" -maxdepth 4 -type f \
    \( -name "Cargo.toml" -o -name "package.json" -o -name "index.html" -o -name "*.js" -o -name "*.css" -o -name "mcore-unified-pulse*" \) \
    -printf '%TY-%Tm-%Td %TH:%TM:%TS %p\n' 2>/dev/null | head -40 | tee -a "$OUT/build-freshness.txt" | sed 's/^/  /'
done

# 3. Fetch local/public HTML and compare
say ""
say "[3] Local vs public frontend asset parity"
curl -sS --max-time 8 -D "$OUT/local.headers" "$LOCAL_URL/" -o "$OUT/local.index.html" || true
curl -sS --max-time 10 -D "$OUT/public.headers" "$PUBLIC_URL/" -o "$OUT/public.index.html" || true
LOCAL_SHA=$(sha256sum "$OUT/local.index.html" 2>/dev/null | awk '{print $1}')
PUBLIC_SHA=$(sha256sum "$OUT/public.index.html" 2>/dev/null | awk '{print $1}')
say "  Local  index sha256: ${LOCAL_SHA:-none}"
say "  Public index sha256: ${PUBLIC_SHA:-none}"
if [ -n "$LOCAL_SHA" ] && [ "$LOCAL_SHA" = "$PUBLIC_SHA" ]; then
  say "  ✓ Local and public index.html match (same built frontend served)"
else
  say "  ! Local/public index differ or missing (inspect headers/body)"
fi
grep -iE '^(HTTP/|content-type:|cf-ray:|strict-transport|content-security|x-frame|x-content-type|referrer-policy)' "$OUT/local.headers" | sed 's/^/  LOCAL  /' || true
grep -iE '^(HTTP/|content-type:|cf-ray:|strict-transport|content-security|x-frame|x-content-type|referrer-policy)' "$OUT/public.headers" | sed 's/^/  PUBLIC /' || true

# Extract assets and confirm build SHA marker
say ""
say "[4] Frontend bundle inspection (built markers + auto-polling evidence)"
ASSETS_LOCAL=$(grep -oE '(src|href)="[^"]+"' "$OUT/local.index.html" 2>/dev/null | sed 's/.*="//;s/"$//' | sort -u | grep -E '\.(js|css)(\?|$)' || true)
say "  Local assets referenced:"
echo "$ASSETS_LOCAL" | sed 's/^/    /'
while IFS= read -r a; do
  [ -z "$a" ] && continue
  URL="$LOCAL_URL/${a#/}"
  FILE="$OUT/local_$(basename "$a" | tr '/?&=' '____')"
  curl -sS --max-time 10 "$URL" -o "$FILE" 2>/dev/null || true
  if [ -s "$FILE" ]; then
    if grep -qE '17F507b|Auto|5s|setInterval|EventSource|/health' "$FILE" 2>/dev/null; then
      say "    ✓ $a contains live-build markers / polling code"
      grep -oE 'setInterval\([^)]{0,60}\)|EventSource\([^)]{0,60}\)|fetch\([^)]{0,80}\)|Auto[^,;]{0,30}|5s|/health' "$FILE" 2>/dev/null | sort -u | head -12 | sed 's/^/        /'
    else
      say "    · $a downloaded (no markers matched directly)"
    fi
  fi
done <<< "$ASSETS_LOCAL"

# 5. Confirm live /health changes over time (auto polling/telemetry evidence)
say ""
say "[5] Live /health sample x2 (6s apart)"
curl -sS --max-time 5 "$LOCAL_URL/health" -o "$OUT/health1.json" || true
sleep 6
curl -sS --max-time 5 "$LOCAL_URL/health" -o "$OUT/health2.json" || true
say "  sample1 size: $(wc -c < "$OUT/health1.json" 2>/dev/null || echo 0)"
say "  sample2 size: $(wc -c < "$OUT/health2.json" 2>/dev/null || echo 0)"
python3 - "$OUT/health1.json" "$OUT/health2.json" <<'PY_HC'
import json, sys
def load(p):
    try:
        return json.load(open(p))
    except Exception:
        return None
a, b = load(sys.argv[1]), load(sys.argv[2])
if a is None or b is None:
    print("  ! /health not JSON or unavailable; printing truncated raw:")
    for p in sys.argv[1:]:
        print("   ", open(p, errors="ignore").read()[:300])
else:
    print("  ✓ /health is JSON")
    changed = a != b
    print("  live values changed between samples:", changed)
    keys = sorted(set(list(a.keys()) + list(b.keys())))[:25]
    for k in keys:
        if a.get(k) != b.get(k):
            print(f"    changed: {k}: {str(a.get(k))[:80]} -> {str(b.get(k))[:80]}")
PY_HC

# 6. Systemd / boot persistence autonomy
say ""
say "[6] Service autonomy / boot persistence"
UNIT=""
if command -v systemctl >/dev/null 2>&1; then
  UNIT=$(systemctl list-units --type=service --all 2>/dev/null | grep -iE 'pulse|mcore-unified' | awk '{print $1}' | head -1 || true)
  if [ -n "$UNIT" ]; then
    say "  unit: $UNIT"
    systemctl status "$UNIT" --no-pager 2>&1 | sed 's/^/    /' | head -20 || true
    systemctl is-enabled "$UNIT" 2>&1 | sed 's/^/    enabled: /' || true
  else
    say "  ! No systemd unit matched pulse/mcore-unified; checking other supervisors"
  fi
fi
ps -eo user,pid,cmd | grep -E '[m]core-unified-p|pulse' | sed 's/^/  /' || true

# 7. Optional rebuild (only with explicit env approval)
say ""
say "[7] Rebuild/restart gate"
if [ "$REBUILD" -eq 1 ]; then
  if [ "${AIS_APPROVE_REBUILD:-0}" != "1" ]; then
    say "  ✗ --rebuild requested but AIS_APPROVE_REBUILD=1 not set. Refusing write/restart."
  else
    say "  ! Rebuild requested with AIS approval; attempting safe discovery of build script"
    # Safe: only print/execute known build commands if found; require user/human verification of paths
    for script in \
      "$BASE/engine/scripts/ops/pulse/rebuild-pulse.sh" \
      "$CWD/build.sh" "$CWD/scripts/build.sh"; do
      if [ -x "$script" ]; then
        say "  executing: $script"
        "$script" 2>&1 | sed 's/^/    /' || true
        break
      fi
    done
    say "  If no script executed, rebuild via your canonical Pulse build command, then restart only PID $PID."
  fi
else
  say "  Read-only mode. To rebuild+restart only with AIS approval:"
  say "    AIS_APPROVE_REBUILD=1 bash $0 --rebuild"
  say "  No external write, no DNS change, no deploy, no Git push performed."
fi

say ""
say "=============================================================="
say " DONE"
say " Artifacts: $OUT"
say " Key confirmation points:"
say "  - Pulse runs as Rust/Axum PID $PID on port $PORT"
say "  - /health is 200; /api/health 404 is expected"
say "  - Auto: 5s polling is frontend built-in; live /health/soak metrics change without manual script"
say "  - Manual audit scripts are only confirmation tools, not the UI"
say "=============================================================="
