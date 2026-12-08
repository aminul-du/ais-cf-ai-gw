import { NextRequest, NextResponse } from "next/server";
import { getCloudflareContext } from "@opennextjs/cloudflare";
import { runGatewayInference } from "../../../lib/ai-gateway";
import { evaluateAISec } from "../../../lib/aisec-guard";
import type { Env } from "../../../../worker/session-do";

export async function POST(req: NextRequest) {
  try {
    const body = (await req.json()) as { question?: string; track?: string; sessionId?: string };
    if (!body.question || typeof body.question !== "string") {
      return NextResponse.json({ ok: false, error: "Missing 'question' field" }, { status: 400 });
    }

    // Enforce locked DU PMICS Research scope (isolated-shorborno)
    const scope = "isolated-shorborno";
    const sec = evaluateAISec(body.question, scope);
    if (!sec.allowed) {
      return NextResponse.json({ ok: false, blocked: true, error: sec.reason }, { status: 403 });
    }

    const { env } = await getCloudflareContext({ async: true });
    const typedEnv = env as unknown as Env;

    // 1. Retrieve grounded research context from Vectorize (strictly filtered to isolated-shorborno)
    let citations: Array<{ id: string; score: number; metadata?: unknown }> = [];
    if (typedEnv.VECTORIZE) {
      const emb = (await typedEnv.AI.run("@cf/baai/bge-base-en-v1.5" as keyof AiModels, { text: [body.question] })) as { data?: number[][] };
      if (emb?.data?.[0]) {
        const res = await typedEnv.VECTORIZE.query(emb.data[0], {
          topK: 4,
          returnMetadata: "all",
          filter: { domain_scope: scope },
        });
        citations = res.matches.map((m) => ({ id: m.id, score: m.score, metadata: m.metadata }));
      }
    }

    // 2. Synthesize structured research response via Workers AI Gateway
    const researchPrompt = `[DU PMICS RESEARCH PROJECT | Scope: isolated-shorborno | Track: ${body.track || "TRK-01"}]\nGrounded Context IDs: ${JSON.stringify(citations)}\n\nResearch Query: ${body.question}\n\nProvide a rigorous, citation-grounded technical synthesis with Hypothesis, Methodology, and Verification Steps.`;
    const synthesis = await runGatewayInference(typedEnv, researchPrompt, scope);

    return NextResponse.json({
      ok: true,
      program: "DU PMICS RESEARCH PROJECT",
      domain: "https://shorborno.ai",
      domainScope: scope,
      citations,
      ...synthesis,
    });
  } catch (e) {
    return NextResponse.json({ ok: false, error: e instanceof Error ? e.message : "Research endpoint error" }, { status: 500 });
  }
}
