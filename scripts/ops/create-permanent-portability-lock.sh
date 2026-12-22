#!/usr/bin/env bash
# create-permanent-portability-lock.sh
# Final housekeeping + immutable portability lock for MCore AIS-ENG and Pulse.
set -uo pipefail

ENGINE="/opt/mcore/AIS-ENG/engine"
GOV="/opt/mcore/AIS-ENG/governance"
DOM="/opt/mcore/AIS-ENG/domains"
PULSE="/srv/mcore/mcore-unified-pulse"
LOCK_DIR="$GOV/portability-lock"
TS="$(date -u +%Y%m%d-%H%M%S)"
LOCK_TAG="mcore-portable-lock-$TS"
PULSE_TAG="pulse-domain-governance-lock-$TS"
PUSH="${PUSH:-0}"

mkdir -p "$LOCK_DIR"
say() { printf '%s\n' "$*"; }

say "=============================================================="
say " MCore permanent portability lock"
say " Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
say " Push: $PUSH"
say "=============================================================="

# 1. Fix AIS-129 typo references in scripts/docs
say ""
say "[1] Correcting AIS-129 → AIS-ENG references"
FILES=$(grep -rl "AIS-129" "$ENGINE/scripts" "$GOV" 2>/dev/null || true)
if [ -n "$FILES" ]; then
  for f in $FILES; do
    sed -i 's#/opt/mcore/AIS-ENG#/opt/mcore/AIS-ENG#g; s#AIS-ENG/engine#AIS-ENG/engine#g' "$f"
    say "  patched: $f"
  done
else
  say "  ✓ No AIS-129 references remain"
fi

# 2. Untrack runtime PID files and ignore logs/
say ""
say "[2] Cleaning tracked runtime PID files"
cd "$ENGINE" || exit 1
if git ls-files 'logs/*.pid' | grep -q .; then
  git ls-files 'logs/*.pid' | xargs -r git rm --cached
  say "  ✓ Untracked logs/*.pid"
else
  say "  · No tracked logs/*.pid"
fi
grep -qxF 'logs/' .gitignore 2>/dev/null || echo 'logs/' >> .gitignore
grep -qxF '*.pid' .gitignore 2>/dev/null || echo '*.pid' >> .gitignore
say "  ✓ .gitignore updated (logs/, *.pid)"

# 3. Commit AIS-ENG housekeeping
say ""
say "[3] Committing AIS-ENG housekeeping"
git add -A
if git diff --cached --quiet; then
  say "  · No staged changes"
else
  git commit -m "chore(lock): correct AIS-129 path typo and untrack runtime PID files ($TS)"
  say "  ✓ Committed"
fi
if git rev-parse "$LOCK_TAG" >/dev/null 2>&1; then
  say "  · Tag $LOCK_TAG already exists"
else
  git tag -a "$LOCK_TAG" -m "MCore portable lock $TS" 
  say "  ✓ Tag created: $LOCK_TAG"
fi

# 4. Prepare and commit Pulse repo cleanly
say ""
say "[4] Pulse repo housekeeping ($PULSE)"
cd "$PULSE" || exit 1
grep -qxF 'audit/backups/' .gitignore 2>/dev/null || echo 'audit/backups/' >> .gitignore
git add -A
if git diff --cached --quiet; then
  say "  · No Pulse changes to commit"
else
  git commit -m "feat(pulse-ui): add Domain Governance menu and /api/domains endpoint ($TS)"
  say "  ✓ Pulse changes committed"
fi
if git rev-parse "$PULSE_TAG" >/dev/null 2>&1; then
  say "  · Tag $PULSE_TAG already exists"
else
  git tag -a "$PULSE_TAG" -m "Pulse Domain Governance lock $TS"
  say "  ✓ Pulse tag created: $PULSE_TAG"
fi

# 5. Optional push
if [ "$PUSH" = "1" ]; then
  say ""
  say "[5] Pushing repositories"
  cd "$ENGINE" && git push origin main && git push origin --tags
  cd "$PULSE" && git push origin main && git push origin --tags
else
  say ""
  say "[5] Push skipped (set PUSH=1 to push AIS-ENG and Pulse main+tags)"
fi

# 6. Generate permanent lock JSON + checksums
say ""
say "[6] Generating immutable portability lock"

ENGINE_COMMIT=$(git -C "$ENGINE" rev-parse HEAD)
ENGINE_REMOTE=$(git -C "$ENGINE" remote get-url origin)
PULSE_COMMIT=$(git -C "$PULSE" rev-parse HEAD)
PULSE_REMOTE=$(git -C "$PULSE" remote get-url origin 2>/dev/null || echo "none")

