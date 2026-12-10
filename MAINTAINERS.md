# Maintaining the kit

Maintainer: GitHub `MichaelStrange-CSG`. The repo is **public** (since v1.1.0): people get the link,
paste it into their AI coding tool and say "install Hermes". The README's top box tells the agent to
download the tagged release named there, so the box must always name the current release. Never commit
names, customer details, addresses, machine names or anyone's SOUL text: everything here is public,
including history and commit messages.

## Layout

```
VERSIONS.lock              every pin, hash and floor; scripts read it, nothing is hard-coded twice
config/starter-config.tsv  Hermes settings applied to both profiles (stage 35); key, value, note
patches/core/              core + Desktop patch stack: ORDER.txt (apply order + 12-char sha256 of each
                           file), STARTER-TREE.sha256 (sha256 of every file the stack changes or adds)
patches/plugin/            Claude DirectSDK plugin: liveness + caller-identity patches, the old streaming
                           patch (read by the script's upstream check) and apply-v0235-directsdk.sh, which
                           installs the pin, applies both patches and verifies by hash, per profile
                           (HERMES_HOME=<profile home>)
assets/                    kit-owned copies, each pinned by sha256 in VERSIONS.lock:
                           desktop-markers.sh (one marker per Desktop patch; --starter mode),
                           toolcheck.sh (document/OCR tools smoke test, 6 PASS lines),
                           nightly-backup/hermes_nightly_backup.sh (local `hermes backup`, 14 kept)
scripts/mac/, scripts/win/ stages, run in this order (same names on both; Windows prints INFO for 02/45/48):
  00-preflight   read-only checks; says whether 02 needs admin rights
  02-admin       Mac: Command Line Tools (required) + Homebrew .pkg (optional, --skip-homebrew); never sudo
  05-claude-cli  Claude Code CLI installed, new enough, signed in
  10-hermes      official installer at HERMES_COMMIT (sha256 checked), update checks off   [detached]
  15-patches     patch stack in ORDER.txt order, then the whole STARTER-TREE.sha256 must match
  20-plugin      Work profile: provider settings, plugin pin + patches via the apply script
  25-model       first model of MODEL_PREFERENCE that answers; reasoning effort
  30-profiles    display name Work, home profile cloned, home plugin verified (applied if needed)
  35-config      config/starter-config.tsv on both profiles, read back
  38-envs        documents + data environments in both profiles (`hermes pm environment`)  [detached]
  40-desktop     Desktop app built from the patched tree, markers checked, copied to ~/Applications [detached]
  45-brew-tools  Mac: Homebrew formulae + LibreOffice cask; WARN-skips without a usable Homebrew [detached]
  48-backup      Mac: backup script + 03:15 no-agent cron job + Hermes background service (WARN on failure)
  50-verify      everything above re-checked, one test backup, toolcheck + LibreOffice, a chat per profile [detached]
  60-soul        installs an approved SOUL draft per profile
  90-report      Hermes-Install-Report.md (no email, SOUL text or memory)
tools/                     check-release.sh, rehearse-mac.sh, prove-patch-stack.sh, make-zip.sh, lint-ps.ps1
```

Each stage logs to `logs/status.txt` and writes `logs/<stage>.exit`, so the agent can run long stages
detached and poll. The `lib.sh` TERM/INT/HUP traps make a stage killed from outside write a non-zero `.exit`;
keep them (without them bash wrote 0 and a polling agent read a dead install as success).

## Cut a release

1. Make the change in both `scripts/mac` and `scripts/win`; config keys, checks and report fields must match.
2. `bash -n` every `.sh`; `pwsh -NoProfile -File tools/lint-ps.ps1 scripts/win` if PowerShell 7 is available.
3. Rehearse on a Mac: `bash tools/rehearse-mac.sh` (about 25-40 minutes; see below). It must exit 0.
4. Bump `STARTER_VERSION`, and change every version reference in README.md and AGENTS.md (and CLAUDE.md) to
   the new version. `bash tools/check-release.sh` must print OK.
5. Scan the diff for names, machine names, internal addresses and employer/customer words before every push
   (every commit is public), and check that commit messages are neutral.
6. Commit, tag `vX.Y.Z`, push the commit **and the tag** (`git push && git push origin vX.Y.Z`). The download
   link only works once the tag is on GitHub; check it with
   `curl -fsSL --http1.1 https://codeload.github.com/MichaelStrange-CSG/hermes-csg-starter/tar.gz/refs/tags/vX.Y.Z | tar -tz | head -3`.
   (Use codeload, not `github.com/.../archive/refs/tags/...tar.gz`: right after the repo went public that
   address served a cached web page instead of the file. `--http1.1`: macOS curl over HTTP/2 reports a 429 as
   error 56 and doesn't retry it; it's still HTTPS with the certificate check.)
7. Optional offline copy: `bash tools/make-zip.sh` writes `dist/hermes-csg-starter-vX.Y.Z.zip` (only tracked
   files), for someone whose network blocks GitHub. They unzip it, open the folder in their AI tool and say
   "install Hermes"; CLAUDE.md / AGENTS.md tell the agent the folder is already the kit.

## Moving to a new Hermes version

1. Update `HERMES_VERSION` and `HERMES_COMMIT`.
2. Recompute the installer hashes at that commit (`git show <commit>:scripts/install.sh | shasum -a 256`,
   same for `install.ps1`), then confirm against the downloaded files:
   `curl -fsSL --http1.1 https://raw.githubusercontent.com/NousResearch/hermes-agent/<commit>/scripts/install.sh | shasum -a 256`.
