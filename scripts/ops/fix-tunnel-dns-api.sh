#!/usr/bin/env bash
set -uo pipefail

ME="$(id -un)"
ENGINE_DIR="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
CF_HOME="$HOME/.cloudflared"
TUNNEL_NAME="ais-eng-dev"
TUNNEL_ID="a8c41f03-5c7f-4075-8d24-2382428bd78e"
HOSTNAME="ais-dev.mcoreacademy.com"
ZONE_NAME="mcoreacademy.com"
PORT="8788"
ENGINE_URL="http://localhost:${PORT}"
CFG="$CF_HOME/ais-eng-dev.yml"
LOG_DIR="$ENGINE_DIR/logs"
LOG="$LOG_DIR/ais-eng-dev-tunnel.log"
PIDFILE="$LOG_DIR/ais-eng-dev-tunnel.pid"

say() { printf '%s\n' "$*"; }

if [ "$ME" != "mcoreai" ]; then
  say "✗ Must run as mcoreai (current: $ME)"
  exit 1
fi
mkdir -p "$LOG_DIR" "$CF_HOME"

say "=============================================================="
say " Fix AIS-ENG dev tunnel DNS via Cloudflare API"
say " hostname: $HOSTNAME"
say " tunnel:   $TUNNEL_NAME ($TUNNEL_ID)"
say "=============================================================="

# 1. Update tunnel config file to mcoreacademy hostname
say ""
say "[1] Update $CFG"
CRED="$CF_HOME/${TUNNEL_ID}.json"
if [ ! -f "$CRED" ]; then
  say "  ✗ Missing credentials file: $CRED"
  exit 1
fi
cat > "$CFG" <<END_YML
tunnel: ${TUNNEL_ID}
credentials-file: ${CRED}
ingress:
  - hostname: ${HOSTNAME}
    service: ${ENGINE_URL}
  - service: http_status:404
END_YML
chmod 600 "$CFG"
say "  ✓ config written for hostname $HOSTNAME"

# 2. Restart only ais-eng-dev
say ""
say "[2] Restart only '$TUNNEL_NAME' process"
PIDS=$(ps -u "$ME" -o pid=,cmd= | grep '[c]loudflared tunnel' | grep "$TUNNEL_NAME" | awk '{print $1}')
for pid in $PIDS; do
  say "  stopping PID $pid"
  kill "$pid" 2>/dev/null || true
done
sleep 1

if ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]"; then
  say "  ✓ local engine is listening on $PORT"
else
  say "  ! local engine not listening on $PORT — start wrangler dev first"
fi

: > "$LOG"
setsid cloudflared tunnel --config "$CFG" run "$TUNNEL_NAME" > "$LOG" 2>&1 < /dev/null &
NEWPID=$!
echo "$NEWPID" > "$PIDFILE"
say "  ✓ started PID $NEWPID"

# Wait for tunnel connection
for i in $(seq 1 15); do
  if grep -q "Registered tunnel connection" "$LOG" 2>/dev/null; then
    say "  ✓ tunnel connected after ${i}s"
    break
  fi
  sleep 1
done

# 3. DNS CNAME via Cloudflare API
say ""
say "[3] Set CNAME $HOSTNAME -> ${TUNNEL_ID}.cfargotunnel.com in zone $ZONE_NAME"

if [ ! -f "$SECRET_FILE" ]; then
  say "  ✗ Missing $SECRET_FILE"
  exit 1
fi
set -a; source "$SECRET_FILE"; set +a

DNS_RESULT=$(python3 - <<'PY_DNS_API'
import os, json, urllib.request, urllib.error, sys

token = os.environ.get("CLOUDFLARE_API_TOKEN", "")
zone_name = "mcoreacademy.com"
record_name = "ais-dev.mcoreacademy.com"
target = "a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com"
headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

def api(method, path, body=None):
    url = "https://api.cloudflare.com/client/v4" + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode())
        except Exception:
            return e.code, {"raw": e.read().decode(errors="ignore")}

# 1. Get zone
code, data = api("GET", f"/zones?name={zone_name}")
if code != 200 or not data.get("success"):
    print(f"API_ERROR_ZONE:{code}:{json.dumps(data)[:300]}")
    sys.exit(2)
