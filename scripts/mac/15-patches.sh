#!/bin/bash
# 15-patches: the kit's core + Desktop patch stack (patches/core/ORDER.txt, in order) on the pinned Hermes
# checkout, then every line of patches/core/STARTER-TREE.sha256 must match. All patches or none: a patch that
# does not apply reverses the ones before it. A re-run on a matching tree changes nothing. A checkout with
# any other local change is refused (never mixed with someone's edits). About 1 minute.
source "$(dirname "$0")/lib.sh"
stage_start "15-patches"
PIN="$(lock HERMES_COMMIT)"; DIR="$STARTER_ROOT/patches/core"; ORDER="$DIR/ORDER.txt"
WANT_N="$(lock CORE_PATCH_COUNT)"; WANT_FILES="$(lock CORE_TREE_FILES)"
HA="$HERMES_CHECKOUT"
[ "$(git -C "$HA" rev-parse HEAD 2>/dev/null)" = "$PIN" ] || fail "Hermes is not at the pinned commit ${PIN:0:12}; not patching it. Run 10-hermes.sh first."

# --- The patch files themselves (12-character sha256 prefix per file in ORDER.txt) -------------------------
PATCHES=()
while read -r want f _; do
  [ -n "${want:-}" ] || continue
  case "$want" in \#*) continue ;; esac
  [ -f "$DIR/$f" ] || fail "Patch file missing from the kit: patches/core/$f"
  got="$(sha256 "$DIR/$f" | cut -c1-12)"
  [ "$got" = "$want" ] || fail "Patch file patches/core/$f changed (sha256 starts $got, expected $want). The kit copy is damaged; do not use it."
  PATCHES+=("$f")
done < <(tr -d '\r' < "$ORDER")
[ "${#PATCHES[@]}" = "$WANT_N" ] || fail "ORDER.txt lists ${#PATCHES[@]} patches; VERSIONS.lock says $WANT_N."
TREE_N="$(grep -cE '^[0-9a-f]{64}  ' "$TREE_FILE")"
[ "$TREE_N" = "$WANT_FILES" ] || fail "STARTER-TREE.sha256 has $TREE_N lines; VERSIONS.lock says $WANT_FILES."
ok "${#PATCHES[@]} patch files and the $TREE_N-file tree list match the kit's checksums"

# --- Already applied? ------------------------------------------------------------------------------------
if tree_ok && [ "$(changed_count)" = "$WANT_FILES" ]; then
  ok "Patch stack already applied: $WANT_FILES files byte-identical to the tested tree (nothing changed)"
  flag_set PATCHES "$WANT_N patches, $WANT_FILES files verified"
  stage_done; exit 0
fi
N0="$(changed_count)"
if [ "$N0" != 0 ]; then
  git -C "$HA" status --porcelain --untracked-files=all | head -10 | _redact
  fail "The Hermes code has $N0 changed or extra files that do not match the tested patch stack (a partly applied stack or other edits). Not patching over them. Ask the person who shared this kit with you."
fi

# --- Apply in order -----------------------------------------------------------------------------------------
export GIT_CEILING_DIRECTORIES="$(dirname "$HA")"
APPLIED=()
reverse_applied() { local i; for ((i=${#APPLIED[@]}-1; i>=0; i--)); do git -C "$HA" apply -R "$DIR/${APPLIED[$i]}"; done
  [ "$(changed_count)" = 0 ] || warn "Reversing left $(changed_count) files changed; the Hermes code needs a clean reinstall."; }
for f in "${PATCHES[@]}"; do
  if git -C "$HA" apply --check "$DIR/$f" 2>"$LOG_DIR/15-patch-error.txt" && git -C "$HA" apply "$DIR/$f" 2>>"$LOG_DIR/15-patch-error.txt"; then
    APPLIED+=("$f"); say "  applied $f"
  else
    head -5 "$LOG_DIR/15-patch-error.txt" | _redact
    reverse_applied
    fail "Patch $f did not apply; the ${#APPLIED[@]} patches before it were reversed. Do not hand-merge. Ask the person who shared this kit with you."
  fi
done
rm -f "$LOG_DIR/15-patch-error.txt"
ok "Applied ${#APPLIED[@]} patches in ORDER.txt order"

# --- Verify the result against the tested tree --------------------------------------------------------------
if ! tree_ok; then
  ( cd "$HA" && shasum -a 256 -c "$TREE_FILE" 2>/dev/null | grep -v ': OK$' | head -10 )
  reverse_applied
  fail "The patched Hermes code differs from the tested tree (STARTER-TREE.sha256); the patches were reversed. Ask the person who shared this kit with you."
fi
N1="$(changed_count)"
[ "$N1" = "$WANT_FILES" ] || { reverse_applied; fail "The patched checkout had $N1 changed files, the tested tree $WANT_FILES; the patches were reversed."; }
ok "All $WANT_FILES patched files are byte-identical to the tested tree"
flag_set PATCHES "$WANT_N patches, $WANT_FILES files verified"
stage_done
exit 0