3. Port the patch stack to the new version (the maintainer's own machines get it first), copy the new patch
   files into `patches/core/`, and re-prove it (next section).
4. Check the plugin pin and `patches/plugin/apply-*.sh` against the new version (its `check` mode reports the
   state read-only); update `PLUGIN_*` hashes and `PLUGIN_SCRIPT_SHA256`.
5. Re-check `config/starter-config.tsv` keys against the new `hermes_cli/config_defaults.py`, and the marker
   patterns in `assets/desktop-markers.sh` against a fresh build (red on the bare tag, green on the stack).
6. Rehearse. Installs from an earlier kit release are NOT upgraded by a re-run (preflight stops on a
   different Hermes commit); they need a separate upgrade script.

## Re-proving the patch stack

Needed after any change to a file in `patches/core/` (even a comment: every patch file is pinned by its
sha256 prefix in ORDER.txt, and the tree hashes cover the patched files).

```
bash tools/prove-patch-stack.sh ~/.hermes/hermes-agent /path/to/empty/scratch
```

It extracts a clean tree of `HERMES_COMMIT` with `git archive` (read-only use of the checkout), `git init`s it
with hooks off, applies ORDER.txt in order, then hashes every changed and added file (`git add -A -N` first,
so new files count). Review `ORDER.txt.new` and `STARTER-TREE.sha256.new`, copy them over
`patches/core/ORDER.txt` and `patches/core/STARTER-TREE.sha256`, and set `CORE_PATCH_COUNT` /
`CORE_TREE_FILES` from its last two lines. The rehearsal's 40-desktop stage then proves the Desktop app
builds from that tree and carries every marker.

v1.2.0 stack: the maintainer's v0.23.5 stack minus the 24-hour clock and the two multi-Mac sidebar patches
(sidebar connection scope, sidebar owner tags), with code comments naming people or machines reworded in
role terms (comments only). 17 patches, 42 files.

## Kit-owned assets

`assets/` and `patches/plugin/apply-v0235-directsdk.sh` are trimmed copies of the maintainer's own scripts
(comments about his setup removed or reworded). Each is pinned in VERSIONS.lock; a stage refuses a copy whose
sha256 differs. After changing one: update its hash, and run it (a code change in the backup script needs a
real run, not just a hash). The backup script's `HERMES_BACKUP_NO_DIALOG=1` (used by 50-verify) prints the
failure line instead of opening a dialog.

## Rehearsal (macOS)

`tools/rehearse-mac.sh` builds a throwaway HOME (default `~/hermes-starter-rehearsals/<stamp>`; never inside
`~/.hermes`, no spaces in the path), links in the maintainer's Claude login (keychain + `~/.claude`) so the
test chats are real, and runs every stage under `env -i` with shims for `launchctl` (answers 113 except
get/set/unsetenv), `ps`/`pgrep` (hide every process), `defaults`, `open`, `osascript`, `afplay`, `say`,
`killall`, `pkill`, `sudo` and `brew` (read-only `--version`/`list` only). `STARTER_REHEARSAL=1` makes
48-backup print a WOULD RUN line instead of installing Hermes' background service, because Hermes writes that
LaunchAgent under the real account home whatever `HOME` says.

The live guard hashes the real `~/.hermes` key files, the checkout's HEAD and status, every
`~/Applications/Hermes*.app` bundle, the real `~/Library/LaunchAgents` (names + `ai.hermes.*` plists; add your
own globs with `REHEARSAL_EXTRA_PLISTS`) and the live `ai.hermes.gateway`/`ai.hermes.serve` PIDs, before and
after every stage; any change stops the run (exit 3). It exits 1 on any failed stage, 0 only on a clean run.
Before running, grep the stages for `pkill`, `killall`, `gateway`, `hermes serve`, `/Applications` and
`launchctl` and confirm each is shimmed or HOME-scoped.

After a kit bug fix mid-run, patch the rehearsal's own kit copy and continue with
`REHEARSAL_RESUME=<dir> STAGES="<failed stage> ..."`, but finish with one full run on the final files.

The folder is kept. To delete it: list `ps -axo pid,ppid,lstart,command` filtered to its path, stop only
those PIDs (never by name: a live Hermes runs the same programs), confirm none remain, then
`chflags -R nouchg <dir>; chmod -R u+w <dir>; rm -r <dir>`.

Not covered by the rehearsal: a fresh Command Line Tools or Homebrew install and the admin windows, Homebrew
package installs (shimmed), the background service install, Windows, and the person's clicks.

## Install reports

Reports from installs (`Hermes-Install-Report.md`) list the platform, each stage's result, the model chosen,
the patch/plugin/tools/backup state and the log tail of any failed stage. They contain no email, SOUL text or
memory. Collect the first Windows 10, Windows 11 and Intel Mac reports, fix what they show, and update the
Platforms table in README.md.

## Known limits

- Windows scripts are parse-checked and their helpers unit-tested under PowerShell 7 on macOS, but have not run
  on Windows. The first Windows install is the real test; the report captures it.
- The Intel Mac path is identical to Apple Silicon's (Homebrew in /usr/local) but untested on Intel hardware.
- The desktop app is built locally (Electron), which needs the most disk, RAM and time of any stage. If it fails,
  Hermes still works from the terminal.
- The Office/OCR tools need Homebrew in a folder the person owns; with a Homebrew owned by another account, or
  no admin rights to install one, they are skipped with a warning.
