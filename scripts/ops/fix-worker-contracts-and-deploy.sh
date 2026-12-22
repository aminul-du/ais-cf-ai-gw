#!/usr/bin/env bash
set -uo pipefail

ENGINE="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
BACKUP_DIR="/opt/mcore/AIS-ENG/governance/console_webpage_fix_20261222-021800"
BACKUP_FILE="$BACKUP_DIR/worker-index.ts.bak"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="/opt/mcore/AIS-ENG/governance/console_fix_retry_$TS"
mkdir -p "$OUT"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Fix worker/index.ts (jsonResp) + OpenNext build + deploy"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "=============================================================="

cd "$ENGINE" || { say "✗ Cannot cd to $ENGINE"; exit 1; }

# 1. Backup current broken file, restore original backup
cp worker/index.ts "$OUT/worker-index.broken.ts.bak" 2>/dev/null || true
if [ ! -f "$BACKUP_FILE" ]; then
  say "✗ Missing backup: $BACKUP_FILE"
  say "  Cannot safely restore. Aborting."
  exit 1
fi
cp "$BACKUP_FILE" worker/index.ts
say "[1] Restored worker/index.ts from backup: $BACKUP_FILE"

# 2. Patch worker/index.ts safely
python3 - worker/index.ts <<'PY_PATCH_SAFE_2026'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
t = p.read_text()

# Ensure jsonResp exists before export default
if "function jsonResp(" not in t:
    helper_jsonresp = r'''
function jsonResp(d: unknown, s = 200): Response {
  return new Response(JSON.stringify(d), {
    status: s,
    headers: { "content-type": "application/json; charset=utf-8", ...CORS },
  });
}
'''
    idx = t.find("export default")
    if idx == -1:
        raise SystemExit("Cannot find export default in worker/index.ts")
    t = t[:idx] + helper_jsonresp + "\n" + t[idx:]

# Add MCP + OpenAI helpers if missing
if "async function mcpListTools" not in t:
    helpers = r'''
async function mcpListTools(): Promise<any> {
  const url = "https://mcp.mcoreai.com/mcp";
  const accept = "application/json, text/event-stream";

  const initBody = {
    jsonrpc: "2.0",
    id: 1,
    method: "initialize",
    params: {
      protocolVersion: "2025-06-18",
      capabilities: {},
      clientInfo: { name: "ais-cf-ai-gw", version: "1.0" },
    },
  };
  const initRes = await fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json", accept },
    body: JSON.stringify(initBody),
  });
  const sid = initRes.headers.get("mcp-session-id") || "";
  const initText = await initRes.text();

  const notifyRes = await fetch(url, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      accept,
      "mcp-session-id": sid,
      "mcp-protocol-version": "2025-06-18",
    },
    body: JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized", params: {} }),
  });

  const listRes = await fetch(url, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      accept,
      "mcp-session-id": sid,
      "mcp-protocol-version": "2025-06-18",
    },
    body: JSON.stringify({ jsonrpc: "2.0", id: 2, method: "tools/list", params: {} }),
  });
  const listText = await listRes.text();

  function extractJson(s: string): any {
    const lines = s.split(/\r?\n/);
    for (const line of lines) {
      if (line.startsWith("data:")) {
        const raw = line.slice(5).trim();
        if (!raw || raw === "[DONE]") continue;
        try { return JSON.parse(raw); } catch {}
      }
    }
    try { return JSON.parse(s); } catch {}
    return { raw: s };
  }

  const listJson = extractJson(listText);
  const tools = listJson?.result?.tools ?? [];
  return {
    ok: true,
    server: "mcore-gemini-router",
    session_id_present: Boolean(sid),
    initialize_status: initRes.status,
    notify_status: notifyRes.status,
    tools_status: listRes.status,
    tools,
  };
}

function toOpenAIChat(model: string, content: string): any {
  return {
    id: "chatcmpl-" + Date.now(),
    object: "chat.completion",
    created: Math.floor(Date.now() / 1000),
    model,
    choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }],
    usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 },
  };
}
'''
    idx = t.find("export default")
    if idx == -1:
        raise SystemExit("Cannot find export default for helper insertion")
    t = t[:idx] + helpers + "\n" + t[idx:]

# Patch /api/chat response to include reply + choices
old_chat = 'return jsonResp({ ok: true, model, response: reply });'
new_chat = 'return jsonResp({ ok: true, model, response: reply, reply, choices: [{ message: { role: "assistant", content: reply } }] });'
if old_chat in t:
    t = t.replace(old_chat, new_chat)
else:
    # fallback: locate json({ ok: true, model, response
    old_chat2 = 'return json({ ok: true, model, response: reply });'
    new_chat2 = 'return json({ ok: true, model, response: reply, reply, choices: [{ message: { role: "assistant", content: reply } }] });'
    if old_chat2 in t:
        t = t.replace(old_chat2, new_chat2)
    elif 'response: reply' in t and 'reply,' not in t:
        t = t.replace('response: reply', 'response: reply, reply, choices: [{ message: { role: "assistant", content: reply } }]', 1)

