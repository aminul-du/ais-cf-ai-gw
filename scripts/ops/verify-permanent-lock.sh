#!/usr/bin/env bash
set -uo pipefail
LOCK_JSON="/opt/mcore/AIS-ENG/governance/portability-lock/MCORE_PORTABLE_LOCK.json"
SUMS="/opt/mcore/AIS-129/governance/portability-lock/SHA256SUMS.lock"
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
    elif k == "pulse/binary":
        p = pathlib.Path("/srv/mcore/mcore-unified-pulse/target/release/mcore-unified-pulse")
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
