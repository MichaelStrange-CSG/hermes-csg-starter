#!/bin/bash
# 02-admin: the only step that may need the person's admin rights. It installs, only if missing:
#   1. Apple's Command Line Tools (required: Apple's own window, the person clicks Install)
#   2. Homebrew, from Homebrew's signed and notarized .pkg (optional: Apple's Installer window, the person
#      clicks through and types their Mac password). Installed this way, Homebrew's folder belongs to the
#      person, so later steps need no admin. Homebrew is only used for the Office/OCR tools (step 45).
# This script never runs sudo and never types a password. It opens Apple's windows and waits.
# Usage: 02-admin.sh                  install what is missing
#        02-admin.sh --skip-homebrew  the person can't get admin rights: Command Line Tools only (if they are
#                                     already there), Homebrew skipped; step 45 then skips the Office/OCR tools
# Exit: 0 done (Homebrew may be skipped with a WARN) | 3 still waiting on the person (re-run when they are
#       done) | 1 FAIL. Re-runnable: each part checks first and skips what is already done.
source "$(dirname "$0")/lib.sh"
stage_start "02-admin"
WAIT_S="${STARTER_ADMIN_WAIT_S:-1200}"     # how long to wait for each click-through (20 min)
ME="$(id -un)"
SKIP_BREW=0; [ "${1:-}" = "--skip-homebrew" ] && SKIP_BREW=1

wait_for() {  # seconds, test command...
  local s="$1"; shift; local t=0
  while [ $t -lt "$s" ]; do "$@" && return 0; sleep 10; t=$((t+10)); done
  "$@"
}
LATER="To add the Office/OCR tools later: get admin rights, then run 02-admin.sh and 45-brew-tools.sh from this kit again (or ask the person who shared this kit with you)."
skip_brew() {  # reason
  warn "Office/OCR tools will be skipped: $1 Everything else installs normally. $LATER"
  flag_set BREW_SKIP "$1"
  ok "Admin step finished (Command Line Tools ready; Homebrew skipped)."
  stage_done; exit 0
}

# --- 1. Command Line Tools (required) --------------------------------------------------------------------
if clt_ok; then
  ok "Apple Command Line Tools already installed ($(xcode-select -p))"
else
  info "Asking macOS to install Apple's Command Line Tools"
  xcode-select --install >/dev/null 2>&1
  action "A macOS window asks to install the Command Line Tools. The person clicks Install (and Agree), may need to enter an admin password, then waits for it to finish (5-15 minutes)."
  if wait_for "$WAIT_S" clt_ok; then ok "Apple Command Line Tools installed"
  else stop_with 3 WAITING "The Command Line Tools are not installed yet. If Apple's window is still downloading, wait and run 02-admin.sh again. If the window closed or failed (for example, no admin rights), ask the person to get admin rights or help from their IT team, then run 02-admin.sh again. Hermes cannot install without these tools."; fi
fi
/usr/bin/git --version >/dev/null 2>&1 || fail "The Command Line Tools report as installed but git does not run. Ask the person who shared this kit with you."

# --- 2. Homebrew (optional) ------------------------------------------------------------------------------
if brew_ready; then
  if [ "$(brew_owner)" = "$ME" ]; then ok "Homebrew already installed and owned by this user"
  else skip_brew "Homebrew in $BREW_PREFIX belongs to another account ($(brew_owner)), so installing tools there would need that account or admin rights."; fi
elif [ "$SKIP_BREW" = 1 ]; then
  skip_brew "the person can't get admin rights for Homebrew's installer right now."
else
  [ -e "$BREW_REPO" ] && skip_brew "the folder $BREW_REPO exists but has no Homebrew in it; it was left alone."
  PKG_DIR="$LOG_DIR/homebrew-pkg"; mkdir -p "$PKG_DIR"
  REL="$(curl -fsSL --http1.1 --retry 3 https://api.github.com/repos/Homebrew/brew/releases/latest)" \
    || skip_brew "GitHub did not answer with the current Homebrew release (network)."
  URL="$(printf '%s' "$REL" | py -c 'import json,sys
d=json.load(sys.stdin)
print(next((a["browser_download_url"] for a in d.get("assets",[]) if a.get("name","").endswith(".pkg")), ""))')"
  case "$URL" in https://github.com/Homebrew/brew/releases/download/*.pkg) ;; *) skip_brew "the Homebrew release has no installer package (.pkg)." ;; esac
  PKG="$PKG_DIR/$(basename "$URL")"
  [ -s "$PKG" ] || curl -fsSL --http1.1 --retry 3 -o "$PKG" "$URL" || skip_brew "the Homebrew installer package did not download."
  # Signed by Homebrew's Apple Developer ID and notarized by Apple, or it is not opened.
  TEAM="$(lock HOMEBREW_PKG_TEAM_ID)"
  SIG="$(pkgutil --check-signature "$PKG" 2>&1)"
  printf '%s' "$SIG" | grep -q "Developer ID Installer:.*($TEAM)" || { rm -f "$PKG"; fail "The Homebrew package is not signed by Homebrew's developer ID ($TEAM). Not opening it. Ask the person who shared this kit with you."; }
  spctl -a -vv -t install "$PKG" 2>&1 | grep -q "accepted" || { rm -f "$PKG"; fail "macOS does not accept the Homebrew package (not notarized). Not opening it. Ask the person who shared this kit with you."; }
  ok "Homebrew installer $(basename "$PKG") downloaded; Apple signature and notarization checked"
  open "$PKG"
  action "Apple's Installer window opened for Homebrew. The person clicks Continue / Install and types their Mac password (needs admin rights)."
  if wait_for "$WAIT_S" brew_ready; then
    [ "$(brew_owner)" = "$ME" ] || skip_brew "Homebrew installed, but $BREW_REPO belongs to $(brew_owner), not this user."
    ok "Homebrew installed in $BREW_PREFIX, owned by this user"
    rm -rf "$PKG_DIR"
  else
    stop_with 3 WAITING "Homebrew is not installed yet. If the Installer window is still open, finish it and run 02-admin.sh again. If the person can't get admin rights, run 02-admin.sh --skip-homebrew instead (everything except the Office/OCR tools installs)."
  fi
fi
BV="$(brew --version 2>/dev/null | head -1)"; flag_set BREW_VERSION "$BV"; flag_set BREW_SKIP ""; ok "$BV"

# Homebrew's commands in new Terminal windows (and for apps that read the login shell).
if ! grep -qs 'brew shellenv' "$HOME/.zprofile"; then
  printf '\n# Homebrew (added by the Hermes starter kit)\neval "$(%s shellenv)"\n' "$BREW_BIN" >> "$HOME/.zprofile"
  ok "Added Homebrew to ~/.zprofile"
fi

ok "Admin step finished. Admin rights are no longer needed for the rest of the install."
stage_done
exit 0
