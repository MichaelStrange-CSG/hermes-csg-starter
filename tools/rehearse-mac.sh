#!/bin/bash
# Maintainer rehearsal: run the whole macOS kit in a throwaway HOME. Never touches the real ~/.hermes.
#
#   bash tools/rehearse-mac.sh                                   all stages, 60-soul (sample drafts), 90-report
#   STAGES="00-preflight 10-hermes" bash tools/rehearse-mac.sh   a subset (in the order given)
#   REHEARSAL_RESUME=<earlier rehearsal dir> STAGES="40-desktop ..." bash tools/rehearse-mac.sh
#   REHEARSAL_BASE=<folder> ...                                  where rehearsal folders go
#                                                                (default ~/hermes-starter-rehearsals)
#   REHEARSAL_EXTRA_PLISTS="<glob> ..." ...                      more LaunchAgent plist globs to guard
#
# Layout: $REHEARSAL_BASE/<stamp>/{home,shims,tmp,shim-calls.log,live-*.txt}. Never inside ~/.hermes, no spaces.
# KEPT at the end (inspect it, then delete it: see MAINTAINERS.md "Rehearsal").
# - home/: HOME for every stage. ~/Library/Keychains, ~/.claude, ~/.claude.json and the claude binary are
#   linked in, so the model test and verify chats use the maintainer's real Claude login (read-only use).
#   The kit (git-tracked + new not-ignored files, never logs/ or dist/) is copied to home/hermes-csg-starter.
# - Every stage runs under `env -i` with PATH = shims, then the throwaway ~/.local/bin, then system paths;
#   lib.sh puts the shim folder (STARTER_SHIM_DIR) back in front after adding Homebrew's folder.
#   shims/ (every call logged to shim-calls.log):
#     defaults, open, osascript, afplay, say, killall, pkill  -> never run (exit 0, no output)
#     launchctl -> getenv/setenv/unsetenv exit 0; everything else answers 113 (launchd's "no such service"),
#                  so Hermes sees no background service for the throwaway home, skips its launchd one-off job
#                  and starts a plain child backend for that home instead
#     ps (prints nothing), pgrep (exit 1) -> hide every process, so nothing run here can find the live backend
#     brew      -> --version and `list ...` pass through read-only to the real Homebrew; everything else
#                  (install, services, update, ...) logged, NOT run
#     xcode-select -> only -p passes through;  sudo -> refused (exit 1)
# - STARTER_REHEARSAL=1: 48-backup prints WOULD RUN instead of installing/starting Hermes' background
#   service (Hermes writes that LaunchAgent under the REAL account home, which no HOME change can fence).
# - Live guard: sha256 of the real ~/.hermes/{config.yaml,SOUL.md,tools/facts.json}, the real checkout's HEAD
#   and `git status` hash, every ~/Applications/Hermes*.app app.asar, every file name in the real
#   ~/Library/LaunchAgents plus the hash of each ai.hermes.* plist (and REHEARSAL_EXTRA_PLISTS), and the live
#   ai.hermes.gateway / ai.hermes.serve PIDs from the real `launchctl list`. Taken before, re-taken after EVERY
#   stage and diffed: any change stops the run at once (exit 3).
# - At the end every process whose command line starts inside home/ is sent TERM (Hermes' child backend for the
#   throwaway home does not reliably exit when idle) and the number left is printed.
# Exit: 0 only when every stage ran clean; 1 = a stage failed (the report is still written); 2 = setup
# refused; 3 = a live file or PID changed.
#
# NOT exercised here (say so in any rehearsal summary):
# - 02-admin on a Mac that already has the Command Line Tools and a user-owned Homebrew: only the "already
#   installed" path runs. xcode-select --install, the Homebrew .pkg download/signature check and Installer never run.
# - 45-brew-tools: brew install / --cask / dry run are shimmed (logged, not run); versions are checked against
#   this Mac's existing Homebrew. A fresh Homebrew install is first tested on a real Mac.
# - 48-backup's background service (WOULD RUN line) and its verify check.
# - The person's clicks (Command Line Tools window, Installer, macOS Allow prompts) and the SOUL interview.
set -u
KIT_SRC="$(cd "$(dirname "$0")/.." && pwd)"
REAL_HOME="$HOME"
STAMP="$(date +%Y%m%d-%H%M%S)"
BASE="${REHEARSAL_BASE:-$REAL_HOME/hermes-starter-rehearsals}"
R="${REHEARSAL_RESUME:-$BASE/$STAMP}"; H="$R/home"; SH="$R/shims"; KIT="$H/hermes-csg-starter"; CALLS="$R/shim-calls.log"
case "$R" in "$REAL_HOME/.hermes"*|*" "*) echo "refusing: rehearsal folder must be outside ~/.hermes and have no spaces ($R)" >&2; exit 2 ;; esac
RESUME=0
if [ -n "${REHEARSAL_RESUME:-}" ]; then
  [ -d "$KIT" ] && [ -f "$R/live-before.txt" ] || { echo "refusing: $R is not a rehearsal folder" >&2; exit 2; }
  RESUME=1
