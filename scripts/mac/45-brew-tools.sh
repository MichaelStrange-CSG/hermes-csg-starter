#!/bin/bash
# 45-brew-tools: OCR / document / data command-line tools and LibreOffice, with Homebrew. No admin rights:
# Homebrew's folder must belong to this user (02-admin installs it that way). When Homebrew isn't available
# (no admin rights, or it belongs to another account) this stage ends with a WARN and skips the tools;
# the rest of Hermes works without them.
#  - dry run printed and saved first (logs/45-brew-dry-run.txt)
#  - formulae BREW_FORMULAE, then the LibreOffice cask into ~/Applications (--appdir)
#  - `brew update` first (refreshes the list of available versions only), then HOMEBREW_NO_AUTO_UPDATE /
#    NO_INSTALL_CLEANUP / NO_INSTALL_UPGRADE (lib.sh): nothing else on the Mac is cleaned up or upgraded
#  - a listed tool already installed below its floor is upgraded (that tool only)
#  - BREW_MIN_VERSIONS floors checked; `brew services list` must not gain anything
# Never touches Homebrew packages outside the listed ones. 5-20 minutes; run it detached.
source "$(dirname "$0")/lib.sh"
stage_start "45-brew-tools"
ME="$(id -un)"
LATER="To add them later: get admin rights, then run 02-admin.sh and 45-brew-tools.sh from this kit again (or ask the person who shared this kit with you)."
skip() {  # reason
  warn "Office/OCR tools skipped: $1 Hermes works without them (it can't read scanned PDFs or convert Office files on its own). $LATER"
  flag_set BREW_TOOLS "skipped"
  stage_done; exit 0
}
if ! brew_ready; then
  R="$(flag_get BREW_SKIP)"; skip "${R:-Homebrew is not installed in $BREW_PREFIX.}"
fi
[ "$(brew_owner)" = "$ME" ] || skip "Homebrew in $BREW_PREFIX belongs to $(brew_owner), not this user, so installing tools would need admin rights."
command -v brew >/dev/null 2>&1 || skip "the brew command is not on PATH."
BV="$(brew --version 2>/dev/null | head -1)"; ok "$BV (owned by this user)"
read -r -a FORMULAE <<< "$(lock BREW_FORMULAE)"
read -r -a CASKS <<< "$(lock BREW_CASKS)"
SVC_BEFORE="$(brew services list 2>/dev/null | awk 'NR>1{print $1}' | sort)"

# --- Refresh Homebrew's package list -----------------------------------------------------------------------
# HOMEBREW_NO_AUTO_UPDATE (lib.sh) stops `brew install` from refreshing the list on its own, so an old local
# list would install old versions (seen on a real install: a months-old list gave a tool below its floor).
# `brew update` only refreshes the list of available versions; it installs and upgrades nothing.
info "Refreshing Homebrew's package list (log: logs/45-brew-update.log)"
if brew update > "$LOG_DIR/45-brew-update.log" 2>&1; then
  ok "Homebrew package list is current"
else
  tail -10 "$LOG_DIR/45-brew-update.log" | _redact
  warn "Could not refresh Homebrew's package list (log: logs/45-brew-update.log). Installing from the list already on this Mac; a version check below may fail."
fi

# --- What is missing ---------------------------------------------------------------------------------------
MISSING=()
for f in "${FORMULAE[@]}"; do
  [ -n "$(brew list --versions "$f" 2>/dev/null)" ] && say "  have $(brew list --versions "$f")" || MISSING+=("$f")
done
LO_APP=""
for a in "$HOME/Applications/LibreOffice.app" "/Applications/LibreOffice.app"; do [ -d "$a" ] && { LO_APP="$a"; break; }; done
CASK_MISSING=()
for c in ${CASKS[@]+"${CASKS[@]}"}; do
  if [ -n "$(brew list --cask --versions "$c" 2>/dev/null)" ]; then say "  have $(brew list --cask --versions "$c") (cask)"
  elif [ "$c" = libreoffice ] && [ -n "$LO_APP" ]; then info "LibreOffice is already installed outside Homebrew (${LO_APP/#$HOME/~}); using it, not installing a second copy."
  else CASK_MISSING+=("$c"); fi
done

