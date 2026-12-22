#!/usr/bin/env bash
set -uo pipefail
PROMPT_FILE="/opt/mcore/AIS-ENG/governance/SRE_CONSISTENCY_PROMPT.txt"
SYNC_SCRIPT="/opt/mcore/AIS-ENG/engine/scripts/ops/sre-consistency-sync.sh"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT_DIR="/opt/mcore/AIS-ENG/governance/sre_prompt_runs_${TS}"
mkdir -p "$OUT_DIR"

echo "=== 1. Running deterministic read-only SRE sync ==="
APPLY=0 bash "$SYNC_SCRIPT" | tee "$OUT_DIR/deterministic-sre-output.txt"

echo ""
echo "=== 2. Saved deterministic report ==="
echo "  $OUT_DIR/deterministic-sre-output.txt"
echo ""
echo "To ask local AI without shell syntax errors:"
echo "  Option A (Pulse UI): open http://127.0.0.1:18091/#overview and paste:"
echo "    $(cat "$PROMPT_FILE")"
echo ""
echo "  Option B (opencode interactive): run 'opencode', then paste the prompt inside."
echo "  Option C (cfai): run 'cfai' interactively or inspect '/home/mcoreai/.local/bin/cfai' for exact flags."
