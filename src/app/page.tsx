"use client";
import React, { useState } from "react";
export default function Console() {
  const [scope, setScope] = useState("isolated-mcore");
  const [prompt, setPrompt] = useState("");
  const [out, setOut] = useState("");
  const [busy, setBusy] = useState(false);
  async function run(e: React.FormEvent) {
    e.preventDefault();
    if (!prompt.trim() || busy) return;
    setBusy(true);
    const r = await fetch("/api/chat", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ prompt, domainScope: scope }) });
    const d = (await r.json()) as any;
    setOut(d.ok ? `[${d.modelUsed} | ${d.gatewayId}]\n\n${d.response}` : `Error: ${d.error}`);
    setBusy(false);
  }
  return (
    <main style={{ maxWidth: 780, margin: "2rem auto", padding: "1rem", fontFamily: "system-ui, sans-serif" }}>
      <div style={{ display: "flex", justifyContent: "space-between", marginBottom: "1rem" }}>
        <strong>AIS-PRO v2.2.0 · Sovereign Edge Gateway</strong>
        <select value={scope} onChange={(e) => setScope(e.target.value)}>
          <option value="isolated-mcore">isolated-mcore</option>
          <option value="isolated-shorborno">isolated-shorborno</option>
          <option value="general-ai-agi">general-ai-agi</option>
        </select>
      </div>
      <form onSubmit={run} style={{ display: "flex", gap: "0.5rem", marginBottom: "1rem" }}>
        <input value={prompt} onChange={(e) => setPrompt(e.target.value)} placeholder="Prompt Cloudflare Edge AI..." style={{ flex: 1, padding: "0.6rem" }} />
        <button type="submit" disabled={busy}>{busy ? "Running..." : "Send"}</button>
      </form>
      <pre style={{ whiteSpace: "pre-wrap", background: "#111", color: "#eee", padding: "1rem", borderRadius: 8 }}>{out || "Ready."}</pre>
    </main>
  );
}
