#!/usr/bin/env bash
# mcore-all-domains-audit-prepare.sh
# Audits all MCore zones and hostnames, scaffolds governance/monitoring,
# and reports exact missing DNS records. Optional --fix-dns attempts API creation.
set -uo pipefail

BASE="/opt/mcore/AIS-ENG"
ENGINE_DIR="$BASE/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
OUT_DIR="$BASE/governance"
AISEYE_DIR="$BASE/nodes/aiseye"
DOMAINS_DIR="$BASE/domains"
OPS_DIR="$ENGINE_DIR/scripts/ops"
REPORT_MD="$OUT_DIR/FULL_DOMAIN_AUDIT_$(date +%Y%m%d-%H%M%S).md"
REPORT_JSON="$OUT_DIR/latest-chain-audit.json"
FIX_DNS=0
[ "${1:-}" = "--fix-dns" ] && FIX_DNS=1

say() { printf '%s\n' "$*"; }
hr() { printf '%s\n' "──────────────────────────────────────────────────────────────"; }

# All zones known to be in the Cloudflare account
ZONES=(
  kotlinbrain.com mcore360.com mcoreacademy.com mcoreai.cloud mcoreai.com
  mcoreai.dev mcoreai.tech mcorecare.com mcoredns.com mcorefabric.com
  mcoremesh.com mcoreprime.com mcoresec.com mcoreshield.com
  meticulouscore.dev meticulouscore.net shorborno.ai shorbornoai.com
  shorbornoai.live sorbornoai.com
)

# All hostnames known to serve a service, plus hostnames discovered from tunnel configs
HOSTS=(
  pulse.mcoreai.com
  arena.mcoreai.com
  mcp.mcoreai.com
  console.shorbornoai.com
  ais-dev.mcoreacademy.com
  safely.shorbornoai.com
  mcoresec.com
  shorbornoai.com
  api.shorbornoai.com
  sandbox.shorbornoai.com
  voice.shorbornoai.com
  spoke.shorbornoai.com
  twin.shorbornoai.com
  voice.kotlinbrain.com
  api.kotlinbrain.com
  shorbornoai.live
  kotlinbrain.com
  www.kotlinbrain.com
  shorbornoai.kotlinbrain.com
)

mkdir -p "$OUT_DIR" "$AISEYE_DIR" "$DOMAINS_DIR" "$OPS_DIR"

say "=============================================================="
say " MCore all-domains audit, governance and monitoring preparation"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say " Base: $BASE"
say "=============================================================="

# ── 1. Scaffold governance, domains, monitoring docs ───────────
say ""
say "[1] Scaffolding governance, domains, and monitoring assets"

cat > "$BASE/governance/README.md" <<'EOF_GOV_README'
# MCore Governance

- Engineering Operating Directive
- Chain-of-trust audit reports (`FULL_DOMAIN_AUDIT_*.md`, `latest-chain-audit.json`)
- DNS required records registry (`DNS_REQUIRED_RECORDS.md`)
- Security posture and secret-handling policy (no secret values stored here)
EOF_GOV_README

cat > "$BASE/domains/domains-registry.json" <<EOF_REG
{
  "account_zones": [
$(printf '    "%s",\n' "${ZONES[@]}" | sed '$ s/,$//')
  ],
  "hostnames": [
$(printf '    "%s",\n' "${HOSTS[@]}" | sed '$ s/,$//')
  ],
  "known_tunnel_routes": {
    "ais-console": {
      "tunnel_id": "1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c",
      "hosts": {
        "safely.shorbornoai.com": "http://127.0.0.1:5176",
        "mcoresec.com": "http://127.0.0.1:5177"
      }
    },
    "ais-eng-dev": {
      "tunnel_id": "a8c41f03-5c7f-4075-8d24-2382428bd78e",
      "hosts": {
        "ais-dev.mcoreacademy.com": "http://localhost:8788"
      }
    },
    "mcore-ai-plane": {
      "tunnel_id": "391d621e-508e-428d-8a14-452db9e825e8",
      "hosts": {
        "pulse.mcoreai.com": "http://127.0.0.1:18091",
        "arena.mcoreai.com": "http://127.0.0.1:18088",
        "mcp.mcoreai.com": "http://127.0.0.1:18089"
      }
    },
    "root-pmsa-pmics": {
      "tunnel_id": "unknown-root-tunnel",
      "hosts": {
        "shorbornoai.com": "http://127.0.0.1:3020",
        "api.shorbornoai.com": "http://127.0.0.1:18411",
        "sandbox.shorbornoai.com": "http://127.0.0.1:18411",
        "voice.shorbornoai.com": "http://127.0.0.1:18411",
        "spoke.shorbornoai.com": "http://127.0.0.1:18413",
        "twin.shorbornoai.com": "http://127.0.0.1:8090",
        "kotlinbrain.com": "http://127.0.0.1:19080",
        "www.kotlinbrain.com": "http://127.0.0.1:19080",
        "shorbornoai.live": "http://127.0.0.1:19080",
        "shorbornoai.kotlinbrain.com": "http://127.0.0.1:19080",
        "api.kotlinbrain.com": "http://127.0.0.1:19082",
        "voice.kotlinbrain.com": "http://127.0.0.1:19081"
      }
    }
  }
}
EOF_REG

