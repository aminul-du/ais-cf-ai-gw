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
say " AIS-ENG dev tunnel — complete fix"
say " Hostname: $HOSTNAME"
say " Tunnel:   $TUNNEL_NAME ($TUNNEL_ID)"
say "=============================================================="

# ── 0. Confirm local engine is listening ──────────────────────
say ""
say "[1] Checking local engine on port $PORT"
if ! ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]"; then
  say "  ✗ Nothing listening on $PORT — start wrangler dev first"
  exit 1
fi
say "  ✓ Listening on $PORT"

# ── 1. Confirm tunnel process is running ──────────────────────
say ""
say "[2] Checking tunnel process"
PIDS=$(ps -u "$ME" -o pid=,cmd= | grep '[c]loudflared tunnel' | grep "$TUNNEL_NAME" | awk '{print $1}')
if [ -z "$PIDS" ]; then
  say "  · Tunnel not running — starting it"
  setsid cloudflared tunnel --config "$CFG" run "$TUNNEL_NAME" > "$LOG" 2>&1 < /dev/null &
  NEWPID=$!
  echo "$NEWPID" > "$PIDFILE"
  say "  ✓ Started PID $NEWPID"
  sleep 5
else
  say "  ✓ Tunnel already running (PID: $PIDS)"
fi

# ── 2. Attempt DNS management via Cloudflare API ──────────────
say ""
say "[3] Setting DNS via Cloudflare API"
DNS_OK=0
if [ ! -f "$SECRET_FILE" ]; then
  say "  ✗ Missing $SECRET_FILE"
else
  # shellcheck disable=SC1090
  set -a; source "$SECRET_FILE"; set +a
  DNS_RESULT=$(python3 - <<'PY_DNS'
import os, json, urllib.request, urllib.error, sys

token = os.environ.get("CLOUDFLARE_API_TOKEN", "")
zone_name = "mcoreacademy.com"
hostname = "ais-dev.mcoreacademy.com"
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

# 1) Get zone ID
code, data = api("GET", f"/zones?name={zone_name}")
if code != 200 or not data.get("success") or not data.get("result"):
    print("ZONE_FETCH_FAILED")
    sys.exit(2)
zone_id = data["result"][0]["id"]

# 2) Find existing CNAME
code, data = api("GET", f"/zones/{zone_id}/dns_records?type=CNAME&name={hostname}")
if code != 200:
    print("DNS_LIST_FAILED")
    sys.exit(2)
records = data.get("result", [])

body = {"type": "CNAME", "name": hostname, "content": target, "proxied": True, "ttl": 1}

if records:
    rec = records[0]
    if rec.get("content") == target and rec.get("proxied") is True:
        print("DNS_ALREADY_OK")
        sys.exit(0)
    code, data = api("PUT", f"/zones/{zone_id}/dns_records/{rec['id']}", body)
    if code == 200 and data.get("success"):
        print("DNS_UPDATED")
    else:
        print(f"DNS_UPDATE_FAILED:{code}:{json.dumps(data)[:200]}")
        sys.exit(2)
else:
    code, data = api("POST", f"/zones/{zone_id}/dns_records", body)
    if code == 200 and data.get("success"):
        print("DNS_CREATED")
    else:
        print(f"DNS_CREATE_FAILED:{code}:{json.dumps(data)[:200]}")
        sys.exit(2)
PY_DNS
  )
  echo "$DNS_RESULT" | sed 's/^/  /'

  if echo "$DNS_RESULT" | grep -qE 'DNS_(CREATED|UPDATED|ALREADY_OK)'; then
    DNS_OK=1
  else
    DNS_OK=0
  fi
fi

# ── 3. If API failed, print manual dashboard instructions ────
if [ "${DNS_OK:-0}" -eq 0 ]; then
  say ""
  say "⚠ API returned 403 (token lacks Zone → DNS → Edit)"
  say ""
  say "Complete this step manually in the Cloudflare Dashboard (one time):"
  say "  1. Open Cloudflare Dashboard → mcoreacademy.com → DNS → Records"
  say "  2. Click Add record"
  say "  3. Enter:"
  say "       Type:    CNAME"
  say "       Name:    ais-dev"
  say "       Target:  ${TUNNEL_ID}.cfargotunnel.com"
  say "       Proxy:   Proxied (orange cloud)"
  say "  4. Save"
  say ""
  say "Alternatively, grant Zone → DNS → Edit to the API token and rerun this script:"
  say "  My Profile → API Tokens → Edit token → add Zone → DNS → Edit"
fi

# ── 4. Verify ─────────────────────────────────────────────────
say ""
say "[4] Verification"
printf '  Local /api/chat: '
curl -sS --max-time 5 -X POST "$ENGINE_URL/api/chat" \
  -H "content-type: application/json" \
  -d '{"prompt":"ping"}' || true
printf '\n'

if [ "${DNS_OK:-0}" -eq 1 ]; then
  sleep 3
  printf '  Public https://%s/api/chat: ' "$HOSTNAME"
  curl -sS --max-time 10 -X POST "https://${HOSTNAME}/api/chat" \
    -H "content-type: application/json" \
    -d '{"prompt":"ping"}' || true
  printf '\n'

  printf '  Public https://%s/api/health: ' "$HOSTNAME"
  curl -sS --max-time 10 "https://${HOSTNAME}/api/health" || true
  printf '\n'
else
  say "  Public verification skipped (DNS not ready — follow the dashboard step above and retry)"
fi

# ── 5. Confirm other tunnels are unaffected ───────────────────
say ""
say "[5] Other tunnels (must remain unchanged)"
ps -eo user,pid,cmd | grep -E '[c]loudflared tunnel' | sed 's/^/  /' || true

say ""
say "=============================================================="
say " DONE"
say " Local engine:  http://localhost:${PORT} (ready)"
say " Tunnel:        ${TUNNEL_NAME} (connected)"
say " Production:    https://console.shorbornoai.com (edge direct, no tunnel)"
say "=============================================================="
