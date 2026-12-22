#!/usr/bin/env bash
# integrate-domain-governance-into-pulse.sh
# Adds Domain Governance API + UI menu to Pulse (Rust/Axum, embedded dashboard.html)
# Dry-run by default. Apply only with --apply and AIS_APPROVE_PULSE_REBUILD=1.
set -uo pipefail

SRC="/srv/mcore/mcore-unified-pulse"
REGISTER="/opt/mcore/AIS-ENG/domains/master-domain-register.json"
GOV="/opt/mcore/AIS-ENG/governance"
DOM_DIR="/opt/mcore/AIS-ENG/domains/pulse.mcoreai.com"
TS="$(date -u +%Y%m%d-%H%M%S)"
OUT="$GOV/pulse_domain_menu_integration_$TS"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

say() { printf '%s\n' "$*"; }
mkdir -p "$OUT" "$DOM_DIR"

say "=============================================================="
say " Pulse Domain Governance integration"
say " Source: $SRC"
say " Register: $REGISTER"
say " Mode: $([ "$APPLY" -eq 1 ] && echo APPLY || echo DRY_RUN)"
say "=============================================================="

if [ ! -f "$SRC/Cargo.toml" ] || [ ! -f "$SRC/src/main.rs" ] || [ ! -f "$SRC/src/dashboard.html" ]; then
  say "✗ Required Pulse source files missing under $SRC"
  exit 1
fi
if [ ! -f "$REGISTER" ]; then
  say "✗ Missing $REGISTER — run bootstrap-domain-governance-v1.1.sh first"
  exit 1
fi

# 1. Confirm Cargo.toml and source hashes
say ""
say "[1] Confirming Cargo.toml and source state"
cp "$SRC/Cargo.toml" "$OUT/Cargo.toml.snapshot"
sha256sum "$SRC/Cargo.toml" "$SRC/src/main.rs" "$SRC/src/dashboard.html" "$SRC/src/ui.rs" \
  > "$OUT/source-hashes-before.txt"
sed 's/^/  /' "$OUT/source-hashes-before.txt"

say "  Cargo.toml dependency check (axum/tokio/serde_json):"
grep -nE '^(axum|tokio|serde|serde_json)\s*=' "$SRC/Cargo.toml" | sed 's/^/    /' || true

# 2. Backup
BACKUP="$SRC/audit/backups/domain_governance_menu_$TS"
mkdir -p "$BACKUP"
cp "$SRC/src/main.rs" "$BACKUP/main.rs.bak"
cp "$SRC/src/dashboard.html" "$BACKUP/dashboard.html.bak"
cp "$SRC/src/ui.rs" "$BACKUP/ui.rs.bak" 2>/dev/null || true
cp "$SRC/Cargo.toml" "$BACKUP/Cargo.toml.bak"
say ""
say "  ✓ Backup written: $BACKUP"

# 3. Dry-run patch preview (and actual apply if approved)
PATCH_PY="$OUT/patch_pulse.py"
cat > "$PATCH_PY" <<'PY_PATCH'
import pathlib, sys, re

src = pathlib.Path("/srv/mcore/mcore-unified-pulse")
apply = "--apply" in sys.argv

main_rs = src / "src" / "main.rs"
dash_html = src / "src" / "dashboard.html"

main_text = main_rs.read_text()
dash_text = dash_html.read_text()

# --- Patch main.rs ---
if '.route("/api/domains"' not in main_text:
    handler = '''
async fn get_domains() -> impl axum::response::IntoResponse {
    let path = "/opt/mcore/AIS-ENG/domains/master-domain-register.json";
    match std::fs::read_to_string(path) {
        Ok(body) => (
            axum::http::StatusCode::OK,
            [(axum::http::header::CONTENT_TYPE, "application/json")],
            body,
        ),
        Err(e) => (
            axum::http::StatusCode::INTERNAL_SERVER_ERROR,
            [(axum::http::header::CONTENT_TYPE, "application/json")],
            format!("{{\\"error\\":\\"{}\\"}}", e),
        ),
    }
}
'''
    # Insert handler before "async fn main" or before first fn get_
    marker = "async fn main"
    if marker in main_text:
        main_text = main_text.replace(marker, handler + "\n" + marker, 1)
    else:
        main_text = handler + "\n" + main_text

    # Add route after /api/live route line or after Router::new
    route_line = '        .route("/api/live", axum::routing::get(routes::live::handler))'
    if route_line in main_text:
        main_text = main_text.replace(
            route_line,
            route_line + '\n        .route("/api/domains", get(get_domains))',
            1
        )
    else:
        # fallback: insert before last semicolon of Router block
        m = re.search(r'(let app = Router::new\(\)[\s\S]*?)(\s*;)', main_text)
        if m:
            main_text = main_text[:m.end(1)] + '\n        .route("/api/domains", get(get_domains))' + main_text[m.end(1):]
        else:
            print("WARNING: could not locate Router builder to add /api/domains route")
