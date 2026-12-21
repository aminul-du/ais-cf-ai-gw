#!/usr/bin/env bash
# recover.sh — MCoreAI AIS-ENG engine — one-shot recovery
# Fixes: token verification endpoint, gateway creation schema, port 8788 conflict,
#        stale debug route in verify.sh, and credentials hygiene.
set -euo pipefail
cd /opt/mcore/AIS-ENG/engine

SECRET_FILE="/opt/mcore/secrets/cf-api.env"
GATEWAY_ID="ais-mcore-gw"
DEV_PORT=8788

echo "═══════════════════════════════════════════════════════════════════"
echo "  MCoreAI AIS-ENG — Recovery"
echo "═══════════════════════════════════════════════════════════════════"

# ── 0. Load credentials ──────────────────────────────────────────────
if [ ! -f "$SECRET_FILE" ]; then
  echo "✗ $SECRET_FILE not found"; exit 1
fi
chmod 700 /opt/mcore/secrets
chmod 600 "$SECRET_FILE"
set -a; source "$SECRET_FILE"; set +a

if [ -z "${CLOUDFLARE_API_TOKEN:-}" ] || [ -z "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
  echo "✗ CLOUDFLARE_API_TOKEN or CLOUDFLARE_ACCOUNT_ID unset in $SECRET_FILE"
  exit 1
fi
echo "✓ Credentials loaded from $SECRET_FILE"

# ── 1. Verify token against the CORRECT endpoint ────────────────────
echo ""
echo "[1/5] Verifying token against account-scoped endpoint"
python3 - <<'PY'
import os, json, urllib.request, urllib.error

account = os.environ["CLOUDFLARE_ACCOUNT_ID"]
token = os.environ["CLOUDFLARE_API_TOKEN"]

url = f"https://api.cloudflare.com/client/v4/accounts/{account}/tokens/verify"
req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
try:
    with urllib.request.urlopen(req) as r:
        data = json.loads(r.read())
        status = data.get("result", {}).get("status")
        print(f"  ✓ Token valid — status={status}")
except urllib.error.HTTPError as e:
    body = e.read().decode()
    print(f"  ✗ Token verify failed ({e.code}): {body}")
    print("  → The token itself is invalid or revoked. Create a new token with:")
    print("    AI Gateway - Edit, AI Gateway - Read, Workers AI - Read")
    print("    Dashboard: https://dash.cloudflare.com/profile/api-tokens")
    raise SystemExit(1)
PY

# ── 2. Create AI Gateway with all required fields ────────────────────
echo ""
echo "[2/5] Creating AI Gateway '$GATEWAY_ID'"
python3 - <<'PY'
import os, json, urllib.request, urllib.error

account = os.environ["CLOUDFLARE_ACCOUNT_ID"]
token = os.environ["CLOUDFLARE_API_TOKEN"]
gateway_id = "ais-mcore-gw"
base = f"https://api.cloudflare.com/client/v4/accounts/{account}/ai-gateway/gateways"
headers = {
    "Authorization": f"Bearer {token}",
    "Content-Type": "application/json",
}

def call(method, url, body=None):
    data = json.dumps(body).encode() if body else None
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode())
        except Exception:
            return e.code, {"raw": "non-json response"}

# List existing
code, data = call("GET", base)
existing = [g.get("id") for g in (data.get("result") or [])] if code == 200 else []
if gateway_id in existing:
    print(f"  · Gateway '{gateway_id}' already exists — no action")
else:
    # Required fields per Cloudflare API: cache_invalidate_on_update, cache_ttl,
    # collect_logs, id, rate_limiting_interval, rate_limiting_limit
    body = {
        "id": gateway_id,
        "cache_invalidate_on_update": True,
        "cache_ttl": 0,
        "collect_logs": True,
        "rate_limiting_interval": 0,
        "rate_limiting_limit": 0,
    }
    code, data = call("POST", base, body)
    if code in (200, 201) and data.get("success"):
        print(f"  ✓ Gateway '{gateway_id}' created")
    else:
        print(f"  ✗ Create failed ({code}): {json.dumps(data)}")
        print("  → If error is 10000/403, token lacks AI Gateway - Edit permission.")
        raise SystemExit(1)
PY

# ── 3. Clear port 8788 conflict ──────────────────────────────────────
echo ""
echo "[3/5] Clearing port $DEV_PORT"
PIDS=$(lsof -ti :"$DEV_PORT" 2>/dev/null || true)
if [ -n "$PIDS" ]; then
  echo "  · Killing stale process(es) on $DEV_PORT: $PIDS"
  echo "$PIDS" | xargs -r kill
  sleep 1
else
  echo "  · Port $DEV_PORT is free"
fi

# ── 4. Update verify.sh — remove obsolete debug route check ──────────
echo ""
echo "[4/5] Updating verify.sh (remove /api/_debug/vectorize check)"
python3 - <<'PY'
import re, pathlib
p = pathlib.Path("verify.sh")
if not p.exists():
    print("  · verify.sh not present — skipping"); raise SystemExit(0)
t = p.read_text()
new = re.sub(
    r'\n\s*echo "\[4/4\].*?vectorize.*?\n.*?curl.*?vectorize.*?\n.*?\n?',
    "\n",
    t,
    flags=re.DOTALL,
)
if new != t:
    p.write_text(new)
    print("  ✓ Removed vectorize check from verify.sh")
else:
    print("  · No vectorize check found — verify.sh unchanged")
PY

# ── 5. Confirm wrangler.jsonc dev port ───────────────────────────────
echo ""
echo "[5/5] Confirming wrangler.jsonc dev.port = $DEV_PORT"
grep -n '"port"' wrangler.jsonc || echo "  · dev.port not set — run the earlier patch"

echo ""
echo "═══════════════════════════════════════════════════════════════════"
echo "  ✓ RECOVERY COMPLETE"
echo "═══════════════════════════════════════════════════════════════════"
echo ""
echo "  NEXT:"
echo "    1. npx wrangler dev          # binds to 8788"
echo "    2. bash verify.sh http://localhost:8788"
echo ""
echo "  Then check AI Gateway logs:"
echo "    Dashboard → AI → AI Gateway → ais-mcore-gw → Logs"
