#!/usr/bin/env bash
# solve-all.sh — one-shot fix for the AIS Cloudflare Worker
set -uo pipefail

PROJECT_DIR="${PROJECT_DIR:-/opt/mcore/AIS-ENG/engine}"
WORKER="${WORKER:-ais-cf-ai-gw}"
HOST="${HOST:-console.shorbornoai.com}"
ZONE="${ZONE:-shorbornoai.com}"
ACCT="${ACCT:-41903f4febb2c66dffd4ffcae558e692}"
DRY="${DRY_RUN:-0}"
PAUSE_ON_EXIT="${PAUSE_ON_EXIT:-0}"
SSL_MODE="${SSL_MODE:-strict}"
MIN_TLS="${MIN_TLS:-1.2}"

if [[ -t 1 ]]; then
  B=$'\033[1m'; R=$'\033[31m'; G=$'\033[32m'; Y=$'\033[33m'; C=$'\033[36m'; N=$'\033[0m'
else B=""; R=""; G=""; Y=""; C=""; N=""; fi
step(){ printf '\n%s==> %s%s\n' "$B$C" "$*" "$N"; }
ok(){   printf '    %s✓%s %s\n' "$G" "$N" "$*"; }
warn(){ printf '    %s!%s %s\n' "$Y" "$N" "$*"; }
bad(){  printf '    %s✘%s %s\n' "$R" "$N" "$*"; }
die(){  printf '\n%s✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

LOG_DIR="${LOG_DIR:-$HOME/.cache/ais-deploy}"; mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/solve-all-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

finish(){
  printf '\n%sLog: %s%s\n' "$C" "$LOG_FILE" "$N"
  if [[ "$PAUSE_ON_EXIT" == "1" && -t 0 ]]; then printf 'Press Enter to close...'; read -r _ || true; fi
}
trap finish EXIT

step "0/8  Preflight"
[[ -d "$PROJECT_DIR" ]] || die "missing project dir: $PROJECT_DIR"
cd "$PROJECT_DIR" || die "cannot cd to $PROJECT_DIR"
ok "project: $PWD"
for c in node npx curl python3; do command -v "$c" >/dev/null || die "missing command: $c"; done
ok "node $(node -v) | python3 $(python3 -V 2>&1 | awk '{print $2}')"
[[ "$HOST" == *".$ZONE" ]] || die "$HOST is not inside zone $ZONE"
for p in "$ZONE" "www.$ZONE" "ai.$ZONE" "api.$ZONE" "admin.$ZONE" "voice.$ZONE" \
         "sandbox.$ZONE" "spoke.$ZONE" "docs.$ZONE" "studio.$ZONE"; do
  [[ "$HOST" == "$p" ]] && die "$HOST belongs to another project — refusing"
done
ok "hostname $HOST is safe to use"
[[ "$DRY" == "1" ]] && warn "DRY RUN — nothing will be modified"

step "1/8  Token"
RAW="${CLOUDFLARE_API_TOKEN:-${CF_API_TOKEN:-}}"
[[ -n "$RAW" ]] || die "set CLOUDFLARE_API_TOKEN first"
TOKEN="$(printf '%s' "$RAW" | tr -d '[:space:]' | sed "s/[\"']//g")"
if [[ ! "$TOKEN" =~ ^[A-Za-z0-9_-]{30,}$ ]]; then
  bad "token is malformed (len=${#TOKEN}) — 40-ish chars, no quotes/spaces/newlines"
  die "fix the token, then re-run"
fi
ok "token format valid (len=${#TOKEN})"
export CLOUDFLARE_API_TOKEN="$TOKEN"
unset CF_API_TOKEN 2>/dev/null || true

if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] skipping wrangler whoami"
else
  if npx --yes wrangler@4 whoami 2>&1 | tee /tmp/whoami.$$ | grep -q "$ACCT"; then
    ok "authenticated to account $ACCT"
  else
    bad "wrangler whoami did not show account $ACCT:"
    sed 's/^/      /' /tmp/whoami.$$ || true
    rm -f /tmp/whoami.$$
    die "token lacks Workers Scripts:Edit / Account Settings:Read — recreate it and re-run"
  fi
  rm -f /tmp/whoami.$$
fi

step "2/8  pnpm build scripts"
cat > pnpm-workspace.yaml <<'YAML'
onlyBuiltDependencies:
  - esbuild
  - workerd
verifyDepsBeforeRun: false
YAML
ok "pnpm-workspace.yaml written (pnpm 10 home for these settings)"

if [[ -f package.json ]]; then
  node -e '
