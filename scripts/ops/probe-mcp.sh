#!/usr/bin/env bash
# probe-mcp.sh — MCP initialize + tools/list with real session ID
set -uo pipefail
URL="https://mcp.mcoreai.com/mcp"
ACCEPT="application/json, text/event-stream"

echo "═══ MCP PROBE — mcore-gemini-router ═══"; echo ""

# Step 1: initialize
echo "[1/3] initialize"
HDR=$(mktemp); BODY=$(mktemp)
curl -s -D "$HDR" -o "$BODY" -X POST "$URL" \
  -H "Content-Type: application/json" -H "Accept: $ACCEPT" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mcore-probe","version":"1.0"}}}'

SID=$(grep -i "^mcp-session-id:" "$HDR" | awk '{print $2}' | tr -d '\r\n')
if [ -z "$SID" ]; then
  echo "  ✗ No mcp-session-id in response headers"; cat "$HDR" | sed 's/^/    /'; exit 1
fi
echo "  ✓ session-id: $SID"
echo "  body:"; cat "$BODY" | sed 's/^/    /'; echo ""

# Step 2: initialized notification
echo "[2/3] notifications/initialized"
CODE=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$URL" \
  -H "Content-Type: application/json" -H "Accept: $ACCEPT" \
  -H "mcp-session-id: $SID" \
  -d '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}')
echo "  HTTP $CODE"; echo ""

# Step 3: tools/list
echo "[3/3] tools/list"
TOOLS=$(mktemp)
CODE=$(curl -s -o "$TOOLS" -w "%{http_code}" -X POST "$URL" \
  -H "Content-Type: application/json" -H "Accept: $ACCEPT" \
  -H "mcp-session-id: $SID" \
  -H "mcp-protocol-version: 2025-06-18" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}')
echo "  HTTP $CODE"
echo "  body:"; cat "$TOOLS" | sed 's/^/    /'; echo ""

echo "─── Tool names ───"
grep -oE '"name"\s*:\s*"[^"]+"' "$TOOLS" | sed 's/.*"name"\s*:\s*"//;s/"$//' | sort -u | sed 's/^/    /'

rm -f "$HDR" "$BODY" "$TOOLS"
