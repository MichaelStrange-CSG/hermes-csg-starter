#!/bin/bash
# Does a Hermes Desktop bundle (v0.23.5) carry every Desktop patch of the kit's patch stack?
# Kit-owned copy of the maintainer's v0.23.5 marker check (same marker patterns), pinned by sha256 in
# VERSIONS.lock (DESKTOP_MARKERS_SHA256).
#   assets/desktop-markers.sh [path/to/Hermes.app]             full maintainer stack (14 markers)
#   assets/desktop-markers.sh --no-s03 [path/to/Hermes.app]    as above, 24-hour clock must be ABSENT
#   assets/desktop-markers.sh --starter [path/to/Hermes.app]   this kit: 24-hour clock and the two multi-Mac
#                                                              sidebar markers must be ABSENT, the rest present
#   default app: ~/.hermes/hermes-agent/apps/desktop/release/mac-arm64/Hermes.app (the local build)
# One marker per Desktop patch. A build of the bare v0.23.5 tag shows none of them, so no marker comes
# from upstream. Exit 0 and a last line "ALL MARKERS PRESENT" when every line starts with "ok".
set -u
NO_S03=0; STARTER=0
case "${1:-}" in
  --no-s03) NO_S03=1; shift ;;
  --starter) NO_S03=1; STARTER=1; shift ;;
esac
APP="${1:-$HOME/.hermes/hermes-agent/apps/desktop/release/mac-arm64/Hermes.app}"
D="$APP/Contents/Resources/app.asar.unpacked/dist"
[ -d "$D/assets" ] || { echo "no bundle at $APP"; exit 2; }
miss=0
chk() {  # row, what, extended regex, where (assets|main)
  local where="$D/assets"
  [ "$4" = main ] && where="$D/electron-main.mjs"
  if grep -rqaE -- "$3" "$where" 2>/dev/null; then echo "ok    $1 $2"; else echo "MISS  $1 $2"; miss=1; fi
}
absent() {  # same arguments as chk; the marker must NOT be in the bundle
  local where="$D/assets"
  [ "$4" = main ] && where="$D/electron-main.mjs"
  if grep -rqaE -- "$3" "$where" 2>/dev/null; then echo "FOUND $1 $2 (must be absent)"; miss=1; else echo "ok    $1 $2 absent (not in this stack)"; fi
}
# Present in the full stack, absent with --starter.
chk_or_absent() { if [ $STARTER = 1 ]; then absent "$@"; else chk "$@"; fi; }
if [ $NO_S03 = 1 ]; then
absent S03 "24-hour clock"           'hourCycle:`h23`'                                    assets
else
chk S03 "24-hour clock"              'hourCycle:`h23`'                                    assets
fi
chk S46 "task progress percent"      'todo-progress-percent'                              assets
chk S48 "progress stripes"           'todo-progress-stripes'                              assets
chk S53 "sticky current step"        'todo-current-step'                                  assets
chk S56 "chat date dividers"         'aui_date-divider'                                   assets
chk S57 "pinned date"                'aui_date-pin'                                       assets
chk S68 "task bar age tag"           'todo-progress-age'                                  assets
chk S70 "waiting notice (main)"      'remote_idle_cutoff_s'                               main
chk S70 "waiting notice strings"     'waitingTitleNamed'                                  assets
chk S71 "Glass sound (renderer)"     '=`Glass`'                                           assets
chk S71 "Glass sound (main)"         'payload\.sound\.trim\(\)'                           main
chk_or_absent S77 "sidebar owner tag (remote)"  'profile-tag-remote'                      assets
chk_or_absent S77 "sidebar connection scope"    '\.profile\)===[A-Za-z0-9_$]+&&\([A-Za-z0-9_$]+===null\|\|![A-Za-z0-9_$]+\.connection_id\?\.trim\(\)' assets
chk S72 "violet background dot"      'background:\{ariaLabel:[^}]{0,80}className:`\$\{[A-Za-z0-9_$]+\} bg-violet-400`' assets
[ $miss = 0 ] && { echo "ALL MARKERS PRESENT"; exit 0; } || { echo "MARKERS MISSING"; exit 1; }
