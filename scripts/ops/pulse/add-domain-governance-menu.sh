#!/usr/bin/env bash
# add-domain-governance-menu.sh
# Adds Domain Governance menu + API to Pulse (Rust/Axum).
# Default: DRY-RUN (prints patch plan, no writes).
# Apply:   AIS_APPROVE_PULSE_REBUILD=1 bash ... --apply
set -uo pipefail

PULSE_PORT=18091
REGISTER="/opt/mcore/AIS-ENG/domains/master-domain-register.json"
DNS_DOC="/opt/mcore/AIS-ENG/governance/DNS_REQUIRED_RECORDS_v1.1.0.md"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

say() { printf '%s\n' "$*"; }

say "=== Pulse Domain Governance menu patch ==="
say "Register: $REGISTER"
say "Mode: $([ "$APPLY" -eq 1 ] && echo APPLY || echo DRY_RUN)"

if [ ! -f "$REGISTER" ]; then
  say "✗ Missing $REGISTER — run bootstrap-domain-governance-v1.1.sh first"
  exit 1
fi

# Auto-discover source root (adjust if discovery script shows another path)
SRC="${PULSE_SRC:-}"
if [ -z "$SRC" ]; then
  for c in \
    /opt/mcore/unified-pulse \
    /opt/mcore/pulse \
    /opt/mcore/AIS-ENG/unified-pulse \
    /opt/mcore/AIS-ENG/nodes/pulse \
    /opt/mcore/mcore-unified-pulse; do
    if [ -f "$c/Cargo.toml" ]; then SRC="$c"; break; fi
  done
fi
if [ -z "$SRC" ]; then
  say "✗ Pulse source root not found. Run discover-pulse-ui-source.sh and set PULSE_SRC=/path"
  exit 1
fi
say "Source root: $SRC"

BACKUP="$SRC/.backups/pulse-domain-menu-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP"

# 1. Proposed backend endpoint snippet
cat > "$BACKUP/DOMAIN_API_SNIPPET.rs" <<'EOF_RS'
// Add to Pulse Axum router:
//
// async fn api_domains() -> impl IntoResponse {
//     match tokio::fs::read_to_string("/opt/mcore/AIS-ENG/domains/master-domain-register.json").await {
//         Ok(s) => (StatusCode::OK, [(header::CONTENT_TYPE, "application/json")], s),
//         Err(_) => (StatusCode::NOT_FOUND, [(header::CONTENT_TYPE, "application/json")], "{\"error\":\"register missing\"}".to_string()),
//     }
// }
//
// .route("/api/domains", get(api_domains))
EOF_RS

# 2. Proposed UI sidebar + view snippet
cat > "$BACKUP/DOMAIN_MENU_SNIPPET.html" <<'EOF_HTML'
<!-- Sidebar button -->
<button class="nav-item" data-route="domains" onclick="location.hash='#domains'">
  Domain Governance <span class="badge" id="badge-domains">25</span>
</button>

<!-- Route panel (hidden unless #domains) -->
<section id="view-domains" class="view" hidden>
  <h2>Domain Governance & Zero-Gap Reconciliation</h2>
  <div id="domain-summary" class="kpi-row"></div>
  <div id="missing-dns" class="alert"></div>
  <table id="domain-table">
    <thead>
      <tr><th>Domain</th><th>Lifecycle</th><th>CF Zone</th><th>DNS</th><th>TLS</th><th>Gaps</th></tr>
    </thead>
    <tbody></tbody>
  </table>
</section>

<script>
async function loadDomains() {
  const res = await fetch('/api/domains');
  const data = await res.json();
  const entries = data.entries || [];
  const missing = entries.filter(e => (e.dns_record_status || '').includes('MISSING') || (e.unresolved_gaps || []).some(g => g.includes('MISSING_DNS')));
  document.getElementById('badge-domains').textContent = entries.length;
  document.getElementById('domain-summary').textContent =
    `Total: ${entries.length} | CF zones: ${entries.filter(e=>e.cf_zone_present).length} | Missing DNS: ${missing.length}`;
  document.getElementById('missing-dns').innerHTML =
    '<strong>Missing DNS:</strong> ' + (missing.map(e=>e.domain).join(', ') || 'none');
  const tbody = document.querySelector('#domain-table tbody');
  tbody.innerHTML = entries.map(e => `
    <tr>
      <td>${e.domain}</td>
      <td>${e.lifecycle_status || ''}</td>
      <td>${e.cf_zone_present ? 'YES' : 'NO'}</td>
      <td>${e.dns_record_status || ''}</td>
      <td>${e.tls_status || ''}</td>
      <td>${(e.unresolved_gaps || []).join('; ')}</td>
    </tr>`).join('');
}
window.addEventListener('hashchange', () => {
  const show = location.hash === '#domains';
  document.getElementById('view-domains').hidden = !show;
  if (show) loadDomains();
});
setInterval(() => { if (location.hash === '#domains') loadDomains(); }, 5000);
</script>
EOF_HTML

say ""
say "[1] Snippets written to backup dir for review:"
say "  $BACKUP/DOMAIN_API_SNIPPET.rs"
say "  $BACKUP/DOMAIN_MENU_SNIPPET.html"

if [ "$APPLY" -ne 1 ]; then
  say ""
  say "DRY-RUN COMPLETE. No source files modified."
  say "Next: inspect discovered source; then run with --apply and AIS_APPROVE_PULSE_REBUILD=1."
  exit 0
fi

if [ "${AIS_APPROVE_PULSE_REBUILD:-0}" != "1" ]; then
  say "✗ Refusing apply: set AIS_APPROVE_PULSE_REBUILD=1 only after AIS approval."
  exit 1
fi

# Backup source files
find "$SRC" -maxdepth 3 -type f \( -name "*.rs" -o -name "*.html" -o -name "*.js" \) \
  -exec cp --parents {} "$BACKUP/" \; 2>/dev/null || true

say "Backup created at: $BACKUP"
say "Manual/assisted patch required unless source markers match. See snippets."
say "Do not rebuild until diff reviewed."