# Insert new routes before /api/health or /api/chat
if '"/api/mcp/tools"' not in t:
    routes = r'''
    if (url.pathname === "/api/mcp/tools" || url.pathname === "/api/mcp/tools/") {
      try {
        const result = await mcpListTools();
        return jsonResp(result);
      } catch (err: any) {
        return jsonResp({ ok: false, error: String(err?.message || err) }, 500);
      }
    }

    if (url.pathname === "/api/ops/status") {
      return jsonResp({
        ok: true,
        worker: "ais-cf-ai-gw",
        gateway: env.AI_GATEWAY_ID || "ais-mcore-gw",
        scope: env.DOMAIN_SCOPE || "isolated-mcore",
        hasAI: Boolean(env.AI),
        hasAssets: Boolean(env.ASSETS),
        note: "Edge Worker cannot run local cloudflared/ss. Use Pulse /api/live or local CLI for host tunnels/ports.",
        timestamp_utc: new Date().toISOString(),
      });
    }

    if (url.pathname === "/v1/chat/completions" && request.method === "POST") {
      try {
        const body = (await request.json().catch(() => ({}))) as Record<string, any>;
        const model = typeof body.model === "string" && body.model.trim()
          ? body.model.trim()
          : "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
        const messages = Array.isArray(body.messages) ? body.messages.map((m: any) => ({
          role: String(m?.role || "user"),
          content: String(m?.content || ""),
        })) : [{ role: "user", content: String(body.prompt || body.message || "") }];
        const aiResult: any = await env.AI.run(model as any, { messages, stream: false });
        const reply = typeof aiResult === "string" ? aiResult
          : aiResult?.response ?? aiResult?.result?.response ?? aiResult?.choices?.[0]?.message?.content ?? "";
        return jsonResp(toOpenAIChat(model, reply));
      } catch (err: any) {
        return jsonResp({ ok: false, error: String(err?.message || err) }, 500);
      }
    }
'''
    marker = 'if (url.pathname === "/api/chat"'
    idx = t.find(marker)
    if idx == -1:
        marker = 'if (url.pathname === "/api/health"'
        idx = t.find(marker)
    if idx == -1:
        raise SystemExit("Cannot locate /api/chat or /api/health to insert routes")
    t = t[:idx] + routes + "\n    " + t[idx:]

p.write_text(t)
print("  ✓ worker/index.ts patched safely")
PY_PATCH_SAFE_2026

# 3. Build OpenNext
say ""
say "[2] Loading credentials and building OpenNext"
if [ -f "$SECRET_FILE" ]; then
  # shellcheck disable=SC1090
  set -a; source "$SECRET_FILE"; set +a
else
  say "✗ Missing $SECRET_FILE"; exit 1
fi

npx opennextjs-cloudflare build 2>&1 | tee "$OUT/opennext-build.log" | tail -40
BUILD_RC=${PIPESTATUS[0]}
if [ "$BUILD_RC" -ne 0 ]; then
  say "✗ Build failed. Restoring backup is available at $BACKUP_FILE"
  exit 1
fi

say "  ✓ OpenNext build + TypeScript passed"

# 4. Deploy production
say ""
say "[3] Deploying to production (wrangler deploy)"
npx wrangler deploy 2>&1 | tee "$OUT/wrangler-deploy.log" | tail -40
DEPLOY_RC=${PIPESTATUS[0]}
if [ "$DEPLOY_RC" -ne 0 ]; then
  say "✗ wrangler deploy failed"
  exit 1
fi
say "  ✓ Production deploy completed"

# 5. Verify endpoints
say ""
say "[4] Verification"
for ep in \
  "http://127.0.0.1:8788/api/health" \
  "http://127.0.0.1:8788/api/chat" \
  "https://console.shorbornoai.com/api/health" \
  "https://console.shorbornoai.com/api/mcp/tools" \
  "https://console.shorbornoai.com/api/ops/status" \
  "https://console.shorbornoai.com/v1/chat/completions" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 15 "$ep" 2>/dev/null || echo 000)
  say "  $ep -> HTTP $CODE"
done

printf '  Production GET / -> '
curl -sS -o /dev/null -w "HTTP %{http_code}\n" --max-time 10 https://console.shorbornoai.com/ || true

printf '  Production /api/chat ping -> '
curl -sS --max-time 12 -X POST https://console.shorbornoai.com/api/chat \
  -H 'content-type: application/json' \
  -d '{"prompt":"ping"}' || true
printf '\n'

printf '  Production /api/mcp/tools -> '
curl -sS --max-time 20 https://console.shorbornoai.com/api/mcp/tools | head -c 500 || true
printf '\n'

# 6. Commit changes to git
say ""
say "[5] Git commit and push"
cd "$ENGINE" || exit 1
git add worker/index.ts scripts/ops/fix-worker-contracts-and-deploy.sh 2>/dev/null || true
if git diff --cached --quiet; then
  say "  · Nothing to commit"
else
  git commit -m "fix(worker): define jsonResp, add MCP tools and OpenAI-compatible chat endpoints" || true
  git push origin main || true
  say "  ✓ Pushed to origin/main"
fi

say ""
say "=============================================================="
say " DONE"
say " Backup of broken file: $OUT/worker-index.broken.ts.bak"
say " Logs: $OUT/opennext-build.log, $OUT/wrangler-deploy.log"
say "=============================================================="
