# Infra - Containerization Readiness (Deferred Phase)

No containers are created in this phase. This directory is reserved for future containerized AIS-ENG engine.

Future container copies:
- package.json, package-lock.json
- wrangler.jsonc
- worker/, src/, public/, mcp/, mcp_servers/, knowledge/, prompts/, skills/
- scripts/ops/

Runtime secrets must be mounted from /opt/mcore/secrets/ or injected via environment. Port 8788 remains local AIS-ENG port.
