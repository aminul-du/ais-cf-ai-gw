#!/usr/bin/env bash
# fix-console-deploy.sh — DNS + SSL/TLS + DNSSEC + deploy for console.shorbornoai.com
set -Eeuo pipefail

cd /opt/mcore/AIS-ENG/engine

HOST="${HOST:-console.shorbornoai.com}"
ZONE="${ZONE:-shorbornoai.com}"
ACCT="${ACCT:-41903f4febb2c66dffd4ffcae558e692}"
WORKER="${WORKER:-ais-cf-ai-gw}"
DRY="${DRY_RUN:-0}"

: "${CF_API_TOKEN:?export CF_API_TOKEN first (Zone.DNS:Edit + Zone Settings:Edit + Zone:Read)}"

for p in shorbornoai.com www.shorbornoai.com ai.shorbornoai.com api.shorbornoai.com \
         admin.shorbornoai.com voice.shorbornoai.com sandbox.shorbornoai.com \
         spoke.shorbornoai.com docs.shorbornoai.com studio.shorbornoai.com; do
  [[ "$HOST" == "$p" ]] && { echo "refusing: $HOST belongs to another project" >&2; exit 1; }
done

echo "==> 1/4  DNS + SSL/TLS + DNSSEC"
CF_API_TOKEN="$CF_API_TOKEN" ACCT="$ACCT" ZONE="$ZONE" HOST="$HOST" DRY="$DRY" python3 - <<'PY'
import json, os, sys, urllib.request, urllib.error, urllib.parse
T=os.environ['CF_API_TOKEN']; A=os.environ['ACCT']
Z=os.environ['ZONE']; H=os.environ['HOST']; DRY=os.environ['DRY']=='1'
API='https://api.cloudflare.com/client/v4'

def call(m,p,params=None,body=None):
    u=API+p
    if params: u+='?'+urllib.parse.urlencode(params)
    d=json.dumps(body).encode() if body is not None else None
    r=urllib.request.Request(u,data=d,method=m)
    r.add_header('Authorization','Bearer '+T); r.add_header('Content-Type','application/json')
    try:
        with urllib.request.urlopen(r) as x: return json.load(x)
    except urllib.error.HTTPError as e:
        b=e.read().decode('utf-8','replace')
        try: return json.loads(b)
        except Exception: return {'success':False,'errors':[{'code':e.code,'message':b}]}

def errs(r): return ', '.join('%s:%s'%(e.get('code'),e.get('message')) for e in r.get('errors',[]))

z=call('GET','/zones',{'name':Z,'account.id':A})
if not z.get('success') or not z.get('result'):
    print('  x zone %s not found'%Z); sys.exit(1)
zid=z['result'][0]['id']
print('  zone %s -> %s'%(Z,zid))

r=call('GET','/zones/%s/dns_records'%zid,{'name':H,'per_page':100})
if not r.get('success'): print('  x list failed: %s'%errs(r)); sys.exit(1)
conf=[x for x in r.get('result',[]) if x['type'] in ('A','AAAA','CNAME')]
if not conf:
    print('  ok %s is clear'%H)
else:
    ro=[]
    for rec in conf:
        lab='%s %s -> %s'%(rec['type'],rec['name'],rec['content'])
        if DRY: print('  [dry] delete %s'%lab); continue
        d=call('DELETE','/zones/%s/dns_records/%s'%(zid,rec['id']))
        if d.get('success'): print('  ok deleted %s'%lab)
        elif 1043 in [e.get('code') for e in d.get('errors',[])]:
            ro.append(lab); print('  ! read-only (owned by a custom domain): %s'%lab)
        else: print('  x delete failed %s: %s'%(lab,errs(d)))
    if ro:
        print('  Detach these first: Workers & Pages -> <project> -> Settings -> Domains & Routes')
        sys.exit(2)

want={'ssl':'strict','always_use_https':'on','automatic_https_rewrites':'on',
      'opportunistic_encryption':'on','min_tls_version':'1.2','tls_1_3':'on',
      'http3':'on','0rtt':'on','ipv6':'on','brotli':'on','early_hints':'on'}
