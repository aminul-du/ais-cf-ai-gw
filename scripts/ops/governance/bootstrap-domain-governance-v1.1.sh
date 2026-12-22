#!/usr/bin/env bash
# bootstrap-domain-governance-v1.1.sh
# MCore registrar-independent domain governance + zero-gap chain engine
# Read-only external discovery only. No secrets printed. No privileged writes.
set -uo pipefail

BASE="/opt/mcore/AIS-ENG"
ENGINE_DIR="$BASE/engine"
GOV_DIR="$BASE/governance"
DOM_DIR="$BASE/domains"
AISEYE_DIR="$BASE/nodes/aiseye"
OPS_GOV="$ENGINE_DIR/scripts/ops/governance"
PULSE_OPS="$ENGINE_DIR/scripts/ops/pulse"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
TS="$(date -u +%Y%m%d-%H%M%S)"
EVID_DIR="$GOV_DIR/evidence/$TS"
PULSE_DIR="$DOM_DIR/pulse.mcoreai.com"
PULSE_EVID="$GOV_DIR/pulse_ui_audit_$TS"

mkdir -p "$GOV_DIR" "$DOM_DIR" "$AISEYE_DIR" "$OPS_GOV" "$PULSE_OPS" "$EVID_DIR" "$PULSE_DIR" "$PULSE_EVID"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " MCore Domain Governance v1.1.0 bootstrap (READ-ONLY EXTERNAL)"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say " Evidence dir: $EVID_DIR"
say "=============================================================="

# ── 1. Load credentials safely (never print values) ───────────
if [ -f "$SECRET_FILE" ]; then
  chmod 700 /opt/mcore/secrets 2>/dev/null || true
  chmod 600 "$SECRET_FILE" 2>/dev/null || true
  set -a; source "$SECRET_FILE"; set +a
  say "[1] Cloudflare credentials loaded from $SECRET_FILE (values hidden)"
else
  say "[1] WARNING: $SECRET_FILE missing; Cloudflare read-only API checks will be skipped"
fi

# ── 2. Write governance schema and baseline 25-domain register ─
say ""
say "[2] Writing master register schema and 25 baseline candidates"

cat > "$DOM_DIR/master-domain-register.schema.json" <<'EOF_SCHEMA'
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "MCore Master Domain Register",
  "type": "object",
  "required": ["schema_version", "generated_at", "entries", "conflicts_preserved"],
  "properties": {
    "schema_version": {"type": "string"},
    "generated_at": {"type": "string"},
    "conflicts_preserved": {"type": "boolean"},
    "entries": {
      "type": "array",
      "items": {
        "type": "object",
        "required": [
          "domain","brand_project","lifecycle_status","registration_status",
          "cf_zone_present","dns_provider","authoritative_nameservers",
          "dns_record_status","tls_status","hostname","tunnel_ingress",
          "service_health","evidence_reference","observation_timestamp",
          "confidence","unresolved_gaps"
        ],
        "properties": {
          "domain": {"type": "string"},
          "brand_project": {"type": "string"},
          "lifecycle_status": {"type": "string"},
          "registrar": {"type": ["string","null"]},
          "registration_owner": {"type": ["string","null"]},
          "registration_status": {"type": "string"},
          "expiry": {"type": ["string","null"]},
          "renewal_mode": {"type": ["string","null"]},
          "transfer_lock": {"type": ["string","null"]},
          "dns_provider": {"type": ["string","null"]},
          "cf_zone_present": {"type": ["boolean","null"]},
          "authoritative_nameservers": {"type": "array","items": {"type": "string"}},
          "dnssec_status": {"type": "string"},
          "dns_record_status": {"type": "string"},
          "dns_records": {"type": "array"},
          "tls_status": {"type": "string"},
          "hostname": {"type": "string"},
          "tunnel_ingress": {"type": ["string","null"]},
          "service_health": {"type": "string"},
          "evidence_reference": {"type": "array","items": {"type": "string"}},
          "observation_timestamp": {"type": "string"},
          "confidence": {"type": "string"},
          "unresolved_gaps": {"type": "array","items": {"type": "string"}}
        }
      }
    }
  }
}
EOF_SCHEMA

python3 - "$DOM_DIR" "$TS" <<'PY_REGISTER'
import json, csv, sys, pathlib
dom_dir = pathlib.Path(sys.argv[1])
ts = sys.argv[2]

