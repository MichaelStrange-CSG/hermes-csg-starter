#!/bin/bash
# 20-plugin: the Claude Subscription DirectSDK plugin in the Work (default) profile, at the pinned commit plus
# the liveness and caller-identity patches, installed and verified by the kit's reviewed
# patches/plugin/apply-v0235-directsdk.sh (sha256 checked first). The apply script refuses to run unless
# model.provider is the plugin, so model.provider/base_url/api_mode are set first. The home profile gets the
# same plugin in 30-profiles. About 1 minute.
source "$(dirname "$0")/lib.sh"
stage_start "20-plugin"
PID="$(lock PLUGIN_ID)"; SRC="$(lock PLUGIN_SOURCE)"; SHA="$(lock PLUGIN_SHA)"
PDIR="$HERMES_HOME_DIR/plugins/$PID"
[ -n "$(hermes_bin)" ] || fail "hermes command not found. Run 10-hermes.sh first."
command -v git >/dev/null || fail "git not found (it comes with Apple's Command Line Tools)."
require_asset "$PLUGIN_SCRIPT" PLUGIN_SCRIPT_SHA256
ok "Plugin script is the reviewed revision (sha256 $(lock PLUGIN_SCRIPT_SHA256 | cut -c1-12))"

# Already complete? (verify is read-only)
if plugin_script default verify > "$LOG_DIR/20-plugin-verify.txt" 2>&1; then
  ok "Plugin already installed, patched and enabled in the Work profile (verified; nothing changed)"
  flag_set PLUGIN "$(lock PLUGIN_VERSION) @ ${SHA:0:12} + liveness + caller identity"
  stage_done; exit 0
fi

hp default config set model.provider "$PID" >/dev/null           || fail "config set model.provider failed"
hp default config set model.base_url "process://$PID" >/dev/null || fail "config set model.base_url failed"
hp default config set model.api_mode chat_completions >/dev/null || fail "config set model.api_mode failed"
[ "$(hcfg default model.provider)" = "$PID" ] || fail "model.provider did not save as $PID"
ok "Work profile points at the Claude subscription plugin"

if [ -f "$PDIR/directsdk.py" ] && [ ! -f "$HERMES_HOME_DIR/plugins/.install-metadata.json" ]; then
  fail "A Claude plugin folder exists without Hermes' install record ($PDIR). Not replacing it. Ask the person who shared this kit with you."
fi
if [ ! -d "$PDIR" ]; then
  info "Installing $SRC at ${SHA:0:12} (a 'custom (unreviewed) source' notice for a commit-pinned official plugin is expected)"
  hp default plugins install "$SRC" --ref "$SHA" --yes-deps --enable > "$LOG_DIR/20-plugin-install.log" 2>&1 \
    || { tail -20 "$LOG_DIR/20-plugin-install.log" | _redact; fail "Plugin install failed (log: logs/20-plugin-install.log)."; }
  [ -f "$PDIR/directsdk.py" ] || fail "Plugin install reported success but $PDIR/directsdk.py is missing."
fi

info "Applying the pinned plugin patches (log: logs/20-plugin-apply.log)"
plugin_script default apply > "$LOG_DIR/20-plugin-apply.log" 2>&1 \
  || { tail -15 "$LOG_DIR/20-plugin-apply.log" | _redact; fail "Plugin apply failed (log: logs/20-plugin-apply.log). The script kept a backup under ~/.hermes/backups/directsdk-v0235-*."; }
plugin_script default verify > "$LOG_DIR/20-plugin-verify.txt" 2>&1 \
  || { _redact < "$LOG_DIR/20-plugin-verify.txt"; fail "Plugin verify failed after apply (log: logs/20-plugin-verify.txt)."; }
plugin_enabled default "$PID" || fail "Plugin is not enabled in the Work profile."
ok "Plugin $(lock PLUGIN_VERSION) at ${SHA:0:12} + liveness + caller identity: applied, enabled, verified (Work)"
flag_set PLUGIN "$(lock PLUGIN_VERSION) @ ${SHA:0:12} + liveness + caller identity"
stage_done
exit 0
