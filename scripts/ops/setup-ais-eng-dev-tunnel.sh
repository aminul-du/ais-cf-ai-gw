#!/usr/bin/env bash
# setup-ais-eng-dev-tunnel.sh
# - Keeps all existing tunnels untouched
# - Checks whether mcoreacademy.com is an active zone in this account
# - Prefers ais-dev.mcoreacademy.com; falls back to ais-dev.shorbornoai.com if needed
# - Creates dedicated tunnel config ~/.cloudflared/ais-eng-dev.yml
set -uo pipefail

ME="$(id -un)"
ENGINE_DIR="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
CF_HOME="$HOME/.cloudflared"
TUNNEL_NAME="ais-eng-dev"
PORT="8788"
ENGINE_URL="http://localhost:${PORT}"
CFG="$CF_HOME/ais-eng-dev.yml"
LOG_DIR="$ENGINE_DIR/logs"
LOG="$LOG_DIR/ais-eng-dev-tunnel.log"
PIDFILE="$LOG_DIR/ais-eng-dev-tunnel.pid"

PREFERRED_HOST="ais-dev.mcoreacademy.com"
FALLBACK_HOST="ais-dev.shorbornoai.com"

say() { printf '%s\n' "$*"; }

if [ "$ME" != "mcoreai" ]; then
  say "✗ Run as mcoreai (current: $ME)"; exit 1
fi
mkdir -p "$LOG_DIR" "$CF_HOME"

# 1. Check zone availability (read-only API)
say "=============================================================="
say " AIS-ENG isolated dev tunnel setup"
say "=============================================================="
say ""
say "[1] Zone check via Cloudflare API"

ZONE_OK=0
if [ -f "$SECRET_FILE" ]; then
  # shellcheck disable=SC1090
  set -a; source "$SECRET_FILE"; set +a
  python3 - <<'PY'
import os, json, urllib.request, urllib.error
acct = os.environ.get("CLOUDFLARE_ACCOUNT_ID")
tok = os.environ.get("CLOUDFLARE_API_TOKEN")
if not acct or not tok:
    print("  ! API credentials missing")
    raise SystemExit(0)
url = "https://api.cloudflare.com/client/v4/zones?per_page=50"
req = urllib.request.Request(url, headers={"Authorization": f"Bearer {tok}"})
try:
    with urllib.request.urlopen(req) as r:
        data = json.loads(r.read())
    zones = {z.get("name") for z in data.get("result", [])}
    print("  Zones in account:", ", ".join(sorted(zones)) or "(none or token lacks scope)")
    for z in ("mcoreacademy.com", "shorbornoai.com"):
        print(f"  {z}: {'PRESENT' if z in zones else 'NOT FOUND / inaccessible'}")
except urllib.error.HTTPError as e:
    print("  ! Zone API error:", e.code, e.read().decode()[:200])
PY
  unset CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID 2>/dev/null || true
else
  say "  ! $SECRET_FILE missing"
fi

# Choose hostname: allow override via argument
HOST="${1:-}"
if [ -z "$HOST" ]; then
  say ""
  say "  Select hostname:"
  say "    1) $PREFERRED_HOST (preferred — academy isolation)"
  say "    2) $FALLBACK_HOST (fallback — shorbornoai zone)"
  read -rp "  Choice [1/2, default 1]: " CH
  case "${CH:-1}" in
    2) HOST="$FALLBACK_HOST" ;;
    *) HOST="$PREFERRED_HOST" ;;
  esac
fi
say "  → Selected hostname: $HOST"

# 2. Ensure local engine is listening
say ""
say "[2] Local engine on $PORT"
if ! ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]"; then
  say "  → not listening; starting wrangler dev in background"
  (
    cd "$ENGINE_DIR" || exit 1
    [ -f "$SECRET_FILE" ] && { set -a; source "$SECRET_FILE"; set +a; }
    setsid npx wrangler dev > "$LOG_DIR/wrangler-dev.log" 2>&1 < /dev/null &
    echo $! > "$LOG_DIR/wrangler-dev.pid"
  )
  for _ in $(seq 1 30); do
    ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]" && break
    sleep 1
  done
fi
if ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]"; then
  say "  ✓ listening on $PORT"
else
  say "  ✗ port $PORT not listening — aborting"; exit 1
fi

# 3. Create or reuse dedicated tunnel
say ""
say "[3] Tunnel '$TUNNEL_NAME'"
TUNNEL_ID="$(cloudflared tunnel list 2>/dev/null | awk -v n="$TUNNEL_NAME" '$2==n {print $1}' | head -1)"
if [ -z "$TUNNEL_ID" ]; then
  say "  · creating tunnel '$TUNNEL_NAME'"
  cloudflared tunnel create "$TUNNEL_NAME" 2>&1 | sed 's/^/    /' || true
  TUNNEL_ID="$(cloudflared tunnel list 2>/dev/null | awk -v n="$TUNNEL_NAME" '$2==n {print $1}' | head -1)"
fi
if [ -z "$TUNNEL_ID" ]; then
  say "  ✗ could not resolve tunnel ID"; exit 1
fi
say "  ✓ tunnel ID: $TUNNEL_ID"

CRED="$CF_HOME/${TUNNEL_ID}.json"
if [ ! -f "$CRED" ]; then
  say "  ✗ credentials file missing: $CRED"; exit 1
fi

# 4. Write dedicated config (never touches ~/.cloudflared/config.yml)
say ""
say "[4] Write $CFG"
cat > "$CFG" <<END_YML
tunnel: ${TUNNEL_ID}
credentials-file: ${CRED}
ingress:
  - hostname: ${HOST}
    service: ${ENGINE_URL}
  - service: http_status:404
END_YML
chmod 600 "$CFG"
cloudflared tunnel --config "$CFG" ingress validate 2>&1 | sed 's/^/    /' || true

# 5. DNS route
say ""
say "[5] DNS route ${HOST} -> ${TUNNEL_NAME}"
cloudflared tunnel route dns "$TUNNEL_NAME" "$HOST" 2>&1 | sed 's/^/    /' || true

# 6. Start tunnel if not already running
say ""
say "[6] Start tunnel"
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null || echo 0)" 2>/dev/null; then
  say "  · already running PID $(cat "$PIDFILE")"
else
  : > "$LOG"
  setsid cloudflared tunnel --config "$CFG" run "$TUNNEL_NAME" > "$LOG" 2>&1 < /dev/null &
  echo $! > "$PIDFILE"
  say "  ✓ started PID $(cat "$PIDFILE")"
  sleep 5
  tail -12 "$LOG" | sed 's/^/    /'
fi

# 7. Verify
say ""
say "[7] Verification"
say -n "  Local /api/chat: "
curl -sS --max-time 5 -X POST "$ENGINE_URL/api/chat" -H "content-type: application/json" -d '{"prompt":"ping"}' || true
say ""
say -n "  Public https://${HOST}/api/chat: "
curl -sS --max-time 8 -X POST "https://${HOST}/api/chat" -H "content-type: application/json" -d '{"prompt":"ping"}' || true
say ""
say ""
say "Existing tunnels (untouched):"
ps -eo user,pid,cmd | grep -E '[c]loudflared tunnel' | sed 's/^/  /' || true
say ""
say "Stop dev tunnel: kill \$(cat $PIDFILE)"
say "Production remains: https://console.shorbornoai.com (Worker custom domain, no tunnel)"
say "=============================================================="
