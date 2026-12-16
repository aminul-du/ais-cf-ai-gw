// @ts-expect-error OpenNext generated worker
import openNextWorker from "../.open-next/worker.js";
import { SessionCoordinator, type Env } from "./session-do";
export { SessionCoordinator };
export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (url.pathname.startsWith("/api/session/")) {
      const sid = url.pathname.split("/")[3] || "default";
      return env.SESSION_DO.get(env.SESSION_DO.idFromName(sid)).fetch(req);
    }
    return openNextWorker.fetch(req, env, ctx);
  },
} satisfies ExportedHandler<Env>;