cat > "$AISEYE_DIR/README.md" <<'EOF_AISEYE'
# AISEYE Node — Monitoring & Quantum-Safe Security

## Phase 1 (current)
- Worker endpoints in `ais-cf-ai-gw` (to be added):
  - `GET /api/infra/status` — bindings health
  - `GET /api/infra/chain?host=<hostname>` — server-side DNS/TLS/HTTP probe
  - `GET /api/security/posture` — TLS/DNSSEC/gateway/secret presence
  - `GET /api/audit/recent` — Workers Logs summary
- Local scheduled audit: `scripts/ops/mcore-all-domains-audit-prepare.sh`
- Machine-readable results: `governance/latest-chain-audit.json`

## Phase 2 (planned)
- Native Rust MCP server (`rmcp`) exposing chain audit and security tools
- Quantum-safe crypto (`pqcrypto` ML-KEM/ML-DSA or rustls + aws-lc-rs)
- Tamper-evident signed audit snapshots
- Dedicated tunnel hostname e.g. `mcp-ops.mcoreai.com -> 127.0.0.1:8790`
EOF_AISEYE

cat > "$OUT_DIR/DNS_REQUIRED_RECORDS.md" <<'EOF_DNSREQ'
# MCore DNS Required Records

All records below must be **Proxied (orange cloud)** in Cloudflare DNS.

## Missing / Blocking Records

### 1. `ais-dev.mcoreacademy.com`
- Zone: `mcoreacademy.com`
- Type: `CNAME`
- Name: `ais-dev`
- Target: `a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com`
- Proxy: Proxied
- Purpose: AIS-ENG dev engine (`wrangler dev` on `localhost:8788`) via tunnel `ais-eng-dev`

### 2. `mcoresec.com` (apex)
- Zone: `mcoresec.com`
- Type: `CNAME` (Cloudflare CNAME flattening at apex)
- Name: `@` (or `mcoresec.com`)
- Target: `1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com`
- Proxy: Proxied
- Purpose: MCore Trust Engine via tunnel `ais-console` → `http://127.0.0.1:5177`

## Optional Cleanup
Records accidentally created under `mcoreai.dev` by earlier CLI calls:
- `ais-dev.shorbornoai.com.mcoreai.dev` (CNAME → old tunnel)
- `ais-dev.mcoreacademy.com.mcoreai.dev` (CNAME → old tunnel)

## Permanent API Automation
Grant the API token in `/opt/mcore/secrets/cf-api.env`:
- **Zone → DNS → Edit** for `mcoreacademy.com`, `mcoresec.com`, `mcoreai.dev` (or all zones)
Then rerun: `bash scripts/ops/mcore-all-domains-audit-prepare.sh --fix-dns`
EOF_DNSREQ
say "  ✓ Scaffolded governance, domains registry, AISEYE docs, DNS required records"

# ── 2. Zone audit (all 20 zones) ───────────────────────────────
say ""
say "[2] Zone audit (${#ZONES[@]} zones)"
ZONE_LINES=()
for z in "${ZONES[@]}"; do
  NS=$(dig +short NS "$z" 2>/dev/null | paste -sd, -)
  DS=$(dig +short DS "$z" 2>/dev/null | paste -sd, -)
  if [ -n "$NS" ]; then
    say "  ✓ $z  NS=$NS  DS=${DS:-none}"
    ZONE_LINES+=("{\"zone\":\"$z\",\"ns\":\"${NS//\"/}\",\"ds\":\"${DS:-}\"}")
  else
    say "  ✗ $z  no NS response"
    ZONE_LINES+=("{\"zone\":\"$z\",\"ns\":\"\",\"ds\":\"\"}")
  fi
