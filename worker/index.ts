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
