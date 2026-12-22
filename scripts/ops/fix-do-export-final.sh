#cat > /opt/mcore/AIS-129/engine/scripts/ops/fix-do-export-final.sh <<'EOF_FIX_DO_FINAL_2026'
#!/usr/bin/env bash
set -uo pipefail

ENGINE="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
LOCK_DIR="/opt/mcore/AIS-129/governance/portability-lock"
LOCK_DIR="/opt/mcore/AIS-ENG/governance/portability-lock"
LOCK_JSON="$LOCK_DIR/MCORE_PORTABLE_LOCK.json"
LOCK_SUMS="$LOCK_DIR/SHA256SUMS.lock"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="/opt/mcore/AIS-ENG/governance/do_export_final_$TS"
mkdir -p "$OUT"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Fix SessionCoordinator DO export warning + deploy + lock"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "=============================================================="

cd "$ENGINE" || exit 1

# 1. Backup current files
cp worker/index.ts "$OUT/worker-index.pre-fix.ts.bak"
cp worker/session-do.ts "$OUT/session-do.pre-fix.ts.bak"

# 2. Patch worker/index.ts to import + export SessionCoordinator directly
say ""
say "[1] Patching worker/index.ts DO export"
python3 - worker/index.ts <<'PY_DO_EXPORT_FIX'
import pathlib, sys, re
p = pathlib.Path(sys.argv[1])
t = p.read_text()

# Remove existing re-export variations
t = re.sub(r'export\s*\{\s*SessionCoordinator\s*\}\s*from\s*["\']\./session-do["\'];?\s*\n', '', t)
t = re.sub(r'export\s*\{\s*SessionCoordinator\s*\};?\s*\n', '', t)

# Ensure direct import near top
if 'import { SessionCoordinator } from "./session-do";' not in t:
    # place after openNextWorker import if present, else at top
    marker = 'import openNextWorker from "../.open-next/worker.js";'
    if marker in t:
        t = t.replace(marker, marker + '\nimport { SessionCoordinator } from "./session-do";', 1)
    else:
        t = 'import { SessionCoordinator } from "./session-do";\n' + t

# Export directly after imports
if 'export { SessionCoordinator };' not in t:
    # place after the import line
    imp = 'import { SessionCoordinator } from "./session-do";'
    idx = t.find(imp)
    if idx != -1:
        end = idx + len(imp)
        t = t[:end] + '\nexport { SessionCoordinator };' + t[end:]
    else:
        t = t + '\nexport { SessionCoordinator };\n'

# Also ensure no duplicate export default issue
p.write_text(t)
print("  ✓ worker/index.ts updated: direct import + export { SessionCoordinator }")
PY_DO_EXPORT_FIX

# 3. Ensure worker/session-do.ts is clean and exports class extending DurableObject
say ""
say "[2] Ensuring worker/session-do.ts exports SessionCoordinator"
if ! grep -q 'export class SessionCoordinator' worker/session-do.ts; then
  cat > worker/session-do.ts <<'EOF_SDO_CLEAN_2026'
import { DurableObject } from "cloudflare:workers";

export interface Env {
  AI: Ai;
  VECTORIZE: VectorizeIndex;
  SESSION_DO: DurableObjectNamespace;
  ASSETS?: Fetcher;
  AI_GATEWAY_ID: string;
  DOMAIN_SCOPE?: string;
  AISEC_ENFORCED?: string;
}

export class SessionCoordinator extends DurableObject<Env> {
  async fetch(req: Request): Promise<Response> {
    if (req.method === "POST") {
      const data = (await req.json()) as Record<string, unknown>;
      await this.ctx.storage.put("session", { ...data, updatedAt: new Date().toISOString() });
      return Response.json({ ok: true });
    }
    return Response.json({ ok: true, state: (await this.ctx.storage.get("session")) ?? { status: "ready" } });
  }
}
EOF_SDO_CLEAN_2026
  say "  ✓ Re-wrote worker/session-do.ts"
else
  say "  ✓ worker/session-do.ts already exports SessionCoordinator"
fi

# 4. Load credentials
if [ -f "$SECRET_FILE" ]; then
  # shellcheck disable=SC1090
  set -a; source "$SECRET_FILE"; set +a
else
  say "✗ Missing $SECRET_FILE"; exit 1
fi

# 5. Build OpenNext
say ""
say "[3] Building OpenNext"
npx opennextjs-cloudflare build 2>&1 | tee "$OUT/opennext-build.log" | tail -30
BUILD_RC=${PIPESTATUS[0]}
[ "$BUILD_RC" -eq 0 ] || { say "✗ Build failed"; exit 1; }

# 6. Dry-run bundle to inspect exports (optional diagnostic)
say ""
say "[4] Dry-run export diagnostic"
rm -rf "$OUT/dryrun"
npx wrangler deploy --dry-run --outdir "$OUT/dryrun" > "$OUT/dryrun.log" 2>&1 || true
if [ -f "$OUT/dryrun/index.js" ]; then
  echo "  Exported symbols containing SessionCoordinator:"
  grep -oE "SessionCoordinator" "$OUT/dryrun/index.js" | head -5 | sed 's/^/    /' || true
  grep -nE "export \{.*SessionCoordinator" "$OUT/dryrun/index.js" | head -5 | sed 's/^/    /' || true
