import { NextRequest, NextResponse } from "next/server";
import { getCloudflareContext } from "@opennextjs/cloudflare";
import { runGatewayInference, type DomainScope } from "../../../lib/ai-gateway";
import type { Env } from "../../../../worker/session-do";
export async function POST(req: NextRequest) {
  try {
    const { prompt, sessionId = "default", domainScope = "isolated-mcore" } = (await req.json()) as { prompt?: string; sessionId?: string; domainScope?: DomainScope };
    if (!prompt) return NextResponse.json({ ok: false, error: "Missing prompt" }, { status: 400 });
    const { env } = await getCloudflareContext({ async: true });
    const typedEnv = env as unknown as Env;
    const out = await runGatewayInference(typedEnv, prompt, domainScope);
    if (typedEnv.SESSION_DO) {
      await typedEnv.SESSION_DO.get(typedEnv.SESSION_DO.idFromName(`${domainScope}:${sessionId}`)).fetch("https://do/state", { method: "POST", body: JSON.stringify({ sessionId, domainScope, lastModel: out.modelUsed }) });
    }
    return NextResponse.json({ ok: true, sessionId, ...out });
  } catch (e) {
    return NextResponse.json({ ok: false, error: e instanceof Error ? e.message : "Error" }, { status: 500 });
  }
}
