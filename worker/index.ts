// worker/index.ts
// Custom Worker entrypoint wrapping the OpenNext-generated handler.
// - Custom routes: /api/health, /healthz, /api/chat, /api/_debug/vectorize
// - Everything else delegates to ../.open-next/worker.js (Next.js SSR + routes)

// @ts-ignore — OpenNext generated file, outside this tsconfig
import openNextWorker from "../.open-next/worker.js";
import { SessionCoordinator } from "./session-do";
export { SessionCoordinator };

// Re-export the REAL SessionCoordinator (not OpenNext's empty stub)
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


function jsonResp(d: unknown, s = 200): Response {
  return new Response(JSON.stringify(d), {
    status: s,
    headers: { "content-type": "application/json; charset=utf-8", ...CORS },
  });
}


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

        let aiResult: any;
        try {
          aiResult = await env.AI.run(
            model as any,
            { messages, stream },
            { gateway: { id: env.AI_GATEWAY_ID || "ais-mcore-gw" } }
          );
        } catch (gatewayErr: any) {
          const msg = String(gatewayErr?.message || gatewayErr);
          if (msg.includes("2001") || msg.toLowerCase().includes("ai gateway")) {
            console.warn("AI Gateway unavailable (2001), falling back to direct Workers AI:", msg);
            aiResult = await env.AI.run(model as any, { messages, stream });
          } else {
            throw gatewayErr;
          }
        }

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

        return json({ ok: true, model, response: reply, reply, choices: [{ message: { role: "assistant", content: reply } }] });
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
