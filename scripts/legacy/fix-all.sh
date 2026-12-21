#!/usr/bin/env bash
# fix-all.sh — MCoreAI AIS-ENG Engine — one-shot fix
# Applies:
#   1. wrangler.jsonc: adds remote:true to AI binding
#   2. worker/session-do.ts: creates minimal DO if missing
#   3. worker/index.ts: delegates to OpenNext (fixes "/" 404)
#   4. cleans zero-byte junk, resolves dual-lockfile conflict
#   5. writes verify.sh and probe-mcp.sh for subsequent testing
set -euo pipefail

cd /opt/mcore/AIS-ENG/engine

echo "═══════════════════════════════════════════════════════════════════"
echo "  MCoreAI AIS-ENG — Applying Fixes"
echo "═══════════════════════════════════════════════════════════════════"

# ─── Backup ─────────────────────────────────────────────────────────
BACKUP_DIR=".backups/fix-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"
cp wrangler.jsonc "$BACKUP_DIR/" 2>/dev/null || true
cp worker/index.ts "$BACKUP_DIR/" 2>/dev/null || true
[ -f worker/session-do.ts ] && cp worker/session-do.ts "$BACKUP_DIR/" 2>/dev/null || true
echo "✓ Backup: $BACKUP_DIR"

# ─── 1. Patch wrangler.jsonc ────────────────────────────────────────
echo ""
echo "[1/6] Patching wrangler.jsonc — add remote:true to AI binding"
python3 - <<'PY'
import re, pathlib
p = pathlib.Path("wrangler.jsonc")
text = p.read_text()

# Find the "ai" block
m = re.search(r'"ai"\s*:\s*\{([^}]*)\}', text, re.DOTALL)
if not m:
    print("  ✗ Could not find 'ai' block — aborting"); raise SystemExit(1)

inner = m.group(1)
if '"remote"' in inner:
    print("  · remote already set — no change")
else:
    # Insert "remote": true after the last key in the ai block
    lines = inner.rstrip().splitlines()
    last = lines[-1].rstrip()
    if last.endswith(","):
        lines[-1] = last + '\n    "remote": true'
    else:
        lines[-1] = last + ',\n    "remote": true'
    new_inner = "\n".join(lines)
    text = text[:m.start(1)] + new_inner + text[m.end(1):]
    p.write_text(text)
    print("  ✓ Added remote:true to ai binding")
PY

# ─── 2. Ensure worker/session-do.ts exists ─────────────────────────
echo ""
echo "[2/6] Checking worker/session-do.ts"
if [ -f worker/session-do.ts ]; then
  echo "  · Already exists — keeping it"
else
  echo "  · Creating minimal SessionCoordinator DO"
  cat > worker/session-do.ts <<'DO_EOF'
import { DurableObject } from "cloudflare:workers";

export class SessionCoordinator extends DurableObject {
  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/health") return new Response("ok");
    return new Response("SessionCoordinator running");
  }
}
DO_EOF
  echo "  ✓ Created worker/session-do.ts"
fi

# ─── 3. Rewrite worker/index.ts ────────────────────────────────────
echo ""
echo "[3/6] Rewriting worker/index.ts — OpenNext delegation"
cat > worker/index.ts <<'WORKER_EOF'
// worker/index.ts
// Custom Worker entrypoint wrapping the OpenNext-generated handler.
// - Custom routes: /api/health, /healthz, /api/chat, /api/_debug/vectorize
// - Everything else delegates to ../.open-next/worker.js (Next.js SSR + routes)

// @ts-ignore — OpenNext generated file, outside this tsconfig
import openNextWorker from "../.open-next/worker.js";

// Re-export the REAL SessionCoordinator (not OpenNext's empty stub)
export { SessionCoordinator } from "./session-do";

export interface Env {
  AI: any;
  ASSETS?: Fetcher;
  SESSION_DO?: any;
  VECTORIZE?: any;
  AI_GATEWAY_ID?: string;
  DOMAIN_SCOPE?: string;
  AISEC_ENFORCED?: string;
}

const CORS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