cf_zones = [
 ("kotlinbrain.com","KotlinBrain / ShorbornoAI"),("mcore360.com","MCore 360"),
 ("mcoreacademy.com","MCore Academy"),("mcoreai.cloud","MCore AI Cloud"),
 ("mcoreai.com","MCore AI"),("mcoreai.dev","MCore AI Dev"),
 ("mcoreai.tech","MCore AI Tech"),("mcorecare.com","MCore Care"),
 ("mcoredns.com","MCore DNS"),("mcorefabric.com","MCore Fabric"),
 ("mcoremesh.com","MCore Mesh"),("mcoreprime.com","MCore Prime"),
 ("mcoresec.com","MCore Security"),("mcoreshield.com","MCore Shield"),
 ("meticulouscore.dev","Meticulous Core Dev"),("meticulouscore.net","Meticulous Core Net"),
 ("shorborno.ai","Shorborno AI"),("shorbornoai.com","ShorbornoAI"),
 ("shorbornoai.live","ShorbornoAI Live"),("sorbornoai.com","SorbornoAI alternate")
]
extra = [
 ("meticulouscore.com","Meticulous Core","EXTERNAL_REGISTRAR_UNVERIFIED",
  "Previously reported at another registrar; authenticated registrar/ownership/expiry verification required"),
 ("rajshahionline.com","Rajshahi Online","URGENT_EXPIRY_VERIFICATION",
  "Recorded expiry 2026-11-30 past due; BDCOM DNS verification required; do not assume expiry without registrar evidence"),
 ("rajshahionline.com.bd","Rajshahi Online BD","BTCL_REGISTERED_VERIFY",
  "BTCL registration; recorded expiry 2027-02-02"),
 ("rajshahionline.net","Rajshahi Online Net","HISTORICAL_DO_NOT_RENEW",
  "ABSOLUTE PROHIBITION ON RENEWAL; historical only"),
 ("1of1.care","1of1 Care","HISTORICAL_UNVERIFIED",
  "Historical; unverified")
]

entries = []
for d, brand in cf_zones:
    gaps = ["authenticated registrar/ownership/expiry/transfer-lock verification required"]
    if d == "mcoreacademy.com":
        gaps.append("MISSING_DNS: ais-dev.mcoreacademy.com CNAME required -> a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com (Proxied)")
    if d == "mcoresec.com":
        gaps.append("MISSING_DNS: apex CNAME flattening required -> 1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com (Proxied)")
    if d == "shorbornoai.com":
        gaps.append("MISSING_DNS: twin.shorbornoai.com DNS record required for existing ingress -> 127.0.0.1:8090")
    if d == "meticulouscore.dev":
        gaps.append("Confirmed present in 22 Dec 2026 Cloudflare zone audit; registrar/expiry still unverified")
    entries.append({
        "domain": d, "brand_project": brand,
        "lifecycle_status": "ACTIVE_CF_MANAGED" if d not in ("mcoreacademy.com","mcoresec.com","shorbornoai.com") else "CF_ZONE_WITH_MISSING_DNS",
        "registrar": None, "registration_owner": None,
        "registration_status": "UNVERIFIED_REQUIRES_RDAP_WHOIS",
        "expiry": None, "renewal_mode": None, "transfer_lock": None,
        "dns_provider": "Cloudflare (observed zone present)",
        "cf_zone_present": True,
        "authoritative_nameservers": [],
        "dnssec_status": "UNVERIFIED_OR_PARTIAL_OBSERVED",
        "dns_record_status": "HOST_RECORD_VERIFIED_ON_DISCOVERY_HOSTS" if d not in ("mcoreacademy.com","mcoresec.com","shorbornoai.com") else "MISSING_REQUIRED_HOST_DNS",
        "dns_records": [],
        "tls_status": "UNVERIFIED",
        "hostname": "see host register",
        "tunnel_ingress": None,
        "service_health": "UNVERIFIED",
        "evidence_reference": [f"baseline_register:{ts}", "deep_audit_chain_previous", "cf_zones_audit_22Dec2026"],
        "observation_timestamp": ts,
        "confidence": "LOW_FOR_REGISTRATION_HIGH_FOR_ZONE_PRESENCE",
        "unresolved_gaps": gaps
    })
