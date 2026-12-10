#!/bin/bash
# Build the Hermes desktop app on this Mac from the patched, pinned source, check the Desktop patch markers
# (assets/desktop-markers.sh --starter), and put it in ~/Applications (an older copy there is moved aside;
# refused while it is open). Building locally keeps it pinned and works on Intel Macs. 5-15 minutes; run it
# detached and wait for logs/40-desktop.exit. `hermes desktop --build-only` only refreshes app copies it
# already owns, so the copy is done here.
source "$(dirname "$0")/lib.sh"
stage_start "40-desktop"
MARKERS="$STARTER_ROOT/assets/desktop-markers.sh"
require_asset "$MARKERS" DESKTOP_MARKERS_SHA256
[ -n "$(hermes_bin)" ] || fail "hermes command not found. Run 10-hermes.sh first."
tree_ok || fail "The Hermes code is not the patched tree. Run 15-patches.sh first; never build an unpatched app."
read -r -a MARGS <<< "$(lock DESKTOP_MARKERS_ARGS)"
APP_DEST="$HOME/Applications/Hermes.app"

markers_ok() {  # app -> 0 when every line is ok (judged by exit code and a known-good line set)
  local out rc; out="$(bash "$MARKERS" "${MARGS[@]}" "$1" 2>&1)"; rc=$?
  printf '%s\n' "$out" > "$LOG_DIR/40-markers.txt"
  [ $rc -eq 0 ] && ! printf '%s\n' "$out" | grep -qvE '^(ok |ALL MARKERS PRESENT$)'
}
REL="$HERMES_CHECKOUT/apps/desktop/release"
find_build() { local d; for d in mac-arm64 mac mac-universal; do [ -d "$REL/$d/Hermes.app" ] && { echo "$REL/$d/Hermes.app"; return; }; done; }

# Re-run: the installed app already carries every marker and matches the last build -> nothing to do.
BUILT="$(find_build)"
if [ -n "$BUILT" ] && [ -d "$APP_DEST" ] && cmp -s "$BUILT/Contents/Resources/app.asar" "$APP_DEST/Contents/Resources/app.asar" && markers_ok "$APP_DEST"; then
  ok "Installed app is the current patched build and every marker is present (nothing changed)"
  flag_set DESKTOP "$(sha256 "$APP_DEST/Contents/Resources/app.asar" | cut -c1-12)"
  stage_done; exit 0
fi

info "Building the desktop app (5-15 minutes; log: logs/40-desktop-build.log)"
( cd "$HOME" && hermes -p default desktop --build-only ) > "$LOG_DIR/40-desktop-build.log" 2>&1
RC=$?
[ $RC -eq 0 ] || { tail -30 "$LOG_DIR/40-desktop-build.log" | _redact; fail "Desktop build failed with code $RC (log: logs/40-desktop-build.log). Hermes still works in Terminal ('hermes'); report this to the person who shared this kit."; }
BUILT="$(find_build)"
[ -n "$BUILT" ] || fail "Build finished but no Hermes.app was found under $REL."
ok "Built $(basename "$(dirname "$BUILT")")/Hermes.app"
markers_ok "$BUILT" || { cat "$LOG_DIR/40-markers.txt"; fail "The new app is missing Desktop patch markers (logs/40-markers.txt). Not installing it."; }
ok "Desktop patch markers: $(grep -c '^ok ' "$LOG_DIR/40-markers.txt") ok ($(lock DESKTOP_MARKERS_ARGS))"

mkdir -p "$HOME/Applications"
if [ -d "$APP_DEST" ]; then
  if pgrep -f "$APP_DEST/Contents/MacOS/" >/dev/null 2>&1; then
    fail "Hermes is open. Quit it (Cmd+Q) and run this stage again."
  fi
  OLD="$APP_DEST.old-$(date +%Y%m%d-%H%M%S)"
  mv "$APP_DEST" "$OLD" || fail "Could not move the existing ~/Applications/Hermes.app aside."
  info "Moved the existing app aside to ~/Applications/$(basename "$OLD")"
fi
ditto "$BUILT" "$APP_DEST" || fail "Could not copy Hermes.app to ~/Applications."
xattr -dr com.apple.quarantine "$APP_DEST" 2>/dev/null
cmp -s "$BUILT/Contents/Resources/app.asar" "$APP_DEST/Contents/Resources/app.asar" || fail "The installed app does not match the build."
markers_ok "$APP_DEST" || fail "The installed app is missing Desktop patch markers (logs/40-markers.txt)."
[ -d /Applications/Hermes.app ] && warn "Another Hermes.app exists in /Applications (left alone). Use the one in the Applications folder in the home folder."
flag_set DESKTOP "$(sha256 "$APP_DEST/Contents/Resources/app.asar" | cut -c1-12)"
ok "Installed ~/Applications/Hermes.app (open it from Launchpad, Spotlight or ~/Applications)"
stage_done
exit 0
