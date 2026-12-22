import { DurableObject } from "cloudflare:workers";

export interface Env {
  AI: Ai;
  VECTORIZE: VectorizeIndex;
  SESSION_DO: DurableObjectNamespace;
  ASSETS?: Fetcher;
  AI_GATEWAY_ID: string;
  DOMAIN_SCOPE?: string;
  AISEC_ENFORCED?: string;
}

export class SessionCoordinator extends DurableObject<Env> {
  async fetch(req: Request): Promise<Response> {
    if (req.method === "POST") {
      const data = (await req.json()) as Record<string, unknown>;
      await this.ctx.storage.put("session", { ...data, updatedAt: new Date().toISOString() });
      return Response.json({ ok: true });
    }
    return Response.json({ ok: true, state: (await this.ctx.storage.get("session")) ?? { status: "ready" } });
  }
}
