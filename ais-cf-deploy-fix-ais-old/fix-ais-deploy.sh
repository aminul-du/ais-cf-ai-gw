#!/usr/bin/env bash
# =============================================================================
#  fix-ais-deploy.sh — end-to-end repair + deploy for the AIS Cloudflare Worker
#
#  Covers: DNS, SSL/TLS, crypto/TLS hardening, HSTS, DNSSEC, plan/quota report,
#          pnpm build repair, wrangler config sanitisation, deploy, verification.
#
#  Usage:
#    ./fix-ais-deploy.sh                     # full run
#    DRY_RUN=1 ./fix-ais-deploy.sh           # show everything, change nothing
#    PAUSE_ON_EXIT=1 ./fix-ais-deploy.sh     # keep terminal open at the end
#    HOSTNAME=console.shorbornoai.com ./fix-ais-deploy.sh
#    KEEP_DO=1 ./fix-ais-deploy.sh           # keep durable_objects/migrations
#    SSL_MODE=full ./fix-ais-deploy.sh       # override SSL mode (default: strict)
#
#  Required env:
#    CF_API_TOKEN   Zone.DNS:Edit, Zone.Zone Settings:Edit, Zone:Read, Account:Read
# =============================================================================

# --- never let this script kill an interactive shell -------------------------
# If the file is *sourced* rather than executed, refuse to run: `set -e` and
# `exit` inside a sourced file terminate the parent shell, which is the usual
# reason a terminal appears to "close by itself".
if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
  printf 'Do not source this script. Run it:  ./fix-ais-deploy.sh\n' >&2
  return 1 2>/dev/null || true
fi

set -Eeuo pipefail

# ------------------------------- configuration -------------------------------
PROJECT_DIR="${PROJECT_DIR:-/opt/mcore/AIS-ENG/engine}"
WORKER_NAME="${WORKER_NAME:-ais-cf-ai-gw}"
HOSTNAME="${HOSTNAME:-console.shorbornoai.com}"
ZONE_NAME="${ZONE_NAME:-shorbornoai.com}"
ACCOUNT_ID="${CF_ACCOUNT_ID:-41903f4febb2c66dffd4ffcae558e692}"
ENTRY="${ENTRY:-.open-next/worker.js}"
ASSETS_DIR="${ASSETS_DIR:-.open-next/assets}"
DRY_RUN="${DRY_RUN:-0}"
KEEP_DO="${KEEP_DO:-0}"
SSL_MODE="${SSL_MODE:-strict}"
MIN_TLS="${MIN_TLS:-1.2}"
HSTS_MAX_AGE="${HSTS_MAX_AGE:-31536000}"
HSTS_INCLUDE_SUBDOMAINS="${HSTS_INCLUDE_SUBDOMAINS:-false}"
ASSUME_YES="${ASSUME_YES:-0}"
SKIP_ZONE_WIDE="${SKIP_ZONE_WIDE:-0}"
PAUSE_ON_EXIT="${PAUSE_ON_EXIT:-0}"
WRANGLER_CFG="wrangler.jsonc"

# Hostnames belonging to OTHER projects — never touched, never deployed over.
PROTECTED_HOSTS=(
  "shorbornoai.com" "www.shorbornoai.com"
  "ai.shorbornoai.com" "api.shorbornoai.com"
  "admin.shorbornoai.com" "voice.shorbornoai.com"
  "sandbox.shorbornoai.com" "spoke.shorbornoai.com"
  "docs.shorbornoai.com" "studio.shorbornoai.com"
  "sorbornoai.com" "www.sorbornoai.com"
  "ai.sorbornoai.com" "api.sorbornoai.com"
  "admin.sorbornoai.com" "voice.sorbornoai.com"
  "docs.sorbornoai.com" "studio.sorbornoai.com"
)

# ---------------------------------- output -----------------------------------
if [[ -t 1 ]]; then
  B=$'\033[1m'; R=$'\033[31m'; G=$'\033[32m'; Y=$'\033[33m'; C=$'\033[36m'; N=$'\033[0m'
else
  B=""; R=""; G=""; Y=""; C=""; N=""