const json = (d: unknown, s = 200) =>
  new Response(JSON.stringify(d), {
    status: s,
    headers: { "content-type": "application/json; charset=utf-8", ...CORS },
  });

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });

    if (url.pathname === "/api/health" || url.pathname === "/healthz") {
      return json({
        ok: true, worker: "ais-cf-ai-gw",
        gateway: env.AI_GATEWAY_ID || "ais-mcore-gw",
        scope: env.DOMAIN_SCOPE || "isolated-mcore",
        hasAI: Boolean(env.AI), hasAssets: Boolean(env.ASSETS),
      });
    }

    if (url.pathname === "/api/_debug/vectorize") {
      try {
        const e = await env.AI.run("@cf/baai/bge-base-en-v1.5", { text: ["mcoreai smoke test"] });
        const vector = (e as any).data[0] as number[];
        await env.VECTORIZE.upsert([
          { id: "smoke-test-1", values: vector, metadata: { scope: env.DOMAIN_SCOPE } },
        ]);
        const r = await env.VECTORIZE.query(vector, { topK: 1, returnMetadata: "all" });
        return json({
          ok: true,
          dimensions: vector.length,
          matched: r.matches[0]?.id ?? null,
          score: r.matches[0]?.score ?? null,
        });
      } catch (err: any) {
        return json({ ok: false, error: String(err?.message || err) }, 500);
      }
    }

    if (url.pathname === "/api/chat" && request.method === "POST") {
      try {
        const body = (await request.json().catch(() => ({}))) as Record<string, any>;
        const model = typeof body.model === "string" && body.model.trim()
          ? body.model.trim()
          : "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
        const stream = Boolean(body.stream);

        let messages: Array<{ role: string; content: string }> = [];
        if (Array.isArray(body.messages) && body.messages.length > 0) {
          messages = body.messages.map((m: any) => ({
            role: String(m?.role || "user"),
            content: String(m?.content || ""),
          }));
        } else {
          const text = String(body.message || body.prompt || "").trim();
          if (!text) return json({ ok: false, error: "Empty prompt" }, 400);
          messages = [{ role: "user", content: text }];
        }

        const aiResult = await env.AI.run(model as any, { messages, stream });

        if (stream && aiResult instanceof ReadableStream) {
          return new Response(aiResult, {
            status: 200,
            headers: { "content-type": "text/event-stream; charset=utf-8", "cache-control": "no-cache", ...CORS },
          });
        }

        const reply =
          typeof aiResult === "string" ? aiResult
          : (aiResult as any)?.response
            ?? (aiResult as any)?.result?.response
            ?? (aiResult as any)?.choices?.[0]?.message?.content
            ?? "";

        return json({ ok: true, model, response: reply });
      } catch (err: any) {
        return json({ ok: false, error: String(err?.message || err) }, 500);
      }
    }

    // ─── Delegate to OpenNext ────────────────────────────────────────
    try {
      return await openNextWorker.fetch(request, env, ctx);
    } catch (err: any) {
      console.error("OpenNext fetch failed:", err);
      return json({ ok: false, error: "OpenNext handler failed", detail: String(err?.message || err) }, 500);
    }
  },
};
WORKER_EOF
echo "  ✓ worker/index.ts rewritten"

# ─── 4. Clean zero-byte junk ───────────────────────────────────────
echo ""
echo "[4/6] Cleaning zero-byte junk"
for f in Audit build next; do
  if [ -f "$f" ] && [ ! -s "$f" ]; then rm -f "$f"; echo "  ✓ Removed $f"; fi
done

# ─── 5. Resolve dual lockfile ──────────────────────────────────────
echo ""
echo "[5/6] Lockfile check"
if [ -f package-lock.json ] && [ -f pnpm-lock.yaml ]; then
  echo "  · Both package-lock.json and pnpm-lock.yaml exist"
  echo "  · Keeping package-lock.json (npm), removing pnpm-lock.yaml + pnpm-workspace.yaml"
  echo "  · Revert with: git checkout pnpm-lock.yaml pnpm-workspace.yaml"
  rm -f pnpm-lock.yaml pnpm-workspace.yaml
  echo "  ✓ Resolved"
else
  echo "  · No conflict"
fi

# ─── 6. Write verify.sh ────────────────────────────────────────────
echo ""
echo "[6/6] Writing verify.sh and probe-mcp.sh"
cat > verify.sh <<'VERIFY_EOF'
#!/usr/bin/env bash
# verify.sh — run AFTER `npx wrangler dev` is up in another terminal
set -uo pipefail
BASE="${1:-http://localhost:8787}"

echo "═══ VERIFY — $BASE ═══"; echo ""

