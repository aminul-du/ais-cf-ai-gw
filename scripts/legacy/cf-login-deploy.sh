#!/usr/bin/env bash
# cf-login-deploy.sh — browser OAuth login + build + deploy for ais-cf-ai-gw
set -uo pipefail

PROJECT_DIR="${PROJECT_DIR:-/opt/mcore/AIS-ENG/engine}"
WORKER="${WORKER:-ais-cf-ai-gw}"
HOST="${HOST:-console.shorbornoai.com}"
ZONE="${ZONE:-shorbornoai.com}"
ACCT="${ACCT:-41903f4febb2c66dffd4ffcae558e692}"
CALLBACK_PORT="${CALLBACK_PORT:-8976}"
PAUSE_ON_EXIT="${PAUSE_ON_EXIT:-0}"

if [[ -t 1 ]]; then
  B=$'\033[1m'; R=$'\033[31m'; G=$'\033[32m'; Y=$'\033[33m'; C=$'\033[36m'; N=$'\033[0m'
else B=""; R=""; G=""; Y=""; C=""; N=""; fi
step(){ printf '\n%s==> %s%s\n' "$B$C" "$*" "$N"; }
ok(){   printf '    %s✓%s %s\n' "$G" "$N" "$*"; }
warn(){ printf '    %s!%s %s\n' "$Y" "$N" "$*"; }
bad(){  printf '    %s✘%s %s\n' "$R" "$N" "$*"; }
die(){  printf '\n%s✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

LOG_DIR="${LOG_DIR:-$HOME/.cache/ais-deploy}"; mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/cf-login-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1
finish(){
  printf '\n%sLog: %s%s\n' "$C" "$LOG_FILE" "$N"
  if [[ "$PAUSE_ON_EXIT" == "1" && -t 0 ]]; then printf 'Press Enter to close...'; read -r _ || true; fi
}
trap finish EXIT

cd "$PROJECT_DIR" || die "cannot cd to $PROJECT_DIR"

# ---------------------------------------------------------------- 1. login
step "1/6  Cloudflare login"

if npx --yes wrangler@4 whoami 2>/dev/null | grep -q "$ACCT"; then
  ok "already authenticated to $ACCT"
else
  if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
    warn "headless server detected — no browser here"
    printf '\n    Run this on YOUR LAPTOP first, then keep that SSH session open:\n\n'
    printf '      %sssh -L %s:127.0.0.1:%s mcoreai@MCORE-FDR-AIS-001%s\n\n' "$B" "$CALLBACK_PORT" "$CALLBACK_PORT" "$N"
    printf '    Then run this script inside that forwarded session.\n'
    printf '    Wrangler will print a URL — open it in your laptop browser and approve.\n\n'
    printf '    Press Enter when the tunnel is ready (or Ctrl-C to abort)... '
    read -r _ || true
  fi

  npx --yes wrangler@4 login --callback-port "$CALLBACK_PORT" || die "wrangler login failed"

  if npx --yes wrangler@4 whoami 2>/dev/null | grep -q "$ACCT"; then
    ok "logged in to $ACCT"
  else
    die "login did not produce credentials for $ACCT"
  fi
fi

# ------------------------------------------------------- 2. read-only precheck
step "2/6  DNS precheck (read-only)"

CFG="$HOME/.wrangler/config/default.toml"
OAUTH="$(awk -F'"' '/^oauth_token/{print $2; exit}' "$CFG" 2>/dev/null || true)"
if [[ -z "$OAUTH" ]]; then
  warn "could not read OAuth token from $CFG — skipping precheck"
else
  OAUTH="$OAUTH" ACCT="$ACCT" ZONE="$ZONE" HOST="$HOST" python3 - <<'PY'
import json,os,sys,urllib.request,urllib.error,urllib.parse
T=os.environ['OAUTH'];A=os.environ['ACCT'];Z=os.environ['ZONE'];H=os.environ['HOST']
API='https://api.cloudflare.com/client/v4'
def call(p,params=None):
    u=API+p+('?'+urllib.parse.urlencode(params) if params else '')
    r=urllib.request.Request(u)
    r.add_header('Authorization','Bearer '+T)
    try:
        with urllib.request.urlopen(r) as x:return json.load(x)
    except urllib.error.HTTPError as e:
        b=e.read().decode('utf-8','replace')
        try:return json.loads(b)
        except Exception:return {'success':False,'errors':[{'code':e.code,'message':b}]}
z=call('/zones',{'name':Z,'account.id':A})
if not z.get('success') or not z.get('result'):
    print('    ! cannot read zone %s with OAuth scope (zone:read may be missing)'%Z);sys.exit(0)
zid=z['result'][0]['id']
r=call('/zones/%s/dns_records'%zid,{'name':H,'per_page':100})
if not r.get('success'):
    print('    ! cannot list DNS records: %s'%r.get('errors'));sys.exit(0)
conf=[x for x in r.get('result',[]) if x['type'] in ('A','AAAA','CNAME')]
if not conf:
    print('    ok %s is clear — wrangler can attach the custom domain'%H)
else:
    print('    ! %s already has records:'%H)
    for c in conf:print('        %s -> %s'%(c['type'],c['content']))
    print('    OAuth login CANNOT delete these (no dns:write scope).')
    print('    Delete them in the dashboard, or set CF_DNS_TOKEN and re-run.')
    sys.exit(3)
PY
  rc=$?
  if [[ $rc -eq 3 ]]; then
    warn "DNS conflict — deploy will fail with code 100117 until resolved"
    printf '    Dashboard: https://dash.cloudflare.com/%s/%s/dns/records\n' "$ACCT" "$ZONE"
  fi
fi

# ------------------------------------------------------------ 3. wrangler.jsonc
step "3/6  wrangler.jsonc"
[[ -f wrangler.jsonc ]] || die "wrangler.jsonc not found"
cp wrangler.jsonc "wrangler.jsonc.bak.$(date +%s)"
HOST="$HOST" WORKER="$WORKER" node - <<'NODE'
const fs=require('fs');
function strip(s){let o='',i=0,q=false,e=false;
  while(i<s.length){const c=s[i],n=s[i+1];
    if(q){o+=c;if(e)e=false;else if(c==='\\')e=true;else if(c==='"')q=false;i++;continue;}
    if(c==='"'){q=true;o+=c;i++;continue;}
    if(c==='/'&&n==='/'){while(i<s.length&&s[i]!=='\n')i++;continue;}
    if(c==='/'&&n==='*'){i+=2;while(i<s.length&&!(s[i]==='*'&&s[i+1]==='/'))i++;i+=2;continue;}
    o+=c;i++;}
  return o.replace(/,(\s*[}\]])/g,'$1');}
