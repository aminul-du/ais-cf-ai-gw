#!/usr/bin/env bash
# fix-portability-lock-verifier.sh
# Fixes pulse/binary path resolution in lock verification and re-verifies lock.
set -uo pipefail

ENGINE="/opt/mcore/AIS-ENG/engine"
GOV="/opt/mcore/AIS-ENG/governance"
LOCK_DIR="$GOV/portability-lock"
VERIFY="$ENGINE/scripts/ops/verify-permanent-lock.sh"
CREATE="$ENGINE/scripts/ops/create-permanent-portability-lock.sh"
PULSE="/srv/mcore/mcore-unified-pulse"
PUSH="${PUSH:-0}"

say() { printf '%s\n' "$*"; }

say "=============================================================="
say " Fix portability lock verifier (pulse/binary path mapping)"
say "=============================================================="

if [ ! -f "$VERIFY" ]; then
  say "✗ Missing $VERIFY"
  exit 1
fi

# 1. Patch verify-permanent-lock.sh path resolver
say ""
say "[1] Patching $VERIFY"
python3 - "$VERIFY" <<'PY_PATCH'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()

old_block = '''    elif k.startswith("pulse/"):
        p = pathlib.Path("/srv/mcore/mcore-unified-pulse") / k.replace("pulse/", "")'''

new_block = '''    elif k == "pulse/binary":
        p = pathlib.Path("/srv/mcore/mcore-unified-pulse/target/release/mcore-unified-pulse")
    elif k.startswith("pulse/"):
        p = pathlib.Path("/srv/mcore/mcore-unified-pulse") / k.replace("pulse/", "")'''

if new_block in t:
    print("  ✓ verifier already patched")
elif old_block in t:
    t = t.replace(old_block, new_block, 1)
    p.write_text(t)
    print("  ✓ patched pulse/binary mapping in verifier")
else:
    # fallback: replace inside python heredoc
    if 'elif k.startswith("pulse/"):' in t:
        t = t.replace(
            'elif k.startswith("pulse/"):',
            'elif k == "pulse/binary":\n        p = pathlib.Path("/srv/mcore/mcore-unified-pulse/target/release/mcore-unified-pulse")\n    elif k.startswith("pulse/"):',
            1
        )
        p.write_text(t)
        print("  ✓ patched via fallback")
    else:
        print("  ! Could not locate pulse resolver block — inspect manually")
PY_PATCH

# 2. Also fix create script if it contains bad mapping (for future lock regeneration)
if [ -f "$CREATE" ]; then
  say ""
  say "[2] Checking $CREATE for consistent path mapping"
  if grep -q 'pulse / "target/release/mcore-unified-pulse"' "$CREATE"; then
    say "  ✓ create script records correct binary path"
  else
    say "  · create script does not use expected binary path literal — inspect if needed"
  fi
fi

# 3. Re-verify lock integrity and hashes
say ""
say "[3] Re-running lock verification"
cd "$LOCK_DIR" || exit 1
sha256sum -c SHA256SUMS.lock | sed 's/^/  /'
bash "$VERIFY"
VERIFY_RC=$?

# 4. Commit fixed verifier to AIS-ENG repo
say ""
say "[4] Committing verifier fix"
cd "$ENGINE" || exit 1
git add scripts/ops/verify-permanent-lock.sh
if git diff --cached --quiet; then
  say "  · No changes to commit"
else
  git commit -m "fix(ops): correct pulse/binary path in portability lock verifier"
  say "  ✓ Committed verifier fix"
fi

# 5. Optional push
if [ "$PUSH" = "1" ]; then
  say ""
  say "[5] Pushing AIS-ENG main and tags"
  git push -u origin main 2>&1 | sed 's/^/  /'
  git push origin --tags 2>&1 | sed 's/^/  /'
else
  say ""
  say "[5] Push skipped (set PUSH=1 to push)"
fi

say ""
say "=============================================================="
say " Verification result: $([ "$VERIFY_RC" -eq 0 ] && echo 'LOCK VERIFIED OK' || echo 'STILL HAS FAILURES')"
say " Lock JSON: $LOCK_DIR/MCORE_PORTABLE_LOCK.json"
say " Checksums: $LOCK_DIR/SHA256SUMS.lock"
say " Canonical workspace: /opt/mcore/AIS-ENG/engine"
say "=============================================================="
