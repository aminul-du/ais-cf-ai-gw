"use client";
import React, { useEffect, useState } from "react";

type ChatMsg = { role: "user" | "assistant"; content: string; meta?: string };

export default function SovereignControlRoom() {
  const [theme, setTheme] = useState<"dark" | "light">("dark");
  const [lang, setLang] = useState<"en" | "bn">("en");
  const [tab, setTab] = useState<"console" | "telemetry" | "topology">("console");
  const [scope, setScope] = useState<string>("isolated-mcore");
  const [input, setInput] = useState<string>("");
  const [sysPrompt, setSysPrompt] = useState<string>("");
  const [messages, setMessages] = useState<ChatMsg[]>([
    {
      role: "assistant",
      content: "AIS-PRO v3.0 Sovereign Control Room online. Edge inference active via Cloudflare Workers AI (X25519MLKEM768 QUIC).",
      meta: "@cf/meta/llama-3.3-70b-instruct-fp8-fast · direct-workers-ai",
    },
  ]);
  const [loading, setLoading] = useState<boolean>(false);
  const [telemetry, setTelemetry] = useState<any>(null);
  const [cmdOpen, setCmdOpen] = useState<boolean>(false);
  const [autoSpeak, setAutoSpeak] = useState<boolean>(false);

  const loadTelemetry = async () => {
    try {
      const r = await fetch("/api/telemetry");
      if (r.ok) setTelemetry(await r.json());
    } catch {}
  };

  useEffect(() => {
    loadTelemetry();
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        setCmdOpen((v) => !v);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  const speak = (text: string) => {
    if (typeof window === "undefined" || !("speechSynthesis" in window)) return;
    window.speechSynthesis.cancel();
    window.speechSynthesis.speak(new SpeechSynthesisUtterance(text));
  };

  const dictate = () => {
    const SR = (window as any).SpeechRecognition || (window as any).webkitSpeechRecognition;
    if (!SR) return alert("Use Microsoft Edge or Chrome over HTTPS for voice dictation.");
    const rec = new SR();
    rec.lang = lang === "bn" ? "bn-BD" : "en-US";
    rec.onresult = (e: any) => setInput(e.results[0][0].transcript);
    rec.start();
  };

  const sendPrompt = async (overrideText?: string) => {
    const text = (overrideText ?? input).trim();
    if (!text || loading) return;
    setInput("");
    const nextMsgs: ChatMsg[] = [...messages, { role: "user", content: text }];
    setMessages(nextMsgs);
    setLoading(true);
    try {
      const res = await fetch("/api/chat", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          mode: scope,
          systemPrompt: sysPrompt,
          messages: nextMsgs.slice(-8).map((m) => ({ role: m.role, content: m.content })),
        }),
      });
      const data: any = await res.json();
      const reply = data.reply || data.error || "No response";
      setMessages([
        ...nextMsgs,
        {
          role: "assistant",
          content: reply,
          meta: `${data.model || "workers-ai"} · ${data.route || "edge"} · ${data.latency_ms || 0}ms`,
        },
      ]);
      if (data.pillars) setTelemetry((prev: any) => ({ ...(prev || {}), pillars: data.pillars }));
      else loadTelemetry();
      if (autoSpeak) speak(reply);
    } catch (err: any) {
      setMessages([...nextMsgs, { role: "assistant", content: "Gateway error: " + err.message, meta: "error" }]);
    } finally {
      setLoading(false);
    }
  };

  const p = telemetry?.pillars;
  const dark = theme === "dark";
  const c = {
    bg: dark ? "#0b0f12" : "#F4F6FA",
    rail: dark ? "#11161d" : "#0A1D3B",
    card: dark ? "#171e27" : "#FFFFFF",
    sub: dark ? "#1e2733" : "#EEF2F8",
    text: dark ? "#F1F5F9" : "#0A1D3B",
    muted: dark ? "#94A3B8" : "#475569",
    border: dark ? "rgba(255,255,255,0.09)" : "#CBD5E1",
    gold: "#D4AF37",
    emerald: "#10b981",
  };

  return (
    <div style={{ minHeight: "100vh", background: c.bg, color: c.text, fontFamily: "system-ui, -apple-system, sans-serif" }}>
      {/* Top Command Bar */}
      <header style={{ background: c.rail, color: "#fff", padding: "10px 18px", display: "flex", flexWrap: "wrap", justifyContent: "space-between", alignItems: "center", gap: 10, borderBottom: `2px solid ${c.gold}` }}>
        <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
          <strong style={{ fontSize: 15 }}>AIS-PRO v3.0 · Sovereign Control Room</strong>
          <span style={{ background: "rgba(16,185,129,0.2)", color: "#34d399", border: "1px solid #10b981", padding: "2px 8px", borderRadius: 99, fontSize: 11 }}>
            QUIC · X25519MLKEM768
          </span>
        </div>
        <div style={{ display: "flex", flexWrap: "wrap", gap: 8, alignItems: "center" }}>
          <select value={scope} onChange={(e) => setScope(e.target.value)} style={{ background: "#1e293b", color: "#fff", border: `1px solid ${c.gold}`, borderRadius: 6, padding: "5px 9px", fontSize: 12 }}>
            <option value="isolated-mcore">isolated-mcore</option>
            <option value="isolated-shorborno">isolated-shorborno</option>
            <option value="general-ai-agi">general-ai-agi</option>
          </select>
          <button onClick={() => setCmdOpen(true)} style={{ background: "#1e293b", color: "#fff", border: "1px solid rgba(255,255,255,0.2)", borderRadius: 6, padding: "5px 10px", fontSize: 12, cursor: "pointer" }}>
            ⌘K Palette
          </button>
          <button onClick={dictate} style={{ background: "#065f46", color: "#fff", border: "none", borderRadius: 6, padding: "5px 10px", fontSize: 12, cursor: "pointer" }}>
            🎤 {lang === "bn" ? "ভয়েস" : "Voice"}
          </button>
          <button onClick={() => setAutoSpeak((v) => !v)} style={{ background: autoSpeak ? c.gold : "#1e293b", color: autoSpeak ? "#0A1D3B" : "#fff", border: "none", borderRadius: 6, padding: "5px 10px", fontSize: 12, cursor: "pointer" }}>
            🔊 {autoSpeak ? "TTS ON" : "TTS OFF"}
          </button>
          <button onClick={() => setLang(lang === "en" ? "bn" : "en")} style={{ background: "#1e293b", color: "#fff", border: "1px solid rgba(255,255,255,0.2)", borderRadius: 6, padding: "5px 10px", fontSize: 12, cursor: "pointer" }}>
            {lang === "en" ? "বাংলা" : "EN"}
          </button>
          <button onClick={() => setTheme(dark ? "light" : "dark")} style={{ background: "#1e293b", color: "#fff", border: "1px solid rgba(255,255,255,0.2)", borderRadius: 6, padding: "5px 10px", fontSize: 12, cursor: "pointer" }}>
            {dark ? "☀️ Light" : "🌙 Dark"}
          </button>
        </div>
      </header>

      {/* Navigation Tabs */}
      <nav style={{ display: "flex", gap: 6, padding: "0 18px", background: c.card, borderBottom: `1px solid ${c.border}`, overflowX: "auto" }}>
        {[
          ["console", lang === "bn" ? "💬 এআই কন্ট্রোল ও প্রম্পট" : "💬 AI Playground & Prompt Studio"],
          ["telemetry", lang === "bn" ? "📊 ৩-পিলার টেলিমেট্রি" : "📊 3-Pillar Agentic Telemetry"],
          ["topology", lang === "bn" ? "🌐 টানেল ও এমসিপি ম্যাপ" : "🌐 Tunnel, PQC & Dual-MCP Map"],
        ].map(([id, label]) => (
          <button
            key={id}
            onClick={() => { setTab(id as any); loadTelemetry(); }}
            style={{
              padding: "11px 14px",
              border: "none",
              borderBottom: tab === id ? `3px solid ${c.gold}` : "3px solid transparent",
              background: "transparent",
              color: tab === id ? c.text : c.muted,
              fontWeight: 600,
              fontSize: 13,
              cursor: "pointer",
            }}
          >
            {label}
          </button>
        ))}
      </nav>

      {/* Main Content */}
      <main style={{ maxWidth: 1320, margin: "0 auto", padding: 16 }}>
        {tab === "console" && (
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(340px, 1fr))", gap: 16 }}>
            <section style={{ background: c.card, border: `1px solid ${c.border}`, borderRadius: 12, padding: 14 }}>
              <div style={{ display: "flex", justifyContent: "space-between", marginBottom: 10 }}>
                <strong style={{ fontSize: 14 }}>Edge Gateway (`/api/chat`)</strong>
                <span style={{ fontSize: 12, color: c.emerald }}>Zero Local GPU Load</span>
              </div>
              <div style={{ height: 410, overflowY: "auto", background: c.bg, border: `1px solid ${c.border}`, borderRadius: 8, padding: 12, display: "flex", flexDirection: "column", gap: 10, marginBottom: 10 }}>
                {messages.map((m, idx) => (
                  <div key={idx} style={{ alignSelf: m.role === "user" ? "flex-end" : "flex-start", maxWidth: "90%", background: m.role === "user" ? "#0A1D3B" : c.sub, color: m.role === "user" ? "#fff" : c.text, padding: "10px 12px", borderRadius: 10, border: `1px solid ${c.border}` }}>
                    {m.meta && <div style={{ fontSize: 11, color: c.gold, fontFamily: "monospace", marginBottom: 4 }}>{m.meta}</div>}
                    <pre style={{ margin: 0, whiteSpace: "pre-wrap", fontFamily: "inherit", fontSize: 13, lineHeight: 1.5 }}>{m.content}</pre>
                    {m.role === "assistant" && (
                      <div style={{ display: "flex", gap: 8, marginTop: 6 }}>
                        <button onClick={() => navigator.clipboard.writeText(m.content)} style={{ fontSize: 11, padding: "2px 7px", borderRadius: 5, border: `1px solid ${c.border}`, background: "transparent", color: c.muted, cursor: "pointer" }}>Copy</button>
                        <button onClick={() => speak(m.content)} style={{ fontSize: 11, padding: "2px 7px", borderRadius: 5, border: `1px solid ${c.border}`, background: "transparent", color: c.muted, cursor: "pointer" }}>Speak</button>
                      </div>
                    )}
                  </div>
                ))}
              </div>
              <div style={{ display: "flex", gap: 8 }}>
                <input
                  value={input}
                  onChange={(e) => setInput(e.target.value)}
                  onKeyDown={(e) => e.key === "Enter" && sendPrompt()}
                  placeholder={lang === "bn" ? "এজ এআই বা এমসিপি টুলকে প্রশ্ন করুন..." : "Query Workers AI, /opt/mcore/AIS-ENG/engine, or mcp.mcoreai.com..."}
                  style={{ flex: 1, padding: "9px 12px", borderRadius: 8, border: `1px solid ${c.border}`, background: c.bg, color: c.text, fontSize: 13 }}
                />
                <button onClick={() => sendPrompt()} disabled={loading} style={{ padding: "9px 16px", borderRadius: 8, border: "none", background: c.gold, color: "#0A1D3B", fontWeight: 700, cursor: "pointer" }}>
                  {loading ? "..." : "Send"}
                </button>
              </div>
            </section>

            <section style={{ background: c.card, border: `1px solid ${c.border}`, borderRadius: 12, padding: 14 }}>
              <strong style={{ fontSize: 14, display: "block", marginBottom: 8 }}>Prompt Studio & Quick Audits</strong>
              <div style={{ display: "flex", flexWrap: "wrap", gap: 6, marginBottom: 10 }}>
                <button onClick={() => sendPrompt("Inspect /opt/mcore/AIS-ENG/engine files and git status via MCP")} style={{ padding: "5px 9px", fontSize: 12, borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>
                  Inspect AIS-ENG Repo
                </button>
                <button onClick={() => sendPrompt("List available tools on https://mcp.mcoreai.com/mcp")} style={{ padding: "5px 9px", fontSize: 12, borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>
                  Probe mcp.mcoreai.com
                </button>
                <button onClick={() => sendPrompt("Confirm all active Cloudflare tunnels, origin IPs, and ports")} style={{ padding: "5px 9px", fontSize: 12, borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>
                  Audit Tunnel Map
                </button>
              </div>
              <textarea
                rows={7}
                value={sysPrompt}
                onChange={(e) => setSysPrompt(e.target.value)}
                placeholder="Optional custom system prompt override..."
                style={{ width: "100%", padding: 10, borderRadius: 8, border: `1px solid ${c.border}`, background: c.bg, color: c.text, fontSize: 13 }}
              />
              <div style={{ marginTop: 12, padding: 10, borderRadius: 8, background: c.sub, fontSize: 12, color: c.muted }}>
                <strong style={{ color: c.text }}>Terminal CLI Ready:</strong> Use <code>cfai &quot;prompt&quot;</code>, <code>cfai --chat &quot;repo status&quot;</code>, or <code>opencode</code> from <code>MCORE-FDR-AIS-001</code>.
              </div>
            </section>
          </div>
        )}

        {tab === "telemetry" && (
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(280px, 1fr))", gap: 14 }}>
            <div style={{ background: c.card, border: `1px solid ${c.border}`, borderRadius: 12, padding: 14 }}>
              <strong style={{ color: c.gold, fontSize: 13 }}>1. Operational Health</strong>
              <p style={{ fontSize: 13, marginTop: 8 }}>P99 Latency: <strong>{p?.operational_health?.p99_latency_ms ?? 0} ms</strong></p>
              <p style={{ fontSize: 13 }}>Turn Budget Hit Rate: <strong>{p?.operational_health?.turn_budget_hit_rate_pct ?? 0}%</strong> (Max {p?.operational_health?.turn_ceiling ?? 25})</p>
              <p style={{ fontSize: 13 }}>Samples: <strong>{p?.operational_health?.sample_count ?? 0}</strong></p>
            </div>
            <div style={{ background: c.card, border: `1px solid ${c.border}`, borderRadius: 12, padding: 14 }}>
              <strong style={{ color: c.gold, fontSize: 13 }}>2. Behavioral Performance</strong>
              <p style={{ fontSize: 13, marginTop: 8 }}>Avg Tokens / Session: <strong>{p?.behavioral_performance?.avg_tokens_per_session ?? 0}</strong></p>
              <p style={{ fontSize: 13 }}>Tool Call Error Rate: <strong>{p?.behavioral_performance?.tool_call_error_rate_pct ?? 0}%</strong></p>
              <p style={{ fontSize: 13 }}>Cost / Completed Task: <strong>${p?.behavioral_performance?.est_cost_per_completed_task_usd ?? 0}</strong></p>
            </div>
            <div style={{ background: c.card, border: `1px solid ${c.border}`, borderRadius: 12, padding: 14 }}>
              <strong style={{ color: c.gold, fontSize: 13 }}>3. Quality & Safety</strong>
              <p style={{ fontSize: 13, marginTop: 8 }}>Task Success Rate: <strong>{p?.quality_safety?.task_success_rate_pct ?? 100}%</strong></p>
              <p style={{ fontSize: 13 }}>Hallucination Risk: <strong>{p?.quality_safety?.hallucination_risk_rate_pct ?? 0}%</strong></p>
              <p style={{ fontSize: 13 }}>Policy Violation Rate: <strong>{p?.quality_safety?.policy_violation_rate_pct ?? 0}%</strong></p>
            </div>
          </div>
        )}

        {tab === "topology" && (
          <div style={{ background: c.card, border: `1px solid ${c.border}`, borderRadius: 12, padding: 14, overflowX: "auto" }}>
            <strong style={{ fontSize: 14, display: "block", marginBottom: 10 }}>Verified Domain, Tunnel & Dual-MCP Matrix</strong>
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: 13, textAlign: "left" }}>
              <thead>
                <tr style={{ borderBottom: `1px solid ${c.border}`, color: c.gold }}>
                  <th style={{ padding: 8 }}>Endpoint / Service</th>
                  <th style={{ padding: 8 }}>Tunnel / Binding</th>
                  <th style={{ padding: 8 }}>Origin / Port</th>
                  <th style={{ padding: 8 }}>Security</th>
                </tr>
              </thead>
              <tbody>
                {[
                  ["console.shorbornoai.com", "Worker ais-cf-ai-gw", "Cloudflare Edge", "TLS 1.3 X25519MLKEM768"],
                  ["console.shorbornoai.com/mcp/ops", "ais-console (1a04f6ff...)", "127.0.0.1:18089", "QUIC PQC + X-MCP-OPS-Token"],
                  ["console.shorbornoai.com/mcp/eng", "ais-console (1a04f6ff...)", "127.0.0.1:18090", "QUIC PQC + X-MCP-ENG-Token"],
                  ["mcp.mcoreai.com/mcp", "ais-console (1a04f6ff...)", "127.0.0.1:18089", "CF Access Service Token"],
                  ["safely.shorbornoai.com", "ais-console (1a04f6ff...)", "127.0.0.1:5176", "QUIC PQC + Zero-Trust"],
                  ["arena.mcoreai.com", "mcore-ai-plane (391d621e...)", "127.0.0.1:18088", "QUIC PQC"],
                ].map((r, i) => (
                  <tr key={i} style={{ borderBottom: `1px solid ${c.border}` }}>
                    <td style={{ padding: 8, fontFamily: "monospace" }}>{r[0]}</td>
                    <td style={{ padding: 8 }}>{r[1]}</td>
                    <td style={{ padding: 8, fontFamily: "monospace" }}>{r[2]}</td>
                    <td style={{ padding: 8, color: c.emerald }}>{r[3]}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </main>

      {/* Command K Modal */}
      {cmdOpen && (
        <div onClick={() => setCmdOpen(false)} style={{ position: "fixed", inset: 0, background: "rgba(0,0,0,0.65)", display: "flex", alignItems: "center", justifyContent: "center", padding: 16 }}>
          <div onClick={(e) => e.stopPropagation()} style={{ background: c.card, border: `1px solid ${c.gold}`, borderRadius: 12, padding: 16, width: "100%", maxWidth: 440 }}>
            <strong style={{ display: "block", marginBottom: 10 }}>⌘K Quick Actions</strong>
            <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
              <button onClick={() => { setTab("console"); setCmdOpen(false); }} style={{ padding: 8, textAlign: "left", borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>Open AI Playground</button>
              <button onClick={() => { setTab("telemetry"); loadTelemetry(); setCmdOpen(false); }} style={{ padding: 8, textAlign: "left", borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>View 3-Pillar Telemetry</button>
              <button onClick={() => { setTab("topology"); setCmdOpen(false); }} style={{ padding: 8, textAlign: "left", borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>View Tunnel & PQC Map</button>
              <button onClick={() => { setTheme(dark ? "light" : "dark"); setCmdOpen(false); }} style={{ padding: 8, textAlign: "left", borderRadius: 6, border: `1px solid ${c.border}`, background: c.sub, color: c.text, cursor: "pointer" }}>Switch Theme ({dark ? "Light" : "Dark"})</button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
