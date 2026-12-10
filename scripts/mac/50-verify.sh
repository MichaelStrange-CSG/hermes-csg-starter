#!/bin/bash
# End-to-end checks: pins, patch tree, plugin, settings and environments on both profiles, the Desktop app's
# patch markers, the nightly backup (one real backup run now), the Office/OCR tools (assets/toolcheck.sh, a
# LibreOffice headless recalc and PDF export) when they were installed, and one real chat per profile proving
# replies stream and Claude's thinking text is saved. Read-only except for the test chats, one backup zip in
# ~/.hermes-backups and files in a temporary folder. 3-8 minutes.
source "$(dirname "$0")/lib.sh"
stage_start "50-verify"
PID="$(lock PLUGIN_ID)"; PIN="$(lock HERMES_COMMIT)"; VERSION="$(lock HERMES_VERSION)"; EFFORT="$(lock REASONING_EFFORT)"
FAILS=0
check() { if eval "$2"; then ok "$1"; else warn "CHECK FAILED: $1"; FAILS=$((FAILS+1)); fi; }
T="$(mktemp -d "${TMPDIR:-/tmp}/starter-verify.XXXXXX")"
trap '_rc=$?; rm -rf "$T"; echo $_rc > "$LOG_DIR/$STAGE.exit"' EXIT

# --- Hermes code ------------------------------------------------------------------------------------------------
check "hermes --version is $VERSION" 'hp default --version 2>&1 | head -1 | grep -q "$VERSION"'
check "Hermes code is at the pinned commit ${PIN:0:12}" '[ "$(git -C "$HERMES_CHECKOUT" rev-parse HEAD 2>/dev/null)" = "$PIN" ]'
check "Patched files match STARTER-TREE.sha256 ($(lock CORE_TREE_FILES) files)" 'tree_ok'
check "No other changes in the Hermes code" '[ "$(changed_count)" = "$(lock CORE_TREE_FILES)" ]'
check "Plugin script is the reviewed revision" 'asset_ok "$PLUGIN_SCRIPT" PLUGIN_SCRIPT_SHA256'
check "Profile list shows Work" 'hp default profile list 2>&1 | grep -q Work'

# --- Per profile: plugin, model, settings, environments -------------------------------------------------------------
ROWS="$(config_rows)"
for P in $PROFILES; do
  NAME="$(profile_name "$P")"
  check "$NAME: plugin verified (pin, liveness, caller identity, enabled, provider)" 'plugin_script "$P" verify > "$LOG_DIR/50-plugin-verify-$P.txt" 2>&1'
  check "$NAME: provider is the Claude subscription" '[ "$(hcfg "$P" model.provider)" = "$PID" ]'
  MODEL="$(hcfg "$P" model.default)"
  check "$NAME: model $MODEL is from the kit list" 'printf ",%s," "$(lock MODEL_PREFERENCE)" | grep -qF ",$MODEL,"'
  check "$NAME: reasoning effort is $EFFORT" '[ "$(hcfg "$P" agent.reasoning_effort)" = "$EFFORT" ]'
  BAD=""
  while IFS=$'\t' read -r -u 3 key value; do
    case "$key" in model.*) continue ;; esac
    same_value "$value" "$(hcfg_json "$P" "$key")" || BAD="$BAD $key"
  done 3< <(printf '%s\n' "$ROWS")
  check "$NAME: all settings from config/starter-config.tsv are set${BAD:+ (differ:$BAD)}" '[ -z "$BAD" ]'
  DOC_PY="$(flag_get "DOCUMENTS_PY_$P")"; DOC_PY="${DOC_PY/#\~/$HOME}"
  DATA_PY="$(flag_get "DATA_PY_$P")"; DATA_PY="${DATA_PY/#\~/$HOME}"
  [ -x "$DOC_PY" ] || DOC_PY="$(env_python "$P" documents)"
  [ -x "$DATA_PY" ] || DATA_PY="$(env_python "$P" data)"
  check "$NAME: documents environment imports openpyxl, docx, pptx, reportlab, pypdf, pdfplumber" \
    '[ -x "$DOC_PY" ] && "$DOC_PY" -I -c "import openpyxl, docx, pptx, reportlab, pypdf, pdfplumber, pypdfium2" 2>/dev/null'
  check "$NAME: data environment imports pandas, matplotlib, openpyxl" '[ -x "$DATA_PY" ] && "$DATA_PY" -I -c "import pandas, matplotlib, openpyxl" 2>/dev/null'
  [ "$P" = default ] && WORK_DOC_PY="$DOC_PY"
