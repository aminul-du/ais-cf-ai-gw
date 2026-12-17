# MCore Cloudflare Workers AI & Local Environment Readiness Lock

- **Authority / Host:** `MCORE-FDR-AIS-001` (Debian 13 / WSL2)
- **Worker Service:** `ais-cf-ai-gw` (Version `3ca7acdd-35e1-4881-bf45-5371d376952c`)
- **Public Endpoints:** `https://ais-cf-ai-gw.me-419.workers.dev` and `https://console.shorbornoai.com`
- **Primary Model:** `@cf/qwen/qwen2.5-coder-32b-instruct` (Fallback: `@cf/meta/llama-3.3-70b-instruct-fp8-fast`)
- **OpenCode Sanitized Edge Route:** `/api/openai/v1/chat/completions`
- **Standardized `package.json` Entrypoints:** `preview`, `deploy`, `upload`, `cf-typegen`, `ci:verify`
- **Locked Loopback Services:** `127.0.0.1:5176`, `127.0.0.1:5177`, `127.0.0.1:8000`, `127.0.0.1:8100`, `:18089`, `:18090`
- **Tunnel Daemon:** `cloudflared.service` (active, untouched)
- **Rollback Snapshots:** `/opt/mcore/AIS-ENG/engine/.backups/`
- **npm Peer Resolution:** `.npmrc` (`legacy-peer-deps=true`) with `@xterm/xterm` and `@xterm/addon-fit`
