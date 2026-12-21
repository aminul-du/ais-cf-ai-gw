#!/usr/bin/env bash
# finalize-ops.sh — MCore AIS-ENG single correction script
# - Never kills active AIS-ENG server
# - Uses ss (lsof missing on Debian 13)
# - Verifies/patch wrangler.jsonc, untracks mcp_servers/.env, archives junk
# - Creates safe port helpers and ops docs
# - Commits and tags only if changes exist
set -uo pipefail

ROOT="/opt/mcore/AIS-ENG/engine"
SECRET_FILE="/opt/mcore/secrets/cf-api.env"
PORT=8788
TS="$(date +%Y%m%d-%H%M%S)"

cd "$ROOT" || { echo "Cannot cd to $ROOT"; exit 1; }

echo "=== MCore AIS-ENG finalize-ops $TS ==="

# 0. Credentials hygiene (never print values)
if [ -f "$SECRET_FILE" ]; then
  chmod 700 /opt/mcore/secrets 2>/dev/null || true
  chmod 600 "$SECRET_FILE" 2>/dev/null || true
  set -a; source "$SECRET_FILE"; set +a
  echo "Credentials: loaded from $SECRET_FILE (values hidden)"
else
  echo "Credentials: $SECRET_FILE not found — API checks skipped"
fi

# 1. Port status via ss/lsof — no kill
echo ""
echo "[1] Port $PORT status"
PIDS=""
if command -v lsof >/dev/null 2>&1; then
  PIDS=$(lsof -ti :"$PORT" 2>/dev/null || true)
else
  LINE=$(ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" | head -1 || true)
  if [ -n "$LINE" ]; then
    PIDS=$(echo "$LINE" | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u | tr '\n' ' ')
  fi
fi

ACTIVE_AIS=0
if [ -n "$PIDS" ]; then
  for pid in $PIDS; do
    CMD=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
    if echo "$CMD" | grep -q "/opt/mcore/AIS-ENG/engine"; then
      echo "  AIS-ENG listener PID $pid"
      echo "  $CMD"
      ACTIVE_AIS=1
    else
      echo "  WARNING: port $PORT held by non-AIS process PID $pid"
      echo "  $CMD"
    fi
  done
else
  echo "  Port $PORT is free (no listener)"
fi

if [ "$ACTIVE_AIS" = "1" ]; then
  echo "  Server already active on $PORT — do not start a second wrangler dev"
  echo -n "  /api/health: "
  curl -s --max-time 3 "http://localhost:$PORT/api/health" || echo "(no response)"
  echo ""
fi

# 2. Patch/verify wrangler.jsonc (idempotent)
echo ""
echo "[2] wrangler.jsonc compliance"
python3 - <<'PY_PATCH_7F3A'
import re, pathlib, shutil, time
p = pathlib.Path("wrangler.jsonc")
if not p.exists():
    print("  wrangler.jsonc missing")
    raise SystemExit(0)
orig = p.read_text()
bdir = pathlib.Path(".backups/legacy")
bdir.mkdir(parents=True, exist_ok=True)
shutil.copy2(p, bdir / f"wrangler.jsonc.pre-finalize-{int(time.time())}")

t = orig
# ai remote true
m = re.search(r'"ai"\s*:\s*\{([^}]*)\}', t, re.S)
if m and '"remote"' not in m.group(1):
    inner = m.group(1).rstrip()
    if inner.endswith(','):
        inner += '\n    "remote": true'
    else:
        inner += ',\n    "remote": true'
    t = t[:m.start(1)] + inner + t[m.end(1):]

# vectorize remote true
vm = re.search(r'"vectorize"\s*:\s*\[(.*?)\]', t, re.S)
if vm and '"remote"' not in vm.group(1):
    inner = vm.group(1)
    inner2 = re.sub(r'(\{[^}]*?)(\s*\})', r'\1,\n      "remote": true\2', inner, count=1, flags=re.S)
    t = t[:vm.start(1)] + inner2 + t[vm.end(1):]

# dev.port 8788
if '"dev"' in t:
    dm = re.search(r'"dev"\s*:\s*\{([^}]*)\}', t, re.S)
    if dm and not re.search(r'"port"\s*:\s*8788', dm.group(1)):
        inner = dm.group(1).rstrip()
        if '"port"' in inner:
            inner = re.sub(r'"port"\s*:\s*\d+', '"port": 8788', inner)
        elif inner.endswith(','):
            inner += '\n    "port": 8788'
        else:
            inner += ',\n    "port": 8788'
        t = t[:dm.start(1)] + inner + t[dm.end(1):]
else:
    t = t.rstrip()
    if t.endswith('}'):
        t = t[:-1].rstrip() + ',\n  "dev": {\n    "port": 8788\n  }\n}\n'

if t != orig:
    p.write_text(t)
    print("  wrangler.jsonc patched (ai.remote / vectorize.remote / dev.port)")
else:
    print("  wrangler.jsonc already compliant")
PY_PATCH_7F3A

# 3. Ensure SessionCoordinator DO file exists
echo ""
echo "[3] Durable Object file"
if [ ! -f worker/session-do.ts ]; then
  cat > worker/session-do.ts <<'END_SESSION_DO_7F3A'
import { DurableObject } from "cloudflare:workers";

export class SessionCoordinator extends DurableObject {
  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/health") return new Response("ok");
    return new Response("SessionCoordinator running");
  }
}
END_SESSION_DO_7F3A
  echo "  Created worker/session-do.ts"