else:
    print("main.rs already contains /api/domains")

# --- Patch dashboard.html ---
if 'href="#domains"' not in dash_text:
    # Insert sidebar link after discovery link
    disc_link_pattern = re.compile(r'(<a[^>]*href="#discovery"[^>]*>.*?</a>)', re.S)
    m = disc_link_pattern.search(dash_text)
    new_link = '\n      <a href="#domains" data-tab="domains">Domain Governance <span class="cnt" id="cnt-dom">-</span></a>'
    if m:
        dash_text = dash_text[:m.end(1)] + new_link + dash_text[m.end(1):]
    else:
        # fallback: insert before closing </nav> or first </aside>
        for tag in ("</nav>", "</aside>"):
            idx = dash_text.find(tag)
            if idx != -1:
                dash_text = dash_text[:idx] + new_link + "\n" + dash_text[idx:]
                break
else:
    print("dashboard.html already contains #domains link")

if 'id="domains-panel"' not in dash_text:
    panel_and_js = '''
<div id="domains-panel" style="display:none; padding:16px;">
  <h2>Domain Governance &amp; Zero-Gap Reconciliation</h2>
  <div id="domains-summary" class="muted"></div>
  <div id="domains-missing" class="badge b-warn"></div>
  <table id="domains-table" style="width:100%; border-collapse:collapse; margin-top:12px;">
    <thead><tr><th>Domain</th><th>Lifecycle</th><th>CF Zone</th><th>DNS Status</th><th>TLS</th><th>Gaps</th></tr></thead>
    <tbody></tbody>
  </table>
</div>
<script>
async function loadDomainGovernance() {
  try {
    const res = await fetch('/api/domains');
    const data = await res.json();
    const entries = data.entries || [];
    const missing = entries.filter(e => (e.dns_record_status||'').includes('MISSING') || (e.unresolved_gaps||[]).some(g=>g.includes('MISSING_DNS')));
    const cnt = document.getElementById('cnt-dom');
    if (cnt) cnt.textContent = entries.length;
    const sum = document.getElementById('domains-summary');
    if (sum) sum.textContent = `Total domains: ${entries.length} | CF zones: ${entries.filter(e=>e.cf_zone_present).length} | Missing DNS: ${missing.length}`;
    const mis = document.getElementById('domains-missing');
    if (mis) mis.textContent = missing.length ? 'Missing DNS: ' + missing.map(e=>e.domain).join(', ') : 'No missing DNS';
    const tbody = document.querySelector('#domains-table tbody');
    if (tbody) tbody.innerHTML = entries.map(e => `<tr><td>${e.domain}</td><td>${e.lifecycle_status||''}</td><td>${e.cf_zone_present?'YES':'NO'}</td><td>${e.dns_record_status||''}</td><td>${e.tls_status||''}</td><td>${(e.unresolved_gaps||[]).join('; ')}</td></tr>`).join('');
  } catch (err) {
    console.error('Domain governance load failed', err);
  }
}
function showDomainPanelIfNeeded() {
  const show = location.hash === '#domains' || location.hash === '#domain';
  const panel = document.getElementById('domains-panel');
  if (panel) panel.style.display = show ? 'block' : 'none';
  if (show) loadDomainGovernance();
}
window.addEventListener('hashchange', showDomainPanelIfNeeded);
window.addEventListener('DOMContentLoaded', () => {
  showDomainPanelIfNeeded();
  setInterval(() => { if (location.hash === '#domains') loadDomainGovernance(); }, 5000);
});
</script>
'''
    idx = dash_text.lower().rfind("</body>")
    if idx != -1:
        dash_text = dash_text[:idx] + panel_and_js + dash_text[idx:]
    else:
        dash_text += panel_and_js
else:
    print("dashboard.html already contains domains-panel")

