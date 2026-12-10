#!/bin/bash
# 48-backup: nightly backup of ~/.hermes (both profiles, chats, memory, settings), local only, as a no-agent
# Hermes cron job at 03:15, plus Hermes' launchd background service so the job also runs with the app closed:
#   ~/.hermes/scripts/hermes_nightly_backup.sh   (assets/nightly-backup/, sha256 checked)
#   hermes cron create '15 3 * * *' --name 'Hermes nightly backup' --script hermes_nightly_backup.sh --no-agent --deliver local
# Zips go to ~/.hermes-backups (readable by this user only); the newest 14 are kept. Nothing leaves this Mac.
# The background service: `hermes gateway install --if-missing --no-start-now --start-on-login` (never
# replaces a running backend), then `hermes gateway start` only when no backend runs. A failure there is a
# WARN: backups then run while the Hermes app is open, and launchd starts the service at the next login.
source "$(dirname "$0")/lib.sh"
stage_start "48-backup"
SRC="$STARTER_ROOT/assets/nightly-backup/hermes_nightly_backup.sh"
DST="$HERMES_HOME_DIR/scripts/hermes_nightly_backup.sh"
NAME="Hermes nightly backup"; SCHED="15 3 * * *"
require_asset "$SRC" NIGHTLY_BACKUP_SHA256
[ -n "$(hermes_bin)" ] || fail "hermes command not found. Run 10-hermes.sh first."
JOBS="$HERMES_HOME_DIR/cron/jobs.json"


# --- Script ---------------------------------------------------------------------------------------------
if [ -f "$DST" ] && cmp -s "$SRC" "$DST"; then
  ok "Backup script already installed"
else
  mkdir -p "$(dirname "$DST")" || fail "Could not create ~/.hermes/scripts."
  [ -f "$DST" ] && cp -p "$DST" "$DST.bak-$(date +%Y%m%d-%H%M%S)"
  cp "$SRC" "$DST.tmp.$$" && chmod 700 "$DST.tmp.$$" && mv "$DST.tmp.$$" "$DST" || fail "Could not install the backup script."
  ok "Backup script installed (~/.hermes/scripts/hermes_nightly_backup.sh)"
fi
asset_ok "$DST" NIGHTLY_BACKUP_SHA256 || fail "Installed backup script does not match the kit copy."
mkdir -p "$HOME/.hermes-backups" && chmod 700 "$HOME/.hermes-backups"

# --- Job (read from Hermes' job file; no Hermes call needed) ---------------------------------------------------
job_state() { [ -f "$JOBS" ] || { echo none; return; }; py - "$JOBS" "$NAME" "$SCHED" <<'PY'
import json, sys
path, name, sched = sys.argv[1:4]
try: d = json.load(open(path))
except Exception: print("unreadable"); sys.exit()
jobs = d.get("jobs", d) if isinstance(d, dict) else d
hits = [j for j in (jobs if isinstance(jobs, list) else []) if isinstance(j, dict) and j.get("name") == name]
if not hits: print("none"); sys.exit()
if len(hits) > 1: print("duplicate"); sys.exit()
j = hits[0]; s = j.get("schedule") or {}
expr = s.get("expr") if isinstance(s, dict) else s
good = expr == sched and j.get("script") == "hermes_nightly_backup.sh" and j.get("no_agent") is True and j.get("enabled", True)
print(("ok " if good else "different ") + str(j.get("id")))
PY
}
ST="$(job_state)"
case "$ST" in
  ok\ *) ok "Backup job already scheduled (id ${ST#ok }, 03:15 daily, no agent)" ;;
  none)
    hp default cron create "$SCHED" --name "$NAME" --script hermes_nightly_backup.sh --no-agent --deliver local \
      > "$LOG_DIR/48-cron-create.log" 2>&1 || { _redact < "$LOG_DIR/48-cron-create.log" | tail -8; fail "Could not create the backup job (log: logs/48-cron-create.log)."; }
    ST="$(job_state)"
    case "$ST" in ok\ *) ok "Backup job created (id ${ST#ok }, 03:15 daily, no agent, local only, newest $(lock BACKUP_KEEP_DAYS) kept)" ;;
      *) fail "The backup job was created but does not read back as expected ($ST)." ;; esac ;;
  different\ *) fail "A job named '$NAME' exists with other settings (id ${ST#different }). Not changing it; ask the person who shared this kit with you." ;;
  *) fail "Could not read the Hermes job list ($ST)." ;;
esac
flag_set BACKUP_JOB "${ST#ok }"

# --- Hermes background service ------------------------------------------------------------------------------
# Hermes writes the LaunchAgent under the REAL account home (from the user database), not $HOME, so the
# maintainer rehearsal (a throwaway HOME) can't fence it: there nothing is installed or started.
if [ "${STARTER_REHEARSAL:-0}" = 1 ]; then
  info "Rehearsal: WOULD RUN hermes gateway install --if-missing --no-start-now --start-on-login, then gateway start if no backend runs (skipped: Hermes writes the LaunchAgent under the real account home)."
  flag_set GATEWAY_SERVICE rehearsal
  stage_done; exit 0
fi
LA="$(py -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)')/Library/LaunchAgents"
PLIST="$(ls "$LA"/ai.hermes.gateway*.plist 2>/dev/null | head -1)"
if [ -z "$PLIST" ]; then
  if hp default gateway install --if-missing --no-start-now --start-on-login > "$LOG_DIR/48-gateway-install.log" 2>&1; then
    PLIST="$(ls "$LA"/ai.hermes.gateway*.plist 2>/dev/null | head -1)"
  fi
  if [ -n "$PLIST" ]; then
    ok "Hermes background service installed (starts at login, runs scheduled jobs with the app closed)"
  else
    _redact < "$LOG_DIR/48-gateway-install.log" 2>/dev/null | tail -5
    warn "The Hermes background service could not be installed (log: logs/48-gateway-install.log). Nightly backups then run only while the Hermes app is open."
    flag_set GATEWAY_SERVICE "not installed"
    stage_done; exit 0
  fi
else
  ok "Hermes background service already installed"
fi
flag_set GATEWAY_SERVICE "$(basename "$PLIST" .plist)"
if pgrep -f "hermes.* gateway run" >/dev/null 2>&1; then
  info "Hermes' backend is already running; the background service takes over at the next login."
elif hp default gateway start > "$LOG_DIR/48-gateway-start.log" 2>&1; then
  ok "Hermes background service started"
else
  warn "The Hermes background service did not start now (log: logs/48-gateway-start.log); it starts at the next login."
fi
stage_done
exit 0