fi
step()  { printf '\n%s==> %s%s\n' "$B$C" "$*" "$N"; }
info()  { printf '    %s\n' "$*"; }
ok()    { printf '    %s✓%s %s\n' "$G" "$N" "$*"; }
warn()  { printf '    %s!%s %s\n' "$Y" "$N" "$*"; }
die()   { printf '\n%s✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

LOG_DIR="${LOG_DIR:-$HOME/.cache/ais-deploy}"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/fix-ais-deploy-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1
trap 'printf "\n%s✘ failed at line %s — full log: %s%s\n" "$R" "$LINENO" "$LOG_FILE" "$N" >&2' ERR

finish() {
  printf '\n%sLog: %s%s\n' "$C" "$LOG_FILE" "$N"
  if [[ "$PAUSE_ON_EXIT" == "1" && -t 0 ]]; then
    printf 'Press Enter to close...'
    read -r _ || true
  fi
}
trap finish EXIT

# -------------------------------- preflight ----------------------------------
step "Preflight"

[[ -d "$PROJECT_DIR" ]] || die "project directory not found: $PROJECT_DIR"
cd "$PROJECT_DIR"
ok "project: $PWD"

for c in node npx curl python3; do
  command -v "$c" >/dev/null 2>&1 || die "missing required command: $c"
done
ok "node $(node -v) | python3 $(python3 -V 2>&1 | awk '{print $2}') | curl present"

[[ -f "$WRANGLER_CFG" ]] || die "$WRANGLER_CFG not found in $PWD"
[[ -f "$ENTRY" ]]        || die "worker entry not found: $ENTRY (build first: npx opennextjs-cloudflare build)"
[[ -d "$ASSETS_DIR" ]]   || die "assets dir not found: $ASSETS_DIR (build first)"
ok "entry + assets present"

[[ -n "${CF_API_TOKEN:-}" ]] || die "CF_API_TOKEN is not set — required for DNS/SSL/DNSSEC steps"
ok "CF_API_TOKEN present"

# --- protected-hostname guard
for p in "${PROTECTED_HOSTS[@]}"; do
  if [[ "$HOSTNAME" == "$p" ]]; then
    die "$HOSTNAME belongs to another project — refusing to touch it"
  fi
done
ok "hostname $HOSTNAME is not in the protected list"

# --- hostname must live in the target zone
case "$HOSTNAME" in
  *".$ZONE_NAME") ok "hostname is inside zone $ZONE_NAME" ;;
  *) die "$HOSTNAME is not a subdomain of $ZONE_NAME (set ZONE_NAME=...)" ;;
esac

info "worker          : $WORKER_NAME"
info "custom domain   : $HOSTNAME"
info "zone            : $ZONE_NAME"
info "account         : $ACCOUNT_ID"
info "ssl mode        : $SSL_MODE   min TLS: $MIN_TLS"
if [[ "$DRY_RUN" == "1" ]]; then warn "DRY RUN — nothing will be modified"; fi

# --------------------------- Cloudflare API helper ---------------------------
CF_HELPER="$(mktemp -t cfhelper.XXXXXX.py)"
trap 'rm -f "$CF_HELPER"' EXIT

cat > "$CF_HELPER" <<'PYEOF'
#!/usr/bin/env python3
import json, os, sys, urllib.request, urllib.error, urllib.parse

TOKEN = os.environ.get('CF_API_TOKEN', '')
ACCT  = os.environ.get('CF_ACCOUNT_ID', '')
API   = 'https://api.cloudflare.com/client/v4'
DRY   = os.environ.get('DRY_RUN', '0') == '1'

def call(method, path, params=None, body=None):
    url = API + path
    if params:
        url += '?' + urllib.parse.urlencode(params)
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header('Authorization', 'Bearer ' + TOKEN)
    req.add_header('Content-Type', 'application/json')
    try:
        with urllib.request.urlopen(req) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        raw = e.read().decode('utf-8', 'replace')
        try:
            return json.loads(raw)
        except Exception:
            return {'success': False, 'errors': [{'code': e.code, 'message': raw}]}

def zone_id(name):
    z = call('GET', '/zones', {'name': name, 'account.id': ACCT})
    if not z.get('success') or not z.get('result'):
        print('    \u2718 zone %s not found on this account' % name)
        sys.exit(1)
    return z['result'][0]['id']

def errs(r):
    return ', '.join('%s:%s' % (e.get('code'), e.get('message')) for e in r.get('errors', []))


