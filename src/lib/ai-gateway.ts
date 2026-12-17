import type { Env } from "../../worker/session-do";
export type DomainScope = "general-ai-agi" | "isolated-mcore" | "isolated-shorborno";
export async function runGatewayInference(env: Env, prompt: string, domainScope: DomainScope = "isolated-mcore") {
  const model = "@cf/qwen/qwen2.5-coder-32b-instruct";
  const fallback = "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
  const messages = [{ role: "user", content: prompt }];
  const gw = { gateway: { id: env.AI_GATEWAY_ID || "ais-mcore-gw", cacheTtl: 3600, metadata: { domain_scope: domainScope } } };
  try {
    const r = (await env.AI.run(model as keyof AiModels, { messages }, gw)) as { response?: string };
    if (r?.response) return { response: r.response, modelUsed: model, domainScope, gatewayId: gw.gateway.id };
    throw new Error("empty");
  } catch { /* MCORE_DIRECT_QWEN_FIRST */
    try {
      const qwenDirect = await env.AI.run("@cf/qwen/qwen2.5-coder-32b-instruct", { messages });
      if (qwenDirect?.response) {
        return { response: qwenDirect.response, modelUsed: "@cf/qwen/qwen2.5-coder-32b-instruct", domainScope, gatewayId: "direct-workers-ai" };
      }
    } catch {} /* MCORE_QWEN_DIRECT_RETRY */
    const fb = (await env.AI.run(fallback as keyof AiModels, { messages })) as { response?: string };
    return { response: fb?.response ?? "", modelUsed: fallback, domainScope, gatewayId: "direct-workers-ai" };
  }
}
