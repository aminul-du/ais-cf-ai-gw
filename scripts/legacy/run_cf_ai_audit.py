#!/usr/bin/env python3
import json
import subprocess
from pathlib import Path

COMMANDS = {
    "paths_and_symlinks": "ls -ld /opt/mcore /srv/mcore 2>&1; readlink -f /srv/mcore 2>&1",
    "frontend_5176_5177": "ls -la /opt/mcore/trust-engine-demo /opt/mcore/mcore-aisec-defense/frontend 2>&1",
    "rust_mcp_tree": "ls -la /opt/mcore/AIS-kotliEngine/rust-mcp && cat /opt/mcore/AIS-kotliEngine/rust-mcp/Cargo.toml",
    "systemd_units": "grep -rnE 'EnvironmentFile|ExecStart|WorkingDirectory' /etc/systemd/system/mcore-*.service /etc/systemd/system/mcore@*.service.d/ 2>&1",
    "listening_sockets": "ss -tulpn | grep -E '5176|5177|8000|8080|8100|8200|8300|6333|18088|18089|18090|18899' || echo 'No matching listeners'",
}

def main() -> None:
    snap = []
    for k, cmd in COMMANDS.items():
        res = subprocess.run(cmd, shell=True, text=True, capture_output=True, timeout=15)
        snap.append(f"=== {k.upper()} ===\n{(res.stdout + res.stderr).strip()}")
    report_input = (
        "Perform a strictly READ-ONLY zero-gap audit of MCORE-FDR-AIS-001 and output a conflict-free "
        "Quick-Fix plan for ports 5176, 5177, 8080, 8300, 18089, and 18090 without touching cloudflared.service "
        "or ports 8000, 8100, 18088:\n\n" + "\n\n".join(snap)
    )
    subprocess.run(["cf_ask", "zero-gap-audit", report_input], check=True)

if __name__ == "__main__":
    main()
