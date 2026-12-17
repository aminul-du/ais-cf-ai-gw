import { NextRequest } from "next/server";

const CF_ACCOUNT_ID = "41903f4febb2c66dffd4ffcae558e692";
const UPSTREAM_URL = `https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}/ai/v1/chat/completions`;

function sanitizePayload(obj: unknown): unknown {
  if (!obj || typeof obj !== "object") return obj;
  const rec = obj as Record<string, unknown>;
  if (Array.isArray(rec.choices)) {
    for (const ch of rec.choices) {
      if (ch && typeof ch === "object") {
        const c = ch as Record<string, unknown>;
        if (c.delta && typeof c.delta === "object") {
          const d = c.delta as Record<string, unknown>;
          if (d.content !== undefined && d.content !== null && typeof d.content !== "string") {
            d.content = String(d.content);
          }
        }
        if (c.message && typeof c.message === "object") {
          const m = c.message as Record<string, unknown>;
          if (m.content !== undefined && m.content !== null && typeof m.content !== "string") {
            m.content = String(m.content);
          }
        }
      }
    }
  }
  return rec;
}

export async function POST(req: NextRequest) {
  const auth = req.headers.get("authorization") || "";
  if (!auth.startsWith("Bearer ")) {
    return Response.json({ error: { message: "Missing Bearer token" } }, { status: 401 });
  }

  const rawBody = await req.text();
  let upstream = await fetch(UPSTREAM_URL, {
    method: "POST",
    headers: {
      Authorization: auth,
      "Content-Type": "application/json",
    },
    body: rawBody,
  });

  if (upstream.status >= 500) {
    try {
      const parsed = JSON.parse(rawBody);
      parsed.model = "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
      upstream = await fetch(UPSTREAM_URL, {
        method: "POST",
        headers: {
          Authorization: auth,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(parsed),
      });
    } catch {
      // keep upstream response
    }
  }

  const contentType = upstream.headers.get("content-type") || "application/json";
  if (!upstream.ok || !upstream.body || !contentType.includes("text/event-stream")) {
    const text = await upstream.text();
    try {
      return Response.json(sanitizePayload(JSON.parse(text)), { status: upstream.status });
    } catch {
      return new Response(text, {
        status: upstream.status,
        headers: { "Content-Type": contentType },
      });
    }
  }

  const decoder = new TextDecoder();
  const encoder = new TextEncoder();
  let buffer = "";

  const transformStream = new TransformStream({
    transform(chunk, controller) {
      buffer += decoder.decode(chunk, { stream: true });
      const lines = buffer.split("\n");
      buffer = lines.pop() ?? "";
      for (const line of lines) {
        if (line.startsWith("data: ") && line.trim() !== "data: [DONE]") {
          try {
            const parsed = JSON.parse(line.slice(6));
            controller.enqueue(encoder.encode(`data: ${JSON.stringify(sanitizePayload(parsed))}\n`));
            continue;
          } catch {
            // pass partial/non-JSON line through
          }
        }
        controller.enqueue(encoder.encode(`${line}\n`));
      }
    },
    flush(controller) {
      if (buffer.trim()) {
        controller.enqueue(encoder.encode(`${buffer}\n`));
      }
    },
  });

  return new Response(upstream.body.pipeThrough(transformStream), {
    status: upstream.status,
    headers: {
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache, no-transform",
    },
  });
}
