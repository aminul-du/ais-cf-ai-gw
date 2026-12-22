#!/usr/bin/env bash
set -uo pipefail
TS="$(date -u +%Y%m%d-%H%M%S)"
LOCK_DIR="/opt/mcore/AIS-ENG/governance/portability-lock"
LOCK_JSON="$LOCK_DIR/MCORE_PORTABLE_LOCK.json"
LOCK_SUMS="$LOCK_DIR/SHA256SUMS.lock"
ENGINE="/opt/mcore/AIS-ENG/engine"
PULSE="/srv/mcore/mcore-unified-pulse"
ARENA="/srv/mcore/mcore-ai-arena"
AISEC="/opt/mcore/mcore-aisec-defense"

echo "=============================================================="
echo " MCore finish sync: Arena UI + lock refresh + verification"
echo " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "=============================================================="

# 1. Inspect Arena untracked files (read-only first)
echo ""
echo "[1] Inspecting Arena untracked files"
cd "$ARENA" || exit 1
git status -sb | sed 's/^/  /'
find src/pages src/App.tsx -maxdepth 2 -type f -printf '  %s bytes  %p\n' 2>/dev/null || true

# Secret-like check for Arena untracked files
SEC=$(git status --porcelain | awk '{print $2}' | grep -E '(^|/)\.env($|\.)|credentials|secret|token|\.pem$|\.key$' || true)
if [ -n "$SEC" ]; then
  echo "  ✗ Secret-like file detected in Arena — aborting commit"
  echo "$SEC" | sed 's/^/    BLOCKED: /'
  exit 1
fi
echo "  ✓ Arena secret-like check clean"

# 2. Commit + push Arena UI files
echo ""
echo "[2] Committing and pushing Arena UI files"
git add src/App.tsx src/pages 2>/dev/null || true
if git diff --cached --quiet; then
  echo "  · Nothing staged in Arena"
else
  git commit -m "feat(arena-ui): add App entry and pages components ($TS)"
  echo "  ✓ Arena committed"
fi
git push -u origin main 2>&1 | sed 's/^/  /'
git push origin --tags 2>&1 | sed 's/^/  /' || true

# 3. Confirm all four repos are clean and pushed
echo ""
echo "[3] Repo status summary"
for R in "$ENGINE" "$PULSE" "$AISEC" "$ARENA"; do
  echo "--- $R ---"
  cd "$R" || continue
  echo "  remote: $(git remote get-url origin 2>/dev/null)"
  echo "  branch: $(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
  git status -sb | sed 's/^/  /'
  git log -1 --oneline --decorate | sed 's/^/  HEAD: /'
done

# 4. Refresh portability lock commit metadata
echo ""
echo "[4] Refreshing portability lock metadata"
chmod u+w "$LOCK_JSON" "$LOCK_SUMS" 2>/dev/null || true
python3 - "$LOCK_JSON" <<'PY_REFRESH_LOCK'
import json, sys, pathlib, datetime, subprocess

lock_path = pathlib.Path(sys.argv[1])
lock = json.loads(lock_path.read_text())

def git_head(repo):
    try:
        out = subprocess.check_output(["git", "-C", repo, "rev-parse", "HEAD"], text=True).strip()
        return out
    except Exception:
        return None

lock["generated_at"] = datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")
lock["git"]["ais_eng"]["commit"] = git_head("/opt/mcore/AIS-ENG/engine") or lock["git"]["ais_eng"]["commit"]
lock["git"]["pulse"]["commit"] = git_head("/srv/mcore/mcore-unified-pulse") or lock["git"]["pulse"]["commit"]

# Add aisec + arena commit refs under git if schema accepts extra keys (preserved safely)
lock["git"]["aisec_defense"] = {"commit": git_head("/opt/mcore/mcore-aisec-defense"), "remote": "git@github.com:aminul-du/mcore-aisec-defense.git"}
lock["git"]["ai_arena"] = {"commit": git_head("/srv/mcore/mcore-ai-arena"), "remote": "git@github.com:aminul-du/mcore-ai-arena.git"}

lock_path.write_text(json.dumps(lock, indent=2) + "\n")
print("  ✓ lock commit metadata updated")
PY_REFRESH_LOCK

cd "$LOCK_DIR" || exit 1
sha256sum MCORE_PORTABLE_LOCK.json > SHA256SUMS.lock
chmod 444 MCORE_PORTABLE_LOCK.json SHA256SUMS.lock
echo "  ✓ SHA256SUMS.lock regenerated and chmod 444 applied"

# 5. Final verification
echo ""
echo "[5] Final verification"
sha256sum -c SHA256SUMS.lock | sed 's/^/  /'
bash /opt/mcore/AIS-ENG/engine/scripts/ops/verify-permanent-lock.sh | tail -30 | sed 's/^/  /'

echo ""
echo "[6] Endpoint check"
for U in \
  "http://127.0.0.1:8788/api/health" \
  "http://127.0.0.1:18091/health" \
  "http://127.0.0.1:18091/api/domains" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains" \
  "https://console.shorbornoai.com/api/health"; do
  C=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 6 "$U" 2>/dev/null || echo 000)
  echo "  $U -> HTTP $C"
done

echo ""
echo "=============================================================="
echo " DONE"
echo "=============================================================="