else
  echo "  worker/session-do.ts present"
fi

# 4. Git hygiene: untrack env, remove accidental files, archive legacy scripts
echo ""
echo "[4] Git hygiene"

if git ls-files --error-unmatch mcp_servers/.env >/dev/null 2>&1; then
  SIZE=$(stat -c%s mcp_servers/.env 2>/dev/null || echo 0)
  echo "  WARNING: mcp_servers/.env tracked in git (size ${SIZE} bytes)"
  echo "  Untracking from future commits. If it contains real secrets, rotate them."
  git rm --cached mcp_servers/.env >/dev/null 2>&1 || true
fi

for pat in ".env" ".env.local" "mcp_servers/.env"; do
  grep -qxF "$pat" .gitignore 2>/dev/null || echo "$pat" >> .gitignore
done

if [ -e finish-directive.sh. ]; then
  if git ls-files --error-unmatch finish-directive.sh. >/dev/null 2>&1; then
    git rm -f finish-directive.sh. >/dev/null 2>&1 || true
  else
    rm -f finish-directive.sh.
  fi
  echo "  Removed accidental finish-directive.sh."
fi

for f in worker/index.ts.bak.*; do
  [ -e "$f" ] || continue
  mkdir -p .backups/legacy
  base="$(basename "$f")"
  if git ls-files --error-unmatch "$f" >/dev/null 2>&1; then
    git rm --cached --ignore-unmatch "$f" >/dev/null 2>&1 || true
  fi
  mv -f "$f" ".backups/legacy/$base" 2>/dev/null || true
  echo "  Moved $f -> .backups/legacy/$base"
done

move_tracked() {
  src="$1"; destdir="$2"
  [ -e "$src" ] || return 0
  mkdir -p "$destdir"
  base="$(basename "$src")"
  if [ -e "$destdir/$base" ]; then
    echo "  Skip $src (destination exists)"
    return 0
  fi
  if git ls-files --error-unmatch "$src" >/dev/null 2>&1; then
    git mv "$src" "$destdir/$base" >/dev/null 2>&1 || true
  else
    mv "$src" "$destdir/$base"
  fi
  echo "  Moved $src -> $destdir/$base"
}
move_tracked activate-mcore-directive.sh scripts/legacy
move_tracked finish-directive.sh scripts/legacy

# 5. Safe port helper scripts
echo ""
echo "[5] Port helper scripts"
mkdir -p scripts/ops

cat > scripts/ops/port-status-8788.sh <<'END_PORT_STATUS_7F3A'
#!/usr/bin/env bash
set -uo pipefail
PORT="${1:-8788}"
if command -v lsof >/dev/null 2>&1; then
  lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || echo "port $PORT free"
