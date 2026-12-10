#!/bin/bash
# v0.23.5: Claude DirectSDK plugin on Hermes v0.23.5, one profile per run. Same plugin set as S73 rev 2
# (official pin 20048e6e + liveness + S36 caller identity, verified by sha256); only the core commit moves.
#
#   patches/apply-v0235-directsdk.sh check        # read-only: report state, change nothing (exit 0)
#   patches/apply-v0235-directsdk.sh verify       # read-only: exit 0 only if fully applied, else 1
#   patches/apply-v0235-directsdk.sh apply        # back up, install the pin, apply both patches, verify
#   patches/apply-v0235-directsdk.sh undo [DIR]   # restore a backup this script made (default: the OLDEST
#                                                 # v0235 backup = the profile's pre-upgrade plugin; DIR to pick)
#
# Core:   Hermes v0.23.5 (a428f5344f77). The S11 streaming fix is upstream (providers/base.py:168,
#         agent/turn_api_call.py:58 at the tag, same lines as v0.23.0): `check` greps both.
# Plugin: official main 20048e6e + directsdk-liveness-plugin.patch (plugin PR #113) + directsdk-caller-identity.patch
#         (S36, plugin #245). Plugin tests vs v0.23.5: 454/459 (5 = test-harness drift).
# Per profile: HERMES_HOME=<profile home> HERMES_AGENT_DIR=~/.hermes/hermes-agent <this script> ...
# Re-running apply on a finished profile changes nothing (all three hashes match), so S36 is never dropped.
# Restart afterward: gateway, and Cmd+Q Hermes.app + relaunch; restart any `hermes serve` backend.
# Backup prefix directsdk-v0235-; PATH prefix variable V0235_PATH_PREFIX.
#
set -euo pipefail
export PATH="${V0235_PATH_PREFIX:+$V0235_PATH_PREFIX:}/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
MODE="${1:-check}"
HERE="$(cd "$(dirname "$0")" && pwd)"
HH="${HERMES_HOME:-$HOME/.hermes}"
HA="${HERMES_AGENT_DIR:-$HH/hermes-agent}"
PLUG_ID=claude-subscription-directsdk-experimental
PLUG="$HH/plugins/$PLUG_ID"
META="$HH/plugins/.install-metadata.json"
CORE_COMMIT=a428f5344f777ccafe389c79d5b09384abef1437
PLUGIN_SHA=20048e6e2c1c48d6023e73ae6951595f58352b20
OLD_CORE_PATCH="$HERE/directsdk-streaming-core.patch"
PLUGIN_PATCH="$HERE/directsdk-liveness-plugin.patch"
S36_PATCH="$HERE/directsdk-caller-identity.patch"
# sha256 after a correct apply
WANT_DIRECTSDK=e18a0669ec316d44ebb18bd87cee2b466a4f31d9808afbc5433478805cbb0a26   # 20048e6e + liveness
WANT_INIT=73440c9cecefff50752118da1ff2eb57921db7a841537373c43ebace19f38920        # 20048e6e as pinned
WANT_SETUP=0c4e701f30506797c323a436783f102064682a0b30c5b661173a9caa7ef2c809       # 20048e6e + S36
# the patch files this script reads (full sha256); a changed file stops apply
WANT_PATCHFILES="$PLUGIN_PATCH:57c8dfcf7302358318f697dc6b91f383936abb9bfe483b1dac5593a21e4890a0
$S36_PATCH:41c46d289196128de47e633730752f60d5980549112c866dfe5843b371cf0916
$OLD_CORE_PATCH:00cb2b07cf45f8c18c99018e836350defc8b9994e73bcf8e296bb344b65fd9fc"
# V0235_PATH_PREFIX: scratch tests only (puts a fenced `hermes` shim first); unset on a live run.

sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }
say() { printf '%s\n' "$*"; }
patchfiles_ok() {
  local ok=0 line
  while IFS= read -r line; do
    [ "$(sha "${line%:*}")" = "${line##*:}" ] || { say "STOP: patch file changed: ${line%:*}"; ok=1; }
  done <<< "$WANT_PATCHFILES"
  return $ok
}
# The S11 fix is upstream (v0.23.0 and v0.23.5: providers/base.py:168, agent/turn_api_call.py:58). Accept either
# form: the old patch reverse-applies (v0.22.5), or both upstream lines are present.
core_has_streaming() {
  git -C "$HA" apply --reverse --check "$OLD_CORE_PATCH" 2>/dev/null && return 0
  grep -qF 'supports_streaming: bool | None = field(default=None, kw_only=True)' "$HA/providers/base.py" 2>/dev/null \
    && grep -qF 'streaming = getattr(profile, "supports_streaming", None)' "$HA/agent/turn_api_call.py" 2>/dev/null
}
# A --force reinstall run without a TTY can leave the plugin disabled; both must hold after apply.
# `hermes config get` reads $HERMES_HOME, so this checks the profile being worked on.
plugin_enabled() { (cd "$HOME" && hermes config get plugins.enabled 2>/dev/null) | grep -Eq "^[[:space:]]*- $PLUG_ID\$"; }
provider() { (cd "$HOME" && hermes config get model.provider 2>/dev/null) || true; }
revision() { /usr/bin/plutil -extract "$PLUG_ID.revision" raw -o - "$META" 2>/dev/null || echo "?"; }
files_ok() { [ "$(sha "$PLUG/directsdk.py")" = $WANT_DIRECTSDK ] && [ "$(sha "$PLUG/__init__.py")" = $WANT_INIT ]; }
s36_ok() { [ "$(sha "$PLUG/directsdk_setup.py")" = $WANT_SETUP ]; }
state() {
  say "HERMES_HOME:          $HH"
  say "hermes commit:        $(git -C "$HA" rev-parse HEAD 2>/dev/null) (want $CORE_COMMIT)"
  say "core streaming fix:   $(core_has_streaming && echo present || echo MISSING)"
  say "plugin revision:      $(revision) (want $PLUGIN_SHA)"
  say "plugin directsdk.py:  $([ "$(sha "$PLUG/directsdk.py")" = $WANT_DIRECTSDK ] && echo patched || echo not-patched)"
  say "plugin __init__.py:   $([ "$(sha "$PLUG/__init__.py")" = $WANT_INIT ] && echo as-pinned || echo different)"
  say "plugin S36 setup:     $(s36_ok && echo patched || echo not-patched)"
  say "plugin enabled:       $(plugin_enabled && echo yes || echo NO)"
  say "model.provider:       $(provider) (want $PLUG_ID)"
}
complete() {
  [ "$(git -C "$HA" rev-parse HEAD 2>/dev/null)" = "$CORE_COMMIT" ] && core_has_streaming && files_ok && s36_ok \
    && [ "$(revision)" = "$PLUGIN_SHA" ] && plugin_enabled && [ "$(provider)" = "$PLUG_ID" ]
}

case "$MODE" in
check)
  state
  complete && say "RESULT: applied" || say "RESULT: not applied (apply would change this profile)"
  ;;
verify)
  state
  complete && { say "VERIFIED"; exit 0; } || { say "NOT VERIFIED"; exit 1; }
  ;;
apply)
  patchfiles_ok || exit 1
  [ "$(git -C "$HA" rev-parse HEAD)" = "$CORE_COMMIT" ] || { say "STOP: Hermes is not at $CORE_COMMIT"; exit 1; }
  core_has_streaming || { say "STOP: the core streaming fix is missing from $HA"; exit 1; }
  [ "$(provider)" = "$PLUG_ID" ] || { say "STOP: model.provider is '$(provider)', not $PLUG_ID, before apply"; exit 1; }
  if complete; then say "Already applied; nothing changed."; state; exit 0; fi
  STAMP=$(date +%Y%m%d-%H%M%S); BK="$HH/backups/directsdk-v0235-$STAMP"
  mkdir -p "$BK"; chmod 700 "$BK"
  cp -R "$PLUG" "$BK/plugin"; cp "$META" "$BK/"
  say "backup: $BK"
  if files_ok && [ "$(revision)" = "$PLUGIN_SHA" ]; then
    say "pin + liveness already in place; not reinstalling"
  else
    (cd "$HOME" && hermes plugins install NousResearch/hermes-official-plugins#claude-subscription-directsdk \
       --ref "$PLUGIN_SHA" --force --enable --yes-deps) >/dev/null
    (cd "$PLUG" && patch -p1 -s --forward < "$PLUGIN_PATCH")
    say "plugin: pinned $PLUGIN_SHA and liveness patch applied"
  fi
  if ! s36_ok; then
    (cd "$PLUG" && git apply -p2 --check "$S36_PATCH" && git apply -p2 "$S36_PATCH")
    say "plugin: S36 caller identity applied"
  fi
  if ! plugin_enabled; then
    say "plugin was left disabled by the reinstall; enabling it"
    (cd "$HOME" && hermes plugins enable --no-allow-tool-override "$PLUG_ID") >/dev/null
  fi
  state
  complete && say "VERIFIED. Restart the gateway; Cmd+Q Hermes.app and relaunch; restart any 'hermes serve'." \
           || { say "Verification failed. Run: $0 undo $BK"; exit 1; }
  ;;
undo)
  BK="${2:-$(ls -d "$HH"/backups/directsdk-v0235-* 2>/dev/null | sort | head -1)}"
  [ -n "$BK" ] && [ -d "$BK/plugin" ] || { say "no backup found"; exit 1; }
  say "restoring from $BK (other v0235 backups: $(ls -d "$HH"/backups/directsdk-v0235-* 2>/dev/null | wc -l | tr -d ' ') total)"
  rm -rf "$PLUG"; cp -R "$BK/plugin" "$PLUG"; cp "$BK/.install-metadata.json" "$META"
  say "restored. Restart the gateway; Cmd+Q Hermes.app and relaunch."; state
  ;;
*) say "usage: $0 check|verify|apply|undo [backup dir]"; exit 2 ;;
esac
