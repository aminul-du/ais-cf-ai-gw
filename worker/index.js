import openNextWorker from "../.open-next/worker.js";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

function createOpenCodeSafeStream(rawStream) {
  const decoder = new TextDecoder(); const encoder = new TextEncoder(); let buffer = "";
  return new TransformStream({
    transform(chunk, controller) {
      buffer += decoder.decode(chunk, { stream: true });
      const lines = buffer.split("\n"); buffer = lines.pop() || "";
      for (const line of lines) {
        if (!line.startsWith("data: ")) { controller.enqueue(encoder.encode(line + "\n")); continue; }
        const payload = line.slice(6).trim();
        if (payload === "[DONE]") { controller.enqueue(encoder.encode("data: [DONE]\n\n")); continue; }
        try {
          const parsed = JSON.parse(payload);
          if (Array.isArray(parsed.choices)) {
            for (const choice of parsed.choices) {
              if (choice?.delta && choice.delta.content !== undefined && choice.delta.content !== null) {
                if (typeof choice.delta.content !== "string") choice.delta.content = String(choice.delta.content);
              }
            }
          }
          controller.enqueue(encoder.encode(`data: ${JSON.stringify(parsed)}\n\n`));
        } catch { controller.enqueue(encoder.encode(line + "\n")); }
      }
    }
  });
}

export default {
  async fetch(request, env, ctx) {
    if (request.method === "OPTIONS") return new Response(null, { headers: CORS_HEADERS });
    const url = new URL(request.url);

    // 1. OpenCode Endpoint
    if (url.pathname === "/v1/chat/completions" && request.method === "POST") {
      try {
        const body = await request.json();
        
        // Sanitize messages to prevent Cloudflare AI from crashing on complex tools
        const safeMessages = (body.messages || []).map(m => ({
          role: m.role,
          content: typeof m.content === 'string' ? m.content : JSON.stringify(m.content)
        }));

        // Use Llama 3.3 which is highly stable on Workers AI
        const realModel = "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
        
        if (body.stream) {
          const aiStream = await env.AI.run(realModel, { 
            messages: safeMessages, 
            stream: true 
          });
          return new Response(aiStream.pipeThrough(createOpenCodeSafeStream()), {
            headers: { ...CORS_HEADERS, "Content-Type": "text/event-stream; charset=utf-8" }
          });
        } else {
          const result = await env.AI.run(realModel, { 
            messages: safeMessages, 
            max_tokens: 2048 
          });
          return Response.json({
            id: `chatcmpl-${Date.now()}`,
            object: "chat.completion",
            created: Math.floor(Date.now() / 1000),
            model: realModel,
            choices: [{
              index: 0,
              message: { role: "assistant", content: String(result.response || "Error") },
              finish_reason: "stop"
            }]
          }, { headers: CORS_HEADERS });
        }
      } catch (error) {
        // If it crashes, return a valid OpenAI error so OpenCode displays it instead of 500
        return Response.json({
          error: { message: `Worker Error: ${error.message}`, type: "api_error" }
        }, { status: 500, headers: CORS_HEADERS });
      }
    }

    // 2. Web UI Chat Endpoint
    if (url.pathname === "/api/chat" && request.method === "POST") {
      try {
        const body = await request.json();
        const messages = body.messages || [{ role: "user", content: body.prompt || "" }];
        const result = await env.AI.run("@cf/meta/llama-3.3-70b-instruct-fp8-fast", { 
          messages: messages, 
          max_tokens: 2048 
        });
        return Response.json({ 
          ok: true, 
          reply: result.response,
          model: "@cf/meta/llama-3.3-70b-instruct-fp8-fast"
        }, { headers: CORS_HEADERS });
      } catch (e) {
         return Response.json({ ok: false, reply: "AI Error" }, { headers: CORS_HEADERS });
      }
    }

    return openNextWorker.fetch(request, env, ctx);
  }
};
