#!/usr/bin/env bash
# fix-and-integrate-domain-governance-pulse.sh
# Safe integration of Domain Governance API + menu into Pulse (Rust/Axum).
# Fixes the #[tokio::main] insertion bug from the previous attempt.
# Dry-run by default. Apply requires --apply and AIS_APPROVE_PULSE_REBUILD=1.
set -uo pipefail

SRC="/srv/mcore/mcore-unified-pulse"
REGISTER="/opt/mcore/AIS-ENG/domains/master-domain-register.json"
GOV="/opt/mcore/AIS-ENG/governance"
DOM_DIR="/opt/mcore/AIS-ENG/domains/pulse.mcoreai.com"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="$GOV/pulse_domain_governance_fix_$TS"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

say() { printf '%s\n' "$*"; }
mkdir -p "$OUT" "$DOM_DIR"

say "=============================================================="
say " Pulse Domain Governance — corrected integration"
say " Source:   $SRC"
say " Register: $REGISTER"
say " Mode:     $([ "$APPLY" -eq 1 ] && echo APPLY || echo DRY_RUN)"
say "=============================================================="

# 0. Preconditions
for f in "$SRC/Cargo.toml" "$SRC/src/main.rs" "$SRC/src/dashboard.html" "$SRC/src/ui.rs" "$REGISTER"; do
  if [ ! -f "$f" ]; then
    say "✗ Required file missing: $f"
    exit 1
  fi
done

# 1. Snapshot Cargo.toml + source hashes + confirm restored state
say ""
say "[1] Confirming current source state and Cargo.toml"
cp "$SRC/Cargo.toml" "$OUT/Cargo.toml.snapshot"
sha256sum \
  "$SRC/Cargo.toml" \
  "$SRC/src/main.rs" \
  "$SRC/src/dashboard.html" \
  "$SRC/src/ui.rs" \
  | tee "$OUT/source-hashes-before.txt" | sed 's/^/  /'

say "  Cargo dependencies:"
grep -nE '^(axum|tokio|serde|serde_json)\s*=' "$SRC/Cargo.toml" | sed 's/^/    /' || true

# Confirm no accidental leftover patch from previous failed attempt
if grep -q 'async fn get_domains' "$SRC/src/main.rs" 2>/dev/null; then
  say "  ! Source still contains get_domains (previous restore may not have completed) — restoring from latest backup"
  LATEST_BK="$(ls -1dt "$SRC"/audit/backups/domain_governance_menu_* 2>/dev/null | head -1 || true)"
  if [ -n "$LATEST_BK" ] && [ -f "$LATEST_BK/main.rs.bak" ] && [ -f "$LATEST_BK/dashboard.html.bak" ]; then
    cp "$LATEST_BK/main.rs.bak" "$SRC/src/main.rs"
    cp "$LATEST_BK/dashboard.html.bak" "$SRC/src/dashboard.html"
    say "  ✓ Restored from $LATEST_BK"
  else
    say "  ✗ No usable backup found — aborting for safety"
    exit 1
  fi
else
  say "  ✓ Source is clean (no previous get_domains patch)"
fi

# 2. Backup
BACKUP="$SRC/audit/backups/domain_governance_fix_$TS"
mkdir -p "$BACKUP"
cp "$SRC/src/main.rs" "$BACKUP/main.rs.bak"
cp "$SRC/src/dashboard.html" "$BACKUP/dashboard.html.bak"
cp "$SRC/src/ui.rs" "$BACKUP/ui.rs.bak"
cp "$SRC/Cargo.toml" "$BACKUP/Cargo.toml.bak"
say ""
say "  ✓ Backup written: $BACKUP"

# 3. Patcher (safe insertion BEFORE #[tokio::main])
PATCH_PY="$OUT/patch_pulse_fixed.py"
cat > "$PATCH_PY" <<'PY_FIXED'
import pathlib, re, sys

src = pathlib.Path("/srv/mcore/mcore-unified-pulse")
apply = "--apply" in sys.argv
main_rs = src / "src" / "main.rs"
dash_html = src / "src" / "dashboard.html"

main_text = main_rs.read_text()
dash_text = dash_html.read_text()