const fs=require("fs");
const p=JSON.parse(fs.readFileSync("package.json","utf8"));
if(p.pnpm){delete p.pnpm;fs.writeFileSync("package.json",JSON.stringify(p,null,2)+"\n");console.log("    removed dead package.json#pnpm field");}
' || warn "package.json untouched"
fi
[[ -f .npmrc ]] && sed -i '/^verifyDepsBeforeRun/d' .npmrc && ok ".npmrc cleaned"

if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] skipping pnpm install / rebuild"
else
  pnpm install 2>&1 | tail -5 || warn "pnpm install reported issues"
  pnpm rebuild esbuild workerd 2>&1 | tail -3 || warn "pnpm rebuild reported issues"
  ok "build scripts attempted (non-fatal if still warned)"
fi

step "3/8  wrangler.jsonc"
[[ -f wrangler.jsonc ]] || die "wrangler.jsonc not found"
if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] would set nodejs_compat + routes=$HOST and strip main/assets/route/exports/DO"
else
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
const flags=new Set(w.compatibility_flags||[]);
flags.add('nodejs_compat');
w.compatibility_flags=[...flags];
w.routes=[{pattern:process.env.HOST,custom_domain:true}];
fs.writeFileSync('wrangler.jsonc',JSON.stringify(w,null,2)+'\n');
console.log('    name  = '+w.name);
console.log('    flags = '+w.compatibility_flags.join(', '));
console.log('    routes= '+JSON.stringify(w.routes));
NODE
  ok "wrangler.jsonc rewritten"
fi

step "4/8  DNS + SSL/TLS + HSTS + DNSSEC"
CLOUDFLARE_API_TOKEN="$TOKEN" ACCT="$ACCT" ZONE="$ZONE" HOST="$HOST" DRY="$DRY" \
SSL_MODE="$SSL_MODE" MIN_TLS="$MIN_TLS" python3 - <<'PY'
import json,os,sys,urllib.request,urllib.error,urllib.parse
T=os.environ['CLOUDFLARE_API_TOKEN'];A=os.environ['ACCT']
Z=os.environ['ZONE'];H=os.environ['HOST'];DRY=os.environ['DRY']=='1'
SM=os.environ['SSL_MODE'];MT=os.environ['MIN_TLS']
API='https://api.cloudflare.com/client/v4'
def call(m,p,params=None,body=None):
    u=API+p
    if params:u+='?'+urllib.parse.urlencode(params)
    d=json.dumps(body).encode() if body is not None else None
    r=urllib.request.Request(u,data=d,method=m)
    r.add_header('Authorization','Bearer '+T);r.add_header('Content-Type','application/json')
    try:
        with urllib.request.urlopen(r) as x:return json.load(x)
    except urllib.error.HTTPError as e:
        b=e.read().decode('utf-8','replace')
        try:return json.loads(b)
        except Exception:return {'success':False,'errors':[{'code':e.code,'message':b}]}
def errs(r):return ', '.join('%s:%s'%(e.get('code'),e.get('message')) for e in r.get('errors',[]))
z=call('GET','/zones',{'name':Z,'account.id':A})
if not z.get('success') or not z.get('result'):print('    x zone %s not found'%Z);sys.exit(1)
zid=z['result'][0]['id'];print('    zone %s -> %s'%(Z,zid))
r=call('GET','/zones/%s/dns_records'%zid,{'name':H,'per_page':100})
if not r.get('success'):print('    x list failed: %s'%errs(r));sys.exit(1)
conf=[x for x in r.get('result',[]) if x['type'] in ('A','AAAA','CNAME')]
if not conf:print('    ok %s is clear'%H)
else:
    ro=[]
    for rec in conf:
        lab='%s %s -> %s'%(rec['type'],rec['name'],rec['content'])
        if DRY:print('    [dry] delete %s'%lab);continue
        d=call('DELETE','/zones/%s/dns_records/%s'%(zid,rec['id']))
        if d.get('success'):print('    ok deleted %s'%lab)
        elif 1043 in [e.get('code') for e in d.get('errors',[])]:
            ro.append(lab);print('    ! read-only (owned by a custom domain): %s'%lab)
        else:print('    x delete failed %s: %s'%(lab,errs(d)))
    if ro:
        print('    Detach first: Workers & Pages -> <project> -> Settings -> Domains & Routes')
        sys.exit(2)
want={'ssl':SM,'always_use_https':'on','automatic_https_rewrites':'on',
      'opportunistic_encryption':'on','min_tls_version':MT,'tls_1_3':'on',
      'http3':'on','0rtt':'on','ipv6':'on','brotli':'on','early_hints':'on'}
for k,v in want.items():
    c=call('GET','/zones/%s/settings/%s'%(zid,k))
    if not c.get('success'):print('    ! %-26s unsupported'%k);continue
    b=c['result'].get('value')
    if b==v:print('    ok %-26s %s'%(k,b));continue
    if DRY:print('    [dry] %-26s %s -> %s'%(k,b,v));continue
    u=call('PATCH','/zones/%s/settings/%s'%(zid,k),body={'value':v})
    print(('    ok %-26s %s -> %s'%(k,b,v)) if u.get('success') else ('    x %-26s %s'%(k,errs(u))))