echo "[1/4] GET / (Next.js via OpenNext)"
BODY=$(mktemp); CODE=$(curl -s -o "$BODY" -w "%{http_code}" "$BASE/" || echo 000)
CT=$(curl -s -o /dev/null -w "%{content_type}" "$BASE/" 2>/dev/null || echo "?")
echo "  HTTP $CODE  ($CT)"
head -c 200 "$BODY" | sed 's/^/    /'; echo ""

echo "[2/4] GET /api/health"
curl -s "$BASE/api/health" | sed 's/^/    /'; echo ""

echo "[3/4] POST /api/chat"
curl -s -X POST "$BASE/api/chat" -H "content-type: application/json" \
  -d '{"prompt":"ping"}' | sed 's/^/    /'; echo ""

echo "[4/4] GET /api/_debug/vectorize (768-dim round-trip)"
curl -s "$BASE/api/_debug/vectorize" | sed 's/^/    /'; echo ""

rm -f "$BODY"
echo "═══ Done ═══"
VERIFY_EOF
chmod +x verify.sh

cat > probe-mcp.sh <<'MCP_EOF'
#!/usr/bin/env bash
# probe-mcp.sh — MCP initialize + tools/list with real session ID
set -uo pipefail
URL="https://mcp.mcoreai.com/mcp"
ACCEPT="application/json, text/event-stream"

echo "═══ MCP PROBE — mcore-gemini-router ═══"; echo ""

# Step 1: initialize
echo "[1/3] initialize"
HDR=$(mktemp); BODY=$(mktemp)
curl -s -D "$HDR" -o "$BODY" -X POST "$URL" \
  -H "Content-Type: application/json" -H "Accept: $ACCEPT" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mcore-probe","version":"1.0"}}}'

SID=$(grep -i "^mcp-session-id:" "$HDR" | awk '{print $2}' | tr -d '\r\n')
if [ -z "$SID" ]; then
  echo "  ✗ No mcp-session-id in response headers"; cat "$HDR" | sed 's/^/    /'; exit 1
fi
echo "  ✓ session-id: $SID"
echo "  body:"; cat "$BODY" | sed 's/^/    /'; echo ""

# Step 2: initialized notification
echo "[2/3] notifications/initialized"
CODE=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$URL" \
  -H "Content-Type: application/json" -H "Accept: $ACCEPT" \
  -H "mcp-session-id: $SID" \
  -d '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}')
echo "  HTTP $CODE"; echo ""

# Step 3: tools/list
echo "[3/3] tools/list"
TOOLS=$(mktemp)
CODE=$(curl -s -o "$TOOLS" -w "%{http_code}" -X POST "$URL" \
  -H "Content-Type: application/json" -H "Accept: $ACCEPT" \
  -H "mcp-session-id: $SID" \
  -H "mcp-protocol-version: 2025-06-18" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}')
echo "  HTTP $CODE"
echo "  body:"; cat "$TOOLS" | sed 's/^/    /'; echo ""

echo "─── Tool names ───"
grep -oE '"name"\s*:\s*"[^"]+"' "$TOOLS" | sed 's/.*"name"\s*:\s*"//;s/"$//' | sort -u | sed 's/^/    /'

rm -f "$HDR" "$BODY" "$TOOLS"
MCP_EOF
chmod +x probe-mcp.sh
echo "  ✓ verify.sh written"
echo "  ✓ probe-mcp.sh written"

echo ""
echo "═══════════════════════════════════════════════════════════════════"
echo "  ✓ ALL FIXES APPLIED"
echo "═══════════════════════════════════════════════════════════════════"
echo ""
echo "  NEXT — run these in order:"
echo ""
echo "    1.  npx wrangler dev"
echo "        (leave running — opens port 8787)"
echo ""
echo "    2.  In a SECOND terminal, from this same directory:"
echo "        bash verify.sh"
echo ""
echo "    3.  bash probe-mcp.sh"
echo ""
echo "    4.  After verify.sh confirms /api/_debug/vectorize returns"
echo "        dimensions: 768, delete the test vector and remove the"
echo "        debug route from worker/index.ts (search for"
echo "        '/api/_debug/vectorize' — delete that whole if block)."
echo ""
echo "    5.  Clean up the test vector:"
echo "        npx wrangler vectorize delete-vectors ais-mcore-vec \\"
echo "          --ids smoke-test-1"
echo ""