if apply:
    main_rs.write_text(main_text)
    dash_html.write_text(dash_text)
    print("APPLIED: main.rs and dashboard.html patched")
else:
    # write preview files into OUT
    out_dir = pathlib.Path(sys.argv[-1]) if False else None
    print("DRY_RUN: preview ready (not written to source)")
    # Save previews next to script
    pv = src / "audit" / "backups"
    pv.mkdir(parents=True, exist_ok=True)
    (pv / "main.rs.domain-preview").write_text(main_text)
    (pv / "dashboard.html.domain-preview").write_text(dash_text)
    print("Preview files written under", pv)
PY_PATCH

if [ "$APPLY" -eq 1 ]; then
  if [ "${AIS_APPROVE_PULSE_REBUILD:-0}" != "1" ]; then
    say "✗ Refusing apply: set AIS_APPROVE_PULSE_REBUILD=1 after AIS approval."
    exit 1
  fi
  python3 "$PATCH_PY" --apply
else
  python3 "$PATCH_PY"
  say ""
  say "DRY-RUN COMPLETE. Inspect preview files, then rerun with --apply and AIS_APPROVE_PULSE_REBUILD=1."
  exit 0
fi

# 4. Rebuild
say ""
say "[2] Rebuilding Pulse (cargo build --release)"
(
  cd "$SRC" || exit 1
  cargo build --release 2>&1 | tee "$OUT/cargo-build.log" | tail -30
)
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
  say "✗ cargo build failed; restoring backups"
  cp "$BACKUP/main.rs.bak" "$SRC/src/main.rs"
  cp "$BACKUP/dashboard.html.bak" "$SRC/src/dashboard.html"
  exit 1
fi

# 5. Restart service (systemd or PID 269 fallback)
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
  [ -n "$PID" ] && kill "$PID" 2>/dev/null || true
  sleep 2
  (
    cd "$SRC" || exit 1
    setsid nohup ./target/release/mcore-unified-pulse > "$SRC/audit/pulse-restart.log" 2>&1 < /dev/null &
    echo $! > "$SRC/audit/pulse.pid"
  )
  sleep 3
fi

# 6. Verify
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
curl -sS --max-time 8 "http://127.0.0.1:18091/api/domains" | python3 -c 'import sys,json; d=json.load(sys.stdin); print("entries:", len(d.get("entries",[])))' 2>/dev/null | sed 's/^/    /' || true

if curl -sS --max-time 8 "http://127.0.0.1:18091/" | grep -q 'Domain Governance'; then
  say "  ✓ Domain Governance marker present in served dashboard HTML"
else
  say "  ! Marker not found in served HTML — check binary or cache"
fi

# 7. Portability manifest
say ""
say "[5] Writing portability/source manifest"
python3 - "$SRC" "$DOM_DIR" <<'PY_MANIFEST'
import json, sys, pathlib, hashlib, datetime, subprocess
src = pathlib.Path(sys.argv[1])
dom = pathlib.Path(sys.argv[2])
def sha(p):
    return hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()
manifest = {
    "service": "mcore-unified-pulse",
    "host": "pulse.mcoreai.com",
    "source_root": str(src),
    "binary_path": str(src/"target/release/mcore-unified-pulse"),
    "frontend_mode": "embedded include_str!(\"dashboard.html\")",
    "ui_files": {
        "src/main.rs": sha(src/"src/main.rs"),
        "src/dashboard.html": sha(src/"src/dashboard.html"),
        "src/ui.rs": sha(src/"src/ui.rs"),
        "Cargo.toml": sha(src/"Cargo.toml")
    },
    "routes_expected": ["/", "/health", "/api/overview", "/api/discovery", "/api/evidence", "/api/live", "/api/domains"],
    "domain_register": "/opt/mcore/AIS-ENG/domains/master-domain-register.json",
    "port": 18091,
    "systemd_or_manual": "see governance",
    "recorded_at": datetime.datetime.utcnow().isoformat() + "Z"
}
(dom/"source-manifest.json").write_text(json.dumps(manifest, indent=2))
print("  ✓ manifest written:", dom/"source-manifest.json")
PY_MANIFEST

say ""
say "=============================================================="
say " INTEGRATION COMPLETE"
say " Open: https://pulse.mcoreai.com/#domains"
say " UI now auto-polls /api/domains every 5s when #domains is active."
say "=============================================================="
