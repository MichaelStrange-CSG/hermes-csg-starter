#!/bin/bash
# Re-prove the core + Desktop patch stack on a clean tree of the pinned Hermes commit.
# Usage: bash tools/prove-patch-stack.sh <hermes-agent git checkout> <empty scratch folder>
# Reads the checkout only through `git archive HERMES_COMMIT` (never writes there). In the scratch folder:
#   tree/                 clean tree, patched in ORDER.txt order (git init, hooks off)
#   ORDER.txt.new         the 12-character sha256 column recomputed from the kit's patch files
#   STARTER-TREE.sha256.new  sha256 of every file the stack changes or adds (`git add -A -N` first)
# Prints the patch count and tree file count for VERSIONS.lock (CORE_PATCH_COUNT, CORE_TREE_FILES).
# Copy the two .new files over patches/core/ORDER.txt and STARTER-TREE.sha256 only after reviewing them.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:?hermes-agent checkout}"; OUT="${2:?scratch folder}"
COMMIT="$(tr -d '\r' < "$KIT/VERSIONS.lock" | sed -n 's/^HERMES_COMMIT=//p')"
DIR="$KIT/patches/core"
[ ! -e "$OUT/tree" ] || { echo "refusing: $OUT/tree exists" >&2; exit 2; }
mkdir -p "$OUT/tree" "$OUT/empty-hooks"
OUT="$(cd "$OUT" && pwd)"
git --no-optional-locks -C "$SRC" archive "$COMMIT" | tar -x -C "$OUT/tree"
cd "$OUT/tree"
git init -q
git config core.hooksPath "$OUT/empty-hooks"
git add -A
git -c user.name=prove -c user.email=prove@example.invalid commit -q --no-verify -m base
export GIT_CEILING_DIRECTORIES="$OUT"
: > "$OUT/ORDER.txt.new"; n=0
while read -r want f _; do
  [ -n "${want:-}" ] || continue
  case "$want" in \#*) continue ;; esac
  sha="$(shasum -a 256 "$DIR/$f" | cut -c1-12)"
  git apply --check "$DIR/$f"
  git apply "$DIR/$f"
  n=$((n+1)); echo "applied $n $f (sha $sha; ORDER.txt says $want)"
  printf '%s  %s\n' "$sha" "$f" >> "$OUT/ORDER.txt.new"
done < <(tr -d '\r' < "$DIR/ORDER.txt")
git add -A -N
git diff --name-only | sort | while read -r p; do shasum -a 256 "$p"; done > "$OUT/STARTER-TREE.sha256.new"
echo "CORE_PATCH_COUNT=$n"
echo "CORE_TREE_FILES=$(wc -l < "$OUT/STARTER-TREE.sha256.new" | tr -d ' ')"