if [ ${#MISSING[@]} -eq 0 ] && [ ${#CASK_MISSING[@]} -eq 0 ]; then
  ok "All listed tools already installed (nothing to install)"
else
  # --- Dry run, shown and saved -------------------------------------------------------------------------------
  { echo "# brew install --dry-run (HOMEBREW_NO_AUTO_UPDATE=1) $(date '+%F %T')"
    [ ${#MISSING[@]} -gt 0 ] && brew install --dry-run "${MISSING[@]}" 2>&1
    [ ${#CASK_MISSING[@]} -gt 0 ] && { echo "# casks: ${CASK_MISSING[*]} into ~/Applications"; brew install --cask --dry-run --appdir="$HOME/Applications" "${CASK_MISSING[@]}" 2>&1; }
  } > "$LOG_DIR/45-brew-dry-run.txt"
  _redact < "$LOG_DIR/45-brew-dry-run.txt" | sed 's/^/    /' | head -80
  info "Dry run saved to logs/45-brew-dry-run.txt (formulae: ${MISSING[*]:-none}; casks: ${CASK_MISSING[*]:-none})"
  if [ ${#MISSING[@]} -gt 0 ]; then
    info "Installing ${MISSING[*]} (log: logs/45-brew-install.log)"
    brew install "${MISSING[@]}" > "$LOG_DIR/45-brew-install.log" 2>&1 \
      || { tail -25 "$LOG_DIR/45-brew-install.log" | _redact; fail "brew install failed (log: logs/45-brew-install.log). Hermes itself is fine; continue with the next steps and report this."; }
  fi
  if [ ${#CASK_MISSING[@]} -gt 0 ]; then
    info "Installing ${CASK_MISSING[*]} into ~/Applications (log: logs/45-brew-cask.log)"
    mkdir -p "$HOME/Applications"
    brew install --cask --appdir="$HOME/Applications" "${CASK_MISSING[@]}" > "$LOG_DIR/45-brew-cask.log" 2>&1 \
      || { tail -25 "$LOG_DIR/45-brew-cask.log" | _redact; fail "brew install --cask failed (log: logs/45-brew-cask.log). Hermes itself is fine; continue with the next steps and report this."; }
  fi
  ok "Homebrew installs finished"
fi

# --- Every listed tool present and at least the tested version -------------------------------------------------
for f in "${FORMULAE[@]}"; do [ -n "$(brew list --versions "$f" 2>/dev/null)" ] || fail "$f is not installed after brew install."; done
IFS='|' read -r -a FLOORS <<< "$(lock BREW_MIN_VERSIONS)"
# A listed tool already installed below its floor (an earlier install, or this Mac's own copy) is upgraded,
# that tool only. Tools outside the kit's list are never upgraded.
LOW=()
for e in "${FLOORS[@]}"; do
  name="${e% *}"; want="${e##* }"
  case " ${FORMULAE[*]} " in *" $name "*) ;; *) continue ;; esac
  got="$(brew list --versions "$name" 2>/dev/null | awk '{print $NF}')"; got="${got%%_*}"
  [ -n "$got" ] && ! ver_ge "$got" "$want" && LOW+=("$name")
done
if [ ${#LOW[@]} -gt 0 ]; then
  info "Upgrading ${LOW[*]} (installed below the tested version; log: logs/45-brew-upgrade.log)"
  brew upgrade "${LOW[@]}" > "$LOG_DIR/45-brew-upgrade.log" 2>&1 \
    || { tail -25 "$LOG_DIR/45-brew-upgrade.log" | _redact; fail "brew upgrade ${LOW[*]} failed (log: logs/45-brew-upgrade.log). Hermes itself is fine; continue with the next steps and report this."; }
fi
VERS=""
for e in "${FLOORS[@]}"; do
  name="${e% *}"; want="${e##* }"
  got="$(brew list --versions "$name" 2>/dev/null | awk '{print $NF}')"; got="${got%%_*}"
  [ -n "$got" ] || fail "$name is not installed (it should come with ${FORMULAE[*]})."
  ver_ge "$got" "$want" || fail "$name $got is older than $want, the version this kit was tested with. Hermes itself is fine; continue with the next steps and report this."
  VERS="$VERS $name $got;"
done
ok "Versions at or above the floors:$VERS"
flag_set BREW_TOOLS "${VERS# }"
SOFFICE="$(soffice_bin)" || fail "LibreOffice's soffice command was not found after the install."
LOV="$("$SOFFICE" --version 2>/dev/null | head -1 | awk '{print $2}')"
ok "LibreOffice ${LOV:-?} ($(printf '%s' "$SOFFICE" | _redact))"; flag_set LIBREOFFICE "${LOV:-?}"
command -v pdftotext >/dev/null 2>&1 || fail "pdftotext (Homebrew formula poppler) is missing after the install; the document tools check needs it."

SVC_AFTER="$(brew services list 2>/dev/null | awk 'NR>1{print $1}' | sort)"
NEWSVC="$(comm -13 <(printf '%s\n' "$SVC_BEFORE") <(printf '%s\n' "$SVC_AFTER") | grep -v '^$' | tr '\n' ' ')"
[ -z "$NEWSVC" ] || fail "Homebrew background services appeared after the install: $NEWSVC. Nothing in this install should run in the background."
ok "No Homebrew background services added"
stage_done
exit 0