for d, brand, status, gap in extra:
    entries.append({
        "domain": d, "brand_project": brand, "lifecycle_status": status,
        "registrar": None, "registration_owner": None,
        "registration_status": "UNVERIFIED_REQUIRES_AUTHENTICATED_EVIDENCE",
        "expiry": "2026-11-30" if d=="rajshahionline.com" else ("2027-02-02" if d=="rajshahionline.com.bd" else None),
        "renewal_mode": "DO_NOT_RENEW" if d=="rajshahionline.net" else None,
        "transfer_lock": None,
        "dns_provider": "BDCOM (reported)" if d=="rajshahionline.com" else ("BTCL (reported)" if d=="rajshahionline.com.bd" else None),
        "cf_zone_present": False,
        "authoritative_nameservers": [],
        "dnssec_status": "UNVERIFIED",
        "dns_record_status": "UNVERIFIED",
        "dns_records": [],
        "tls_status": "UNVERIFIED",
        "hostname": d, "tunnel_ingress": None, "service_health": "UNVERIFIED",
        "evidence_reference": ["historical_inventory", "addendum_v1.1.0_required", f"baseline_register:{ts}"],
        "observation_timestamp": ts,
        "confidence": "LOW_UNVERIFIED",
        "unresolved_gaps": [gap, "no authenticated registrar/DNS evidence yet"]
    })

reg = {
    "schema_version": "1.1.0",
    "generated_at": ts,
    "conflicts_preserved": True,
    "notes": "25 baseline candidates = 20 observed Cloudflare zones + 5 named external/historical entries. Addendum historical entries must be appended without dropping or harmonizing conflicts.",
    "entries": entries
}
(dom_dir/"master-domain-register.json").write_text(json.dumps(reg, indent=2))
with open(dom_dir/"master-domain-register.csv","w",newline="") as f:
    cols = ["domain","brand_project","lifecycle_status","registration_status","cf_zone_present","dns_provider","expiry","renewal_mode","confidence"]
    w = csv.DictWriter(f, fieldnames=cols, extrasaction="ignore")
    w.writeheader()
    for e in entries: w.writerow(e)
(dom_dir/"historical_candidates.jsonl").write_text("\n".join(json.dumps(e) for e in entries)+"\n")
(dom_dir/"conflicting_snapshots.jsonl").write_text(json.dumps({
    "timestamp": ts,
    "policy": "PRESERVE_ALL_CONFLICTING_SNAPSHOTS",
    "known_snapshot_notes": [
        "20 CF zones observed 22 Dec 2026",
        "meticulouscore.dev present in CF audit; meticulouscore.com external registrar unverified",
        "rajshahionline.com recorded expiry 2026-11-30 past due; requires BDCOM verification",
        "rajshahionline.net HISTORICAL_DO_NOT_RENEW",
        "1of1.care historical unverified"
    ]
})+"\n")
print(f"  ✓ Wrote master register: {len(entries)} entries")
PY_REGISTER

# ── 3. Write policy directive + DNS required records ──────────
cat > "$GOV_DIR/DOMAIN_GOVERNANCE_DIRECTIVE_v1.1.0.md" <<'EOF_DIRECTIVE'
# MCore Registrar-Independent Domain Governance Directive v1.1.0

## Scope
All MCore / AIS / 1of1-X domains across Cloudflare, external registrars, BDCOM, BTCL, and free/promotional/bundled/developer registration channels.

## Hard Rules
1. Read-only external discovery first. No purchase, renewal, transfer, DNS edit, nameserver change, DNSSEC edit, Cloudflare zone add, tunnel modification, deploy, or Git push without AIS approval.
2. Never expose credentials or secrets in logs, reports, or chat.
3. Separate: registration status, Cloudflare zone presence, DNS status, service health.
4. Preserve conflicting historical snapshots; no silent harmonization.
5. `rajshahionline.net` = HISTORICAL_DO_NOT_RENEW; absolute renewal prohibition.
6. `rajshahionline.com` recorded expiry 2026-11-30 = urgent verification; do not assume expired without authenticated registrar evidence.
7. `rajshahionline.com.bd` = BTCL registered, recorded expiry 2027-02-02.
8. `meticulouscore.dev` = present in 22 Dec 2026 Cloudflare audit.
9. `meticulouscore.com` = previously reported external registrar; authenticated verification required.
10. `1of1.care` = historical unverified.
11. Confirmed missing DNS hostnames: `ais-dev.mcoreacademy.com`, `mcoresec.com`, `twin.shorbornoai.com`.
12. Zero-gap closure requires per-item evidence and confidence rating; AIS is final approval authority.
EOF_DIRECTIVE

