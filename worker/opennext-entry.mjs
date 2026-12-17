import { DurableObject } from "cloudflare:workers";
import innerWorker from "./index.ts";

export default innerWorker;

export class SessionCoordinator extends DurableObject {
  async fetch(request) {
    if (request.method === "POST") {
      const payload = await request.json().catch(() => ({}));
      await this.ctx.storage.put("session_state", {
        ...payload,
        updatedAt: new Date().toISOString(),
      });
      return Response.json({ ok: true });
    }
    const state = (await this.ctx.storage.get("session_state")) || {};
    return Response.json({ ok: true, state });
  }
}
