#!/usr/bin/env bash
# activate-mcore-directive.sh
# MCore Engineering Operating Directive — Workspace activation script
# Scope: /opt/mcore/AIS-ENG/engine
# Actions:
#   1. Load and verify account-scoped Cloudflare credentials (no secret leakage)
#   2. Audit AI Gateway 'ais-mcore-gw' via API
#   3. Inspect the latest .backups/fix-* backup from fix-all.sh and diff
#      wrangler.jsonc, worker/index.ts, Durable Objects, deps, lockfiles
#   4. Organize the DevOps repository into a container-ready structure
#      (NO containers created in this phase)
#   5. Write Engineering Directive, Operations Runbook, Infra README, Audit report
#   6. Establish Git baseline commit + annotated tag
set -euo pipefail

ROOT="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
GATEWAY_ID="ais-mcore-gw"
TS="$(date +%Y%m%d-%H%M%S)"
AUDIT_DIR="$ROOT/docs/audits"
AUDIT_FILE="$AUDIT_DIR/BASELINE_AUDIT_${TS}.md"

cd "$ROOT"

echo "═══════════════════════════════════════════════════════════════════"
echo "  MCore Engineering Operating Directive — Activation"
echo "  Workspace: $ROOT"
echo "  Timestamp: $TS"
echo "═══════════════════════════════════════════════════════════════════"

# ─── 0. Credentials hygiene ────────────────────────────────────────
echo ""
echo "[0/7] Loading credentials (account-scoped token)"
if [ ! -f "$SECRET_FILE" ]; then
  echo "  ✗ $SECRET_FILE not found"; exit 1