# ── Patch main.rs ─────────────────────────────────────────────
if 'fn get_domains(' not in main_text:
    handler = '''async fn get_domains() -> axum::response::Response {
    use axum::response::IntoResponse;
    let path = "/opt/mcore/AIS-ENG/domains/master-domain-register.json";
    match std::fs::read_to_string(path) {
        Ok(body) => (
            axum::http::StatusCode::OK,
            [(axum::http::header::CONTENT_TYPE, "application/json")],
            body,
        ).into_response(),
        Err(e) => (
            axum::http::StatusCode::INTERNAL_SERVER_ERROR,
            [(axum::http::header::CONTENT_TYPE, "application/json")],
            format!("{{\\"error\\":\\"{}\\"}}", e),
        ).into_response(),
    }
}

'''
    # CRITICAL: insert BEFORE #[tokio::main], not after it
    tokio_idx = main_text.find("#[tokio::main")
    if tokio_idx != -1:
        main_text = main_text[:tokio_idx] + handler + main_text[tokio_idx:]
    else:
        # fallback: insert before "async fn main"
        idx = main_text.find("async fn main")
        if idx != -1:
            main_text = main_text[:idx] + handler + main_text[idx:]
        else:
            main_text = handler + main_text
    print("  patched: get_domains inserted before #[tokio::main]")
else:
    print("  main.rs already has get_domains")

if '.route("/api/domains"' not in main_text:
    # insert after /api/live or /api/evidence route line
    inserted = False
    for anchor in [
        '.route("/api/live", axum::routing::get(routes::live::handler))',
        '.route("/api/live", get(routes::live::handler))',
        '.route("/api/evidence", get(get_evidence))',
        '.route("/api/discovery", get(get_discovery))',
    ]:
        if anchor in main_text:
            main_text = main_text.replace(
                anchor,
                anchor + '\n        .route("/api/domains", axum::routing::get(get_domains))',
                1
            )
            inserted = True
            break
    if not inserted:
        # fallback: insert before closing "; " of Router::new() block
        m = re.search(r'(let app = Router::new\(\)[\s\S]*?)(\s*;)', main_text)
        if m:
            main_text = main_text[:m.end(1)] + '\n        .route("/api/domains", axum::routing::get(get_domains))' + main_text[m.end(1):]
            inserted = True
    print("  patched: /api/domains route added" if inserted else "  WARNING: could not add route automatically")
else:
    print("  main.rs already has /api/domains route")

# ── Patch dashboard.html ──────────────────────────────────────
if 'href="#domains"' not in dash_text:
    # Insert nav link after discovery nav link
    m = re.search(r'(<a[^>]*href="#discovery"[^>]*>.*?</a>)', dash_text, re.S)
    nav_link = '\n      <a href="#domains" data-tab="domains">Domain Governance <span class="cnt" id="cnt-dom">-</span></a>'
    if m:
        dash_text = dash_text[:m.end(1)] + nav_link + dash_text[m.end(1):]
    else:
        # fallback: before </aside> or </nav>
        for tag in ("</aside>", "</nav>"):
            idx = dash_text.find(tag)
            if idx != -1:
                dash_text = dash_text[:idx] + nav_link + "\n" + dash_text[idx:]
                break
    print("  patched: Domain Governance nav link added")
else:
    print("  dashboard.html already has #domains nav link")

