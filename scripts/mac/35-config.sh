#!/bin/bash
# 35-config: every row of config/starter-config.tsv on BOTH profiles (Work = default, and home), written with
# `hermes -p <profile> config set` and read back with `config get --json`. Values already equal are skipped,
# so a re-run changes nothing. Less than a minute.
source "$(dirname "$0")/lib.sh"
stage_start "35-config"
TSV="$STARTER_ROOT/config/starter-config.tsv"
[ -f "$TSV" ] || fail "config/starter-config.tsv is missing from the kit. The kit copy is incomplete; do not continue."
ROWS="$(config_rows)"; N="$(printf '%s\n' "$ROWS" | grep -c .)"
[ "$N" -gt 0 ] || fail "config/starter-config.tsv has no rows."

for P in $PROFILES; do
  NAME="$(profile_name "$P")"
  [ -d "$(profile_dir "$P")" ] || fail "Profile $NAME has no folder. Run 30-profiles.sh first."
  SET=0; SKIP=0
  while IFS=$'\t' read -r -u 3 key value; do
    case "$key" in model.*) info "Skipped $key (model settings belong to stages 20/25/30)"; SKIP=$((SKIP+1)); continue ;; esac
    if same_value "$value" "$(hcfg_json "$P" "$key")"; then SKIP=$((SKIP+1)); continue; fi
    if ! hp "$P" config set "$key" "$value" > "$LOG_DIR/35-config-set.txt" 2>&1; then
      # Keys Hermes reads but `config set` doesn't list (agent.reasoning_effort) need --force.
      hp "$P" config set "$key" "$value" --force >> "$LOG_DIR/35-config-set.txt" 2>&1 \
        || { _redact < "$LOG_DIR/35-config-set.txt" | tail -5; fail "Could not set $key in the $NAME profile."; }
      info "$NAME: $key needed --force (a key Hermes reads but does not list)"
    fi
    same_value "$value" "$(hcfg_json "$P" "$key")" || fail "$NAME: $key did not read back as $value (got $(hcfg_json "$P" "$key"))."
    SET=$((SET+1)); say "  $NAME: set $key"
  done 3< <(printf '%s\n' "$ROWS")
  ok "$NAME profile: $N settings checked ($SET written, $SKIP already right or skipped)"
done
rm -f "$LOG_DIR/35-config-set.txt"
flag_set CONFIG_ROWS "$N"
stage_done
exit 0