fi
chmod 700 /opt/mcore/secrets
chmod 600 "$SECRET_FILE"
set -a; source "$SECRET_FILE"; set +a
if [ -z "${CLOUDFLARE_API_TOKEN:-}" ] || [ -z "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
  echo "  ✗ Missing CLOUDFLARE_API_TOKEN or CLOUDFLARE_ACCOUNT_ID"; exit 1
fi
echo "  ✓ Credentials loaded (values not printed)"

# ─── 1. Gateway audit via API ──────────────────────────────────────
echo ""
echo "[1/7] Auditing AI Gateway '$GATEWAY_ID' via API"
python3 - <<'PY' > /tmp/mcore_gateway_audit.txt
import os, json, urllib.request, urllib.error
account = os.environ["CLOUDFLARE_ACCOUNT_ID"]
token = os.environ["CLOUDFLARE_API_TOKEN"]
gateway_id = "ais-mcore-gw"
url = f"https://api.cloudflare.com/client/v4/accounts/{account}/ai-gateway/gateways"
req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
try:
    with urllib.request.urlopen(req) as r:
        data = json.loads(r.read())
    gateways = data.get("result") or []
    found = [g for g in gateways if g.get("id") == gateway_id]
    print(f"gateway_count={len(gateways)}")
    print(f"gateway_found={bool(found)}")
    if found:
        g = found[0]
        print(f"id={g.get('id')}")
        print(f"collect_logs={g.get('collect_logs')}")
        print(f"cache_ttl={g.get('cache_ttl')}")
        print(f"rate_limiting_limit={g.get('rate_limiting_limit')}")
        print(f"rate_limiting_interval={g.get('rate_limiting_interval')}")
        print(f"cache_invalidate_on_update={g.get('cache_invalidate_on_update')}")
except urllib.error.HTTPError as e:
    print(f"gateway_audit_error={e.code}")
    print(e.read().decode())
PY
cat /tmp/mcore_gateway_audit.txt | sed 's/^/    /'

# ─── 2. Prepare directories ────────────────────────────────────────
echo ""
echo "[2/7] Preparing organized DevOps structure"
mkdir -p "$AUDIT_DIR" "$ROOT/scripts/ops" "$ROOT/scripts/legacy" "$ROOT/infra" "$ROOT/.backups/legacy"

# ─── 3. Audit backup from fix-all.sh ───────────────────────────────
echo ""
echo "[3/7] Inspecting latest fix-all.sh backup"
LATEST_BACKUP="$(ls -1dt "$ROOT"/.backups/fix-* 2>/dev/null | head -n 1 || true)"
{
  echo "# MCore AIS-ENG — Baseline Audit"
  echo ""
  echo "- **Timestamp:** $TS"
  echo "- **Workspace:** $ROOT"
  echo "- **Branch:** $(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo 'no-git')"
  echo "- **HEAD before baseline:** $(git rev-parse --short HEAD 2>/dev/null || echo 'none')"
  echo "- **Remote:** $(git remote get-url origin 2>/dev/null || echo 'none')"
  echo ""
  echo "## 1. Cloudflare AI Gateway API Audit"
  echo '```text'
  cat /tmp/mcore_gateway_audit.txt
  echo '```'
  echo ""
  echo "## 2. fix-all.sh Backup Inspection"
  if [ -n "$LATEST_BACKUP" ]; then
    echo "- **Latest backup:** \`$LATEST_BACKUP\`"
    echo '```text'
    ls -la "$LATEST_BACKUP"
    echo '```'
    echo ""
    echo "### 2.1 wrangler.jsonc diff (backup → current)"
    if [ -f "$LATEST_BACKUP/wrangler.jsonc" ]; then
      diff -u "$LATEST_BACKUP/wrangler.jsonc" "$ROOT/wrangler.jsonc" || true
    else
      echo "No wrangler.jsonc in backup."
    fi
    echo ""
    echo "### 2.2 worker/index.ts diff (backup → current)"
    if [ -f "$LATEST_BACKUP/index.ts" ]; then
      diff -u "$LATEST_BACKUP/index.ts" "$ROOT/worker/index.ts" || true
    else
      echo "No worker/index.ts in backup."
    fi
  else
    echo "No .backups/fix-* directory found."
  fi
  echo ""
  echo "## 3. Durable Objects and Worker Bindings"
  echo '```jsonc'
  grep -n -A20 '"durable_objects"' "$ROOT/wrangler.jsonc" || true
  grep -n -A12 '"exports"' "$ROOT/wrangler.jsonc" || true
  echo '```'
  echo ""
  echo "### worker/session-do.ts summary"
  if [ -f "$ROOT/worker/session-do.ts" ]; then
    wc -l "$ROOT/worker/session-do.ts"
    grep -n "export class\|async fetch" "$ROOT/worker/session-do.ts" || true
  else
    echo "worker/session-do.ts NOT PRESENT"
  fi
  echo ""
  echo "## 4. Dependencies and Lockfiles"
  echo '```text'
  echo "package.json:"
  cat "$ROOT/package.json"
  echo ""
  echo "lockfiles present:"
  ls -la "$ROOT"/*lock* 2>/dev/null || echo "none"
  echo ""
  echo "npm top-level dependencies:"
  npm ls --depth=0 2>&1 || true
  echo '```'
  echo ""
  echo "## 5. Directory Inventory Before Organization"
  echo '```text'
  ls -la "$ROOT"
  echo '```'
} > "$AUDIT_FILE"
echo "  ✓ Audit report written: $AUDIT_FILE"

# ─── 4. Organize legacy scripts and artifacts ──────────────────────
echo ""
echo "[4/7] Organizing legacy scripts and artifacts"

move_if_exists() {
  local src="$1" dest_dir="$2"
  [ -e "$src" ] || return 0
  mkdir -p "$dest_dir"
  local base
  base="$(basename "$src")"
  if [ -e "$dest_dir/$base" ]; then
    echo "  · Skipping $src (already exists at $dest_dir/$base)"
    return 0
  fi
  if git ls-files --error-unmatch "$src" >/dev/null 2>&1; then
    git mv "$src" "$dest_dir/$base"
  else
    mv "$src" "$dest_dir/$base"
  fi
  echo "  ✓ Moved $src → $dest_dir/$base"
}

# Operational current scripts → scripts/ops (tracked), keep root symlinks
for op in verify.sh probe-mcp.sh; do
  if [ -f "$ROOT/$op" ] && [ ! -L "$ROOT/$op" ]; then
    if git ls-files --error-unmatch "$op" >/dev/null 2>&1; then
      git mv "$op" "scripts/ops/$op"
    else
      mv "$op" "scripts/ops/$op"
    fi
    chmod +x "scripts/ops/$op"
    ln -sfn "scripts/ops/$op" "$ROOT/$op"
    echo "  ✓ Organized $op → scripts/ops/$op (root symlink preserved)"
  fi
done

# One-time migration scripts → scripts/legacy
for legacy in fix-all.sh recover.sh cf-login-deploy.sh deploy-ais.sh fix-console-deploy.sh solve-all.sh run_cf_ai_audit.py; do
  move_if_exists "$ROOT/$legacy" "$ROOT/scripts/legacy"
done

# Old deploy directory and wrangler backup files → .backups/legacy (ignored)
if [ -d "$ROOT/ais-cf-deploy-fix-ais-old" ]; then
  if [ ! -e "$ROOT/.backups/legacy/ais-cf-deploy-fix-ais-old" ]; then
    mv "$ROOT/ais-cf-deploy-fix-ais-old" "$ROOT/.backups/legacy/ais-cf-deploy-fix-ais-old"
    echo "  ✓ Moved ais-cf-deploy-fix-ais-old → .backups/legacy/"
  fi
fi
for bak in "$ROOT"/wrangler.jsonc.bak.*; do
  [ -e "$bak" ] || continue
  mv "$bak" "$ROOT/.backups/legacy/"
  echo "  ✓ Moved $(basename "$bak") → .backups/legacy/"
done

# ─── 5. Write directive, operations runbook, infra README, .gitignore ─
echo ""
echo "[5/7] Writing engineering directive, operations runbook, infra README"

cat > "$ROOT/docs/ENGINEERING_DIRECTIVE.md" <<'EOF'
# MCore Engineering Operating Directive

**Entity:** Meticulous Core Ltd. (MCore)  
**Active Workspace:** `/opt/mcore/AIS-ENG/engine`  
**Scope:** Engineering continuity, infrastructure integrity, DevOps readiness, strategic objectives.

## Operating Principles

1. **Do not rebuild or start a new project.** Maintain continuity of the existing AIS-ENG engine.
2. **Single source of truth:** `wrangler.jsonc`, `worker/index.ts`, `worker/session-do.ts`, `package-lock.json`.
3. **Isolation:** Local AIS-ENG engine binds to **port 8788**. Port 8787 belongs to a separate project and must not be touched.
4. **Secrets:** `/opt/mcore/secrets/cf-api.env` (chmod 700/600), never committed. `.dev.vars` for local runtime secrets (gitignored).
5. **Production route:** `console.shorbornoai.com` via `wrangler.jsonc` routes; local dev remains `http://localhost:8788`.
6. **AI Gateway:** `ais-mcore-gw` is the control plane for logs, spend limits, and User Insights. `/api/chat` attempts gateway first and falls back to direct Workers AI only on gateway error `2001`.
7. **MCP:** `https://mcp.mcoreai.com/mcp` is an external streamable-HTTP MCP server (`mcore-gemini-router`), reachable with `Accept: application/json, text/event-stream` and `mcp-session-id` round-trip. Not in this repo.
8. **Vectorize:** index `ais-mcore-vec`, 768 dimensions. Correct embedding model: `@cf/baai/bge-base-en-v1.5` or `@cf/google/embeddinggemma-300m`.
9. **Repository readiness:** organized for future containerization; no container introduced in this phase.
10. **Every change** must preserve Git traceability: commit, tag, audit report under `docs/audits/`.
EOF

cat > "$ROOT/docs/OPERATIONS.md" <<'EOF'
# MCore AIS-ENG Engine — Operations Runbook

## Local Development

```bash
cd /opt/mcore/AIS-ENG/engine
set -a; source /opt/mcore/secrets/cf-api.env; set +a
npx wrangler dev          # binds to http://localhost:8788 (pinned in wrangler.jsonc)