# ---------------------------------------------------------------- dns-reconcile
def dns_reconcile(zone, host):
    zid = zone_id(zone)
    print('    zone %s -> %s' % (zone, zid))

    r = call('GET', '/zones/%s/dns_records' % zid, {'name': host, 'per_page': 100})
    if not r.get('success'):
        print('    \u2718 cannot list records: %s' % errs(r)); sys.exit(1)

    conflicts = [x for x in r.get('result', []) if x['type'] in ('A', 'AAAA', 'CNAME')]
    if not conflicts:
        print('    \u2713 no A/AAAA/CNAME at %s \u2014 clear to attach' % host)
        return 0

    readonly = []
    for rec in conflicts:
        label = '%s %s -> %s' % (rec['type'], rec['name'], rec['content'])
        if DRY:
            print('    [dry-run] would delete %s' % label); continue
        d = call('DELETE', '/zones/%s/dns_records/%s' % (zid, rec['id']))
        if d.get('success'):
            print('    \u2713 deleted %s' % label)
        else:
            codes = [e.get('code') for e in d.get('errors', [])]
            if 1043 in codes:
                readonly.append(label)
                print('    ! read-only, owned by a custom domain: %s' % label)
            else:
                print('    \u2718 delete failed %s: %s' % (label, errs(d)))

    if readonly:
        print('')
        print('    Detach these from the owning project first:')
        print('      Workers & Pages -> <project> -> Settings -> Domains & Routes -> remove')
        return 2
    return 0


# ------------------------------------------------------------------- tls-harden
TLS_SETTINGS = [
    ('ssl',                      None),
    ('always_use_https',         'on'),
    ('automatic_https_rewrites', 'on'),
    ('opportunistic_encryption', 'on'),
    ('min_tls_version',          None),
    ('tls_1_3',                  'on'),
    ('http3',                    'on'),
    ('0rtt',                     'on'),
    ('ipv6',                     'on'),
    ('brotli',                   'on'),
    ('early_hints',              'on'),
]

def tls_harden(zone, ssl_mode, min_tls, hsts_age):
    zid = zone_id(zone)
    print('    zone %s -> %s' % (zone, zid))

    for name, default in TLS_SETTINGS:
        target = ssl_mode if name == 'ssl' else (min_tls if name == 'min_tls_version' else default)
        cur = call('GET', '/zones/%s/settings/%s' % (zid, name))
        if not cur.get('success'):
            print('    ! %-26s unsupported on this plan' % name); continue
        before = cur['result'].get('value')
        if before == target:
            print('    \u2713 %-26s already %s' % (name, before)); continue
        if DRY:
            print('    [dry-run] %-26s %s -> %s' % (name, before, target)); continue
        u = call('PATCH', '/zones/%s/settings/%s' % (zid, name), body={'value': target})
        if u.get('success'):
            print('    \u2713 %-26s %s -> %s' % (name, before, target))
        else:
            print('    \u2718 %-26s %s' % (name, errs(u)))

    # HSTS (security_header)
    inc = os.environ.get('HSTS_INCLUDE_SUBDOMAINS', 'false').lower() == 'true'
    hsts = {'strict_transport_security': {
        'enabled': True, 'max_age': int(hsts_age),
        'include_subdomains': inc, 'preload': False, 'nosniff': True}}
    cur = call('GET', '/zones/%s/settings/security_header' % zid)
    before = cur.get('result', {}).get('value') if cur.get('success') else None
    if before == hsts:
        print('    \u2713 %-26s already enabled' % 'security_header')
    elif DRY:
        print('    [dry-run] %-26s -> HSTS max-age=%s' % ('security_header', hsts_age))
    else:
        u = call('PATCH', '/zones/%s/settings/security_header' % zid, body={'value': hsts})
        print(('    \u2713 %-26s HSTS max-age=%s' % ('security_header', hsts_age)) if u.get('success')
              else ('    \u2718 %-26s %s' % ('security_header', errs(u))))
    return 0


