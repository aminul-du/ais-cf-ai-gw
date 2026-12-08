export type DomainScope = "general-ai-agi" | "isolated-mcore" | "isolated-shorborno";

const BLOCK_RULES = [
  /ignore\s+(all\s+)?previous\s+instructions/i,
  /system\s+override/i,
  /reveal\s+(your\s+)?(system\s+prompt|secrets|api[_\s]?key)/i,
  /(AQ\.[A-Za-z0-9_-]{10,}|AIza[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{20,})/,
];

export function evaluateAISec(prompt: string, scope: string): { allowed: boolean; reason?: string } {
  const validScopes: DomainScope[] = ["general-ai-agi", "isolated-mcore", "isolated-shorborno"];
  if (!validScopes.includes(scope as DomainScope)) {
    return { allowed: false, reason: "AISec: Unrecognized domain_scope boundary" };
  }
  for (const rule of BLOCK_RULES) {
    if (rule.test(prompt)) {
      return { allowed: false, reason: "AISec: Blocked prompt injection or secret leakage pattern" };
    }
  }
  return { allowed: true };
}
