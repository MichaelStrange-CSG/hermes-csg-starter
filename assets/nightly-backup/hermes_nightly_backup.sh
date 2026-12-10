#!/bin/bash
# Hermes nightly backup (kit-owned copy of the maintainer's backup script, local backup only).
# Runs as a no-agent Hermes cron job, 03:15 daily (stage 48-backup sets it up).
#
# Built-in `hermes backup` = everything in ~/.hermes except reproducible code and caches
# (hermes-agent/, installs/, tools/, venvs, node_modules, backups/), every profile included.
# SQLite files are copied with sqlite3.backup(), so the copy is consistent while the gateway writes.
# It includes .env and auth.json, so ~/.hermes-backups stays local and readable by this user only.
# Keeps the newest KEEP (14) zips. Nothing is copied off this Mac.
#
# Restore: `hermes import <zip>` on a Mac set up with the same kit version the zip came from.
# Silent on success. On failure: a dialog that stays until clicked, a sound, a Notification Center
# entry, and one line of output.
set -u
DEST="$HOME/.hermes-backups"
KEEP=14
HERMES="$HOME/.hermes/hermes-agent/.hermes/bin/hermes"
[ -x "$HERMES" ] || HERMES=$(command -v hermes)

problem=""
out=""

# ---- local backup -------------------------------------------------------------------------
mkdir -p "$DEST" && chmod 700 "$DEST"
start=$(date +%s)
out=$("$HERMES" backup -o "$DEST/" -k "$KEEP" 2>&1); rc=$?
newest=$(ls -t "$DEST"/hermes-backup-*.zip 2>/dev/null | head -1)
chmod 600 "$DEST"/hermes-backup-*.zip 2>/dev/null

# S67: cron jobs that run every few minutes delete their own old output logs, and one can vanish
# while `hermes backup` walks the tree. Hermes then keeps the archive but exits 1 ("Archive kept,
# but N file(s) could not be added") and skips its own pruning. Accept the run only when EVERY
# listed error is a cron output log that no longer exists (ENOENT): the list must be complete (no
# "... and N more"), its length must match the header, and nothing else may be listed. The zip
# checks below still run, and the script prunes to KEEP itself after they pass.
# S76: the scheduler's per-fire journals (cron/admissions/<key>.json, written at each fire and
# deleted when it settles) vanish the same way, so a missing one (ENOENT) is accepted too.
own_prune=""
if [ $rc -eq 1 ]; then
  errs=$(printf '%s\n' "$out" | awk '/file\(s\) could not be added:$/ {f=1; next} f && /^  [^ ]/ {print; next} f {f=0}')
  hdr=$(printf '%s\n' "$out" | sed -nE 's/^  Archive kept, but ([0-9]+) file\(s\) could not be added:$/\1/p' | tail -1)
  n=$(printf '%s' "$errs" | grep -c '^')
  bad=$(printf '%s\n' "$errs" | grep -vcE '^  (profiles/[^/]+/)?cron/(output|admissions)/[^:]+: \[Errno 2\] No such file or directory')
  if [ -n "$hdr" ] && [ "$n" -gt 0 ] && [ "$n" = "$hdr" ] && [ "$bad" -eq 0 ] &&
     printf '%s\n' "$out" | grep -q '^Backup incomplete: ' &&
     ! printf '%s\n' "$out" | grep -qE '^  \.\.\. and [0-9]+ more$'; then
    rc=0; own_prune=1
  fi
fi

if [ $rc -ne 0 ]; then
  problem="hermes backup exited $rc"
elif [ -z "$newest" ] || [ "$(stat -f %m "$newest")" -lt "$start" ]; then
  problem="no new backup file was written"
elif ! /usr/bin/unzip -tq "$newest" >/dev/null 2>&1; then
  problem="the new backup zip fails its integrity test"
elif ! /usr/bin/unzip -l "$newest" state.db >/dev/null 2>&1; then
  problem="the new backup has no state.db"
fi
# S67: hermes skipped pruning on the tolerated run; keep the newest KEEP zips, as it would have.
if [ -z "$problem" ] && [ -n "$own_prune" ]; then
  ls -t "$DEST"/hermes-backup-*.zip 2>/dev/null | tail -n +"$((KEEP + 1))" |
    while IFS= read -r old; do rm -f "$old"; done
fi

[ -z "$problem" ] && exit 0

# ---- failure alert ---------------------------------------------------------------------------
title="Hermes nightly backup failed"
msg="$problem on $(hostname -s). Last output: $(printf '%s' "$out" | tail -3 | tr '\n' ' ' | cut -c1-300)"
echo "$title: $msg"
# HERMES_BACKUP_NO_DIALOG=1: the line above only (the kit's verify step runs the backup once in front of
# the person and reports the result itself).
[ "${HERMES_BACKUP_NO_DIALOG:-0}" = 1 ] && exit 1
icon=""
for app in "$HOME/Applications/Hermes.app" "/Applications/Hermes.app"; do
  if [ -d "$app" ]; then
    f=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIconFile" "$app/Contents/Info.plist" 2>/dev/null)
    case "$f" in *.icns) ;; ?*) f="$f.icns" ;; esac
    [ -n "$f" ] && [ -f "$app/Contents/Resources/$f" ] && icon="$app/Contents/Resources/$f"
    break
  fi
done
# Detached in a new session, so the job doesn't
# wait for the click and the dialog survives the job's process group ending. Skip if one is open.
if ! pgrep -f "$title" >/dev/null 2>&1; then
  /usr/bin/python3 -I -c 'import subprocess, sys
kw = dict(start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subprocess.Popen(["/usr/bin/afplay", "/System/Library/Sounds/Sosumi.aiff"], **kw)
subprocess.Popen(["/usr/bin/osascript", "-e", "on run argv", "-e", "activate",
  "-e", "set t to (item 3 of argv)", "-e", "set m to t & return & return & (item 1 of argv)",
  "-e", "if (item 2 of argv) is \"\" then",
  "-e", "display dialog m with title t buttons {\"OK\"} default button 1 with icon caution",
  "-e", "else",
  "-e", "display dialog m with title t buttons {\"OK\"} default button 1 with icon (POSIX file (item 2 of argv))",
  "-e", "end if", "-e", "end run", sys.argv[1], sys.argv[2], sys.argv[3]], **kw)' "$msg" "$icon" "$title"
  /usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title (item 2 of argv)' \
    -e 'end run' "$msg" "$title" >/dev/null 2>&1
fi
exit 0
