# START HERE: instructions for the AI agent doing the install

You are an AI coding agent (Claude Code, Codex, Cursor or similar) installing Hermes Agent on this computer
for the person you're talking to (the user). They may not be technical. Do the work; keep them informed in
plain language; ask them only for the things listed under "What only the user can do".

**KIT** below means the folder this file is in (for a link install, `~/hermes-csg-starter-<version>`).
Use its full path in every command and file path: some agents reset the working folder between commands.

This kit installs a pinned, tested setup:
- Hermes Agent v0.23.5, at an exact commit, with update checks off.
- The maintainer's general-purpose Hermes patches (task progress display, task bar states, chat date
  dividers, "needs you" notices, a browser fix and others; `patches/core/`), checked file by file.
- The Claude Subscription DirectSDK plugin from Nous Research (pinned) with two small fixes, so Hermes runs
  on the user's own Claude plan, with no API key.
- Two profiles: **Work** (Hermes' built-in default profile, renamed) and **home**, with the same settings.
- Tools for documents and data in both profiles (Excel, Word, PowerPoint, PDF, charts), plus on a Mac the
  Office/OCR command-line tools and LibreOffice (through Homebrew; skipped if the user can't get admin rights).
- A nightly backup of Hermes on this Mac (macOS), kept 14 days.
- The Hermes desktop app, built on this machine.
- A SOUL.md for each profile, written with the user in an interview (`SOUL-BUILDER.md`).

The whole install takes about **30-60 minutes**, most of it waiting.

## Rules (read before doing anything)

1. **Use the scripts.** Every install step is a script in `scripts/mac/` or `scripts/win/`. Run them in
   order. Don't hand-type install commands, edit Hermes' config files, or "fix" things the scripts didn't do.
2. **Stop on FAIL.** When a script prints `FAIL` or `STOPPED`, stop. Tell the user what failed in one or two
   plain sentences, write it into `logs/installer-notes.md`, run the report script (step 16), and end. Don't
   retry with different flags, delete folders, or work around it. The only exceptions are the documented
   actions below (admin step, sign-in, closing the Hermes app, the desktop app and Office tools steps).
3. **Never** read, print or copy credential files (`~/.claude*`, `auth.json`, `.env`, keychains), run
   `hermes update`, run anything with `sudo`, type the user's password anywhere, or change system settings.
4. **Privacy:** keep the user's email address, customer names and anything they say in the SOUL interview
   out of `logs/installer-notes.md`. The report goes to someone else.
5. **Keep the user informed:** before each step, one short line on what's happening and roughly how long it
   takes. Don't paste long logs at them.
6. **Track it:** keep a visible task list of steps 1-16 if your interface has one.

## Which computer is this?

If your shell tool is PowerShell, this is Windows. Otherwise run `uname -s`: `Darwin` means macOS;
`MINGW…`, `MSYS…` or `CYGWIN…` means Windows (Git Bash). Linux isn't supported by this kit: stop and say so.

- **macOS:** run each step as `bash KIT/scripts/mac/<name>.sh` (KIT replaced by the full path).
- **Windows:** run each step as
  `powershell -NoProfile -ExecutionPolicy Bypass -File KIT\scripts\win\<name>.ps1`
  (KIT replaced by the full path). This works from both PowerShell and Bash. Never change the system
  execution policy.

Below, `<run> 00-preflight` means the macOS or Windows form above. On Windows, steps 02, 45 and 48 are
Mac-only: their Windows scripts print an INFO line and finish at once.

## Long steps (run them detached)

Steps marked **detached** can take 5-20 minutes, longer than many agents let one command run. Start them
**detached**, as below, even if your tool has its own background mode (Claude Code's killed a slow install
after 30 minutes in testing), then check every minute or two for `KIT/logs/<step>.exit`. It holds the exit
code once the step finishes.

- macOS: `nohup bash KIT/scripts/mac/10-hermes.sh > KIT/logs/10-hermes.out 2>&1 &`
- Windows (PowerShell): `Start-Process powershell -WindowStyle Hidden -RedirectStandardOutput KIT\logs\10-hermes.out -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','KIT\scripts\win\10-hermes.ps1'`

(Same pattern for the other detached steps, with that step's name.) While you wait, glance at the last lines of
the `.out` file and the step's `.log` files in `KIT/logs/` so you can tell the user it's still moving. When the
`.exit` file appears, read the whole `.out` file: its OK, WARN, ACTION and FAIL lines are the step's result.
Never start a second copy of a step that is still running.

**Step 4 stuck?** The Hermes installer's download can stall on a slow or throttled connection. If
`KIT/logs/10-hermes-install.log` hasn't changed for 20 minutes and the `~/.hermes/.hermes-clone-*` folder
(Windows: `%LOCALAPPDATA%\hermes\.hermes-clone-*`) isn't growing either, stop that step's process, tell the
user, and start step 4 once more; it cleans up the stalled download first. In testing the retry took
2 minutes. If it stalls a second time, treat it as a FAIL.

## Steps

### 1. Preflight (read-only, about 1 minute)
`<run> 00-preflight`
- Exit 0: continue. Note whether it says step 02-admin **needs admin rights** (Command Line Tools or
  Homebrew missing on a Mac).
- `WARN` lines about an **Intel Mac**, **Windows 10** or **Windows on ARM**: tell the user it's a
  less-tested platform, keep going, and remind them at the end to send the report to the person who
  shared this kit with them.
- `WARN` lines about a **blocked** site (web filter): continue, but if a later step fails at a download,
  say that's the likely cause and that IT needs to allow the site.

### 2. Admin step (Mac: detached, 0-20 minutes; Windows: nothing to do)
`<run> 02-admin`, **detached** on a Mac.
- If preflight said no admin rights are needed, it only confirms (seconds).
- Otherwise first tell the user: **"The next step installs Apple's developer tools and Homebrew. Your Mac
  will show Apple's windows and ask for your Mac password. If you don't have admin rights on this Mac,
  get them now (or ask your IT team), and tell me when you're ready."** Wait for their OK, then start it.
  Tell them what to click as the `ACTION` lines appear:
  - Command Line Tools window: click **Install**, then **Agree**, then wait.
  - Homebrew Installer window: **Continue / Install**, then type their Mac password.
- Exit 3 (still waiting): a window is still open or was closed. When the user says they're done, run it again
  (it skips what's done).
- **The user can't get admin rights:** the Command Line Tools are required (Hermes can't install without them;
  stop and say so if they're missing). Homebrew is optional: run `<run> 02-admin --skip-homebrew`; it ends with
  a WARN and everything except the Office/OCR tools installs. Mention it in the notes.

### 3. Claude Code command line (about 1 minute)
`<run> 05-claude-cli`
- Exit 0: continue.
- Exit 2 (not signed in): run `claude auth login`. Tell the user a browser window will open and they should
  sign in with **their own** Claude account and approve. If the browser shows a code to paste instead, ask
  them to paste it here, then pass it to the waiting login prompt. Re-run this step when they're done.
- Warning about a non-subscription sign-in: tell the user. The Claude plugin needs a Claude.ai plan (Pro,
  Max, Team or Enterprise). Offer `claude auth login --claudeai`.

### 4. Install Hermes (detached, 5-20 minutes)
`<run> 10-hermes`

### 5. Hermes patches (about 1 minute)
`<run> 15-patches`

### 6. Claude plugin (about 1 minute)
`<run> 20-plugin`

### 7. Choose the model (1-3 minutes)
`<run> 25-model`
It sends a one-word test message on the user's plan for each model until one answers.

### 8. Work and home profiles (about 1 minute)
`<run> 30-profiles`

### 9. Settings (under a minute)
`<run> 35-config`

### 10. Document and data tools (detached, 2-8 minutes)
`<run> 38-envs`

### 11. Desktop app (detached, 5-15 minutes)
`<run> 40-desktop`
If this fails, Hermes still works from the terminal. Report it, keep going with the next steps, and don't stop
the whole install for it.
macOS "Hermes is open" FAIL: ask the user to quit Hermes (Cmd+Q), then re-run.

### 12. Office/OCR tools and LibreOffice (Mac: detached, 5-20 minutes; Windows: nothing to do)
`<run> 45-brew-tools`
- A `WARN` that the tools were skipped (no usable Homebrew) is fine: tell the user in one line and continue.
- If it FAILs, Hermes itself is fine: report it, keep going with the next steps, and don't stop the install.

### 13. Nightly backup (Mac: under a minute; Windows: nothing to do)
`<run> 48-backup`
A `WARN` about the background service is fine: backups then run while the Hermes app is open.

### 14. Verify (detached, 3-8 minutes)
`<run> 50-verify`
Two short test chats (one per profile), one test backup, the document tools check, plus file, version and
settings checks.

### 15. SOUL.md interview (15-20 minutes, with the user)
Only after step 14 passes. Read `SOUL-BUILDER.md` and follow it: the Work profile first, then home.
Save the drafts in `KIT/soul-drafts/` and install each with `<run> 60-soul work KIT/soul-drafts/work-SOUL.md`
(or `home ... home-SOUL.md`). Don't skip the interview, but if the user wants to stop, install the
starter text with their name and tell them how to re-run it later (see "When it's done").

### 16. Report
Write `KIT/logs/installer-notes.md`: a few plain bullets on anything that surprised you, failed, was retried,
was skipped or needed the user (no personal details), then run
`<run> 90-report KIT/logs/installer-notes.md`
On Windows the report script takes the notes path the same way:
`powershell -NoProfile -ExecutionPolicy Bypass -File KIT\scripts\win\90-report.ps1 KIT\logs\installer-notes.md`

## When it's done, tell the user

1. **Open Hermes.** macOS: Hermes in Launchpad, Spotlight or the Applications folder in their home folder
   (`~/Applications`). Windows: Hermes in the Start menu or on the Desktop. Or type `hermes` in a new terminal window.
2. **Profiles:** Work is the default. Switch to home in the profile menu in the app, or with `hermes -p home`
   in a terminal. They're separate, with their own memory, so keep work in Work.
3. **Tuning the personality later:** in Hermes, say "Read SOUL-BUILDER.md and tune my SOUL.md."
4. **Don't run `hermes update`.** The setup is pinned to a tested version. Ask the person who shared this
   kit first.
5. **Usage:** Hermes runs on their Claude plan and shares its limits with their other Claude use.
6. **Backups (Mac):** every night at 3:15 a copy of Hermes (both profiles, chats, memory, settings) goes to
   the `.hermes-backups` folder in their home folder; the newest 14 are kept. Nothing leaves the Mac.
7. **If the Office/OCR tools were skipped:** they can be added later once the user has admin rights (run
   steps 2 and 12 again).
8. **If this was an Intel Mac, Windows 10, Windows on ARM, or anything failed:** send the file
   `Hermes-Install-Report.md` from their Desktop to the person who shared this kit with them. It contains no passwords or personal
   details, only the computer type and check results.

## What only the user can do

- Sign in to Claude in the browser (step 3).
- On a Mac: get admin rights if needed, click Install on Apple's Command Line Tools window, click through
  Homebrew's Installer window and type their Mac password there (step 2).
- Approve their AI tool's permission prompts.
- Answer the SOUL interview (step 15).
