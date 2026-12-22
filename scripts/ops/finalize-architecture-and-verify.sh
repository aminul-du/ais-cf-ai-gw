#!/usr/bin/env bash
# finalize-architecture-and-verify.sh
set -uo pipefail

BASE="/opt/mcore/AIS-ENG"
ME="$(id -un)"
say() { printf '%s\n' "$*"; }

say "=============================================================="
say " MCore AIS-ENG — architecture scaffold + chain verification"
say "=============================================================="

# 1. Create requested directory skeleton
say ""
say "[1] Ensuring directory skeleton under $BASE"
for d in governance engine nodes/aiseye domains; do
  mkdir -p "$BASE/$d"
  say "  ✓ $BASE/$d"
done

cat > "$BASE/governance/README.md" <<'EOF'
# MCore Governance
- Engineering Operating Directive
- Security posture records
- Policy and audit trail references
EOF

cat > "$BASE/nodes/aiseye/README.md" <<'EOF'
# AISEYE Node
Target home for:
- Native Rust MCP server (rmcp) exposing chain audit + security tools
- Quantum-safe crypto layer (ML-KEM / ML-DSA via pqcrypto / rustls aws-lc-rs)
- Tamper-evident audit log signing
Status: Phase 2 (post-DNS stabilization)
EOF

cat > "$BASE/domains/README.md" <<'EOF'
# MCore Domains Registry
- mcoreai.com / pulse / arena / mcp -> mcore-ai-plane tunnel (ports 18091, 18088, 18089)
- mcoreacademy.com / ais-dev -> ais-eng-dev tunnel (port 8788)
- shorbornoai.com -> root tunnel (port 3020)
- safely.shorbornoai.com -> ais-console tunnel (port 5176)
- mcoresec.com -> ais-console tunnel (port 5177)
- console.shorbornoai.com -> Worker custom domain (edge direct, no tunnel)
EOF
say "  ✓ Wrote domain and node READMEs"

# 2. Verify both target DNS records
say ""
say "[2] DNS verification"
for h in ais-dev.mcoreacademy.com mcoresec.com; do
  A=$(dig +short A "$h" | head -1)
  CNAME=$(dig +short CNAME "$h" | head -1)
  say "  $h -> A: ${A:-none} | CNAME: ${CNAME:-none}"
done

# 3. Public verification
say ""
say "[3] Public HTTP verification"
for url in \
  "https://ais-dev.mcoreacademy.com/api/health" \
  "https://ais-dev.mcoreacademy.com/api/chat" \
  "https://mcoresec.com/" \
  "https://console.shorbornoai.com/api/health"; do
  code=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 8 "$url" || echo 000)
  say "  GET $url -> HTTP $code"
done

printf '  POST https://ais-dev.mcoreacademy.com/api/chat -> '
curl -sS --max-time 8 -X POST "https://ais-dev.mcoreacademy.com/api/chat" \
  -H "content-type: application/json" -d '{"prompt":"ping"}' || true
printf '\n'

# 4. Local engine sanity
say ""
say "[4] Local engine"
printf '  http://localhost:8788/api/health -> '
curl -sS --max-time 4 "http://localhost:8788/api/health" || true
printf '\n'
printf '  http://localhost:8788/api/chat -> '
curl -sS --max-time 5 -X POST "http://localhost:8788/api/chat" \
  -H "content-type: application/json" -d '{"prompt":"ping"}' || true
printf '\n'

say ""
say "=============================================================="
say " DONE"
say "=============================================================="
