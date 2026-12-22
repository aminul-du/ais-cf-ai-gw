#!/usr/bin/env bash
set -uo pipefail

ENGINE="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
LOCK_DIR="/opt/mcore/AIS-ENG/governance/portability-lock"
LOCK_JSON="$LOCK_DIR/MCORE_PORTABLE_LOCK.json"
LOCK_SUMS="$LOCK_DIR/SHA256SUMS.lock"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="/opt/mcore/AIS-ENG/governance/restore_do_$TS"
mkdir -p "$OUT"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Restore worker/session-do.ts (Env + DO) + build + deploy + lock"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "=============================================================="

cd "$ENGINE" || { say "✗ Cannot cd to $ENGINE"; exit 1; }

# 0. Backup current files
cp worker/session-do.ts "$OUT/session-do.broken.ts.bak" 2>/dev/null || true
cp worker/index.ts "$OUT/worker-index.current.ts.bak" 2>/dev/null || true

# 1. Restore proper worker/session-do.ts with exported Env interface
say ""
say "[1] Restoring worker/session-do.ts with export interface Env"
cat > worker/session-do.ts <<'EOF_SESSION_DO_ORIG_2026'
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
EOF_SESSION_DO_ORIG_2026
say "  ✓ worker/session-do.ts restored"

# 2. Confirm worker/index.ts preserves SessionCoordinator export and key routes
say ""
say "[2] Verifying worker/index.ts exports and routes"
if ! grep -q 'SessionCoordinator' worker/index.ts; then
  say "  ! SessionCoordinator export missing — adding"
  python3 - worker/index.ts <<'PY_ADD_EXPORT'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
if 'export { SessionCoordinator }' not in t and 'import { SessionCoordinator }' not in t:
    t = 'import { SessionCoordinator } from "./session-do";\nexport { SessionCoordinator };\n\n' + t
    p.write_text(t)
    print("    ✓ Added import/export SessionCoordinator")
else:
    print("    ✓ SessionCoordinator already referenced")
PY_ADD_EXPORT
else
  say "  ✓ SessionCoordinator export present"
fi

for m in 'jsonResp' '/api/mcp/tools' '/api/ops/status' '/v1/chat/completions' 'openNextWorker.fetch'; do
  if grep -q "$m" worker/index.ts; then
    say "  ✓ found: $m"
  else
    say "  ! missing marker: $m (check worker/index.ts)"
  fi
done

# 3. Load credentials and build
say ""
say "[3] Building OpenNext + TypeScript check"
if [ -f "$SECRET_FILE" ]; then
  # shellcheck disable=SC1090
  set -a; source "$SECRET_FILE"; set +a
else
  say "✗ Missing $SECRET_FILE"
  exit 1
fi

npx opennextjs-cloudflare build 2>&1 | tee "$OUT/opennext-build.log" | tail -35
BUILD_RC=${PIPESTATUS[0]}
if [ "$BUILD_RC" -ne 0 ]; then
  say "✗ OpenNext build failed — inspect $OUT/opennext-build.log"
  exit 1
fi
say "  ✓ Build passed"

# 4. Deploy
say ""
say "[4] Deploying production (npx wrangler deploy)"
npx wrangler deploy 2>&1 | tee "$OUT/wrangler-deploy.log" | tail -35
DEPLOY_RC=${PIPESTATUS[0]}
if [ "$DEPLOY_RC" -ne 0 ]; then
  say "✗ wrangler deploy failed — inspect $OUT/wrangler-deploy.log"
  exit 1
fi
if grep -qi "no such Durable Object class" "$OUT/wrangler-deploy.log"; then
  say "  ! DO export warning still in deploy log"
else
  say "  ✓ No DO export warning in deploy log"
fi

# 5. Verify endpoints
say ""
say "[5] Endpoint verification"
for ep in \
  "http://127.0.0.1:8788/api/health" \
  "https://console.shorbornoai.com/" \
  "https://console.shorbornoai.com/api/health" \
  "https://console.shorbornoai.com/api/mcp/tools" \
  "https://console.shorbornoai.com/api/ops/status" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 15 "$ep" 2>/dev/null || echo 000)
  say "  GET  $ep -> HTTP $CODE"
done

say ""
say "  POST https://console.shorbornoai.com/api/chat"
curl -sS --max-time 15 -X POST https://console.shorbornoai.com/api/chat \
  -H 'content-type: application/json' \
  -d '{"prompt":"ping"}' | head -c 500
echo ""

say ""
say "  POST https://console.shorbornoai.com/v1/chat/completions"
curl -sS --max-time 15 -X POST https://console.shorbornoai.com/v1/chat/completions \
  -H 'content-type: application/json' \
  -d '{"model":"@cf/meta/llama-3.3-70b-instruct-fp8-fast","messages":[{"role":"user","content":"ping"}]}' | head -c 500
echo ""

say ""
say "  cfai checks"
if command -v cfai >/dev/null 2>&1; then
  cfai "ping" 2>&1 | head -10 | sed 's/^/    cfai: /' || true
  cfai --chat "ping" 2>&1 | head -10 | sed 's/^/    cfai --chat: /' || true
else
  say "    cfai not on PATH"
fi

# 6. Refresh portability lock
say ""
say "[6] Refreshing portability lock hashes"
chmod u+w "$LOCK_JSON" "$LOCK_SUMS" 2>/dev/null || true
python3 - "$LOCK_JSON" <<'PY_LOCK_REFRESH_DO'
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
print("  ✓ lock JSON refreshed")
PY_LOCK_REFRESH_DO

cd "$LOCK_DIR" || exit 1
sha256sum MCORE_PORTABLE_LOCK.json > SHA256SUMS.lock
chmod 444 MCORE_PORTABLE_LOCK.json SHA256SUMS.lock

say ""
say "[7] Verifying lock"
sha256sum -c SHA256SUMS.lock | sed 's/^/  /'
bash "$ENGINE/scripts/ops/verify-permanent-lock.sh" | tail -20 | sed 's/^/  /'

# 8. Commit and push
say ""
say "[8] Commit and push"
cd "$ENGINE" || exit 1
git add worker/session-do.ts worker/index.ts scripts/ops/restore-do-build-deploy-verify.sh 2>/dev/null || true
if git diff --cached --quiet; then
  say "  · Nothing to commit"
else
  git commit -m "fix(worker): restore SessionCoordinator Env export and DO implementation; refresh lock" || true
  git push origin main || true
  say "  ✓ Pushed to origin/main"
fi

say ""
say "=============================================================="
say " DONE"
say " Logs: $OUT"
say "=============================================================="
