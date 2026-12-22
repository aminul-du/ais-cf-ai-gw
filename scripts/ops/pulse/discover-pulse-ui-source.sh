#!/usr/bin/env bash
# discover-pulse-ui-source.sh — read-only discovery of Pulse backend/frontend source
set -uo pipefail

PORT=18091
OUT="/opt/mcore/AIS-ENG/governance/pulse_ui_source_discovery_$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"

say() { printf '%s\n' "$*"; }
say "=== Pulse UI source discovery (read-only) ==="

PID=$(ss -tlnp 2>/dev/null | awk -v p="$PORT" '$0 ~ (":"p"[[:space:]]")' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2 || true)
[ -z "$PID" ] && { say "No listener on $PORT"; exit 1; }

EXE=$(readlink "/proc/$PID/exe" 2>/dev/null || true)
CWD=$(readlink "/proc/$PID/cwd" 2>/dev/null || true)
CMD=$(tr '\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null || true)

say "PID=$PID"
say "EXE=$EXE"
say "CWD=$CWD"
say "CMD=$CMD"

{
  echo "PID=$PID"
  echo "EXE=$EXE"
  echo "CWD=$CWD"
  echo "CMD=$CMD"
  echo "--- open files ---"
  ls -l "/proc/$PID/fd" 2>/dev/null | head -40
} > "$OUT/process.txt"

say ""
say "[1] Searching candidate Pulse source roots"
ROOTS=(
  "$CWD"
  "/opt/mcore"
  "/opt/mcore/AIS-ENG"
  "/opt/mcore/AIS-ENG/nodes"
  "/opt/mcore/AIS-ENG/engine"
  "/opt/mcore/pulse"
  "/opt/mcore/unified-pulse"
  "/opt/mcore/mcore-unified-pulse"
  "/opt/mcore/AIS-ENG/unified-pulse"
)
for r in "${ROOTS[@]}"; do
  [ -d "$r" ] || continue
  find "$r" -maxdepth 4 \( -name Cargo.toml -o -name package.json -o -name index.html -o -name "*.rs" \) \
    -printf '%p\n' 2>/dev/null | head -50 | sed 's/^/  /'
done | tee "$OUT/candidates.txt"

say ""
say "[2] Look for Axum route definitions and UI assets"
for r in "${ROOTS[@]}"; do
  [ -d "$r" ] || continue
  grep -rnE 'Router::new|\.route\(|/health|/api/' "$r" \
    --include="*.rs" 2>/dev/null | head -40 | sed 's/^/  /'
  grep -rnE 'Overview & Services|Network Map|Live Gates|SBOM|Discovery Metadata|Auto:|18091' "$r" \
    --include="*.rs" --include="*.html" --include="*.js" --include="*.ts" --include="*.tsx" 2>/dev/null \
    | head -40 | sed 's/^/  /'
done | tee "$OUT/ui-markers.txt"

say ""
say "[3] Embedded vs static frontend check"
grep -rnE 'include_str!|include_bytes!|rust_embed|ServeDir|ServeFile|static/|dist/|ui/' \
  "$CWD" /opt/mcore 2>/dev/null --include="*.rs" | head -40 | sed 's/^/  /' | tee "$OUT/frontend-mode.txt"

say ""
say "Artifacts: $OUT"
say "Share candidates.txt, ui-markers.txt, frontend-mode.txt before applying any patch."