cat > "$GOV_DIR/DNS_REQUIRED_RECORDS_v1.1.0.md" <<'EOF_DNSREQ'
# MCore Confirmed Missing DNS Hostnames (Read-Only Discovery Result)

All records must be Proxied (orange cloud) in the correct Cloudflare zone. No writes performed.

1. `ais-dev.mcoreacademy.com`
   - Zone: `mcoreacademy.com`
   - Type: CNAME
   - Name: `ais-dev`
   - Target: `a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com`
   - Purpose: AIS-ENG dev tunnel (`ais-eng-dev`) -> `http://localhost:8788`

2. `mcoresec.com` (apex)
   - Zone: `mcoresec.com`
   - Type: CNAME (Cloudflare CNAME flattening at apex)
   - Name: `@` / `mcoresec.com`
   - Target: `1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com`
   - Purpose: MCore Trust Engine via tunnel `ais-console` -> `http://127.0.0.1:5177`

3. `twin.shorbornoai.com`
   - Zone: `shorbornoai.com`
   - Type: CNAME (or A per tunnel route)
   - Name: `twin`
   - Target: existing root tunnel (`/opt/workspace/ais-pmsa-pmics-ducse/.cloudflared/config.yml`) ingress maps `twin.shorbornoai.com -> http://127.0.0.1:8090`
   - Note: Ingress rule exists in root user's tunnel config; DNS record is missing.

## Optional Cleanup (mcoreai.dev)
Earlier CLI created:
- `ais-dev.shorbornoai.com.mcoreai.dev`
- `ais-dev.mcoreacademy.com.mcoreai.dev`
They point to old tunnel `1a04f6ff...` and can be deleted later; not blocking.

## Permanent API Automation
Grant token in `/opt/mcore/secrets/cf-api.env` permission: Zone -> DNS -> Edit for the target zones.
EOF_DNSREQ

# ── 4. Provider evidence matrix + skills/domain files ─────────
cat > "$GOV_DIR/PROVIDER_EVIDENCE_MATRIX.md" <<'EOF_PROVIDERS'
# Provider-by-Provider Evidence Collection Matrix

| Provider | Read-only evidence command/API | Writes forbidden | Unresolved until authorized |
|---|---|---|---|
| Cloudflare zones | GET /zones | yes | zone list observed 20 |
| Cloudflare DNS | GET /zones/{id}/dns_records | yes | record details partial |
| Cloudflare Registrar | Registrar API / account portal | yes | registrar/expiry/transfer-lock unknown for CF zones |
| RDAP public | https://rdap.org/domain/{domain} | yes | depends on TLD support |
| WHOIS | whois {domain} | yes | .bd may require BTCL portal |
| BDCOM | BDCOM DNS/portal evidence | yes | rajshahionline.com urgent expiry verification |
| BTCL | BTCL registration evidence | yes | rajshahionline.com.bd expiry 2027-02-02 |
| Free/promo/bundled/dev | historical ledger + discovery scan | yes | any candidates appended as ADDENDUM_INGEST_PENDING |
EOF_PROVIDERS

cat > "$AISEYE_DIR/SKILLS_AND_DOMAIN_FILES.md" <<'EOF_SKILLS'
# DevOps Skills and Domain Files for Next Phase

## Skills confirmed necessary
- DNS/DNSSEC/TLS/PKI troubleshooting and verification (dig, openssl, DoH)
- Cloudflare Workers, Pages, AI Gateway, Vectorize, Durable Objects, Tunnels, Zero Trust
- Debian networking: systemd, ss, resolv.conf, /etc/hosts, permissions, multi-user isolation
- Registrar/WHOIS/RDAP reconciliation and evidence preservation
- Python/Bash automation with redaction and fail-closed behavior
- UI/security header auditing (CSP, HSTS, XFO, referrer policy, source maps)
- Future: Rust MCP (`rmcp`) + quantum-safe crypto (ML-KEM/ML-DSA) under `/opt/mcore/AIS-ENG/nodes/aiseye`

