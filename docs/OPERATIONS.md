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

## Port Inspection Without lsof (Debian 13)

This host does not have lsof installed. Use:

    ss -tlnp | grep ':8788'

Safe status helper:

    bash scripts/ops/port-status-8788.sh

Safe cleanup helper (only kills AIS-ENG wrangler/workerd PIDs; never 8787):

    bash scripts/ops/safe-free-8788.sh

If port 8788 is already served by /opt/mcore/AIS-ENG/engine/.../workerd, the dev server is active. Do not start a second wrangler dev.