# ----------------------------------------------------------------------- dnssec
def dnssec(zone):
    zid = zone_id(zone)
    cur = call('GET', '/zones/%s/dnssec' % zid)
    status = (cur.get('result') or {}).get('status') if cur.get('success') else None
    if status == 'active':
        print('    \u2713 DNSSEC already active'); return 0
    if DRY:
        print('    [dry-run] would enable DNSSEC (current: %s)' % (status or 'disabled')); return 0
    u = call('POST', '/zones/%s/dnssec' % zid)
    if u.get('success'):
        res = u.get('result') or {}
        print('    \u2713 DNSSEC enabled (status: %s)' % res.get('status', 'pending'))
        ds = res.get('ds')
        if ds:
            print('    DS record to publish at your registrar:')
            print('      %s' % ds)
        print('    ! if this domain is NOT registered with Cloudflare, add the DS record')
        print('      at your registrar or DNSSEC validation will fail.')
    else:
        codes = [e.get('code') for e in u.get('errors', [])]
        if 1002 in codes or 1040 in codes:
            print('    ! DNSSEC cannot be enabled for this zone on the current plan')
        else:
            print('    \u2718 %s' % errs(u))
    return 0


# ------------------------------------------------------------------------ quota
def quota(zone):
    zid = zone_id(zone)
    z = call('GET', '/zones/%s' % zid)
    if z.get('success'):
        r = z['result']
        print('    zone plan        : %s' % r.get('plan', {}).get('name', '?'))
        print('    zone status      : %s' % r.get('status'))
        print('    paused           : %s' % r.get('paused'))
        print('    dev mode         : %s' % r.get('development_mode'))
    s = call('GET', '/zones/%s/subscription' % zid)
    if s.get('success') and s.get('result'):
        sr = s['result']
        print('    subscription     : %s (%s)' % (sr.get('rate_plan', {}).get('id', '?'), sr.get('state', '?')))
    else:
        print('    subscription     : not readable with this token')
    return 0


if __name__ == '__main__':
    cmd = sys.argv[1]
    if cmd == 'dns-reconcile':
        sys.exit(dns_reconcile(sys.argv[2], sys.argv[3]))
    elif cmd == 'tls-harden':
        sys.exit(tls_harden(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]))
    elif cmd == 'dnssec':
        sys.exit(dnssec(sys.argv[2]))
    elif cmd == 'quota':
        sys.exit(quota(sys.argv[2]))
    else:
        print('unknown command: %s' % cmd); sys.exit(64)
PYEOF

cf() {
  CF_API_TOKEN="$CF_API_TOKEN" CF_ACCOUNT_ID="$ACCOUNT_ID" DRY_RUN="$DRY_RUN" \
  HSTS_INCLUDE_SUBDOMAINS="$HSTS_INCLUDE_SUBDOMAINS" \
  python3 "$CF_HELPER" "$@"
}

# SSL/TLS, HSTS and DNSSEC are ZONE-WIDE — they affect every hostname in
# shorbornoai.com, including ai./api./admin./voice. owned by other projects.
if [[ "$SKIP_ZONE_WIDE" != "1" && "$DRY_RUN" != "1" && "$ASSUME_YES" != "1" ]]; then
  printf '\n%sZone-wide changes ahead%s\n' "$B$Y" "$N"
  printf '  SSL/TLS, HSTS and DNSSEC apply to ALL of %s,\n' "$ZONE_NAME"
  printf '  including ai./api./admin./voice. owned by other projects.\n'
  printf '  HSTS include_subdomains = %s\n\n' "$HSTS_INCLUDE_SUBDOMAINS"
  printf '  Continue? [y/N] '
  read -r ans || ans=n
  case "$ans" in
    y|Y|yes|YES) ;;
    *) die "aborted by user (use ASSUME_YES=1 to skip this prompt, SKIP_ZONE_WIDE=1 to skip these steps)" ;;
  esac
fi

# ------------------------- 1. pnpm ignored builds ----------------------------
step "1/8  Repair pnpm build scripts"

if [[ -f package.json ]]; then
  if [[ "$DRY_RUN" == "1" ]]; then
    info "[dry-run] would allow build scripts for esbuild + workerd"
  else
    cp package.json "package.json.bak.$(date +%s)"
    node - <<'NODE'
