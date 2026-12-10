#!/bin/bash
# 38-envs: Hermes' isolated Python environments for documents and data, in BOTH profiles (Hermes keeps
# them per profile: <profile home>/environments/<name>). Never pip into any system or Hermes Python.
#   documents = hermes pm environment documents $DOCUMENTS_ENV_ARGS   (Excel/Word/PowerPoint/PDF libraries)
#   data      = hermes pm environment data --requirement ...          (pandas, matplotlib, openpyxl)
# Versions compared with VERSIONS.lock (DOCUMENTS_EXPECT: older = FAIL, newer = INFO; data: the requirement
# bounds). Same arguments every time, so a re-run reuses the same environment. First profile 2-5 minutes,
# the second is quicker (shared download cache).
source "$(dirname "$0")/lib.sh"
stage_start "38-envs"
[ -n "$(hermes_bin)" ] || fail "hermes command not found. Run 10-hermes.sh first."
read -r -a DOC_ARGS <<< "$(lock DOCUMENTS_ENV_ARGS)"
IFS='|' read -r -a EXPECT <<< "$(lock DOCUMENTS_EXPECT)"
IFS='|' read -r -a REQS <<< "$(lock DATA_ENV_REQUIREMENTS)"
RARGS=(); for r in "${REQS[@]}"; do RARGS+=(--requirement "$r"); done

for P in $PROFILES; do
  NAME="$(profile_name "$P")"
  [ -d "$(profile_dir "$P")" ] || fail "Profile $NAME has no folder. Run 30-profiles.sh first."

  # --- documents ---
  info "$NAME: preparing the documents environment (log: logs/38-documents-$P.log)"
  hp "$P" pm environment documents "${DOC_ARGS[@]}" > "$LOG_DIR/38-documents-$P.log" 2>&1 \
    || { tail -15 "$LOG_DIR/38-documents-$P.log" | _redact; fail "$NAME: could not build the documents environment (log: logs/38-documents-$P.log)."; }
  DOC_PY="$(grep -E '^/.*/python[0-9.]*$' "$LOG_DIR/38-documents-$P.log" | tail -1)"
  [ -x "$DOC_PY" ] || fail "$NAME: the documents environment did not report a working python (log: logs/38-documents-$P.log)."
  case "$DOC_PY" in "$(profile_dir "$P")"/*) ;; *) warn "$NAME: documents environment is outside the profile folder (${DOC_PY/#$HOME/~})." ;; esac
  for e in "${EXPECT[@]}"; do
    name="${e% *}"; want="${e##* }"; got="$(pyver "$DOC_PY" "$name")"
    [ -n "$got" ] || fail "$NAME: documents environment is missing $name."
    if [ "$got" = "$want" ]; then :
    elif ver_ge "$got" "$want"; then info "$NAME documents: $name $got (newer than the tested $want)"
    else fail "$NAME documents: $name is $got, older than the tested $want."; fi
  done
  ok "$NAME: documents environment, ${#EXPECT[@]} libraries at the tested versions or newer"
  flag_set "DOCUMENTS_PY_$P" "$DOC_PY"

  # --- data ---
  info "$NAME: preparing the data environment (log: logs/38-data-$P.log)"
  hp "$P" pm environment data "${RARGS[@]}" > "$LOG_DIR/38-data-$P.log" 2>&1 \
    || { tail -15 "$LOG_DIR/38-data-$P.log" | _redact; fail "$NAME: could not build the data environment (log: logs/38-data-$P.log)."; }
  DATA_PY="$(grep -E '^/.*/python[0-9.]*$' "$LOG_DIR/38-data-$P.log" | tail -1)"
  [ -x "$DATA_PY" ] || fail "$NAME: the data environment did not report a working python (log: logs/38-data-$P.log)."
  for r in "${REQS[@]}"; do
    name="$(printf '%s' "$r" | sed -E 's/[<>=!].*$//')"; cons="${r#"$name"}"; got="$(pyver "$DATA_PY" "$name")"
    [ -n "$got" ] || fail "$NAME: data environment is missing $name."
    meets_requirement "$got" "$cons" || fail "$NAME data: $name $got does not meet $cons."
    say "  $NAME data: $name $got ($cons)"
  done
  ok "$NAME: data environment, ${#REQS[@]} requirements met"
  flag_set "DATA_PY_$P" "$DATA_PY"
done
stage_done
exit 0