else
  ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" || echo "port $PORT free"
fi
END_PORT_STATUS_7F3A

cat > scripts/ops/safe-free-8788.sh <<'END_SAFE_FREE_7F3A'
#!/usr/bin/env bash
set -uo pipefail
PORT="${1:-8788}"
PROJECT="/opt/mcore/AIS-ENG/engine"

PIDS=""
if command -v lsof >/dev/null 2>&1; then
  PIDS=$(lsof -ti :"$PORT" 2>/dev/null || true)
else
  LINE=$(ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" | head -1 || true)
  if [ -n "$LINE" ]; then
    PIDS=$(echo "$LINE" | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u | tr '\n' ' ')
  fi
fi

if [ -z "$PIDS" ]; then
  echo "port $PORT free"
  exit 0
fi

for pid in $PIDS; do
  [ -r "/proc/$pid/cmdline" ] || continue
  CMD=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
  if echo "$CMD" | grep -q "$PROJECT" && (echo "$CMD" | grep -q "workerd" || echo "$CMD" | grep -q "wrangler"); then
    echo "Killing AIS-ENG PID $pid"
    kill "$pid" 2>/dev/null || true
  else
    echo "SKIP PID $pid (not AIS-ENG wrangler/workerd)"
  fi
done

sleep 1
if command -v lsof >/dev/null 2>&1; then
  lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || echo "port $PORT free"
else
  ss -tlnp 2>/dev/null | grep -E "[:.]$PORT[[:space:]]" || echo "port $PORT free"
fi
END_SAFE_FREE_7F3A

chmod +x scripts/ops/port-status-8788.sh scripts/ops/safe-free-8788.sh
echo "  Wrote scripts/ops/port-status-8788.sh"
echo "  Wrote scripts/ops/safe-free-8788.sh"

# Ensure root symlinks
[ -e verify.sh ] || ln -sfn scripts/ops/verify.sh verify.sh
[ -e probe-mcp.sh ] || ln -sfn scripts/ops/probe-mcp.sh probe-mcp.sh

# 6. Append ops note about ss (only once)
echo ""
echo "[6] docs/OPERATIONS.md port note"
if ! grep -q "ss -tlnp" docs/OPERATIONS.md 2>/dev/null; then
  cat >> docs/OPERATIONS.md <<'END_OPS_NOTE_7F3A'

## Port Inspection Without lsof (Debian 13)

This host does not have lsof installed. Use:

    ss -tlnp | grep ':8788'

Safe status helper:

    bash scripts/ops/port-status-8788.sh

Safe cleanup helper (only kills AIS-ENG wrangler/workerd PIDs; never 8787):

    bash scripts/ops/safe-free-8788.sh

If port 8788 is already served by /opt/mcore/AIS-ENG/engine/.../workerd, the dev server is active. Do not start a second wrangler dev.
END_OPS_NOTE_7F3A
  echo "  Appended ss note to docs/OPERATIONS.md"
else
  echo "  docs/OPERATIONS.md already has ss note"
fi

# 7. Report remote (do not change)
echo ""
echo "[7] Git remote and baseline (reported only)"
git remote -v
git log -1 --oneline --decorate

# 8. Final commit if changes
echo ""
echo "[8] Commit remaining corrections"
git add -A
if git diff --cached --quiet; then
  echo "  No new staged changes — repository already finalized."
else
  git commit -m "chore(ops): finalize AIS-ENG baseline — port helpers, env hygiene, docs" || true
  NEWTAG="mcore-ops-$TS"
  git tag -a "$NEWTAG" -m "MCore AIS-ENG ops finalize $TS" 2>/dev/null || true
  echo "  Committed and tagged: $NEWTAG"
fi

echo ""
echo "=== FINALIZE COMPLETE ==="
echo "If port 8788 is not active, start in a separate terminal:"
echo "  cd /opt/mcore/AIS-ENG/engine"
echo "  set -a; source /opt/mcore/secrets/cf-api.env; set +a"
echo "  npx wrangler dev"
echo ""
echo "Then verify:"
echo "  bash verify.sh http://localhost:8788"
echo "  bash probe-mcp.sh"
