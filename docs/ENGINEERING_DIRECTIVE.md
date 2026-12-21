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
