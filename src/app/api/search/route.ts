import { NextRequest, NextResponse } from "next/server";
import { getCloudflareContext } from "@opennextjs/cloudflare";
import type { Env } from "../../../../worker/session-do";
export async function POST(req: NextRequest) {
  try {
    const { query, domainScope = "isolated-mcore" } = (await req.json()) as { query?: string; domainScope?: string };
    if (!query) return NextResponse.json({ ok: false, error: "Missing query" }, { status: 400 });
    const { env } = await getCloudflareContext({ async: true });
    const typedEnv = env as unknown as Env;
    const emb = (await typedEnv.AI.run("@cf/baai/bge-base-en-v1.5" as keyof AiModels, { text: [query] })) as { data?: number[][] };
    const matches = await typedEnv.VECTORIZE.query(emb.data![0], { topK: 5, returnMetadata: "all", filter: { domain_scope: domainScope } });
    return NextResponse.json({ ok: true, domainScope, matches: matches.matches });
  } catch (e) {
    return NextResponse.json({ ok: false, error: e instanceof Error ? e.message : "Error" }, { status: 500 });
  }
}
