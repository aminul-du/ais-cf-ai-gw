#!/usr/bin/env bash
# deploy-ais.sh — final one-shot: diagnose, fix config, build, deploy, verify
# EDIT LINE 8 WITH YOUR NEW TOKEN, THEN RUN:  ./deploy-ais.sh

CF_TOKEN="PASTE_YOUR_NEW_TOKEN_HERE"

ACCT="41903f4febb2c66dffd4ffcae558e692"
WORKER="ais-cf-ai-gw"
TARGET_HOST="console.shorbornoai.com"
PROJECT_DIR="/opt/mcore/AIS-ENG/engine"

set -uo pipefail
unset HOST 2>/dev/null || true

if [[ -t 1 ]]; then
  B=$'\033[1m'; R=$'\033[31m'; G=$'\033[32m'; Y=$'\033[33m'; C=$'\033[36m'; N=$'\033[0m'
else B=""; R=""; G=""; Y=""; C=""; N=""; fi
step(){ printf '\n%s==> %s%s\n' "$B$C" "$*" "$N"; }
ok(){   printf '    %s✓%s %s\n' "$G" "$N" "$*"; }
warn(){ printf '    %s!%s %s\n' "$Y" "$N" "$*"; }
bad(){  printf '    %s✘%s %s\n' "$R" "$N" "$*"; }
die(){  printf '\n%s✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

step "0/6  Token"
[[ "$CF_TOKEN" == "PASTE_YOUR_NEW_TOKEN_HERE" ]] && die "edit line 8 with your real token"
CF_TOKEN="$(printf '%s' "$CF_TOKEN" | tr -d '[:space:]' | sed "s/[\"']//g")"

if [[ "$CF_TOKEN" == cfat_* ]]; then
  bad "this is an R2 API token (cfat_ prefix) — it cannot deploy Workers"
  die "create a Custom Token with Account -> Workers Scripts -> Edit"
fi
if [[ ! "$CF_TOKEN" =~ ^[A-Za-z0-9_-]{30,}$ ]]; then
  bad "token malformed (len=${#CF_TOKEN})"
  die "fix CF_TOKEN"
fi
ok "format valid (len=${#CF_TOKEN})"
export CLOUDFLARE_API_TOKEN="$CF_TOKEN"
unset CF_API_TOKEN 2>/dev/null || true

api(){ curl -s -X "$1" "https://api.cloudflare.com/client/v4$2" -H "Authorization: Bearer $CF_TOKEN"; }
show(){ python3 -c '
import sys,json
try: d=json.load(sys.stdin)
except Exception: print("      (non-JSON)"); sys.exit()
print("      success:", d.get("success"))
for e in d.get("errors") or []: print("      error  :", e.get("code"), "-", e.get("message"))
'; }

step "1/6  Token verification"
r=$(api GET /user/tokens/verify); echo "$r" | show
echo "$r" | grep -q '"success":true' || die "token invalid or revoked"

step "2/6  Workers permission probe"
r=$(api GET "/accounts/$ACCT/workers/services/$WORKER"); echo "$r" | show
if echo "$r" | grep -q '"success":true'; then
  ok "Workers Scripts permission confirmed"
else
  bad "missing Workers Scripts:Edit"
  printf '      Fix: Account -> Workers Scripts -> Edit, Account Resources -> include %s\n' "$ACCT"
  die "recreate the token with the correct permissions"
fi

step "3/6  Config"
cd "$PROJECT_DIR" || die "cannot cd to $PROJECT_DIR"
[[ -f wrangler.jsonc ]] || die "wrangler.jsonc not found"
cp wrangler.jsonc "wrangler.jsonc.bak.$(date +%s)"
TARGET_HOST="$TARGET_HOST" WORKER="$WORKER" node - <<'NODE'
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
w.routes=[{pattern:process.env.TARGET_HOST,custom_domain:true}];
fs.writeFileSync('wrangler.jsonc',JSON.stringify(w,null,2)+'\n');
console.log('    name  = '+w.name);
console.log('    flags = '+w.compatibility_flags.join(', '));
console.log('    routes= '+JSON.stringify(w.routes));
NODE
ok "wrangler.jsonc rewritten"

step "4/6  Build"
[[ -f .open-next/worker.js ]] || {
  npx opennextjs-cloudflare build --buildCommand "npx next build" || die "build failed"
}
ok "bundle present"

step "5/6  Deploy"
npx wrangler deploy .open-next/worker.js \
  --assets .open-next/assets \
  --name "$WORKER" \
  --no-autoconfig || die "deploy failed — read the error above"
ok "deployed"

step "6/6  Verify"
sleep 10
for u in "https://$WORKER.me-419.workers.dev" "https://$TARGET_HOST"; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$u" || echo 000)
  case "$code" in
    200|301|302|307|308) ok   "$u -> $code" ;;
    000)                 warn "$u -> no response" ;;
    *)                   warn "$u -> $code" ;;
  esac
done
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "https://$TARGET_HOST" || echo 000)
if [[ "$code" == 5* ]]; then
  warn "5xx — capturing live logs for 20s"
  ( sleep 3; curl -s -o /dev/null "https://$TARGET_HOST" || true ) &
  timeout 20 npx wrangler tail "$WORKER" --format pretty 2>&1 | tail -40 || true
fi

printf '\n%s────────────────────────────────────────────────%s\n' "$B" "$N"
printf '  workers.dev   : https://%s.me-419.workers.dev\n' "$WORKER"
printf '  custom domain : https://%s\n' "$TARGET_HOST"
printf '%s────────────────────────────────────────────────%s\n' "$B" "$N"
