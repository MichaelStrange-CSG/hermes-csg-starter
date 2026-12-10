#!/bin/bash
# Shared helpers for the macOS install scripts. Sourced, never run directly.
# Every stage appends one line per result to logs/status.txt; 90-report.sh turns that into the report.
set -u

STARTER_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOG_DIR="$STARTER_ROOT/logs"
STATUS_FILE="$LOG_DIR/status.txt"
FLAGS="$LOG_DIR/flags.txt"
mkdir -p "$LOG_DIR"

# Homebrew's folder: /opt/homebrew on Apple Silicon, /usr/local on Intel (its repository in /usr/local/Homebrew).
if [ "$(uname -m)" = arm64 ]; then BREW_PREFIX=/opt/homebrew; BREW_REPO=/opt/homebrew
else BREW_PREFIX=/usr/local; BREW_REPO=/usr/local/Homebrew; fi
BREW_BIN="$BREW_PREFIX/bin/brew"

# Hermes publishes its command in ~/.local/bin; Claude Code's shell may not have it on PATH yet.
export PATH="$HOME/.local/bin:$BREW_PREFIX/bin:$BREW_PREFIX/sbin:$PATH"
# Maintainer rehearsal only (tools/rehearse-mac.sh): its fake launchctl/brew/open/... go back in front.
# Unset on a real install. Stages call those tools by bare name only.
[ -n "${STARTER_SHIM_DIR:-}" ] && export PATH="$STARTER_SHIM_DIR:$PATH"
# pnpm in the Hermes checkout can install git hooks; none may run during an install.
export LEFTHOOK=0
# Homebrew: never refresh itself or clean up/upgrade other packages as a side effect of the kit's installs.
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALL_UPGRADE=1 HOMEBREW_NO_ENV_HINTS=1

lock() { tr -d '\r' < "$STARTER_ROOT/VERSIONS.lock" | grep -E "^$1=" | head -1 | cut -d= -f2-; }