zones = data.get("result", [])
if not zones:
    print("API_ERROR_ZONE:empty")
    sys.exit(2)
zone_id = zones[0]["id"]

# 2. Find existing record for exact hostname
code, data = api("GET", f"/zones/{zone_id}/dns_records?type=CNAME&name={record_name}")
if code != 200:
    print(f"API_ERROR_LIST:{code}:{json.dumps(data)[:300]}")
    sys.exit(2)
records = data.get("result", [])
body = {"type": "CNAME", "name": record_name, "content": target, "proxied": True, "ttl": 1}

if records:
    rec_id = records[0]["id"]
    # If it's already correct, keep it
    if records[0].get("content") == target and records[0].get("proxied") is True:
        print(f"OK_UNCHANGED:{record_name} -> {target} (proxied)")
        sys.exit(0)
    code, data = api("PUT", f"/zones/{zone_id}/dns_records/{rec_id}", body)
    if code == 200 and data.get("success"):
        print(f"OK_UPDATED:{record_name} -> {target} (proxied)")
    else:
        print(f"API_ERROR_UPDATE:{code}:{json.dumps(data)[:300]}")
        sys.exit(2)
else:
    code, data = api("POST", f"/zones/{zone_id}/dns_records", body)
    if code == 200 and data.get("success"):
        print(f"OK_CREATED:{record_name} -> {target} (proxied)")
    else:
        print(f"API_ERROR_CREATE:{code}:{json.dumps(data)[:300]}")
        sys.exit(2)
PY_DNS_API
)
echo "$DNS_RESULT" | sed 's/^/  /'

# 4. Clean up bogus mcoreai.dev records created by earlier cloudflared route dns
say ""
say "[4] Attempt cleanup of bogus records in mcoreai.dev"
python3 - <<'PY_CLEAN'
import os, json, urllib.request, urllib.error
token = os.environ.get("CLOUDFLARE_API_TOKEN", "")
headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
def api(method, path):
    req = urllib.request.Request("https://api.cloudflare.com/client/v4" + path, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, {"error": e.code}
code, data = api("GET", "/zones?name=mcoreai.dev")
if code != 200 or not data.get("result"):
    print("  (skip) mcoreai.dev not accessible or token lacks permission")
    raise SystemExit(0)
zone_id = data["result"][0]["id"]
for name in ("ais-dev.shorbornoai.com.mcoreai.dev", "ais-dev.mcoreacademy.com.mcoreai.dev"):
    c, d = api("GET", f"/zones/{zone_id}/dns_records?name={name}")
    if c == 200 and d.get("result"):
        for rec in d["result"]:
            rid = rec["id"]
            dc, dd = api("DELETE", f"/zones/{zone_id}/dns_records/{rid}")
            print(f"  {'deleted' if dc == 200 else 'failed to delete'} {name} ({rec.get('type')})")
    else:
        print(f"  (none) {name}")
PY_CLEAN

# 5. Verify
say ""
say "[5] Verification"
printf '  Local /api/chat: '
curl -sS --max-time 5 -X POST "$ENGINE_URL/api/chat" \
  -H "content-type: application/json" \
  -d '{"prompt":"ping"}' || true
printf '\n'

sleep 3
printf '  Public https://%s/api/chat: ' "$HOSTNAME"
curl -sS --max-time 10 -X POST "https://${HOSTNAME}/api/chat" \
  -H "content-type: application/json" \
  -d '{"prompt":"ping"}' || true
printf '\n'

say ""
say "  Public https://${HOSTNAME}/api/health: "
curl -sS --max-time 10 "https://${HOSTNAME}/api/health" || true
printf '\n'

say ""
say "  Existing tunnels (must remain untouched):"
ps -eo user,pid,cmd | grep -E '[c]loudflared tunnel' | sed 's/^/    /' || true

say ""
say "=============================================================="
say " DONE"
say " If DNS API returned 403/10000, your token lacks Zone DNS Edit."
say " Manual fallback in Cloudflare Dashboard -> mcoreacademy.com -> DNS:"
say "   Type: CNAME | Name: ais-dev | Target: ${TUNNEL_ID}.cfargotunnel.com | Proxied: ON"
say "=============================================================="