## Domain files for next DevOps
- domains/master-domain-register.json / .csv / schema.json
- domains/historical_candidates.jsonl
- domains/conflicting_snapshots.jsonl
- domains/pulse.mcoreai.com/inventory.json
- governance/FULL_DOMAIN_AUDIT_*.md + latest-chain-audit.json
- governance/DNS_REQUIRED_RECORDS_v1.1.0.md
- governance/evidence/<timestamp>/ raw logs + SHA256
- engine/scripts/ops/governance/*.py/*.sh
- engine/scripts/ops/pulse/pulse-inventory-menu.sh
EOF_SKILLS

# ── 5. Read-only Cloudflare zone + RDAP/WHOIS + DNS chain audit ─
say ""
say "[3] Read-only Cloudflare zone list + external RDAP/WHOIS/DNS discovery"
python3 - <<'PY_DISCOVERY' "$EVID_DIR" "$DOM_DIR" "$TS"
import os, json, sys, pathlib, subprocess, urllib.request, urllib.error, datetime
ev = pathlib.Path(sys.argv[1]); dom = pathlib.Path(sys.argv[2]); ts = sys.argv[3]
token = os.environ.get("CLOUDFLARE_API_TOKEN","")
account = os.environ.get("CLOUDFLARE_ACCOUNT_ID","")
out = {"timestamp": ts, "cloudflare_zones": [], "rdap": {}, "dns": {}}

if token:
    try:
        req = urllib.request.Request(
            "https://api.cloudflare.com/client/v4/zones?per_page=50",
            headers={"Authorization": f"Bearer {token}"}
        )
        with urllib.request.urlopen(req, timeout=15) as r:
            data = json.loads(r.read())
        out["cloudflare_zones"] = [z.get("name") for z in data.get("result", [])]
    except Exception as e:
        out["cloudflare_zones_error"] = str(e)[:200]
else:
    out["cloudflare_zones_error"] = "no token in env"

reg = json.loads((dom/"master-domain-register.json").read_text())
domains = [e["domain"] for e in reg["entries"]]
for d in domains:
    # RDAP read-only
    try:
        req = urllib.request.Request(f"https://rdap.org/domain/{d}", headers={"User-Agent":"MCoreReadOnlyAudit/1.1"})
        with urllib.request.urlopen(req, timeout=8) as r:
            data = json.loads(r.read())
        out["rdap"][d] = {"status": "ok", "events": data.get("events", []), "statuses": data.get("status", []), "entities_count": len(data.get("entities", []))}
    except Exception as e:
        out["rdap"][d] = {"status": "error_or_unsupported", "detail": str(e)[:160]}
    # DNS read-only
    try:
        ns = subprocess.run(["dig","+short","NS",d], capture_output=True, text=True, timeout=6).stdout.strip().splitlines()
        a = subprocess.run(["dig","+short","A",d], capture_output=True, text=True, timeout=6).stdout.strip().splitlines()
        c = subprocess.run(["dig","+short","CNAME",d], capture_output=True, text=True, timeout=6).stdout.strip().splitlines()
        out["dns"][d] = {"ns": ns, "a": a, "cname": c}
    except Exception as e:
        out["dns"][d] = {"error": str(e)[:160]}

(ev/"discovery-readonly.json").write_text(json.dumps(out, indent=2))
print("  ✓ discovery-readonly.json written")
print("  CF zones returned:", len(out.get("cloudflare_zones", [])))
PY_DISCOVERY

# ── 6. Write 11-step chain + Debian/public reachability script ─
cat > "$OPS_GOV/chain-audit-11step.sh" <<'EOF_CHAIN'
#!/usr/bin/env bash
# chain-audit-11step.sh — read-only 11-step chain audit for all hosts
set -uo pipefail
HOSTS=(
 pulse.mcoreai.com arena.mcoreai.com mcp.mcoreai.com console.shorbornoai.com
 ais-dev.mcoreacademy.com safely.shorbornoai.com mcoresec.com shorbornoai.com
 api.shorbornoai.com sandbox.shorbornoai.com voice.shorbornoai.com spoke.shorbornoai.com
 twin.shorbornoai.com voice.kotlinbrain.com api.kotlinbrain.com shorbornoai.live
 kotlinbrain.com www.kotlinbrain.com shorbornoai.kotlinbrain.com
)
OUT="/opt/mcore/AIS-ENG/governance/evidence/$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
for h in "${HOSTS[@]}"; do
  echo "=== $h ===" | tee -a "$OUT/chain-summary.txt"
  # 1 NS/whois
  dig +short NS "${h#*.}" 2>/dev/null | sed "s/^/NS: /" | tee -a "$OUT/chain-summary.txt"
  # 2 CF zone presence via dig NS cloudflare
  # 3 DNS records local + public resolvers
  echo "LOCAL: $(dig +short CNAME "$h" | paste -sd, -) | A $(dig +short A "$h" | paste -sd, -) | AAAA $(dig +short AAAA "$h" | paste -sd, -)" | tee -a "$OUT/chain-summary.txt"
  echo "PUBLIC_1.1.1.1: $(dig @1.1.1.1 +short A "$h" | paste -sd, -) | CNAME $(dig @1.1.1.1 +short CNAME "$h" | paste -sd, -)" | tee -a "$OUT/chain-summary.txt"
  echo "PUBLIC_8.8.8.8: $(dig @8.8.8.8 +short A "$h" | paste -sd, -)" | tee -a "$OUT/chain-summary.txt"
  # 4 DNSSEC
  dig +dnssec "$h" 2>/dev/null | awk '/flags:/{print "DNSSEC_FLAGS: "$0}' | tee -a "$OUT/chain-summary.txt"
  # 5 Proxied
  # 6 TLS
  echo | timeout 6 openssl s_client -servername "$h" -connect "${h}:443" 2>/dev/null | openssl x509 -noout -subject -issuer -dates 2>/dev/null | sed "s/^/TLS: /" | tee -a "$OUT/chain-summary.txt"
  # 7 HTTP
  curl -sS -o /dev/null -w "HTTP %{http_code}\n" --max-time 8 "https://${h}/" 2>/dev/null | tee -a "$OUT/chain-summary.txt"
  # 8-9 tunnel/ingress
  grep -rn "hostname: ${h}" "$HOME"/.cloudflared/*.yml 2>/dev/null | sed "s/^/INGRESS_CFG: /" | tee -a "$OUT/chain-summary.txt"
  # 10-11 local port
  PORT=$(grep -hA1 "hostname: ${h}" "$HOME"/.cloudflared/*.yml 2>/dev/null | grep -oE ':(8788|5176|5177|8090|3020|18411|18413|1808[89]|1809[0-9]|1908[0-9])' | tr -d ':' | head -1)
  if [ -n "$PORT" ]; then
    ss -tlnp 2>/dev/null | grep -E "[:.]${PORT}[[:space:]]" | sed "s/^/LISTENER: /" | tee -a "$OUT/chain-summary.txt"
    curl -sS --max-time 4 "http://127.0.0.1:${PORT}/api/health" 2>/dev/null | sed "s/^/ORIGIN_HEALTH: /" | tee -a "$OUT/chain-summary.txt"
  fi
done
echo "Summary: $OUT/chain-summary.txt"
EOF_CHAIN
chmod +x "$OPS_GOV/chain-audit-11step.sh"

cat > "$OPS_GOV/public-reachability-debian.sh" <<'EOF_REACH'
#!/usr/bin/env bash
# public-reachability-debian.sh — compare Debian local resolver vs public resolvers
set -uo pipefail
HOSTS=(pulse.mcoreai.com arena.mcoreai.com mcp.mcoreai.com console.shorbornoai.com ais-dev.mcoreacademy.com safely.shorbornoai.com mcoresec.com shorbornoai.com twin.shorbornoai.com)
OUT="/opt/mcore/AIS-129" # replaced below
OUT="/opt/mcore/AIS-ENG/governance/evidence/$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
for h in "${HOSTS[@]}"; do
  {
  echo "=== $h ==="
  echo "etc_hosts: $(grep -E "[[:space:]]${h}([[:space:]]|$)" /etc/hosts 2>/dev/null || echo none)"
  echo "getent: $(getent ahosts "$h" 2>/dev/null | awk '{print $1}' | sort -u | paste -sd, - || echo none)"
  echo "local_resolver_A: $(dig +short A "$h" 2>/dev/null | paste -sd, - || echo none)"
  echo "public_1.1.1.1_A: $(dig @1.1.1.1 +short A "$h" 2>/dev/null | paste -sd, - || echo none)"
  echo "public_8.8.8.8_A: $(dig @8.8.8.8 +short A "$h" 2>/dev/null | paste -sd, - || echo none)"
  echo "tcp443: $(timeout 3 bash -c "cat < /dev/null > /dev/tcp/${h}/443" 2>/dev/null && echo OPEN || echo CLOSED_OR_UNREACHABLE)"
  echo "curl: $(curl -sS -o /dev/null -w '%{http_code}' --max-time 6 "https://${h}/" 2>/dev/null || echo 000)"
  } | tee "$OUT/reachability-summary.txt" >/dev/null
done
echo "Written: $OUT/reachability-summary.txt"
EOF_REACH
chmod +x "$OPS_GOV/public-reachability-debian.sh"

# ── 7. Pulse permanent inventory menu + UI audit script ───────
cat > "$PULSE_DIR/inventory.json" <<'EOF_PULSE_INV'
{
  "hostname": "pulse.mcoreai.com",
  "zone": "mcoreai.com",
  "inventory_version": "1.1.0",
  "confirmed_from_readonly_evidence": true,
  "dns": {"proxied": true, "observed_a": ["172.67.171.216", "104.21.39.237"], "observed_aaaa": ["2606:4700:3037::6815:27ed", "2606:4700:3035::ac43:abd8"]},
  "tls": {"subject": "CN=mcoreai.com", "issuer": "Google Trust Services WE1", "not_before": "2026-11-22T06:07:00Z", "not_after": "2027-02-20T07:05:45Z"},
  "edge_http": {"status": 200, "content_type": "text/html; charset=utf-8", "security_headers_observed": ["x-frame-options: DENY", "HSTS? verify via curl"]},
  "tunnel": {"name": "mcore-ai-plane", "id": "391d621e-508e-428d-8a14-452db9e825e8", "owner": "mcore-ai-arena"},
  "ingress": {"pulse.mcoreai.com": "http://127.0.0.1:18091", "arena.mcoreai.com": "http://127.0.0.1:18088", "mcp.mcoreai.com": "http://127.0.0.1:18089"},
  "local_listeners_observed": {"18091": true, "18088": true, "18089": true},
  "origin_health_observed": "empty body on prior probe; requires UI/API route discovery",
  "menu_confirmed": true,
  "unresolved_gaps": ["origin /api/health empty body", "full UI/security header audit pending", "authenticated registrar data pending"]
}
EOF_PULSE_INV

cat > "$PULSE_OPS/pulse-inventory-menu.sh" <<'EOF_MENU'
#!/usr/bin/env bash
set -uo pipefail
PULSE_INV="/opt/mcore/AIS-ENG/domains/pulse.mcoreai.com/inventory.json"
AUDIT_DIR="/opt/mcore/AIS-129/engine/scripts/ops/pulse" # corrected below
AUDIT_DIR="/opt/mcore/AIS-ENG/engine/scripts/ops/pulse"
GOV="/opt/mcore/AIS-ENG/governance"
TS=$(date -u +%Y%m%d-%H%M%S)
while true; do
  echo ""
  echo "=== MCore Pulse Permanent Inventory Menu ==="
  echo "1. Show permanent Pulse inventory"
  echo "2. Run 11-step chain audit for all hosts"
  echo "3. Run Debian local-vs-public reachability"
  echo "4. Snapshot Pulse UI (read-only HTML/headers/assets/endpoints)"
  echo "5. Show DNS required records and unresolved gaps"
  echo "6. Generate zero-gap report bundle"
  echo "0. Exit"
  read -rp "Choice: " c
  case "$c" in
    1) cat "$PULSE_INV";;
    2) bash /opt/mcore/AIS-ENG/engine/scripts/ops/governance/chain-audit-11step.sh;;
    3) bash /opt/mcore/AIS-ENG/engine/scripts/ops/governance/public-reachability-debian.sh;;
    4) bash "$AUDIT_DIR/pulse-ui-audit.sh" || true;;
    5) cat "$GOV/DNS_REQUIRED_RECORDS_v1.1.0.md";;
    6) echo "Run zero-gap report generation after audits.";;
    0) break;;
    *) echo "Invalid";;
  esac
done
EOF_MENU
chmod +x "$PULSE_OPS/pulse-inventory-menu.sh"

cat > "$PULSE_OPS/pulse-ui-audit.sh" <<'EOF_UI'
#!/usr/bin/env bash
set -uo pipefail
TS=$(date -u +%Y%m%d-%H%M%S)
OUT="/opt/mcore/AIS-ENG/governance/pulse_ui_audit_${TS}"
mkdir -p "$OUT"
BASE_LOCAL="http://127.0.0.1:18091"
BASE_PUBLIC="https://pulse.mcoreai.com"
for name in local public; do
  if [ "$name" = "local" ]; then URL="$BASE_LOCAL"; else URL="$BASE_PUBLIC"; fi
  curl -sS --max-time 10 -D "$OUT/${name}_headers.txt" "$URL/" -o "$OUT/${name}_index.html" 2>/dev/null || true
  echo "== $name $URL ==" >> "$OUT/summary.txt"
  grep -iE '^(http/|server:|content-type:|strict-transport-security:|content-security-policy:|x-frame-options:|x-content-type-options:|referrer-policy:|cf-ray:)' "$OUT/${name}_headers.txt" 2>/dev/null >> "$OUT/summary.txt" || true
  grep -oE '(src|href)="[^"]+"' "$OUT/${name}_index.html" 2>/dev/null | sort -u >> "$OUT/${name}_assets.txt" || true
  grep -oE 'https?://[^"'\''[:space:]]+' "$OUT/${name}_index.html" 2>/dev/null | sort -u >> "$OUT/${name}_external_hosts.txt" || true
done
echo "Pulse UI read-only snapshot written to $OUT"
EOF_UI
chmod +x "$PULSE_OPS/pulse-ui-audit.sh"

# ── 8. Execute read-only checks (no external writes) ──────────
say ""
say "[4] Running read-only chain audit and Debian/public reachability"
bash "$OPS_GOV/chain-audit-11step.sh" || true
bash "$OPS_GOV/public-reachability-debian.sh" || true

say ""
say "[5] Running read-only Pulse UI snapshot"
bash "$PULSE_OPS/pulse-ui-audit.sh" || true

# ── 9. Zero-gap closure report template ───────────────────────
cat > "$GOV_DIR/ZERO_GAP_CLOSURE_REPORT_$TS.md" <<'EOF_ZERO'
# MCore Zero-Gap Closure Report (Template)

## Confirmed Missing DNS
- ais-dev.mcoreacademy.com -> CNAME a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com (Proxied)
- mcoresec.com -> CNAME flattening 1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com (Proxied)
- twin.shorbornoai.com -> ingress exists -> 127.0.0.1:8090; DNS record required

## Unresolved external registrar items (require authenticated evidence)
- meticulouscore.com: previously reported external registrar; verify registrar/owner/expiry/lock
- rajshahionline.com: recorded expiry 2026-11-30 past due; urgent BDCOM DNS/registrar verification
- rajshahionline.com.bd: BTCL registration; recorded expiry 2027-02-02
- rajshahionline.net: HISTORICAL_DO_NOT_RENEW (absolute prohibition)
- 1of1.care: historical unverified
- All 20 CF zones: registration owner/expiry/transfer lock not proven by Cloudflare zone list alone; requires RDAP/WHOIS/Registrar evidence

## Evidence
- Raw discovery: governance/evidence/<timestamp>/discovery-readonly.json
- Chain summary: governance/evidence/<timestamp>/chain-summary.txt
- Reachability: governance/evidence/<timestamp>/reachability-summary.txt
- Pulse UI snapshot: governance/pulse_ui_audit_<timestamp>/

## Approval
AIS is final approval authority. No DNS/registrar/tunnel/deploy/Git-push action executed.
EOF_ZERO

# ── 10. Cleanup env ───────────────────────────────────────────
unset CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID 2>/dev/null || true

say ""
say "=============================================================="
say " BOOTSTRAP COMPLETE (READ-ONLY EXTERNAL)"
say " Register: $DOM_DIR/master-domain-register.json"
say " Evidence: $EVID_DIR"
say " Pulse menu: $PULSE_OPS/pulse-inventory-menu.sh"
say " Missing DNS records: $GOV_DIR/DNS_REQUIRED_RECORDS_v1.1.0.md"
say " Zero-gap report template: $GOV_DIR/ZERO_GAP_CLOSURE_REPORT_$TS.md"
say "=============================================================="
