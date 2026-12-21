#!/usr/bin/env bash
set -uo pipefail
cd /opt/mcore/AIS-ENG/engine

echo "=== State before finish ==="
ls -la docs/ 2>/dev/null | head -10 || true
ls -la docs/audits/ 2>/dev/null | head -10 || true
ls -la infra/ 2>/dev/null | head -5 || true

mkdir -p docs infra

echo ""
echo "[1/5] docs/ENGINEERING_DIRECTIVE.md"
cat > docs/ENGINEERING_DIRECTIVE.md <<'END_DIRECTIVE_MCORE_9182'
# MCore Engineering Operating Directive

Entity: Meticulous Core Ltd. (MCore)
Workspace: /opt/mcore/AIS-ENG/engine
Scope: Engineering continuity, infrastructure integrity, DevOps readiness, strategic objectives.

## Operating Principles

1. Do not rebuild or start a new project. Maintain continuity of the existing AIS-ENG engine.
2. Single source of truth: wrangler.jsonc, worker/index.ts, worker/session-do.ts, package-lock.json.
3. Isolation: local AIS-ENG engine binds to port 8788. Port 8787 belongs to a separate project.
4. Secrets: /opt/mcore/secrets/cf-api.env (chmod 700/600), never committed.
5. Production route: console.shorbornoai.com via wrangler.jsonc. Local dev remains http://localhost:8788.
6. AI Gateway: ais-mcore-gw is the control plane. /api/chat attempts gateway first, falls back on error 2001.
7. MCP: https://mcp.mcoreai.com/mcp is external streamable-HTTP MCP server (mcore-gemini-router). Not in this repo.
8. Vectorize: index ais-mcore-vec, 768 dims. Use @cf/baai/bge-base-en-v1.5 or @cf/google/embeddinggemma-300m.
9. Repository is organized for future containerization. No container introduced in this phase.
10. Every change must preserve Git traceability: commit, tag, audit report under docs/audits/.
END_DIRECTIVE_MCORE_9182
[ -s docs/ENGINEERING_DIRECTIVE.md ] && echo "  OK ($(wc -l < docs/ENGINEERING_DIRECTIVE.md) lines)" || echo "  FAILED"

echo ""
echo "[2/5] docs/OPERATIONS.md"
cat > docs/OPERATIONS.md <<'END_OPS_MCORE_9182'
# MCore AIS-ENG Engine - Operations Runbook

## Local Development

    cd /opt/mcore/AIS-ENG/engine
    set -a; source /opt/mcore/secrets/cf-api.env; set +a
    npx wrangler dev
    # binds to http://localhost:8788 (pinned in wrangler.jsonc)

## Verification

    cd /opt/mcore/AIS-ENG/engine
    bash verify.sh http://localhost:8788
    bash probe-mcp.sh

## AI Gateway

Gateway ID: ais-mcore-gw
Dashboard: AI -> AI Gateway -> ais-mcore-gw -> Logs
Local token verification: GET https://api.cloudflare.com/client/v4/accounts/{account_id}/tokens/verify

## Repository Structure

- worker/ - custom Worker entrypoint and SessionCoordinator Durable Object
- public/, src/, .next/, .open-next/ - Next.js + OpenNext application
- scripts/ops/ - active operational scripts (verify.sh, probe-mcp.sh)
- scripts/legacy/ - historical one-time scripts
- infra/ - reserved for future container/infrastructure definitions
- docs/ - audits, directive, operations
- mcp/, mcp_servers/ - local MCP data files (knowledge_hub.json, empty array)
- .backups/ - ignored local backups

## Port Map

8787 - Separate project (workerd pid 352700) - Do not touch
8788 - AIS-ENG engine (wrangler dev) - Pinned via dev.port
END_OPS_MCORE_9182
[ -s docs/OPERATIONS.md ] && echo "  OK ($(wc -l < docs/OPERATIONS.md) lines)" || echo "  FAILED"

echo ""
echo "[3/5] infra/README.md"
cat > infra/README.md <<'END_INFRA_MCORE_9182'
# Infra - Containerization Readiness (Deferred Phase)

No containers are created in this phase. This directory is reserved for future containerized AIS-ENG engine.

Future container copies:
- package.json, package-lock.json
- wrangler.jsonc
- worker/, src/, public/, mcp/, mcp_servers/, knowledge/, prompts/, skills/
- scripts/ops/

Runtime secrets must be mounted from /opt/mcore/secrets/ or injected via environment. Port 8788 remains local AIS-ENG port.
END_INFRA_MCORE_9182
[ -s infra/README.md ] && echo "  OK ($(wc -l < infra/README.md) lines)" || echo "  FAILED"

echo ""
echo "[4/5] .gitignore"
cat > .gitignore <<'END_IGNORE_MCORE_9182'
node_modules/
.next/
.open-next/
.wrangler/
.dev.vars
.backups/
tsconfig.tsbuildinfo
*.log
.DS_Store
END_IGNORE_MCORE_9182
[ -s .gitignore ] && echo "  OK ($(wc -l < .gitignore) lines)" || echo "  FAILED"

echo ""
echo "[5/5] Git baseline"
TS=$(date +%Y%m%d-%H%M%S)
git add -A
echo "  Staged:"
git status --short | head -30 | sed 's/^/    /'
git commit -m "chore(infra): MCore baseline after recovery and repo organization" || echo "  (no changes or commit failed)"
TAG="mcore-baseline-${TS}"
git tag -a "$TAG" -m "MCore baseline ${TS} - post-recovery, pre-containerization" || echo "  (tag exists or failed)"

echo ""
echo "=== Final state ==="
git log -1 --oneline | sed 's/^/  /'
git tag --sort=-creatordate | head -5 | sed 's/^/  /'
echo ""
echo "=== DONE ==="