_redact() { sed -e "s#$HOME#~#g" -e "s#$(id -un)#<user>#g"; }
status_add() { printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${STAGE:-?}" "$1" "$2" | _redact >> "$STATUS_FILE"; }

say()  { printf '%s\n' "$*"; }
ok()   { printf '  OK    %s\n' "$*"; status_add OK "$*"; }
info() { printf '  INFO  %s\n' "$*"; status_add INFO "$*"; }
warn() { printf '  WARN  %s\n' "$*"; status_add WARN "$*"; }
action() { printf '  ACTION  %s\n' "$*"; status_add ACTION "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; status_add FAIL "$*"; printf '\nSTOPPED in %s: %s\nDo not work around this. Report it to the user.\n' "${STAGE:-?}" "$*"; exit 1; }
# Stop with a specific exit code and status type (waiting on the person, not broken).
stop_with() { local code="$1" type="$2"; shift 2; printf '  %-5s %s\n' "$type" "$*"; status_add "$type" "$*"; exit "$code"; }

# A Terminal window first opened by a Hermes chat inherits that chat's HERMES_* variables; the install
# must not act as if inside a chat. The rehearsal's HERMES_RUNTIME_DIR survives only under STARTER_SHIM_DIR.
scrub_hermes_env() {
  local keep="${HERMES_RUNTIME_DIR:-}" v
  for v in $(env | grep -oE '^HERMES_[A-Z0-9_]+' | sort -u); do unset "$v"; done
  [ -n "${STARTER_SHIM_DIR:-}" ] && [ -n "$keep" ] && export HERMES_RUNTIME_DIR="$keep"
  return 0
}

stage_start() {
  scrub_hermes_env
  STAGE="$1"; say ""; say "=== $1 ==="; status_add START "$1"
  rm -f "$LOG_DIR/$1.exit"
  # Long stages run in the background; the .exit file tells the agent the stage finished and how.
  trap 'echo $? > "$LOG_DIR/$STAGE.exit"' EXIT
  # A stage killed from outside (agent tool time limit, Ctrl-C) must not look like success: without these
  # traps bash ran the EXIT trap with status 0 and wrote 0 to the .exit file (seen in the v1.1.0 link test).
  trap 'status_add FAIL "Stopped from outside by SIGTERM (killed or timed out)"; exit 143' TERM
  trap 'status_add FAIL "Stopped from outside by SIGINT"; exit 130' INT
  trap 'status_add FAIL "Stopped from outside by SIGHUP"; exit 129' HUP
}
stage_done()  { say "=== $STAGE: done ==="; status_add DONE "$STAGE"; }

# key=value facts for the report (last value wins). Values never hold secrets or emails.
flag_set() { printf '%s=%s\n' "$1" "$2" | _redact >> "$FLAGS"; }
flag_get() { grep -E "^$1=" "$FLAGS" 2>/dev/null | tail -1 | cut -d= -f2-; }

sha256() { shasum -a 256 "$1" 2>/dev/null | awk '{print $1}'; }
# sha256 with CRLF normalized to LF, so the same file hashes the same on Windows and macOS.
sha_lf() { [ -f "$1" ] || return 0; tr -d '\r' < "$1" | shasum -a 256 | awk '{print $1}'; }
# Pinned kit file: sha256 must match VERSIONS.lock <KEY>.
asset_ok() { [ -f "$1" ] && [ "$(sha256 "$1")" = "$(lock "$2")" ]; }
require_asset() { asset_ok "$1" "$2" || fail "Kit file ${1#"$STARTER_ROOT"/} does not match its checksum in VERSIONS.lock ($2). The kit copy is damaged or changed; do not use it."; }

# ver_ge A B: true when dotted version A >= B (leading "v" ignored).
ver_ge() {
  local IFS=.; local -a a=(${1#v}) b=(${2#v}); local i
  for i in 0 1 2 3; do
    local x=${a[$i]:-0} y=${b[$i]:-0}
    x=${x%%[!0-9]*}; y=${y%%[!0-9]*}; x=${x:-0}; y=${y:-0}
    ((10#$x > 10#$y)) && return 0
    ((10#$x < 10#$y)) && return 1
  done
  return 0
}

HERMES_HOME_DIR="$HOME/.hermes"
HERMES_CHECKOUT="$HERMES_HOME_DIR/hermes-agent"
# The kit's two profiles: Hermes' built-in "default" (shown as Work) and "home".
PROFILES="default home"
profile_name() { [ "$1" = default ] && echo Work || echo "$1"; }
profile_dir() { [ "$1" = default ] && echo "$HERMES_HOME_DIR" || echo "$HERMES_HOME_DIR/profiles/$1"; }

hermes_bin() { command -v hermes 2>/dev/null || { [ -x "$HOME/.local/bin/hermes" ] && echo "$HOME/.local/bin/hermes"; }; }
claude_bin() { command -v claude 2>/dev/null || { [ -x "$HOME/.local/bin/claude" ] && echo "$HOME/.local/bin/claude"; }; }
# hp <profile> <args...>: hermes for one profile, always with -p (bare `hermes` follows a sticky active
# profile) and run from $HOME so a repo's AGENTS.md in the current folder never steers it.
hp() { local p="${1:-default}"; shift; ( cd "$HOME" && hermes -p "$p" "$@" ); }
hcfg() { hp "$1" config get "$2" 2>/dev/null | tail -1 | tr -d '\r'; }
hcfg_json() { hp "$1" config get "$2" --json 2>/dev/null | tail -1; }

# Hermes home of a profile (default unless an argument is given), from Hermes itself.
hermes_home() {
  local p; p="$(hp "${1:-default}" config path 2>/dev/null | tail -1)"
  [ -n "$p" ] && dirname "$p"
}

# Run a command with a time limit (macOS has no `timeout`).
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }

# Python for small JSON jobs. /usr/bin/python3 needs Apple's Command Line Tools (stage 02).
py() { /usr/bin/python3 -I "$@"; }
clt_ok() { local p; p="$(xcode-select -p 2>/dev/null)" && [ -x "$p/usr/bin/git" ]; }

# Homebrew: installed, and owned by this user (no admin needed to add packages)?
brew_owner() { stat -f %Su "$BREW_REPO" 2>/dev/null; }
brew_ready() { [ -x "$BREW_BIN" ]; }
brew_usable() { brew_ready && [ "$(brew_owner)" = "$(id -un)" ]; }
# LibreOffice's soffice (Homebrew cask link, or the app in ~/Applications or /Applications).
soffice_bin() { local c; for c in "$(command -v soffice 2>/dev/null)" "$HOME/Applications/LibreOffice.app/Contents/MacOS/soffice" \
  "/Applications/LibreOffice.app/Contents/MacOS/soffice"; do [ -n "$c" ] && [ -x "$c" ] && { echo "$c"; return 0; }; done; return 1; }

# The Claude plugin's reviewed apply script (pin + liveness + caller identity), run for one profile.
PLUGIN_SCRIPT="$STARTER_ROOT/patches/plugin/apply-v0235-directsdk.sh"
plugin_script() {  # <profile> check|verify|apply
  local p="$1"; shift
  HERMES_HOME="$(profile_dir "$p")" HERMES_AGENT_DIR="$HERMES_CHECKOUT" \
    V0235_PATH_PREFIX="${STARTER_SHIM_DIR:+$STARTER_SHIM_DIR:}$HOME/.local/bin" bash "$PLUGIN_SCRIPT" "$@"
}

# The Hermes checkout matches patches/core/STARTER-TREE.sha256 (every file the patch stack changes or adds).
TREE_FILE="$STARTER_ROOT/patches/core/STARTER-TREE.sha256"
tree_ok() { ( cd "$HERMES_CHECKOUT" && shasum -a 256 -c --quiet "$TREE_FILE" >/dev/null 2>&1 ); }
changed_count() { git -C "$HERMES_CHECKOUT" status --porcelain --untracked-files=all 2>/dev/null | wc -l | tr -d ' '; }

# The plugin refuses to run when these are set, and they would bill an API key instead of the plan.
# Record which were set (preflight warns), then clear them for this script and its children only.
CONFLICT_VARS="ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_FOUNDRY_API_KEY CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY"
CONFLICTS_FOUND=""
for _v in $CONFLICT_VARS; do [ -n "${!_v:-}" ] && CONFLICTS_FOUND="$CONFLICTS_FOUND $_v"; unset "$_v"; done
# Remember whether Claude Code launched us (the Claude app sets some of the vars above for its own session).
IN_CLAUDE_CODE=0; [ -n "${CLAUDECODE:-}${CLAUDE_CODE_ENTRYPOINT:-}" ] && IN_CLAUDE_CODE=1
# Where a variable would persist for Hermes: a shell startup file or the macOS GUI (launchctl) environment.
# Prints the source, or nothing when it only exists in this session.
persistent_source() {
  local v="$1" f
  for f in "$HOME/.zshenv" "$HOME/.zprofile" "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.bashrc" "$HOME/.profile"; do
    grep -qsE "^[[:space:]]*(export[[:space:]]+)?$v=" "$f" && { echo "~/${f##*/}"; return; }
  done
  [ -n "$(launchctl getenv "$v" 2>/dev/null)" ] && echo "launchctl (macOS app environment)"
}
# These scripts run inside Claude Code; don't let its session markers leak into the claude processes Hermes starts.
unset CLAUDECODE CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SSE_PORT CLAUDE_CODE_EXECPATH 2>/dev/null

# True when plugin $2 is enabled in profile $1. --plain prints full names.
plugin_enabled() { hp "$1" plugins list --enabled --plain 2>/dev/null | awk '{print $NF}' | grep -qx "$2"; }

# Hermes answers a one-line test prompt. Usage: hermes_ask <profile> <seconds> <prompt>. Prints the reply.
hermes_ask() {
  local p="${1:-default}" t="$2" q="$3"
  ( cd "$HOME" && with_timeout "$t" hermes -p "$p" chat -Q -q "$q" 2>&1 )
}

# config/starter-config.tsv: key<TAB>value<TAB>note. Lines starting with # and the header row are skipped.
# Prints "key<TAB>value" per row. Split by hand: `read` with IFS=tab would merge an empty value cell.
config_rows() {
  local line key rest value
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"; key="${line%%$'\t'*}"; rest=""; [ "$key" = "$line" ] || rest="${line#*$'\t'}"
    value="${rest%%$'\t'*}"
    key="$(printf '%s' "$key" | sed 's/[[:space:]]*$//')"
    [ -n "$key" ] || continue
    case "$key" in \#*|key) continue ;; esac
    printf '%s\t%s\n' "$key" "$value"
  done < "$STARTER_ROOT/config/starter-config.tsv"
}
# same_value <want> <got-json>: the TSV value (JSON, or a bare scalar as `config set` takes it) equals what
# `config get --json` printed.
same_value() { py - "$1" "$2" <<'PY'
import json, sys
want, got = sys.argv[1], sys.argv[2]
def parse(v):
    s = v.strip()
    try: return json.loads(s)
    except ValueError: pass
    low = s.lower()
    if low in ("true", "yes", "on"): return True
    if low in ("false", "no", "off"): return False
    if low in ("null", "none", "~"): return None
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "'\"": return s[1:-1]
    return s
try: g = json.loads(got)
except ValueError: sys.exit(1)
w = parse(want)
if isinstance(w, (int, float)) and not isinstance(w, bool) and isinstance(g, (int, float)) and not isinstance(g, bool):
    sys.exit(0 if float(w) == float(g) else 1)
sys.exit(0 if w == g else 1)
PY
}

# Version checks of a python environment against VERSIONS.lock (stages 38 and 50).
pyver() { "$1" -I -c "import importlib.metadata as m; print(m.version('$2'))" 2>/dev/null; }
# meets_requirement <version> <constraints like >=3.1.1,<3.2>
meets_requirement() {
  local got="$1" c op v; local IFS=','; local -a cs=($2)
  for c in "${cs[@]}"; do
    op="$(printf '%s' "$c" | sed -E 's/^([<>=!]+).*/\1/')"; v="${c#"$op"}"
    case "$op" in ">=") ver_ge "$got" "$v" ;; "<") ! ver_ge "$got" "$v" ;; "<=") ver_ge "$v" "$got" ;;
      ">") ver_ge "$got" "$v" && [ "$got" != "$v" ] ;; "==") [ "$got" = "$v" ] ;; *) false ;; esac || return 1
  done
  return 0
}
# Interpreter of a profile's named environment (documents or data) from Hermes itself (same arguments as
# stage 38, so this reuses the environment it built; never builds a different one).
env_python() {  # <profile> documents|data
  local -a args
  if [ "$2" = documents ]; then read -r -a args <<< "$(lock DOCUMENTS_ENV_ARGS)"
  else local r; local IFS='|'; for r in $(lock DATA_ENV_REQUIREMENTS); do args+=(--requirement "$r"); done; fi
  hp "$1" pm environment "$2" "${args[@]}" 2>/dev/null | tail -1
}
