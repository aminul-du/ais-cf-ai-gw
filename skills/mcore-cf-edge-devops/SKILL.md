---
name: mcore-cf-edge-devops
description: Sovereign 2026 Q4 Cloudflare Workers + OpenNext + Durable Objects + AI Gateway + Vectorize deployment & self-healing Wh-Q&A audit skill.
---
# MCore Cloudflare Edge DevOps Skill

1. **Always check `docs/DEVOPS-BRAIN-WH-QA.md` first** before modifying `wrangler.jsonc`, `open-next.config.ts`, or worker entrypoints.
2. **Never use `opennextjs-cloudflare deploy` directly** when custom Durable Objects are appended to `.open-next/worker.js`; build with `npx opennextjs-cloudflare build --buildCommand "npx next build"`, append `SessionCoordinator`, and deploy with `npx wrangler deploy .open-next/worker.js --assets .open-next/assets --name ais-cf-ai-gw --no-autoconfig`.
3. **Every completed task MUST append a new `Wh-Q&A` entry and live `curl` proof-of-evidence block to `docs/DEVOPS-BRAIN-WH-QA.md`** and commit it to Git so the agent brain continuously upgrades itself.