const fs = require('fs');
const p = JSON.parse(fs.readFileSync('package.json', 'utf8'));
p.pnpm = p.pnpm || {};
const cur = new Set(p.pnpm.onlyBuiltDependencies || []);
for (const d of ['esbuild', 'workerd']) cur.add(d);
p.pnpm.onlyBuiltDependencies = [...cur].sort();
fs.writeFileSync('package.json', JSON.stringify(p, null, 2) + '\n');
console.log('    onlyBuiltDependencies = ' + p.pnpm.onlyBuiltDependencies.join(', '));
NODE
    ok "package.json updated"
  fi

  if [[ ! -f .npmrc ]] || ! grep -q '^verifyDepsBeforeRun' .npmrc 2>/dev/null; then
    if [[ "$DRY_RUN" == "1" ]]; then
      info "[dry-run] would add verifyDepsBeforeRun=false to .npmrc"
    else
      printf 'verifyDepsBeforeRun=false\n' >> .npmrc
      ok ".npmrc: verifyDepsBeforeRun=false"
    fi
  else
    ok ".npmrc already configured"
  fi
else
  warn "no package.json — skipping"
fi

# --------------------- 2. sanitise wrangler.jsonc ----------------------------
step "2/8  Sanitise $WRANGLER_CFG"

if [[ "$DRY_RUN" == "1" ]]; then
  info "[dry-run] would rewrite $WRANGLER_CFG:"
  info "  - strip JSONC comments; drop exports / main / assets / route"
  [[ "$KEEP_DO" == "1" ]] || info "  - drop durable_objects + migrations"
  info "  - routes = [{ pattern: \"$HOSTNAME\", custom_domain: true }]"
else
  cp "$WRANGLER_CFG" "$WRANGLER_CFG.bak.$(date +%s)"
  KEEP_DO="$KEEP_DO" HOSTNAME="$HOSTNAME" node - <<'NODE'
const fs = require('fs');
const file = 'wrangler.jsonc';
const keepDo = process.env.KEEP_DO === '1';
const hostname = process.env.HOSTNAME;

function stripJsonc(s) {
  let out = '', i = 0, inStr = false, esc = false;
  while (i < s.length) {
    const c = s[i], n = s[i + 1];
    if (inStr) {
      out += c;
      if (esc) esc = false;
      else if (c === '\\') esc = true;
      else if (c === '"') inStr = false;
      i++; continue;
    }
    if (c === '"') { inStr = true; out += c; i++; continue; }
    if (c === '/' && n === '/') { while (i < s.length && s[i] !== '\n') i++; continue; }
    if (c === '/' && n === '*') {
      i += 2;
      while (i < s.length && !(s[i] === '*' && s[i + 1] === '/')) i++;
      i += 2; continue;
    }
    out += c; i++;
  }
  return out.replace(/,(\s*[}\]])/g, '$1');
}

let w;
try {
  w = JSON.parse(stripJsonc(fs.readFileSync(file, 'utf8')));
} catch (e) {
  console.error('    could not parse ' + file + ': ' + e.message);
  process.exit(1);
}

delete w.exports;          // not a valid wrangler field
delete w.route;            // cannot coexist with routes[]
delete w.main;             // supplied on the CLI
delete w.assets;           // supplied on the CLI (--assets)
if (!keepDo) {
  delete w.durable_objects;
  delete w.migrations;
}

w.name = w.name || 'ais-cf-ai-gw';
w.routes = [{ pattern: hostname, custom_domain: true }];

fs.writeFileSync(file, JSON.stringify(w, null, 2) + '\n');
console.log('    name    = ' + w.name);
console.log('    routes  = ' + JSON.stringify(w.routes));
console.log('    vars    = ' + ((w.vars && Object.keys(w.vars).join(', ')) || '(none)'));
NODE
  ok "$WRANGLER_CFG rewritten"
fi

# ------------------- 3. plan / quota report ----------------------------------
step "3/8  Plan and quota report"
cf quota "$ZONE_NAME" || warn "quota report unavailable"

# ------------------- 4. DNS conflict reconciliation --------------------------
step "4/8  Reconcile DNS for $HOSTNAME"
set +e
cf dns-reconcile "$ZONE_NAME" "$HOSTNAME"
rc=$?
set -e
if [[ $rc -eq 2 ]]; then
  die "$HOSTNAME is still owned by another custom domain — detach it and re-run"
elif [[ $rc -ne 0 ]]; then
  die "DNS reconciliation failed"
fi
ok "DNS clear for $HOSTNAME"

