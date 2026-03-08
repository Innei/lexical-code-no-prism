#!/usr/bin/env bash
#
# sync-upstream.sh — Sync this fork with upstream @lexical/code
#
# Usage:
#   ./scripts/sync-upstream.sh [version-tag]
#
# Examples:
#   ./scripts/sync-upstream.sh              # sync to latest
#   ./scripts/sync-upstream.sh v0.42.0      # sync to specific tag
#
# This script:
#   1. Clones upstream facebook/lexical (shallow)
#   2. Copies 6 byte-identical source files directly
#   3. 3-way merges FacadePrism.ts (the only file we modify)
#   4. Updates .upstream/VERSION and .upstream/FacadePrism.ts.base
#   5. Rebuilds and typechecks
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM_DIR="$ROOT/.upstream"
SRC_DIR="$ROOT/src"
UPSTREAM_SRC="packages/lexical-code/src"
UPSTREAM_PKG="packages/lexical-code/package.json"
REPO_URL="https://github.com/facebook/lexical.git"
TMP_DIR="$(mktemp -d)"

# Files that are byte-identical to upstream (never modified in fork)
IDENTICAL_FILES=(
  "index.ts"
  "CodeNode.ts"
  "CodeHighlightNode.ts"
  "CodeExtension.ts"
  "CodeHighlighterPrism.ts"
  "FlatStructureUtils.ts"
)

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

# --- Determine target version ---
TARGET_TAG="${1:-}"
CURRENT_VERSION="$(cat "$UPSTREAM_DIR/VERSION" 2>/dev/null || echo "unknown")"
echo "Current synced version: $CURRENT_VERSION"

if [[ -n "$TARGET_TAG" ]]; then
  echo "Target version: $TARGET_TAG"
  CLONE_ARGS=(--depth 1 --branch "$TARGET_TAG")
else
  echo "Target version: latest (HEAD)"
  CLONE_ARGS=(--depth 1)
fi

# --- Clone upstream ---
echo ""
echo "Cloning upstream..."
git clone "${CLONE_ARGS[@]}" "$REPO_URL" "$TMP_DIR/lexical" 2>&1 | tail -3

UPSTREAM_CODE="$TMP_DIR/lexical/$UPSTREAM_SRC"
if [[ ! -d "$UPSTREAM_CODE" ]]; then
  echo "ERROR: $UPSTREAM_SRC not found in upstream repo"
  exit 1
fi

# Extract upstream version from package.json
NEW_VERSION="$(grep '"version"' "$TMP_DIR/lexical/$UPSTREAM_PKG" | tr -d ' ",' | cut -d: -f2)"
echo "Upstream version: $NEW_VERSION"

if [[ "$NEW_VERSION" == "$CURRENT_VERSION" ]]; then
  echo ""
  echo "Already up to date ($CURRENT_VERSION). Nothing to do."
  exit 0
fi

# --- Verify identical files haven't diverged ---
echo ""
echo "Checking byte-identical files..."
DIVERGED=0
for f in "${IDENTICAL_FILES[@]}"; do
  if [[ ! -f "$UPSTREAM_CODE/$f" ]]; then
    echo "  WARNING: $f no longer exists upstream!"
    DIVERGED=1
    continue
  fi
  if [[ -f "$SRC_DIR/$f" ]] && ! diff -q "$SRC_DIR/$f" "$UPSTREAM_CODE/$f" > /dev/null 2>&1; then
    # Expected — upstream changed the file. We'll overwrite since we don't modify these.
    echo "  UPDATED: $f"
  else
    echo "  OK: $f (unchanged)"
  fi
done

