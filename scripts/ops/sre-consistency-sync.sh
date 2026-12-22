#!/usr/bin/env bash
set -uo pipefail
APPLY="${APPLY:-0}"
TS="$(date -u +%Y%m%d-%H%M%S)"
REPORT="/opt/mcore/AIS-ENG/governance/SRE_LIVE_REPORT_${TS}.txt"
mkdir -p "$(dirname "$REPORT")"
exec > >(tee "$REPORT") 2>&1

echo "=============================================================="
echo " MCore SRE Consistency Report (READ-ONLY unless APPLY=1)"
echo " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)  APPLY=$APPLY"
echo "=============================================================="

REPOS=(
  "/opt/mcore/AIS-ENG/engine"
  "/srv/mcore/mcore-unified-pulse"
  "/opt/mcore/mcore-aisec-defense"
  "/srv/mcore/mcore-ai-arena"
)

for R in "${REPOS[@]}"; do
  echo ""
  echo "--- REPO: $R ---"
  if [ ! -d "$R/.git" ]; then
    echo "  MISSING or not a git repo"
    continue
  fi
  cd "$R" || continue
  echo "  Remote : $(git remote get-url origin 2>/dev/null || echo NONE)"
  echo "  Branch : $(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo detached)"
  echo "  Status :"
  git status -sb | sed 's/^/    /'
  echo "  Last 3 commits:"
  git log --oneline --decorate -3 | sed 's/^/    /'
  echo "  Tags (latest 5):"
  git tag --sort=-creatordate | head -5 | sed 's/^/    /' || true

  # Secret-like file check (read-only)
  SEC=$(git status --porcelain | awk '{print $2}' | grep -E '(^|/)\.env($|\.)|credentials|secret|token|\.pem$|\.key$' || true)
  if [ -n "$SEC" ]; then
    echo "  WARNING secret-like files present (NOT committed):"
    echo "$SEC" | sed 's/^/    BLOCKED: /'
  else
    echo "  Secret-like check: clean"
  fi

  if [ "$APPLY" = "1" ]; then
    echo "  APPLY=1: commit/push skipped here unless explicitly run manually."
  else
    echo "  Read-only mode (no commit/push)."
  fi
done

echo ""
echo "--- LOCK INTEGRITY ---"
cd /opt/mcore/AIS-ENG/governance/portability-lock && sha256sum -c SHA256SUMS.lock || true
bash /opt/mcore/AIS-ENG/engine/scripts/ops/verify-permanent-lock.sh || true

echo ""
echo "--- HOST TELEMETRY ---"
free -m | sed 's/^/  /'
uptime | sed 's/^/  /'
cat /proc/loadavg | sed 's/^/  /'

echo ""
echo "--- ENDPOINTS ---"
for U in \
  "http://127.0.0.1:8788/api/health" \
  "http://127.0.0.1:18091/health" \
  "http://127.0.0.1:18091/api/overview" \
  "http://127.0.0.1:18091/api/live" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains" \
  "https://console.shorbornoai.com/api/health"; do
  C=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 6 "$U" 2>/dev/null || echo 000)
  echo "  $U -> HTTP $C"
done

echo ""
echo "--- CI WORKFLOWS PER REPO ---"
for R in "${REPOS[@]}"; do
  if [ -d "$R/.github/workflows" ]; then
    echo "  $R:"
    ls -1 "$R/.github/workflows" | sed 's/^/    /'
  fi
done

echo ""
echo "--- GRUB / OS READ-ONLY STATUS ---"
uname -r | sed 's/^/  kernel: /'
command -v grub-install >/dev/null && grub-install --version | sed 's/^/  /' || echo "  grub-install: not found"
apt list --upgradable 2>/dev/null | head -8 | sed 's/^/  /' || true
echo "  (No OS/GRUB upgrades executed.)"

echo ""
echo "Report saved: $REPORT"