const w=JSON.parse(strip(fs.readFileSync('wrangler.jsonc','utf8')));
delete w.exports; delete w.route; delete w.main; delete w.assets;
delete w.durable_objects; delete w.migrations;
w.name=w.name||process.env.WORKER;
w.compatibility_date=w.compatibility_date||'2026-10-01';
const f=new Set(w.compatibility_flags||[]); f.add('nodejs_compat');
w.compatibility_flags=[...f];
w.routes=[{pattern:process.env.HOST,custom_domain:true}];
fs.writeFileSync('wrangler.jsonc',JSON.stringify(w,null,2)+'\n');
console.log('    name  = '+w.name);
console.log('    flags = '+w.compatibility_flags.join(', '));
console.log('    routes= '+JSON.stringify(w.routes));
NODE
ok "wrangler.jsonc rewritten"

# ------------------------------------------------------------------- 4. build
step "4/6  Build"
npx opennextjs-cloudflare build --buildCommand "npx next build" || die "build failed"
[[ -f .open-next/worker.js ]] || die "no .open-next/worker.js produced"
ok "bundle ready"

# ------------------------------------------------------------------ 5. deploy
step "5/6  Deploy"
npx wrangler deploy .open-next/worker.js \
  --assets .open-next/assets \
  --name "$WORKER" \
  --no-autoconfig || die "deploy failed — see log above"
ok "deployed"

# ------------------------------------------------------------------ 6. verify
step "6/6  Verify"
sleep 10
for u in "https://$WORKER.me-419.workers.dev" "https://$HOST"; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$u" || echo 000)
  case "$code" in
    200|301|302|307|308) ok   "$u -> $code" ;;
    000)                 warn "$u -> no response" ;;
    *)                   warn "$u -> $code" ;;
  esac
done

code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "https://$HOST" || echo 000)
if [[ "$code" == 5* ]]; then
  warn "5xx — capturing live logs for 20s"
  ( sleep 3; curl -s -o /dev/null "https://$HOST" || true ) &
  timeout 20 npx wrangler tail "$WORKER" --format pretty 2>&1 | tail -40 || true
fi

printf '\n%s────────────────────────────────────────────────%s\n' "$B" "$N"
printf '  workers.dev   : https://%s.me-419.workers.dev\n' "$WORKER"
printf '  custom domain : https://%s\n' "$HOST"
printf '%s────────────────────────────────────────────────%s\n' "$B" "$N"
