---
name: sync-upstream
description: Use when upstream @lexical/code has new releases, when user asks to sync/merge/update from facebook/lexical, or when checking if this fork is behind upstream
---

# Sync Upstream @lexical/code

## Overview

This repo is a minimal fork of `@lexical/code` with Prism.js removed. **Only `FacadePrism.ts` differs from upstream.** All other source files are byte-identical. This constraint makes merges predictable.

## Architecture

```
src/
  index.ts                 # byte-identical to upstream
  CodeNode.ts              # byte-identical to upstream
  CodeHighlightNode.ts     # byte-identical to upstream
  CodeExtension.ts         # byte-identical to upstream
  CodeHighlighterPrism.ts  # byte-identical to upstream
  FlatStructureUtils.ts    # byte-identical to upstream
  FacadePrism.ts           # ★ ONLY modified file — Prism stubbed out
  shared/invariant.ts      # shim for monorepo-internal import

.upstream/
  VERSION                  # last synced upstream version
  FacadePrism.ts.base      # upstream FacadePrism.ts at last sync (for 3-way merge)
```

## When to Use

- User says "sync", "update", "merge upstream", "new lexical version"
- Checking if fork is behind: compare `.upstream/VERSION` with latest `@lexical/code` npm version
- After upstream releases a new version

## Sync Process

### Option A: Automated Script

```bash
./scripts/sync-upstream.sh           # sync to latest HEAD
./scripts/sync-upstream.sh v0.42.0   # sync to specific tag
```

The script handles everything: clone, copy identical files, 3-way merge `FacadePrism.ts`, rebuild, verify.

### Option B: Manual (when script fails or structural changes detected)

1. **Check current version:**
   ```bash
   cat .upstream/VERSION
   ```

2. **Clone upstream at target version:**
   ```bash
   git clone --depth 1 --branch v0.XX.0 https://github.com/facebook/lexical.git /tmp/lexical-sync
   ```

3. **Copy byte-identical files** (6 files, direct overwrite):
   ```bash
   for f in index.ts CodeNode.ts CodeHighlightNode.ts CodeExtension.ts CodeHighlighterPrism.ts FlatStructureUtils.ts; do
     cp /tmp/lexical-sync/packages/lexical-code/src/$f src/$f
   done
   ```

4. **3-way merge FacadePrism.ts:**
   ```bash
   git merge-file src/FacadePrism.ts .upstream/FacadePrism.ts.base /tmp/lexical-sync/packages/lexical-code/src/FacadePrism.ts
   ```

5. **Update base snapshot:**
   ```bash
   cp /tmp/lexical-sync/packages/lexical-code/src/FacadePrism.ts .upstream/FacadePrism.ts.base
   echo "0.XX.0" > .upstream/VERSION
   ```

6. **Rebuild and verify:**
   ```bash
   pnpm install && pnpm typecheck && pnpm build
   # Verify no prismjs in output:
   grep -r "prismjs" dist/index.js dist/index.mjs  # should return nothing
   ```

## Resolving FacadePrism.ts Conflicts

Our modifications to `FacadePrism.ts` are in 4 isolated regions. When conflicts arise, preserve these:

### Region 1: Prism imports → removed
```typescript
// All `import 'prismjs/...'` lines should stay REMOVED
// Local Token/TokenStream types should stay
```

### Region 2: Prism export → stub
```typescript
// Keep our stub:
export const Prism: any = {
  languages: {
    diff: {PREFIXES: {}},
  } as Record<string, any>,
  tokenize(code: string, _grammar?: unknown): string[] {
    return [code];
  },
  Token: class { /* ... */ },
};
```

### Region 3: getCodeLanguages → use friendly name map
```typescript
// Keep: Object.keys(CODE_LANGUAGE_FRIENDLY_NAME_MAP).sort()
// NOT: Object.keys(Prism.languages)...
```

### Region 4: isCodeLanguageLoaded → always true
```typescript
// Keep: return true;
// NOT: Prism.languages.hasOwnProperty(...)
```

**Everything else** (language maps, utility functions, tokenizeDiffHighlight, $getHighlightNodes, $mapTokensToLexicalStructure) should accept upstream changes as-is.

## Handling Structural Changes

If upstream adds/removes/renames files:

1. **New file added:** Copy it to `src/`, add to `IDENTICAL_FILES` in sync script
2. **File renamed:** Update sync script, update imports if needed
3. **File removed:** Remove from `src/` and sync script
4. **New import in existing file:** Usually fine — our tsconfig paths handle `shared/invariant` and `@lexical/code` self-reference
5. **New dependency added:** Add to `peerDependencies` in package.json

## Verification Checklist

After sync, confirm:
- [ ] `pnpm typecheck` passes (zero errors)
- [ ] `pnpm build` succeeds
- [ ] `grep -r "prismjs" dist/index.js dist/index.mjs` returns nothing
- [ ] All 6 identical files still match upstream: `diff src/$f /tmp/lexical-sync/packages/lexical-code/src/$f`
- [ ] `.upstream/VERSION` updated
- [ ] `.upstream/FacadePrism.ts.base` updated