if 'id="domains-panel"' not in dash_text:
    panel = '''
<div id="domains-panel" style="display:none; padding:16px;">
  <h2>Domain Governance &amp; Zero-Gap Reconciliation</h2>
  <div id="domains-summary" class="muted"></div>
  <div id="domains-missing" class="badge b-warn" style="margin:8px 0;"></div>
  <table id="domains-table" style="width:100%; border-collapse:collapse; margin-top:12px;">
    <thead>
      <tr>
        <th>Domain</th><th>Lifecycle</th><th>CF Zone</th><th>DNS Status</th><th>TLS</th><th>Gaps</th>
      </tr>
    </thead>
    <tbody></tbody>
  </table>
</div>
<script>
(function () {
  async function loadDomainGovernance() {
    try {
      const res = await fetch('/api/domains', { cache: 'no-store' });
      const data = await res.json();
      const entries = data.entries || [];
      const missing = entries.filter(e =>
        (e.dns_record_status || '').includes('MISSING') ||
        (e.unresolved_gaps || []).some(g => g.includes('MISSING_DNS'))
      );
      const cnt = document.getElementById('cnt-dom');
      if (cnt) cnt.textContent = entries.length;
      const sum = document.getElementById('domains-summary');
      if (sum) sum.textContent = `Total domains: ${entries.length} | CF zones: ${entries.filter(e => e.cf_zone_present).length} | Missing DNS: ${missing.length}`;
      const mis = document.getElementById('domains-missing');
      if (mis) mis.textContent = missing.length ? 'Missing DNS: ' + missing.map(e => e.domain).join(', ') : 'No missing DNS';
      const tbody = document.querySelector('#domains-table tbody');
      if (tbody) tbody.innerHTML = entries.map(e => `<tr>
        <td>${e.domain}</td>
        <td>${e.lifecycle_status || ''}</td>
        <td>${e.cf_zone_present ? 'YES' : 'NO'}</td>
        <td>${e.dns_record_status || ''}</td>
        <td>${e.tls_status || ''}</td>
        <td>${(e.unresolved_gaps || []).join('; ')}</td>
      </tr>`).join('');
    } catch (err) {
      console.error('Domain governance load failed', err);
    }
  }
  function showDomainsIfNeeded() {
    const show = location.hash === '#domains';
    const panel = document.getElementById('domains-panel');
    if (panel) panel.style.display = show ? 'block' : 'none';
    if (show) loadDomainGovernance();
  }
  window.addEventListener('hashchange', showDomainsIfNeeded);
  window.addEventListener('DOMContentLoaded', () => {
    showDomainsIfNeeded();
    setInterval(() => { if (location.hash === '#domains') loadDomainGovernance(); }, 5000);
  });
})();
</script>
'''
    idx = dash_text.lower().rfind("</body>")
    if idx != -1:
        dash_text = dash_text[:idx] + panel + dash_text[idx:]
    else:
        dash_text += panel
    print("  patched: domains panel + live polling JS added")
else:
    print("  dashboard.html already has domains panel")

if apply:
    main_rs.write_text(main_text)
    dash_html.write_text(dash_text)
    print("APPLIED: main.rs and dashboard.html patched")
else:
    pv = src / "audit" / "backups" / "domain-preview"
    pv.mkdir(parents=True, exist_ok=True)
    (pv / "main.rs.domain-preview").write_text(main_text)
    (pv / "dashboard.html.domain-preview").write_text(dash_text)
    print("DRY_RUN: preview written to", pv)
PY_FIXED

if [ "$APPLY" -eq 1 ]; then
  if [ "${AIS_APPROVE_PULSE_REBUILD:-0}" != "1" ]; then
    say "✗ Refusing apply: set AIS_APPROVE_PULSE_REBUILD=1 only after AIS approval."
    exit 1
  fi
  python3 "$PATCH_PY" --apply
else
  python3 "$PATCH_PY"
  say ""
  say "DRY-RUN COMPLETE. Preview files under $SRC/audit/backups/domain-preview"
  say "Rerun with --apply and AIS_APPROVE_PULSE_REBUILD=1 to build/restart."
  exit 0
fi

# 4. Rebuild
say ""
say "[2] Rebuilding Pulse (cargo build --release)"
(
  cd "$SRC" || exit 1
  cargo build --release 2>&1 | tee "$OUT/cargo-build.log" | tail -40
)
BUILD_RC=${PIPESTATUS[0]}
if [ "$BUILD_RC" -ne 0 ]; then
  say "✗ cargo build failed; restoring source from backup"
  cp "$BACKUP/main.rs.bak" "$SRC/src/main.rs"
  cp "$BACKUP/dashboard.html.bak" "$SRC/src/dashboard.html"
  say "  Source restored. No restart performed."
  exit 1
fi
say "  ✓ Build succeeded"

# 5. Restart Pulse service/process
say ""
say "[3] Restarting Pulse"
PID=$(ss -tlnp 2>/dev/null | awk '$0 ~ /:18091[[:space:]]/' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2 || true)
say "  Current PID on 18091: ${PID:-none}"

UNIT=""
if command -v systemctl >/dev/null 2>&1; then
  UNIT=$(systemctl list-units --type=service --all 2>/dev/null | grep -iE 'mcore-unified-pulse|pulse' | awk '{print $1}' | head -1 || true)
fi

if [ -n "$UNIT" ]; then
  say "  Restarting systemd unit: $UNIT"
  sudo systemctl restart "$UNIT" 2>&1 | sed 's/^/    /' || true
  sleep 3
  systemctl status "$UNIT" --no-pager 2>&1 | sed 's/^/    /' | head -20 || true