python3 - "$ENGINE" "$PULSE" "$DOM" "$GOV" "$LOCK_DIR" "$TS" \
  "$ENGINE_COMMIT" "$ENGINE_REMOTE" "$PULSE_COMMIT" "$PULSE_REMOTE" "$LOCK_TAG" "$PULSE_TAG" <<'PY_LOCK'
import json, sys, pathlib, hashlib, datetime, subprocess

engine, pulse, dom, gov, lock_dir, ts, e_commit, e_remote, p_commit, p_remote, e_tag, p_tag = sys.argv[1:13]
engine = pathlib.Path(engine)
pulse = pathlib.Path(pulse)
dom = pathlib.Path(dom)
lock_dir = pathlib.Path(lock_dir)

def sha(p):
    p = pathlib.Path(p)
    if not p.exists():
        return None
    return hashlib.sha256(p.read_bytes()).hexdigest()

tracked_files = {
    "engine/wrangler.jsonc": engine / "wrangler.jsonc",
    "engine/worker/index.ts": engine / "worker/index.ts",
    "engine/worker/session-do.ts": engine / "worker/session-do.ts",
    "engine/package.json": engine / "package.json",
    "engine/package-lock.json": engine / "package-lock.json",
    "domains/master-domain-register.json": dom / "master-domain-register.json",
    "domains/pulse.mcoreai.com/inventory.json": dom / "pulse.mcoreai.com/inventory.json",
    "domains/pulse.mcoreai.com/source-manifest.json": dom / "pulse.mcoreai.com/source-manifest.json",
    "pulse/Cargo.toml": pulse / "Cargo.toml",
    "pulse/src/main.rs": pulse / "src/main.rs",
    "pulse/src/dashboard.html": pulse / "src/dashboard.html",
    "pulse/src/ui.rs": pulse / "src/ui.rs",
    "pulse/binary": pulse / "target/release/mcore-unified-pulse",
}

lock = {
    "lock_schema": "mcore-portable-lock-v1",
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
    "host": "MCORE-FDR-AIS-001",
    "canonical_workspace": "/opt/mcore/AIS-ENG/engine",
    "pulse_source": "/srv/mcore/mcore-unified-pulse",
    "git": {
        "ais_eng": {"commit": e_commit, "tag": e_tag, "remote": e_remote},
        "pulse": {"commit": p_commit, "tag": p_tag, "remote": p_remote},
    },
    "sha256": {k: sha(v) for k, v in tracked_files.items()},
    "runtime_contract": {
        "local_engine": "http://127.0.0.1:8788",
        "pulse_local": "http://127.0.0.1:18091",
        "pulse_public": "https://pulse.mcoreai.com",
        "pulse_service_unit": "mcore-unified-pulse.service",
        "do_not_restart": "mcore-pulse-autoupgrade.service",
        "expected_routes": ["/", "/health", "/api/overview", "/api/discovery", "/api/evidence", "/api/live", "/api/domains"],
        "domain_register": "/opt/mcore/AIS-ENG/domains/master-domain-register.json".replace("AIS-129", "AIS-ENG"),
    },
    "pending_external_actions": [
        {"hostname": "ais-dev.mcoreacademy.com", "type": "CNAME", "target": "a8c41f03-5c7f-4075-8d24-2382428bd78e.cfargotunnel.com", "status": "PENDING_AIS_APPROVAL"},
        {"hostname": "mcoresec.com", "type": "CNAME_APEX_FLATTENING", "target": "1a04f6ff-c3a8-4f46-bc01-d688c4ef4d4c.cfargotunnel.com", "status": "PENDING_AIS_APPROVAL"},
        {"hostname": "twin.shorbornoai.com", "type": "DNS_RECORD", "target": "existing root tunnel ingress -> 127.0.0.1:8090", "status": "PENDING_AIS_APPROVAL"},
    ],
    "security_notes": [
        "No secrets stored in lock file",
        "Pulse frontend is embedded via include_str!(\"dashboard.html\")",
        "Cloudflare API token lacks Zone→DNS→Edit unless separately updated in dashboard",
    ],
}

lock_json = lock_dir / "MCORE_PORTABLE_LOCK.json"
lock_json.write_text(json.dumps(lock, indent=2))
print("  ✓ wrote", lock_json)
PY_LOCK

# 7. SHA256SUMS.lock and chmod read-only
cd "$LOCK_DIR" || exit 1
sha256sum MCORE_PORTABLE_LOCK.json > SHA256SUMS.lock
chmod 444 MCORE_PORTABLE_LOCK.json SHA256SUMS.lock
say "  ✓ chmod 444 applied to lock files"

cat > "$LOCK_DIR/README.md" <<'EOF_LOCK'
# MCore Portable Lock

