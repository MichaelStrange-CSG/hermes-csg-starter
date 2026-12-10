#!/bin/bash
# Pick the best model the user's Claude plan answers on for the Work (default) profile, trying
# VERSIONS.lock MODEL_PREFERENCE in order with a real test message, then set the reasoning effort.
# 20-plugin already pointed the profile at the Claude subscription plugin. 1-3 minutes.
source "$(dirname "$0")/lib.sh"
stage_start "25-model"
PID="$(lock PLUGIN_ID)"; EFFORT="$(lock REASONING_EFFORT)"
IFS=',' read -r -a MODELS <<< "$(lock MODEL_PREFERENCE)"
[ "$(hcfg default model.provider)" = "$PID" ] || fail "model.provider is not the Claude plugin. Run 20-plugin.sh first."

# Re-run: keep the first preference when it is already set and still answers. Any other current model (a
# later preference left by an earlier attempt, or none) -> the full order is tried again from the first.
CUR="$(hcfg default model.default)"; CHOSEN=""
if [ "$CUR" = "${MODELS[0]}" ]; then
  info "Model already set to $CUR; checking it still answers"
  OUT="$(hermes_ask default 240 'Reply with exactly the word READY and nothing else.')"
  printf '%s\n--- %s (re-check) ---\n' "$OUT" "$CUR" | _redact >> "$LOG_DIR/25-model-tests.log"
  printf '%s' "$OUT" | grep -q READY && CHOSEN="$CUR"
fi
if [ -z "$CHOSEN" ]; then
  for m in "${MODELS[@]}"; do
    hp default config set model.default "$m" >/dev/null || fail "config set model.default failed"
    info "Testing model $m (one short message on the user's Claude plan)"
    OUT="$(hermes_ask default 240 'Reply with exactly the word READY and nothing else.')"
    printf '%s\n--- %s ---\n' "$OUT" "$m" | _redact >> "$LOG_DIR/25-model-tests.log"
    if printf '%s' "$OUT" | grep -q "READY"; then CHOSEN="$m"; break; fi
    warn "Model $m did not answer on this plan (details in logs/25-model-tests.log)"
  done
fi
[ -n "$CHOSEN" ] || fail "No Claude model answered. Check 'claude auth status' and the plan, and see logs/25-model-tests.log."
[ "$(hcfg default model.default)" = "$CHOSEN" ] || fail "model.default did not save as $CHOSEN"
flag_set MODEL "$CHOSEN"
ok "Work profile model: $CHOSEN via $PID"

# Default thinking depth, same as the reference setup. Hermes reads agent.reasoning_effort (hermes_constants
# resolve_reasoning_config) though `config set` doesn't list it as known, hence --force to skip that notice.
hp default config set agent.reasoning_effort "$EFFORT" --force >/dev/null 2>&1 || fail "config set agent.reasoning_effort failed"
[ "$(hcfg default agent.reasoning_effort)" = "$EFFORT" ] || fail "agent.reasoning_effort did not save as $EFFORT"
flag_set EFFORT "$EFFORT"
ok "Reasoning effort: $EFFORT"
stage_done
exit 0