# --- Check for new/removed files ---
echo ""
echo "Checking for new/removed files..."
for f in "$UPSTREAM_CODE"/*.ts; do
  fname="$(basename "$f")"
  if [[ "$fname" == "__tests__" ]]; then continue; fi
  found=0
  for known in "${IDENTICAL_FILES[@]}" "FacadePrism.ts"; do
    if [[ "$fname" == "$known" ]]; then found=1; break; fi
  done
  if [[ $found -eq 0 ]]; then
    echo "  NEW upstream file: $fname (needs manual review)"
    DIVERGED=1
  fi
done

if [[ $DIVERGED -eq 1 ]]; then
  echo ""
  echo "WARNING: Structural changes detected. Review above before proceeding."
  read -p "Continue anyway? [y/N] " -n 1 -r
  echo
  if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 1
  fi
fi

# --- Copy identical files ---
echo ""
echo "Copying byte-identical files..."
for f in "${IDENTICAL_FILES[@]}"; do
  if [[ -f "$UPSTREAM_CODE/$f" ]]; then
    cp "$UPSTREAM_CODE/$f" "$SRC_DIR/$f"
    echo "  Copied: $f"
  fi
done

# --- 3-way merge FacadePrism.ts ---
echo ""
echo "Merging FacadePrism.ts (3-way)..."

OURS="$SRC_DIR/FacadePrism.ts"
BASE="$UPSTREAM_DIR/FacadePrism.ts.base"
THEIRS="$UPSTREAM_CODE/FacadePrism.ts"

if [[ ! -f "$BASE" ]]; then
  echo "  WARNING: No base file found (.upstream/FacadePrism.ts.base)"
  echo "  Copying upstream FacadePrism.ts for manual patching."
  cp "$THEIRS" "$SRC_DIR/FacadePrism.ts.upstream"
  echo "  Saved as: src/FacadePrism.ts.upstream"
  echo "  You must manually apply our Prism removal patches."
else
  # git merge-file modifies the first file in-place
  # Returns 0 on clean merge, >0 on conflicts
  cp "$OURS" "$TMP_DIR/FacadePrism.ts.ours"

  if git merge-file "$OURS" "$BASE" "$THEIRS"; then
    echo "  Clean merge!"
  else
    echo "  CONFLICT in FacadePrism.ts — resolve manually."
    echo "  Conflict markers are in: src/FacadePrism.ts"
    echo "  Original (ours) backup: .upstream/FacadePrism.ts.ours.bak"
    cp "$TMP_DIR/FacadePrism.ts.ours" "$UPSTREAM_DIR/FacadePrism.ts.ours.bak"
  fi
fi

# --- Update base snapshot ---
echo ""
echo "Updating base snapshot..."
cp "$THEIRS" "$UPSTREAM_DIR/FacadePrism.ts.base"
echo "$NEW_VERSION" > "$UPSTREAM_DIR/VERSION"
echo "  Base updated to $NEW_VERSION"

# --- Update package.json version ---
echo ""
echo "Updating package.json version..."
if command -v jq > /dev/null 2>&1; then
  tmp_pkg="$TMP_DIR/package.json"
  jq --arg v "$NEW_VERSION" '.version = $v' "$ROOT/package.json" > "$tmp_pkg" && mv "$tmp_pkg" "$ROOT/package.json"
  echo "  Version set to $NEW_VERSION"
else
  # Fallback: sed
  sed -i.bak "s/\"version\": \".*\"/\"version\": \"$NEW_VERSION\"/" "$ROOT/package.json"
  rm -f "$ROOT/package.json.bak"
  echo "  Version set to $NEW_VERSION (via sed)"
fi

# --- Rebuild ---
echo ""
echo "Installing dependencies..."
if command -v pnpm > /dev/null 2>&1; then
  (cd "$ROOT" && pnpm install --frozen-lockfile 2>/dev/null || pnpm install) | tail -3
else
  (cd "$ROOT" && npm install) | tail -3
fi

echo ""
echo "Type checking..."
if (cd "$ROOT" && ./node_modules/.bin/tsc --noEmit 2>&1); then
  echo "  TypeScript: OK"
else
  echo "  TypeScript: ERRORS (see above)"
  echo "  Fix errors before committing."
  exit 1
fi

echo ""
echo "Building..."
if (cd "$ROOT" && ./node_modules/.bin/tsup 2>&1 | tail -5); then
  echo "  Build: OK"
else
  echo "  Build: FAILED"
  exit 1
fi

# --- Verify no prismjs in output ---
echo ""
echo "Verifying no prismjs in output..."
if grep -r "prismjs" "$ROOT/dist/index.js" "$ROOT/dist/index.mjs" > /dev/null 2>&1; then
  echo "  ERROR: prismjs found in build output!"
  exit 1
else
  echo "  Clean: no prismjs references in dist"
fi

# --- Summary ---
echo ""
echo "========================================="
echo "  Sync complete: $CURRENT_VERSION → $NEW_VERSION"
echo "========================================="
echo ""
echo "Changed files:"
git -C "$ROOT" diff --stat 2>/dev/null || true
echo ""
echo "Next steps:"
echo "  1. Review changes: git diff"
echo "  2. If FacadePrism.ts had conflicts, resolve them"
echo "  3. Test in your project"
echo "  4. Commit and tag: git commit && git tag v$NEW_VERSION"