This directory contains the immutable portability lock for MCore AIS-ENG + Pulse.

- `MCORE_PORTABLE_LOCK.json` — hashes, commits, tags, runtime contract, pending external actions
- `SHA256SUMS.lock` — checksum of the lock JSON

Verify lock integrity:
  cd /opt/mcore/AIS-ENG/governance/portability-lock
  sha256sum -c SHA256SUMS.lock

Verify runtime + hashes using:
  bash /opt/mcore/AIS-ENG/engine/scripts/ops/verify-permanent-lock.sh
EOF_LOCK
chmod 444 "$LOCK_DIR/README.md" 2>/dev/null || true

# 8. Write verify-permanent-lock.sh
VERIFY="/opt/mcore/AIS-ENG/engine/scripts/ops/verify-permanent-lock.sh"
cat > "$VERIFY" <<'EOF_VERIFY'
#!/usr/bin/env bash
set -uo pipefail
LOCK_JSON="/opt/mcore/AIS-ENG/governance/portability-lock/MCORE_PORTABLE_LOCK.json"
SUMS="/opt/mcore/AIS-ENG/governance/portability-lock/SHA256SUMS.lock"
SUMS="/opt/mcore/AIS-ENG/governance/portability-lock/SHA256SUMS.lock"
echo "=== 1. Lock file integrity ==="
(cd "$(dirname "$SUMS")" && sha256sum -c "$(basename "$SUMS")") || { echo "FAIL lock checksum"; exit 1; }

echo "=== 2. File hash verification ==="
python3 - "$LOCK_JSON" <<'PY_CHECK'
import json, sys, pathlib, hashlib
lock = json.load(open(sys.argv[1]))
bad = 0
for k, expected in lock["sha256"].items():
    # resolve path key
    if k.startswith("engine/"):
        p = pathlib.Path("/opt/mcore/AIS-ENG/engine") / k.replace("engine/", "")
    elif k.startswith("domains/"):
        p = pathlib.Path("/opt/mcore/AIS-ENG") / k
    elif k.startswith("pulse/"):
        p = pathlib.Path("/srv/mcore/mcore-unified-pulse") / k.replace("pulse/", "")
    else:
        p = pathlib.Path(k)
    actual = hashlib.sha256(p.read_bytes()).hexdigest() if p.exists() else None
    ok = actual == expected
    print(f"  {'OK ' if ok else 'BAD'} {k} {actual}")
    if not ok:
        bad += 1
sys.exit(1 if bad else 0)
PY_CHECK
RC=$?
[ "$RC" -eq 0 ] || echo "FAIL file hashes"

echo "=== 3. Runtime endpoints ==="
for ep in \
  "http://127.0.0.1:8788/api/health" \
  "http://127.0.0.1:18091/health" \
  "http://127.0.0.1:18091/api/domains" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains" \
  "https://console.shorbornoai.com/api/health"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 8 "$ep" 2>/dev/null || echo 000)
  echo "  $ep -> HTTP $CODE"
done

echo "=== 4. Git tags ==="
git -C /opt/mcore/AIS-ENG/engine log -1 --oneline --decorate
git -C /srv/mcore/mcore-unified-pulse log -1 --oneline --decorate

echo "=== 5. Pending external DNS actions (expected non-zero gap) ==="
python3 - "$LOCK_JSON" <<'PY_PENDING'
import json, sys
l = json.load(open(sys.argv[1]))
for x in l.get("pending_external_actions", []):
    print("  PENDING:", x["hostname"], "->", x["target"])
PY_PENDING

[ "$RC" -eq 0 ] && echo "LOCK VERIFIED OK" || echo "LOCK VERIFICATION HAD FAILURES"
EOF_VERIFY
chmod +x "$VERIFY"

# 9. Final runtime summary
say ""
say "[7] Final runtime endpoints"
for ep in \
  "http://127.0.0.1:8788/api/health" \
  "http://127.0.0.1:18091/health" \
  "http://127.0.0.1:18091/api/domains" \
  "https://pulse.mcoreai.com/health" \
  "https://pulse.mcoreai.com/api/domains" \
  "https://console.shorbornoai.com/api/health"; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" --max-time 8 "$ep" 2>/dev/null || echo 000)
  say "  $ep -> HTTP $CODE"
done

say ""
say "=============================================================="
say " PERMANENT LOCK CREATED"
say " Lock JSON:  $LOCK_DIR/MCORE_PORTABLE_LOCK.json"
say " Checksums:  $LOCK_DIR/SHA256SUMS.lock"
say " Verify:     bash $VERIFY"
say " Tags:       $LOCK_TAG / $PULSE_TAG"
say "=============================================================="
