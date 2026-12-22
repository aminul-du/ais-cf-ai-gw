#!/usr/bin/env bash
# push-pulse-to-github.sh
# Diagnose and push /srv/mcore/mcore-unified-pulse to GitHub.
set -uo pipefail

PULSE="/srv/mcore/mcore-unified-pulse"
EXPECTED_REMOTE="https://github.com/aminul-du/mcore-unified-pulse.git"
EXPECTED_BRANCH="main"

say() { printf '%s\n' "$*"; }

cd "$PULSE" || { say "✗ Cannot cd to $PULSE"; exit 1; }

say "=============================================================="
say " Pulse → GitHub push diagnosis"
say " Repository: $PULSE"
say "=============================================================="

# 1. Current remote
say ""
say "[1] Current remote configuration"
REMOTE_URL=$(git remote get-url origin 2>/dev/null || true)
if [ -z "$REMOTE_URL" ]; then
  say "  ✗ No 'origin' remote configured"
  say "  → Adding origin: $EXPECTED_REMOTE"
  git remote add origin "$EXPECTED_REMOTE"
  REMOTE_URL="$EXPECTED_REMOTE"
else
  say "  origin: $REMOTE_URL"
fi

if [ "$REMOTE_URL" != "$EXPECTED_REMOTE" ] && \
   [ "$REMOTE_URL" != "git@github.com:aminul-du/mcore-unified-pulse.git" ]; then
  say "  ! Remote URL does not match expected GitHub repository"
  say "  Expected: $EXPECTED_REMOTE"
  say "  → Updating origin to expected URL"
  git remote set-url origin "$EXPECTED_REMOTE"
  REMOTE_URL="$EXPECTED_REMOTE"
fi

# 2. Branch and status
say ""
say "[2] Local branch and status"
CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "detached")
say "  Current branch: $CURRENT_BRANCH"
git status -sb | sed 's/^/  /'

if [ "$CURRENT_BRANCH" != "$EXPECTED_BRANCH" ]; then
  say "  ! Local branch is not '$EXPECTED_BRANCH'"
  say "  → Creating/switching to '$EXPECTED_BRANCH'"
  git checkout -B "$EXPECTED_BRANCH"
fi

# 3. Local commits not on remote
say ""
say "[3] Local commits vs origin/$EXPECTED_BRANCH"
git fetch origin "$EXPECTED_BRANCH" 2>/dev/null || true
AHEAD=$(git rev-list --count "origin/$EXPECTED_BRANCH..HEAD" 2>/dev/null || echo "unknown")
say "  Commits ahead of origin/$EXPECTED_BRANCH: $AHEAD"
git log --oneline --decorate -5 | sed 's/^/  /'

# 4. Push branch
say ""
say "[4] Pushing branch '$EXPECTED_BRANCH' to origin"
git push -u origin "$EXPECTED_BRANCH" 2>&1 | sed 's/^/  /'

# 5. Push tags
say ""
say "[5] Pushing tags"
TAGS=$(git tag --sort=-creatordate | head -10)
if [ -z "$TAGS" ]; then
  say "  · No local tags to push"
else
  echo "$TAGS" | sed 's/^/  /'
  git push origin --tags 2>&1 | sed 's/^/  /'
fi

# 6. Verify remote state
say ""
say "[6] Remote verification"
git ls-remote --heads origin 2>/dev/null | sed 's/^/  /' || say "  (ls-remote failed — check auth/network)"
git ls-remote --tags origin 2>/dev/null | tail -10 | sed 's/^/  /' || true

say ""
say "=============================================================="
say " If the push reported success, open:"
say "   $EXPECTED_REMOTE"
say " Refresh the page; if still blank, GitHub UI cache may lag briefly."
say "=============================================================="