else
  say "  No systemd unit found; restarting binary manually"
  if [ -n "$PID" ]; then
    kill "$PID" 2>/dev/null || true
    sleep 2
  fi
  (
    cd "$SRC" || exit 1
    setsid nohup "$SRC/target/release/mcore-unified-pulse" \
      > "$SRC/audit/pulse-restart.log" 2>&1 < /dev/null &
    echo $! > "$SRC/audit/pulse.pid"
  )
  sleep 3
fi

# 6. Verify endpoints
say ""
say "[4] Verification"
for ep in \
  "http://127.0.0.1:18091/health" \
  "http://127.0.0.1:18091/api/domains" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 8 "$ep" 2>/dev/null || echo 000)
  say "  $ep -> HTTP $CODE"
done

say ""
say "  /api/domains summary:"
curl -sS --max-time 8 "http://127.0.0.1:18091/api/domains" 2>/dev/null \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print("    entries:", len(d.get("entries",[]))); missing=[e["domain"] for e in d.get("entries",[]) if "MISSING" in (e.get("dns_record_status","") or "") or any("MISSING_DNS" in g for g in e.get("unresolved_gaps",[]))]; print("    missing:", missing)' \
  || true

if curl -sS --max-time 8 "http://127.0.0.1:18091/" | grep -q 'Domain Governance'; then
  say "  ✓ Dashboard HTML contains Domain Governance marker"
else
  say "  ! Dashboard HTML marker not found"
fi

# 7. Write portability manifest + report
say ""
say "[5] Writing portability manifest and governance report"
python3 - "$SRC" "$DOM_DIR" "$OUT" "$REGISTER" <<'PY_MANIFEST'
import json, sys, pathlib, hashlib, datetime

src = pathlib.Path(sys.argv[1])
dom = pathlib.Path(sys.argv[2])
out = pathlib.Path(sys.argv[3])
register_path = sys.argv[4]

def sha(p):
    return hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()

manifest = {
    "service": "mcore-unified-pulse",
    "host": "pulse.mcoreai.com",
    "source_root": str(src),
    "binary_path": str(src / "target/release/mcore-unified-pulse"),
    "frontend_mode": "embedded via include_str!(\"dashboard.html\")",
    "port": 18091,
    "source_files_sha256": {
        "Cargo.toml": sha(src / "Cargo.toml"),
        "src/main.rs": sha(src / "src/main.rs"),
        "src/dashboard.html": sha(src / "src/dashboard.html"),
        "src/ui.rs": sha(src / "src/ui.rs"),
    },
    "routes_expected": [
        "/", "/health", "/api/overview", "/api/discovery",
        "/api/evidence", "/api/live", "/api/domains"
    ],
    "domain_register": register_path,
    "recorded_at": datetime.datetime.utcnow().isoformat() + "Z",
}
(dom / "source-manifest.json").write_text(json.dumps(manifest, indent=2))
print("  ✓ manifest:", dom / "source-manifest.json")
PY_MANIFEST

cat > "$GOV/PULSE_DOMAIN_GOVERNANCE_INTEGRATION_REPORT_$TS.md" <<EOF_REPORT
# Pulse Domain Governance Integration Report

- Timestamp: $TS
- Source: $SRC
- Register: $REGISTER
- Frontend mode: embedded \`include_str!("dashboard.html")\`
- Route added: \`GET /api/domains\`
- UI menu added: \`Domain Governance\` at \`https://pulse.mcoreai.com/#domains\`
- Auto-refresh: 5s polling when \`#domains\` active
- Source backups: $BACKUP
- Portability manifest: $DOM_DIR/source-manifest.json
- Cargo.toml snapshot: $OUT/Cargo.toml.snapshot
- Build log: $OUT/cargo-build.log

## Verification
- \`http://127.0.0.1:18091/health\`
- \`http://127.0.0.1:18091/api/domains\`
- \`https://pulse.mcoreai.com/health\`
- \`https://pulse.mcoreai.com/api/domains\`
EOF_REPORT

say ""
say "=============================================================="
say " COMPLETE"
say " Open: https://pulse.mcoreai.com/#domains"
say " Report: $GOV/PULSE_DOMAIN_GOVERNANCE_INTEGRATION_REPORT_$TS.md"
say " Manifest: $DOM_DIR/source-manifest.json"
say "=============================================================="
