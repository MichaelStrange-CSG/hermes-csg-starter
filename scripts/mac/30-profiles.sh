#!/bin/bash
# Two profiles: the built-in default profile shown as "Work", and a "home" profile cloned from it
# (same plugin, patches and model; its own empty memory). Hermes always keeps the default profile, so
# renaming it is how we end up with exactly two. The home profile's plugin is checked with the same reviewed
# apply script as Work (and re-applied by it if the clone didn't carry everything). About 1 minute.
source "$(dirname "$0")/lib.sh"
stage_start "30-profiles"
PID="$(lock PLUGIN_ID)"; EFFORT="$(lock REASONING_EFFORT)"
require_asset "$PLUGIN_SCRIPT" PLUGIN_SCRIPT_SHA256

hp default profile rename default Work > "$LOG_DIR/30-profile-rename.log" 2>&1 \
  || { _redact < "$LOG_DIR/30-profile-rename.log" | tail -5; fail "Could not set the default profile's display name to Work."; }
ok "Default profile now shows as 'Work' (its internal id stays 'default')"

if hp default profile show home >/dev/null 2>&1; then
  ok "Profile 'home' already exists"
else
  hp default profile create home --clone-from default --no-alias --description "Personal use. Kept separate from work." \
    > "$LOG_DIR/30-profile-create.log" 2>&1 || { tail -15 "$LOG_DIR/30-profile-create.log" | _redact; fail "Could not create the home profile."; }
  ok "Created profile 'home' (cloned settings and plugin from Work)"
fi
HH="$(hermes_home home)"; [ -n "$HH" ] && [ -d "$HH" ] || fail "Could not find the home profile folder."
[ "$HH" = "$(profile_dir home)" ] || fail "The home profile is at an unexpected place (${HH/#$HOME/~})."

# Provider settings first: the apply script refuses a profile whose provider isn't the plugin.
for k in model.provider model.base_url model.api_mode model.default; do
  W="$(hcfg default "$k")"
  if [ "$(hcfg home "$k")" != "$W" ]; then
    hp home config set "$k" "$W" >/dev/null || fail "config set $k on the home profile failed"
    info "home profile $k set to match Work"
  fi
  [ "$(hcfg home "$k")" = "$W" ] || fail "home profile $k differs from Work."
done

if plugin_script home verify > "$LOG_DIR/30-plugin-verify-home.txt" 2>&1; then
  ok "home profile: plugin pinned, patched and enabled (verified)"
else
  info "home profile: applying the pinned plugin patches (log: logs/30-plugin-apply-home.log)"
  plugin_script home apply > "$LOG_DIR/30-plugin-apply-home.log" 2>&1 \
    || { tail -15 "$LOG_DIR/30-plugin-apply-home.log" | _redact; fail "Plugin apply failed for the home profile (log: logs/30-plugin-apply-home.log)."; }
  plugin_script home verify > "$LOG_DIR/30-plugin-verify-home.txt" 2>&1 \
    || { _redact < "$LOG_DIR/30-plugin-verify-home.txt"; fail "Plugin verify failed for the home profile after apply."; }
  ok "home profile: plugin applied and verified"
fi
plugin_enabled home "$PID" || fail "Plugin not enabled in the home profile."
hp home config set updates.check false >/dev/null
hp home config set agent.reasoning_effort "$EFFORT" --force >/dev/null 2>&1
[ "$(hcfg home agent.reasoning_effort)" = "$EFFORT" ] || fail "home profile reasoning effort is not $EFFORT."
ok "home profile: same model as Work ($(hcfg home model.default)), reasoning effort $EFFORT"

# Clone copies these from Work; at install time they're empty, but never carry work notes into home.
for f in memories/MEMORY.md memories/USER.md; do
  [ -s "$HH/$f" ] && warn "home profile $f is not empty after cloning; review it."
done

hp default profile list 2>&1 | _redact > "$LOG_DIR/30-profile-list.txt"
cat "$LOG_DIR/30-profile-list.txt"
grep -q Work "$LOG_DIR/30-profile-list.txt" || fail "Profile list does not show Work (logs/30-profile-list.txt)."
stage_done
exit 0