done

# --- Desktop app ----------------------------------------------------------------------------------------------------
APP="$HOME/Applications/Hermes.app"
if [ -d "$APP" ]; then
  read -r -a MARGS <<< "$(lock DESKTOP_MARKERS_ARGS)"
  check "Desktop markers script is the pinned copy" 'asset_ok "$STARTER_ROOT/assets/desktop-markers.sh" DESKTOP_MARKERS_SHA256'
  check "Desktop app carries every patch marker ($(lock DESKTOP_MARKERS_ARGS))" \
    'out="$(bash "$STARTER_ROOT/assets/desktop-markers.sh" "${MARGS[@]}" "$APP" 2>&1)" && ! printf "%s\n" "$out" | grep -qvE "^(ok |ALL MARKERS PRESENT\$)"'
else
  warn "The desktop app is not in ~/Applications (step 40 failed or was skipped). Hermes works in Terminal; report this."
fi

# --- Nightly backup -----------------------------------------------------------------------------------------------
check "Backup script is the pinned copy" 'asset_ok "$HERMES_HOME_DIR/scripts/hermes_nightly_backup.sh" NIGHTLY_BACKUP_SHA256'
check "Backup job scheduled 03:15 daily, no agent" 'py -c "import json,sys
d=json.load(open(sys.argv[1])); j=d.get(\"jobs\",d) if isinstance(d,dict) else d
sys.exit(0 if any(isinstance(x,dict) and x.get(\"name\")==\"Hermes nightly backup\" and (x.get(\"schedule\") or {}).get(\"expr\")==\"15 3 * * *\" and x.get(\"no_agent\") is True and x.get(\"enabled\",True) for x in j) else 1)" "$HERMES_HOME_DIR/cron/jobs.json" 2>/dev/null'
info "Running the nightly backup once now (log: logs/50-backup-run.txt)"
( cd "$HOME" && HERMES_BACKUP_NO_DIALOG=1 with_timeout 900 /bin/bash "$HERMES_HOME_DIR/scripts/hermes_nightly_backup.sh" ) > "$LOG_DIR/50-backup-run.txt" 2>&1; BRC=$?
ZIP="$(ls -t "$HOME"/.hermes-backups/hermes-backup-*.zip 2>/dev/null | head -1)"
check "Nightly backup works (exit $BRC, new zip passes its integrity test)" '[ "$BRC" = 0 ] && [ -n "$ZIP" ] && /usr/bin/unzip -tq "$ZIP" >/dev/null 2>&1'
check "Backup zip holds both profiles (state.db and profiles/home/)" \
  '/usr/bin/unzip -Z1 "$ZIP" 2>/dev/null | grep -qx "state.db" && /usr/bin/unzip -Z1 "$ZIP" 2>/dev/null | grep -q "^profiles/home/"'
[ -n "$ZIP" ] && flag_set BACKUP_TEST "$(du -k "$ZIP" | awk '{print $1}') KB, $(/usr/bin/unzip -Z1 "$ZIP" 2>/dev/null | wc -l | tr -d ' ') files"
GW="$(flag_get GATEWAY_SERVICE)"
if [ "$GW" = rehearsal ]; then
  info "Rehearsal: Hermes background service not installed (checked on a real Mac only)."
elif [ "$GW" = "not installed" ] || [ -z "$GW" ]; then
  warn "Hermes background service is not installed; nightly backups run only while the Hermes app is open."
elif launchctl print "gui/$(id -u)/$GW" >/dev/null 2>&1; then
  ok "Hermes background service loaded ($GW)"
else
  warn "Hermes background service installed but not loaded yet; it starts at the next login."
fi

# --- Office/OCR tools (only when step 45 installed them) -----------------------------------------------------------
if [ "$(flag_get BREW_TOOLS)" = skipped ] || ! brew_usable; then
  info "Office/OCR tools were skipped (no usable Homebrew); their checks are skipped too."
else
  TC="$STARTER_ROOT/assets/toolcheck.sh"; WANT_PASS="$(lock TOOLCHECK_PASS_COUNT)"
  if asset_ok "$TC" TOOLCHECK_SHA256; then
    ( cd "$T" && with_timeout 600 /bin/zsh "$TC" ) > "$LOG_DIR/50-toolcheck.txt" 2>&1; TRC=$?
    _redact < "$LOG_DIR/50-toolcheck.txt" | sed 's/^/    /'
    NPASS="$(grep -c '^PASS' "$LOG_DIR/50-toolcheck.txt")"
    check "Document tools check: $NPASS of $WANT_PASS PASS, exit $TRC" '[ "$TRC" = 0 ] && [ "$NPASS" = "$WANT_PASS" ]'
  else
    check "assets/toolcheck.sh matches its checksum (TOOLCHECK_SHA256)" 'false'
  fi
  SOFFICE="$(soffice_bin)"
  if [ -n "$SOFFICE" ] && [ -x "${WORK_DOC_PY:-}" ]; then
    mkdir -p "$T/lo/in" "$T/lo/out" "$T/lo/profile"
    "$WORK_DOC_PY" -I - "$T/lo/in" <<'PY'
import sys, docx
from openpyxl import Workbook
d = sys.argv[1]
wb = Workbook(); ws = wb.active; ws["A1"] = 6; ws["A2"] = 7; ws["A3"] = "=A1*A2"; wb.save(f"{d}/calc.xlsx")
doc = docx.Document(); doc.add_heading("Install check", 1); doc.add_paragraph("LibreOffice export check ZETA42"); doc.save(f"{d}/note.docx")
PY
    LOENV="-env:UserInstallation=file://$T/lo/profile"
    ( cd "$T/lo" && with_timeout 180 "$SOFFICE" "$LOENV" --headless --norestore --calc --convert-to xlsx --outdir "$T/lo/out" "$T/lo/in/calc.xlsx" ) > "$LOG_DIR/50-libreoffice.txt" 2>&1
    ( cd "$T/lo" && with_timeout 180 "$SOFFICE" "$LOENV" --headless --norestore --convert-to pdf --outdir "$T/lo/out" "$T/lo/in/note.docx" ) >> "$LOG_DIR/50-libreoffice.txt" 2>&1
    RECALC="$("$WORK_DOC_PY" -I -c 'import sys
from openpyxl import load_workbook
print(load_workbook(sys.argv[1], data_only=True).active["A3"].value)' "$T/lo/out/calc.xlsx" 2>/dev/null)"
    check "LibreOffice recalculates a spreadsheet headless (=A1*A2 -> ${RECALC:-nothing})" '[ "$RECALC" = 42 ] || [ "$RECALC" = 42.0 ]'
    PDFTXT="$("$WORK_DOC_PY" -I -c 'import sys
from pypdf import PdfReader
print(" ".join(p.extract_text() or "" for p in PdfReader(sys.argv[1]).pages))' "$T/lo/out/note.pdf" 2>/dev/null)"
    check "LibreOffice exports a Word document to PDF headless" '[ "$(head -c 4 "$T/lo/out/note.pdf" 2>/dev/null)" = "%PDF" ] && printf "%s" "$PDFTXT" | grep -q ZETA42'
  else
    check "LibreOffice (soffice) and the documents environment available" 'false'
  fi
fi

# --- One real chat per profile: replies stream and thinking text is saved ---------------------------------------------
for P in $PROFILES; do
  NAME="$(profile_name "$P")"; H="$(profile_dir "$P")"
  # Claude decides per message whether to think at all, so an easy question can come back with no thinking
  # block. Classify from the saved session: visible = thinking text present; hidden = thinking block with
  # empty text (not working); none = Claude didn't think this time (inconclusive, ask again, up to 3 tries).
  ANSWERED=0; THINK=none; RLEN=0
  ALOG="$H/logs/agent.log"; ALOG_START=$(( $(wc -l < "$ALOG" 2>/dev/null || echo 0) ))
  for TRY in 1 2 3; do
    OUT="$( cd "$HOME" && with_timeout 300 hermes -p "$P" chat --format stream-json --reasoning high \
            -q 'What is 37*43 - 19*28 + 1234/2? Work it out carefully, then reply with only the final number.' 2>&1 )"
    printf '%s\n' "$OUT" | _redact > "$LOG_DIR/50-verify-$NAME.jsonl"
    printf '%s' "$OUT" | grep -q "1676" && ANSWERED=1
    SID="$(printf '%s' "$OUT" | sed -n 's/.*"session_id": *"\([^"]*\)".*/\1/p' | head -1)"
    [ -n "$SID" ] || continue
    EXP="$T/verify-export.jsonl"
    ( cd "$HOME" && hermes -p "$P" sessions export "$EXP" --session-id "$SID" --yes >/dev/null 2>&1 )
    RES="$(py -c 'import json,sys
state, n = "none", 0
for line in open(sys.argv[1]):
    for m in json.loads(line).get("messages", []):
        if m.get("role") != "assistant": continue
        n = max(n, len(m.get("reasoning") or ""))
        details = m.get("reasoning_details") or []
        if isinstance(details, str):
            try: details = json.loads(details)
            except ValueError: details = []
        for env in details if isinstance(details, list) else []:
            for msg in (env.get("messages") or []) if isinstance(env, dict) else []:
                for c in msg.get("content") or []:
                    if c.get("type") == "thinking":
                        if c.get("thinking"): state = "visible"
                        elif state == "none": state = "hidden"
if n > 0: state = "visible"
print(state, n)' "$EXP" 2>/dev/null || echo "none 0")"
    rm -f "$EXP"
    THINK="${RES% *}"; RLEN="${RES#* }"
    [ "$THINK" = none ] || break
    info "$NAME: Claude answered without thinking (try $TRY of 3); asking again"
  done
  check "$NAME: Claude answered a test message correctly" '[ "$ANSWERED" = 1 ]'
  NEWLOG="$(tail -n +$((ALOG_START+1)) "$ALOG" 2>/dev/null | grep "$PID client created")"
  check "$NAME: replies stream (streaming client used, never the non-streaming one)" \
    'printf "%s" "$NEWLOG" | grep -q "(chat_completion_stream_request" && ! printf "%s" "$NEWLOG" | grep -q "(chat_completion_request"'
  info "$NAME: thinking: $THINK ($RLEN characters)"
  if [ "$THINK" = none ]; then
    info "$NAME: Claude chose not to think in 3 test messages, so this run could not show thinking text (the plugin files were checked by hash above). Look for text in the thinking panel in the app."
  else
    check "$NAME: thinking text is saved and visible" '[ "$THINK" = visible ]'
  fi
done

flag_set VERIFY_FAILS "$FAILS"
[ $FAILS -eq 0 ] || fail "$FAILS verification check(s) failed. See the WARN lines above and logs/50-*."
ok "Everything checked out"
stage_done
exit 0
