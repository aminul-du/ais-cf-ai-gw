#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import urllib.request
from pathlib import Path

PROMPT_FILE = Path("/opt/mcore/AIS-ENG/engine/prompts/cf_ai_audit_system.txt")
OUTPUT_FILE = Path("/tmp/cf_ai_audit_plan.json")

ACCOUNT_ID = os.getenv("CLOUDFLARE_ACCOUNT_ID") or os.getenv("CF_ACCOUNT_ID", "")
API_TOKEN = os.getenv("CLOUDFLARE_API_TOKEN") or os.getenv("CF_API_TOKEN", "")
MODEL = os.getenv("CF_AI_MODEL", "@cf/meta/llama-3.3-70b-instruct-fp8-fast")


def run_readonly(cmd: str) -> str:
    res = subprocess.run(cmd, shell=True, text=True, capture_output=True, timeout=15)
    return (res.stdout + res.stderr).strip()


def collect_readonly_snapshot() -> str:
    checks = {
        "paths_and_symlinks": "ls -ld /opt/mcore /srv/mcore 2>&1; readlink -f /srv/mcore 2>&1",
        "rust_mcp_tree": "ls -la /opt/mcore/AIS-kotliEngine/rust-mcp && cat /opt/mcore/AIS-kotliEngine/rust-mcp/Cargo.toml",
        "systemd_mcp_units": "grep -rnE 'EnvironmentFile|ExecStart|WorkingDirectory' /etc/systemd/system/mcore-mcp-*.service /etc/systemd/system/mcore@kotli-engine.service.d/ 2>&1",
        "listening_sockets": "ss -tulpn | grep -E '8000|8080|8100|8200|8300|6333|18089|18090|18899' || echo 'No matching listeners'",
        "cf_engine_files": "ls -la /opt/mcore/AIS-ENG/engine",
    }
    sections = []
    for name, cmd in checks.items():
        sections.append(f"=== {name.upper()} ===\n{run_readonly(cmd)}")
    return "\n\n".join(sections)


def main() -> None:
    if not ACCOUNT_ID or not API_TOKEN:
        print("ERROR: Export CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_API_TOKEN first.", file=sys.stderr)
        sys.exit(1)

    system_prompt = PROMPT_FILE.read_text(encoding="utf-8")
    audit_snapshot = collect_readonly_snapshot()

    url = f"https://api.cloudflare.com/client/v4/accounts/{ACCOUNT_ID}/ai/run/{MODEL}"
    payload = json.dumps({
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": f"Execute Phase 1 & Phase 2 analysis on this live read-only snapshot:\n\n{audit_snapshot}"},
        ],
        "temperature": 0.1,
        "max_tokens": 2048,
    }).encode("utf-8")

    req = urllib.request.Request(
        url,
        data=payload,
        headers={
            "Authorization": f"Bearer {API_TOKEN}",
            "Content-Type": "application/json",
        },
        method="POST",
    )

    with urllib.request.urlopen(req, timeout=60) as resp:
        data = json.loads(resp.read().decode("utf-8"))

    result_text = data.get("result", {}).get("response", json.dumps(data, indent=2))
    OUTPUT_FILE.write_text(result_text, encoding="utf-8")
    print(result_text)
    print(f"\n[Saved audit output to {OUTPUT_FILE}]")


if __name__ == "__main__":
    main()