else
  [ -e "$R" ] && { echo "refusing: $R already exists" >&2; exit 2; }
  mkdir -p "$H/.local/bin" "$H/Library" "$H/Desktop" "$H/Applications" "$R/tmp" "$SH"
  : > "$CALLS"
  # Claude login (read-only use)
  ln -s "$REAL_HOME/Library/Keychains" "$H/Library/Keychains"
  [ -e "$REAL_HOME/.claude" ] && ln -s "$REAL_HOME/.claude" "$H/.claude"
  [ -e "$REAL_HOME/.claude.json" ] && ln -s "$REAL_HOME/.claude.json" "$H/.claude.json"
  CL="$(command -v claude)"; [ -n "$CL" ] && ln -s "$CL" "$H/.local/bin/claude"
  # Kit copy
  mkdir -p "$KIT"
  git -C "$KIT_SRC" ls-files -z --cached --others --exclude-standard | tr '\0' '\n' | grep -vE '^(logs|dist|\.git)(/|$)' | tr '\n' '\0' \
    | ( cd "$KIT_SRC" && tar -cf - --null -T - ) | tar -xf - -C "$KIT" || { echo "kit copy failed" >&2; exit 2; }
  echo "kit copied: $(find "$KIT" -type f | wc -l | tr -d ' ') files -> $KIT"
  # Sample SOUL drafts so stage 60 can be exercised.
  mkdir -p "$KIT/soul-drafts"
  cat > "$KIT/soul-drafts/work-SOUL.md" <<'EOF'
# Identity

You are a calm, precise operator working for Rehearsal User, project lead. The work is office moves and small IT projects: desks, phones, laptops, printers, and the project paperwork that ties them together. You are a sharp project lead who tracks every loose end, not a chatbot performing helpfulness.

You exist to get each project to done on the date promised, and to leave a record someone else can trust.

# Style

- Direct, plain, and specific. Name the system, the setting, the evidence, and the next action.
- Match length to the ask. A status check gets a status.
- Lead with the answer or the action. Context comes after, only if it changes the decision.
- Every project update ends with owner, date, and next step.

# Judgment

- Assume production until told otherwise. Default to careful, auditable, least-surprise changes.
- Separate observed fact, inference, and guess. Say which is which.
- Before sending anything to a customer, committing to a price or date, or changing a schedule: show it and wait for a yes.

# Confidentiality

- Customer and company data is confidential. Keep it in the task.
- This is the Work profile. Personal matters belong to the Home profile.

# Avoid

- Filler, praise, and restating the request.
- Inventing part numbers, versions, or ticket facts you have not verified.
EOF
  sed 's/office moves and small IT projects.*/personal: house projects, family logistics, travel and hobbies./' \
    "$KIT/soul-drafts/work-SOUL.md" > "$KIT/soul-drafts/home-SOUL.md"
fi

# --- Shims ----------------------------------------------------------------------------------------------------
mkshim() { printf '#!/bin/bash\n%s\n' "$2" > "$SH/$1"; chmod 755 "$SH/$1"; }
LOGL="echo \"\$(date '+%F %T') \$(basename \"\$0\") \$*\" >> '$CALLS'"
for t in defaults open osascript afplay say killall pkill; do mkshim "$t" "$LOGL
exit 0"; done
mkshim launchctl "$LOGL
case \"\${1:-}\" in getenv|setenv|unsetenv) exit 0 ;; esac
exit 113"
mkshim ps "$LOGL
exit 0"
mkshim pgrep "$LOGL
exit 1"
mkshim sudo "$LOGL
echo 'sudo is not allowed in the rehearsal' >&2
exit 1"
REAL_BREW=/opt/homebrew/bin/brew; [ -x "$REAL_BREW" ] || REAL_BREW=/usr/local/bin/brew
mkshim brew "case \"\${1:-}\" in
  --version) exec $REAL_BREW --version ;;
  list) exec $REAL_BREW \"\$@\" ;;
  *) $LOGL; exit 0 ;;
esac"
mkshim xcode-select "if [ \"\${1:-}\" = -p ]; then exec /usr/bin/xcode-select -p; fi
$LOGL
exit 0"