hsts={'strict_transport_security':{'enabled':True,'max_age':31536000,
      'include_subdomains':False,'preload':False,'nosniff':True}}
if DRY:print('    [dry] security_header -> HSTS 1y')
else:
    u=call('PATCH','/zones/%s/settings/security_header'%zid,body={'value':hsts})
    print('    ok security_header HSTS 1y' if u.get('success') else '    x security_header %s'%errs(u))
c=call('GET','/zones/%s/dnssec'%zid)
st=(c.get('result') or {}).get('status') if c.get('success') else None
if st=='active':print('    ok DNSSEC active')
elif DRY:print('    [dry] enable DNSSEC (now: %s)'%(st or 'disabled'))
else:
    u=call('POST','/zones/%s/dnssec'%zid)
    if u.get('success'):
        res=u.get('result') or {}
        print('    ok DNSSEC enabled (%s)'%res.get('status','pending'))
        if res.get('ds'):print('    DS -> %s'%res['ds'])
        print('    ! publish the DS at your registrar unless the domain is on Cloudflare Registrar')
    else:print('    x DNSSEC: %s'%errs(u))
PY
rc=$?
[[ $rc -eq 2 ]] && die "$HOST is owned by another custom domain — detach it and re-run"
[[ $rc -eq 0 ]] || warn "DNS/TLS step reported problems (continuing)"

step "5/8  Build"
if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] npx opennextjs-cloudflare build --buildCommand \"npx next build\""
else
  npx opennextjs-cloudflare build --buildCommand "npx next build" || die "build failed"
  [[ -f .open-next/worker.js ]] || die "build produced no .open-next/worker.js"
  ok "bundle ready"
fi

step "6/8  Deploy"
DEPLOY=(npx wrangler deploy .open-next/worker.js --assets .open-next/assets --name "$WORKER" --no-autoconfig)
if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] ${DEPLOY[*]}"
else
  "${DEPLOY[@]}" || die "deploy failed — see log above"
  ok "deployed"
fi

step "7/8  Verify"
if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] would probe workers.dev + $HOST, then tail on failure"
else
  sleep 10
  for u in "https://$WORKER.me-419.workers.dev" "https://$HOST"; do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$u" || echo 000)
    case "$code" in
      200|301|302|307|308) ok   "$u -> $code" ;;
      000)                 warn "$u -> no response" ;;
      *)                   warn "$u -> $code" ;;
    esac
  done
  redir=$(curl -s -o /dev/null -w '%{redirect_url}' --max-time 20 "http://$HOST" || true)
  [[ "$redir" == https://* ]] && ok "http -> https redirect active" || warn "no http->https redirect yet"
  h=$(curl -sI --max-time 20 "https://$HOST" | tr -d '\r' | grep -i '^strict-transport-security:' || true)
  [[ -n "$h" ]] && ok "HSTS: ${h#*: }" || warn "no HSTS header yet"
  if command -v openssl >/dev/null; then
    tv=$(echo | openssl s_client -connect "$HOST:443" -servername "$HOST" 2>/dev/null | grep -m1 Protocol | awk '{print $3}' || true)
    [[ -n "$tv" ]] && ok "TLS: $tv" || warn "TLS handshake failed"
  fi
fi

step "8/8  Runtime errors (if the site returned 5xx)"
if [[ "$DRY" == "1" ]]; then
  warn "[dry-run] would tail $WORKER for 20s"
else
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "https://$HOST" || echo 000)
  if [[ "$code" == 5* ]]; then
    warn "site returned $code — capturing live logs for 20s"
    ( sleep 3; curl -s -o /dev/null "https://$HOST" || true ) &
    timeout 20 npx wrangler tail "$WORKER" --format pretty 2>&1 | tail -40 || true
    warn "if you see 'nodejs_compat' or binding errors, check wrangler.jsonc"
  else
    ok "no 5xx — skipping tail"
  fi
fi

printf '\n%s────────────────────────────────────────────────%s\n' "$B" "$N"
printf '  worker        : %s\n' "$WORKER"
printf '  workers.dev   : https://%s.me-419.workers.dev\n' "$WORKER"
printf '  custom domain : https://%s\n' "$HOST"
printf '  zone          : %s (SSL %s, min TLS %s)\n' "$ZONE" "$SSL_MODE" "$MIN_TLS"
printf '%s────────────────────────────────────────────────%s\n' "$B" "$N"
printf 'Rollback: cp wrangler.jsonc.bak.<epoch> wrangler.jsonc && npx wrangler deploy\n'