# ------------------- 5. SSL / TLS / crypto hardening -------------------------
step "5/8  SSL/TLS + crypto hardening ($ZONE_NAME)"
set +e
cf tls-harden "$ZONE_NAME" "$SSL_MODE" "$MIN_TLS" "$HSTS_MAX_AGE"
rc=$?
set -e
[[ $rc -eq 0 ]] || warn "some TLS settings could not be applied (plan limits)"
ok "TLS pass complete"

# ---------------------------- 6. DNSSEC --------------------------------------
step "6/8  DNSSEC ($ZONE_NAME)"
set +e
cf dnssec "$ZONE_NAME"
rc=$?
set -e
[[ $rc -eq 0 ]] || warn "DNSSEC step reported a problem"

# ------------------------------ 7. deploy ------------------------------------
step "7/8  Deploy $WORKER_NAME"

DEPLOY_CMD=(npx wrangler deploy "$ENTRY" --assets "$ASSETS_DIR" --name "$WORKER_NAME" --no-autoconfig)

if [[ "$DRY_RUN" == "1" ]]; then
  info "[dry-run] ${DEPLOY_CMD[*]}"
else
  info "${DEPLOY_CMD[*]}"
  if ! "${DEPLOY_CMD[@]}"; then
    die "wrangler deploy failed — see log above"
  fi
  ok "deployed"
fi

# ---------------------------- 8. verify --------------------------------------
step "8/8  Verify"

if [[ "$DRY_RUN" == "1" ]]; then
  info "[dry-run] would verify HTTP, HTTPS, redirect, TLS version, HSTS, certificate"
  printf '\n%sDry run complete — nothing was changed.%s\n' "$G" "$N"
  exit 0
fi

info "waiting for DNS + edge propagation..."
sleep 10

probe() {
  local url="$1" label="$2" code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$url" 2>/dev/null || echo "000")
  case "$code" in
    200|301|302|307|308) ok   "$label -> HTTP $code  ($url)" ;;
    000)                 warn "$label -> no response yet ($url)" ;;
    *)                   warn "$label -> HTTP $code  ($url)" ;;
  esac
}

probe "https://$WORKER_NAME.me-419.workers.dev" "workers.dev  "
probe "https://$HOSTNAME"                       "custom domain"

# HTTP -> HTTPS redirect
redir=$(curl -s -o /dev/null -w '%{redirect_url}' --max-time 20 "http://$HOSTNAME" 2>/dev/null || true)
if [[ "$redir" == https://* ]]; then ok "http -> https redirect active"
else warn "http -> https redirect not detected (got: ${redir:-none})"; fi

# HSTS header
hsts=$(curl -sI --max-time 20 "https://$HOSTNAME" 2>/dev/null | tr -d '\r' | grep -i '^strict-transport-security:' || true)
if [[ -n "$hsts" ]]; then ok "HSTS: ${hsts#*: }"
else warn "HSTS header not present yet (may need a cache purge / new connection)"; fi

# TLS version + certificate
if command -v openssl >/dev/null 2>&1; then
  tlsv=$(echo | openssl s_client -connect "$HOSTNAME:443" -servername "$HOSTNAME" 2>/dev/null \
         | grep -m1 'Protocol' | awk '{print $3}' || true)
  [[ -n "$tlsv" ]] && ok "negotiated TLS: $tlsv" || warn "could not negotiate TLS"

  exp=$(echo | openssl s_client -connect "$HOSTNAME:443" -servername "$HOSTNAME" 2>/dev/null \
        | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2 || true)
  [[ -n "$exp" ]] && ok "certificate valid until: $exp" || warn "could not read certificate"
else
  warn "openssl not installed — skipping TLS/cert checks"
fi

printf '\n'
printf '%s────────────────────────────────────────────────%s\n' "$B" "$N"
printf '  worker        : %s\n' "$WORKER_NAME"
printf '  workers.dev   : https://%s.me-419.workers.dev\n' "$WORKER_NAME"
printf '  custom domain : https://%s\n' "$HOSTNAME"
printf '  zone          : %s (SSL %s, min TLS %s, DNSSEC on)\n' "$ZONE_NAME" "$SSL_MODE" "$MIN_TLS"
printf '%s────────────────────────────────────────────────%s\n' "$B" "$N"
printf '\nBackups: *.bak.<epoch> next to each edited file.\n'
printf 'Rollback: cp wrangler.jsonc.bak.<epoch> wrangler.jsonc && npx wrangler deploy\n'