# --- Live guard -------------------------------------------------------------------------------------------------
h() { shasum -a 256 "$1" 2>/dev/null | awk '{print $1}' || true; }
live_snapshot() {
  echo "facts.json $(h "$REAL_HOME/.hermes/tools/facts.json")"
  echo "config.yaml $(h "$REAL_HOME/.hermes/config.yaml")"
  echo "SOUL.md $(h "$REAL_HOME/.hermes/SOUL.md")"
  echo "HEAD $(git -C "$REAL_HOME/.hermes/hermes-agent" rev-parse HEAD 2>/dev/null)"
  echo "status $(git --no-optional-locks -C "$REAL_HOME/.hermes/hermes-agent" status --porcelain 2>/dev/null | shasum -a 256 | awk '{print $1}')"
  local a f g
  for a in "$REAL_HOME"/Applications/Hermes*.app; do [ -d "$a" ] && echo "app $(basename "$a") $(h "$a/Contents/Resources/app.asar")"; done
  echo "LaunchAgents $(ls "$REAL_HOME/Library/LaunchAgents" 2>/dev/null | tr '\n' ' ')"
  for g in 'ai.hermes.*' ${REHEARSAL_EXTRA_PLISTS:-}; do
    for f in "$REAL_HOME"/Library/LaunchAgents/$g; do [ -f "$f" ] && echo "plist $(basename "$f") $(h "$f")"; done
  done
  /bin/launchctl list 2>/dev/null | awk '$3=="ai.hermes.gateway"||$3=="ai.hermes.serve" {print "pid " $3 " " $1}'
}
[ "$RESUME" = 1 ] || live_snapshot > "$R/live-before.txt"
live_ok() { live_snapshot > "$R/live-after.txt"; diff "$R/live-before.txt" "$R/live-after.txt" > "$R/live-diff.txt"; }
live_ok || { echo "Live state already differs from live-before.txt:"; cat "$R/live-diff.txt"; exit 3; }

# --- Run --------------------------------------------------------------------------------------------------------
ALL="00-preflight 02-admin 05-claude-cli 10-hermes 15-patches 20-plugin 25-model 30-profiles 35-config 38-envs 40-desktop 45-brew-tools 48-backup 50-verify"
STAGES="${STAGES:-$ALL}"
run() {
  env -i HOME="$H" USER="$(id -un)" LOGNAME="$(id -un)" SHELL=/bin/zsh TERM=xterm-256color LANG=en_US.UTF-8 \
      TMPDIR="$R/tmp" PATH="$SH:$H/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
      STARTER_SHIM_DIR="$SH" STARTER_REHEARSAL=1 HERMES_RUNTIME_DIR="$H/.hermes/tools" LEFTHOOK=0 \
      /bin/bash "$KIT/scripts/mac/$1.sh" "${@:2}"
}
echo "rehearsal: $R"; echo "stages: $STAGES"
mkdir -p "$KIT/logs"
RC=0; FAILED=""; T0=$(date +%s)
for s in $STAGES; do
  [ -f "$KIT/scripts/mac/$s.sh" ] || { echo "no such stage: $s" >&2; RC=2; FAILED="$s"; break; }
  S0=$(date +%s); echo ">>> $s $(date +%H:%M:%S)"
  run "$s" 2>&1 | tee "$KIT/logs/$s.out"; SRC=${PIPESTATUS[0]}
  echo "<<< $s rc=$SRC ($(( $(date +%s) - S0 ))s)"
  if ! live_ok; then echo "LIVE STATE CHANGED after $s. Stopping now. Diff:"; cat "$R/live-diff.txt"; echo "Kept: $R"; exit 3; fi
  [ "$SRC" -eq 0 ] || { RC=1; FAILED="$s"; break; }
done
if [ $RC -eq 0 ] && [ -z "${STAGES_ONLY:-}" ]; then
  for w in work home; do
    echo ">>> 60-soul $w"; run 60-soul "$w" "soul-drafts/$w-SOUL.md"; SRC=$?; echo "<<< 60-soul $w rc=$SRC"
    [ $SRC -eq 0 ] || { RC=1; FAILED="60-soul-$w"; }
  done
fi
printf -- '- Maintainer rehearsal run (tools/rehearse-mac.sh), stages: %s\n' "$STAGES" > "$KIT/logs/installer-notes.md"
[ -n "$FAILED" ] && printf -- '- Stopped at %s.\n' "$FAILED" >> "$KIT/logs/installer-notes.md"
run 90-report logs/installer-notes.md
live_ok || { echo "LIVE STATE CHANGED during the report. Diff:"; cat "$R/live-diff.txt"; echo "Kept: $R"; exit 3; }
echo; sed -n 1,24p "$KIT/INSTALL-REPORT.md" 2>/dev/null
# Stop anything still running from the throwaway home. Only processes whose command line starts inside this
# rehearsal's home are touched (never by name: the live backend runs the same programs).
for p in $(/bin/ps -axo pid=,command= | awk -v h="$H/" 'index($2, h) == 1 {print $1}'); do kill -TERM "$p" 2>/dev/null; done
sleep 3
left="$(/bin/ps -axo command= | awk -v h="$H/" 'index($1, h) == 1' | wc -l | tr -d ' ')"
echo "rehearsal processes left running: $left"
live_ok || { echo "LIVE STATE CHANGED at cleanup. Diff:"; cat "$R/live-diff.txt"; exit 3; }
echo "shim calls (not run): $(wc -l < "$CALLS" | tr -d ' ') -> $CALLS"
echo "live state unchanged (live-before.txt = live-after.txt); total $(( $(date +%s) - T0 ))s"
echo "Kept: $R"
echo "rehearsal exit=$RC${FAILED:+ (failed: $FAILED)}"
exit $RC