for k,v in want.items():
    c=call('GET','/zones/%s/settings/%s'%(zid,k))
    if not c.get('success'): print('  ! %-26s unsupported'%k); continue
    b=c['result'].get('value')
    if b==v: print('  ok %-26s %s'%(k,b)); continue
    if DRY: print('  [dry] %-26s %s -> %s'%(k,b,v)); continue
    u=call('PATCH','/zones/%s/settings/%s'%(zid,k),body={'value':v})
    print(('  ok %-26s %s -> %s'%(k,b,v)) if u.get('success') else ('  x %-26s %s'%(k,errs(u))))

hsts={'strict_transport_security':{'enabled':True,'max_age':31536000,
      'include_subdomains':False,'preload':False,'nosniff':True}}
if DRY: print('  [dry] security_header -> HSTS 1y')
else:
    u=call('PATCH','/zones/%s/settings/security_header'%zid,body={'value':hsts})
    print('  ok security_header HSTS 1y' if u.get('success') else '  x security_header %s'%errs(u))

c=call('GET','/zones/%s/dnssec'%zid)
st=(c.get('result') or {}).get('status') if c.get('success') else None
if st=='active': print('  ok DNSSEC active')
elif DRY: print('  [dry] enable DNSSEC (now: %s)'%(st or 'disabled'))
else:
    u=call('POST','/zones/%s/dnssec'%zid)
    if u.get('success'):
        res=u.get('result') or {}
        print('  ok DNSSEC enabled (%s)'%res.get('status','pending'))
        if res.get('ds'): print('  DS -> %s'%res['ds'])
        print('  ! publish the DS at your registrar unless the domain is on Cloudflare Registrar')
    else: print('  x DNSSEC: %s'%errs(u))
PY

echo "==> 2/4  wrangler.jsonc"
cp wrangler.jsonc "wrangler.jsonc.bak.$(date +%s)"
HOST="$HOST" node - <<'NODE'
const fs=require('fs');
function strip(s){let o='',i=0,q=false,e=false;while(i<s.length){const c=s[i],n=s[i+1];
if(q){o+=c;if(e)e=false;else if(c==='\\')e=true;else if(c==='"')q=false;i++;continue;}
if(c==='"'){q=true;o+=c;i++;continue;}
if(c==='/'&&n==='/'){while(i<s.length&&s[i]!=='\n')i++;continue;}
if(c==='/'&&n==='*'){i+=2;while(i<s.length&&!(s[i]==='*'&&s[i+1]==='/'))i++;i+=2;continue;}
o+=c;i++;}return o.replace(/,(\s*[}\]])/g,'$1');}
const w=JSON.parse(strip(fs.readFileSync('wrangler.jsonc','utf8')));
delete w.exports; delete w.route; delete w.main; delete w.assets;
delete w.durable_objects; delete w.migrations;
w.name=w.name||'ais-cf-ai-gw';
w.routes=[{pattern:process.env.HOST,custom_domain:true}];
fs.writeFileSync('wrangler.jsonc',JSON.stringify(w,null,2)+'\n');
console.log('  routes =',JSON.stringify(w.routes));
NODE

echo "==> 3/4  deploy"
if [[ "$DRY" == "1" ]]; then
  echo "  [dry] npx wrangler deploy .open-next/worker.js --assets .open-next/assets --name $WORKER --no-autoconfig"
else
  npx wrangler deploy .open-next/worker.js --assets .open-next/assets --name "$WORKER" --no-autoconfig
fi

echo "==> 4/4  verify"
if [[ "$DRY" != "1" ]]; then
  sleep 10
  for u in "https://$WORKER.me-419.workers.dev" "https://$HOST"; do
    printf '  %-45s HTTP %s\n' "$u" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$u" || echo 000)"
  done
  echo "  redirect: $(curl -s -o /dev/null -w '%{redirect_url}' --max-time 20 "http://$HOST" || true)"
  curl -sI --max-time 20 "https://$HOST" | tr -d '\r' | grep -i '^strict-transport-security:' || echo "  (no HSTS header yet)"
fi

echo "done."