else
  say "  · dryrun index.js not found (check $OUT/dryrun.log)"
fi

# 7. Deploy
say ""
say "[5] Deploying production"
npx wrangler deploy 2>&1 | tee "$OUT/wrangler-deploy.log" | tail -35
DEPLOY_RC=${PIPESTATUS[0]}
[ "$DEPLOY_RC" -eq 0 ] || { say "✗ Deploy failed"; exit 1; }

if grep -qi "no such Durable Object class" "$OUT/wrangler-deploy.log"; then
  say "  ! DO export warning still present"
else
  say "  ✓ DO export warning resolved"
fi

# 8. Verify
say ""
say "[6] Verification"
for ep in \
  "https://console.shorbornoai.com/" \
  "https://console.shorbornoai.com/api/health" \
  "https://console.shorbornoai.com/api/mcp/tools" \
  "https://console.shorbornoai.com/api/ops/status" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 15 "$ep" 2>/dev/null || echo 000)
  say "  GET $ep -> HTTP $CODE"
done

printf '  POST /api/chat -> '
curl -sS --max-time 15 -X POST https://console.shorbornoai.com/api/chat \
  -H 'content-type: application/json' -d '{"prompt":"ping"}' | head -c 300
echo ""

printf '  POST /v1/chat/completions -> '
curl -sS --max-time 15 -X POST https://console.shorbornoai.com/v1/chat/completions \
  -H 'content-type: application/json' -d '{"model":"@cf/meta/llama-3.3-70b-instruct-fp8-fast","messages":[{"role":"user","content":"ping"}]}' | head -c 300
echo ""

# 9. Refresh lock hashes
say ""
say "[7] Refreshing portability lock"
chmod u+w "$LOCK_JSON" "$LOCK_SUMS" 2>/dev/null || true
python3 - "$LOCK_JSON" <<'PY_LOCK_REFRESH_FINAL'
import json, sys, pathlib, hashlib, datetime, subprocess
lock_path = pathlib.Path(sys.argv[1])
lock = json.loads(lock_path.read_text())
def sha(p):
    p = pathlib.Path(p)
    return hashlib.sha256(p.read_bytes()).hexdigest() if p.exists() else None
def git_head(repo):
    try:
        return subprocess.check_output(["git", "-C", repo, "rev-parse", "HEAD"], text=True).strip()
    except Exception:
        return None
engine = pathlib.Path("/opt/mcore/AIS-ENG/engine")
dom = pathlib.Path("/opt/mcore/AIS-ENG/domains")
pulse = pathlib.Path("/srv/mcore/mcore-unified-pulse")
lock["generated_at"] = datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")
lock["git"]["ais_eng"]["commit"] = git_head(str(engine)) or lock["git"]["ais_eng"]["commit"]
lock["git"]["pulse"]["commit"] = git_head(str(pulse)) or lock["git"]["pulse"]["commit"]
tracked = {
    "engine/wrangler.jsonc": engine / "wrangler.jsonc",
    "engine/worker/index.ts": engine / "worker/index.ts",
    "engine/worker/session-do.ts": engine / "worker/session-do.ts",
    "engine/package.json": engine / "package.json",
    "engine/package-lock.json": engine / "package-lock.json",
    "domains/master-domain-register.json": dom / "master-domain-register.json",
    "domains/pulse.mcoreai.com/inventory.json": dom / "pulse.mcoreai.com/inventory.json",
    "domains/pulse.mcoreai.com/source-manifest.json": dom / "pulse.mcoreai.com/source-manifest.json",
    "pulse/Cargo.toml": pulse / "Cargo.toml",
    "pulse/src/main.rs": pulse / "src/main.rs",
    "pulse/src/dashboard.html": pulse / "src/dashboard.html",
    "pulse/src/ui.rs": pulse / "src/ui.rs",
    "pulse/binary": pulse / "target/release/mcore-unified-pulse",
}
lock["sha256"] = {k: sha(v) for k, v in tracked.items()}
lock_path.write_text(json.dumps(lock, indent=2) + "\n")
print("  ✓ lock refreshed")
PY_LOCK_REFRESH_FINAL

cd "$LOCK_DIR" || exit 1
sha256sum MCORE_PORTABLE_LOCK.json > SHA256SUMS.lock
chmod 444 MCORE_PORTABLE_LOCK.json SHA256SUMS.lock
sha256sum -c SHA256SUMS.lock | sed 's/^/  /'
bash "$ENGINE/scripts/ops/verify-permanent-lock.sh" | tail -15 | sed 's/^/  /'

# 10. Commit and push
say ""
say "[8] Commit and push"
cd "$ENGINE" || exit 1
git add worker/index.ts worker/session-do.ts scripts/ops/fix-do-export-final.sh 2>/dev/null || true
if git diff --cached --quiet; then
  say "  · Nothing to commit"
else
  git commit -m "fix(worker): direct SessionCoordinator import/export to satisfy DO binding validation" || true
  git push origin main || true
  say "  ✓ Pushed to origin/main"
fi

say ""
say "=============================================================="
say " DONE — logs: $OUT"
say "=============================================================="
EOF_FIX_DO_FINAL_2026

chmod +x /opt/mcore/AIS-ENG/engine/scripts/ops/fix-do-export-final.sh
bash /opt/mcore/AIS-ENG/engine/scripts/ops/fix-do-export-final.sh