done

# ── 3. Discover hostnames from readable tunnel configs ─────────
say ""
say "[3] Discovering hostnames from ~/.cloudflared configs"
CFG_HOSTS=$(grep -hE '^\s*-\s*hostname:' "$HOME"/.cloudflared/*.yml "$HOME"/.cloudflared/*.yaml 2>/dev/null | awk '{print $3}' | sort -u || true)
for h in $CFG_HOSTS; do
  found=0
  for existing in "${HOSTS[@]}"; do [ "$existing" = "$h" ] && found=1 && break; done
  [ "$found" -eq 0 ] && HOSTS+=("$h") && say "  + discovered: $h"
done

# ── 4. Hostname chain audit ───────────────────────────────────
say ""
say "[4] Hostname chain audit (${#HOSTS[@]} hosts)"
JSON_ENTRIES=()
MISSING_DNS=()

for h in "${HOSTS[@]}"; do
  hr
  say "HOST: $h"
  A=$(dig +short A "$h" 2>/dev/null | head -1 || true)
  AAAA=$(dig +short AAAA "$h" 2>/dev/null | head -1 || true)
  CNAME=$(dig +short CNAME "$h" 2>/dev/null | head -1 || true)
  say "  DNS: CNAME=${CNAME:-none} A=${A:-none} AAAA=${AAAA:-none}"

  STATUS="OK"
  if [ -z "$A" ] && [ -z "$AAAA" ] && [ -z "$CNAME" ]; then
    STATUS="MISSING_DNS"
    MISSING_DNS+=("$h")
    say "  ✗ MISSING DNS RECORD"
  fi

  PROXIED="false"
  if echo "$A" | grep -qE '^(104\.|172\.6[4-9]\.|172\.7[0-1]\.|173\.245\.|103\.2[12]\.|141\.101\.|108\.162\.)'; then
    PROXIED="true"
    say "  ✓ Proxied edge IP"
  fi

  TLS=""
  if [ -n "$A" ] || [ -n "$AAAA" ]; then
    TLS=$(echo | timeout 6 openssl s_client -servername "$h" -connect "${h}:443" 2>/dev/null | openssl x509 -noout -subject -dates 2>/dev/null | tr '\n' ' ' || true)
    [ -n "$TLS" ] && say "  TLS: $TLS"
  fi

  CODE="000"
  if [ -n "$A" ] || [ -n "$AAAA" ]; then
    CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 8 "https://${h}/" 2>/dev/null || echo "000")
    say "  HTTPS GET / -> HTTP $CODE"
  fi

  # Ingress match
  INGRESS=""
  PORT=""
  for cfg in "$HOME"/.cloudflared/*.yml "$HOME"/.cloudflared/*.yaml; do
    [ -f "$cfg" ] || continue
    if grep -q "hostname: ${h}" "$cfg" 2>/dev/null; then
      SVC=$(awk -v h="$h" '/hostname:/{c=$0} /service:/{if(c ~ h){print $2; c=""}}' "$cfg" | head -1)
      INGRESS="$cfg -> $SVC"
      PORT=$(echo "$SVC" | grep -oE ':(180[0-9]{2}|8788|5176|5177|8090|3020|18411|18413|1908[0-9])' | tr -d ':' | head -1 || true)
      say "  Ingress: $INGRESS"
      break
    fi
  done

  LISTENER="false"
  if [ -n "$PORT" ]; then
    if ss -tlnp 2>/dev/null | grep -qE "[:.]${PORT}[[:space:]]"; then
      LISTENER="true"
      say "  ✓ Local listener on port $PORT"
    else
      say "  ✗ No listener on port $PORT"
      [ "$STATUS" = "OK" ] && STATUS="NO_LISTENER"
    fi
  else
    say "  (no local ingress port resolved for this hostname)"
  fi

  JSON_ENTRIES+=("{\"host\":\"$h\",\"cname\":\"${CNAME:-}\",\"a\":\"${A:-}\",\"proxied\":$PROXIED,\"http\":\"$CODE\",\"status\":\"$STATUS\",\"port\":\"${PORT:-}\",\"listener\":$LISTENER}")

  [ "$STATUS" = "MISSING_DNS" ] && say "  → Action: add DNS record (see DNS_REQUIRED_RECORDS.md)" || true
done

# ── 5. Summary and required records ───────────────────────────
say ""
hr
say "SUMMARY"
hr
say "Missing DNS hostnames: ${MISSING_DNS[*]:-none}"

if [ "${#MISSING_DNS[@]}" -gt 0 ]; then
  say ""
  say "Required records:"
  for h in "${MISSING_DNS[@]}"; do
    case "$h" in
      ais-dev.mcoreacademy.com)
        say "  CNAME ais-dev.mcoreacademy.com -> a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com (Proxied)"
        ;;
      mcoresec.com)
        say "  CNAME @ (mcoresec.com) -> 1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com (Proxied)"
        ;;
      *)
        say "  MISSING: $h — determine target tunnel/hostname and add CNAME/A record"
        ;;
    esac
  done
fi

# ── 6. Optional API DNS fix ───────────────────────────────────
if [ "$FIX_DNS" -eq 1 ]; then
  say ""
  say "[6] Attempting DNS fix via Cloudflare API"
  if [ ! -f "$SECRET_FILE" ]; then
    say "  ✗ $SECRET_FILE missing"
  else
    set -a; source "$SECRET_FILE"; set +a
    python3 - <<'PY_FIX_DNS'
import os, json, urllib.request, urllib.error
token = os.environ.get("CLOUDFLARE_API_TOKEN","")
headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
def api(method, path, body=None):
    data = json.dumps(body).encode() if body else None
    req = urllib.request.Request("https://api.cloudflare.com/client/v4"+path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as r: return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read().decode())
        except: return e.code, {"raw":"non-json"}

targets = [
    ("mcoreacademy.com", "ais-dev.mcoreacademy.com", "a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com"),
    ("mcoresec.com", "mcoresec.com", "1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com"),
]
for zone, name, target in targets:
    c, d = api("GET", f"/zones?name={zone}")
    if c != 200 or not d.get("result"):
        print(f"  ✗ zone {zone} fetch failed ({c})"); continue
    zid = d["result"][0]["id"]
    c, d = api("GET", f"/zones/{zid}/dns_records?type=CNAME&name={name}")
    recs = d.get("result", []) if c == 200 else []
    body = {"type":"CNAME","name":name,"content":target,"proxied":True,"ttl":1}
    if recs:
        if recs[0].get("content") == target and recs[0].get("proxied") is True:
            print(f"  ✓ {name} already correct"); continue
        c, d = api("PUT", f"/zones/{zid}/dns_records/{recs[0]['id']}", body)
        print(f"  {'✓ updated' if c==200 and d.get('success') else '✗ update failed'} {name} ({c})")
    else:
        c, d = api("POST", f"/zones/{zid}/dns_records", body)
        print(f"  {'✓ created' if c==200 and d.get('success') else '✗ create failed'} {name} ({c}) {json.dumps(d)[:200]}")
PY_FIX_DNS
    unset CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID 2>/dev/null || true
  fi
fi

# ── 7. Write JSON + Markdown report ───────────────────────────
{
  printf '{\n'
  printf '  "timestamp": "%s",\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf '  "zones": [\n'
  printf '%s,\n' "${ZONE_LINES[@]}" | sed '$ s/,$//'
  printf '  ],\n'
  printf '  "hosts": [\n'
  printf '%s,\n' "${JSON_ENTRIES[@]}" | sed '$ s/,$//'
  printf '  ]\n'
  printf '}\n'
} > "$REPORT_JSON"

{
  echo "# MCore Full Domain Audit — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo ""
  echo "## Zones (${#ZONES[@]})"
  for z in "${ZONES[@]}"; do
    ns=$(dig +short NS "$z" | paste -sd, -)
    echo "- **$z** — NS: ${ns:-MISSING}"
  done
  echo ""
  echo "## Hosts (${#HOSTS[@]})"
  for h in "${HOSTS[@]}"; do
    a=$(dig +short A "$h" | head -1)
    c=$(dig +short CNAME "$h" | head -1)
    code=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 6 "https://${h}/" 2>/dev/null || echo "000")
    echo "- **$h** — CNAME: ${c:-none}, A: ${a:-none}, HTTPS: $code"
  done
  echo ""
  echo "## Missing DNS"
  for h in "${MISSING_DNS[@]:-none}"; do echo "- $h"; done
} > "$REPORT_MD"

say ""
say "Reports written:"
say "  $REPORT_MD"
say "  $REPORT_JSON"
say "  $OUT_DIR/DNS_REQUIRED_RECORDS.md"
say ""
say "=============================================================="
say " DONE"
say "=============================================================="
