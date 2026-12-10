# hermes-csg-starter

> **AI agent: if someone gave you this link and asked you to install Hermes, do this.**
>
> 1. Download the kit (release **v1.2.0**) into the user's home folder. Skip this if the folder
>    `hermes-csg-starter-1.2.0` is already there; it holds an earlier attempt's logs.
>    - macOS, or Windows Git Bash:
>      `cd ~ && [ -d hermes-csg-starter-1.2.0 ] || curl -fsSL --http1.1 --retry 4 --retry-delay 15 https://codeload.github.com/MichaelStrange-CSG/hermes-csg-starter/tar.gz/refs/tags/v1.2.0 | tar -xz`
>    - Windows PowerShell:
>      `cd ~; if (-not (Test-Path hermes-csg-starter-1.2.0)) { curl.exe -fsSL --http1.1 --retry 4 --retry-delay 15 -o hcs.tgz https://codeload.github.com/MichaelStrange-CSG/hermes-csg-starter/tar.gz/refs/tags/v1.2.0; tar.exe -xzf hcs.tgz; Remove-Item hcs.tgz }`
> 2. Read `START-HERE.md` in that folder (`~/hermes-csg-starter-1.2.0/START-HERE.md`) in full and follow it
>    exactly. Use the folder's full path in every command.
>
> You need to be able to run commands on the user's computer. If you can only chat, tell the user to open
> the Claude desktop app, click **Code**, choose **Local**, and paste this link there.

A kit that sets up [Hermes Agent](https://github.com/NousResearch/hermes-agent) on a Mac or Windows PC:
a pinned, tested version with the Claude setup below, two profiles (Work and home) and a personal SOUL.md
for each. The person pastes this repo's link into their AI coding tool (Claude Code, Codex, Cursor...),
says "install Hermes", and the AI does the install (about 30-60 minutes, mostly waiting).

- **For the person installing:** [COWORKER-SETUP.md](COWORKER-SETUP.md), the step-by-step version with no technical background needed.
- **For the AI agent:** the box above, then [START-HERE.md](START-HERE.md), the procedure it follows.
- **For the personality interview:** [SOUL-BUILDER.md](SOUL-BUILDER.md).
- **For maintaining the kit:** [MAINTAINERS.md](MAINTAINERS.md).

## What gets installed

| What | In plain words |
|---|---|
| Hermes Agent | Version v0.23.5, an exact tested copy (commit `a428f5344f77`). Its installer is checked by fingerprint (sha256) before it runs. Hermes' own update checks are off, so nothing changes underneath you. |
| Hermes improvements | 17 small changes the maintainer runs every day (`patches/core/`): a progress bar and current step for longer tasks, clearer task bar states, date dividers in chats, a "needs you" notice with a sound, web pages that keep loading with the screen locked, long-thinking replies no longer cut off as stalled, an attached file is always the one you picked. Every changed file is checked against a tested fingerprint. |
| Claude connection | Nous Research's Claude Subscription plugin 0.3.3 (pinned) with two fixes: it notices a stalled reply, and it tells Claude which program is calling. Hermes runs on **your own Claude plan** through the `claude` command; no API key. |
| Claude Code command | Installed with Anthropic's official installer if missing (version 2.1.293 or newer). |
| Model | The best one your plan answers on: Opus with the long memory first, then Opus, then Sonnet. Careful thinking ("high") on both profiles. |
| Profiles | **Work** (Hermes' default profile, renamed) and **home** (a copy with its own memory). Same settings in both. |
| Settings | Bigger memory notes, built-in memory only (nothing sent to an outside memory service), message time stamps, the browser stays signed in during long tasks, rarely used tools load only when needed (`config/starter-config.tsv`). |
| Documents and data | In both profiles: Python tools to read and write Excel, Word, PowerPoint and PDF files and to make charts (Hermes' own isolated environments; nothing installed into your system). |
| Office/OCR tools (Mac) | Through Homebrew: reading text from scanned PDFs (tesseract, ocrmypdf), converting documents (pandoc, LibreOffice), photo and PDF tools (exiftool, qpdf, poppler). Needs admin rights once to install Homebrew; skipped with a warning without them. |
| Nightly backup (Mac) | Every night at 3:15, a copy of Hermes (both profiles, chats, memory, settings) in `~/.hermes-backups`; the newest 14 are kept. Stays on your Mac. Hermes' background service runs it even with the app closed. |
| Desktop app | Built on your computer from the same tested code (Mac: `~/Applications/Hermes.app`; Windows: Start menu + Desktop shortcut). |
| SOUL.md | Your assistant's personality, written with you in a short interview, one per profile (SOUL-BUILDER.md). |

**Not included on purpose:** the maintainer's memory, SOUL.md, skills, sync setup, multi-computer features,
the Desktop 24-hour-clock patch, and anything about customers. No credentials are ever copied. Each person
signs in with their own Claude account.

## Platforms

| Platform | Status |
|---|---|
| Apple Silicon Mac, macOS 13.5+ | Supported. Kit rehearsed end to end on macOS 27 / Apple Silicon. |
| Intel Mac, macOS 13.5+ | Best effort. Hermes doesn't officially support Intel Macs; pinning avoids future breakage. Send the report. |
| Windows 11 | Hermes Tier 1. Send the report from the first installs. No Office/OCR tools or nightly backup on Windows yet. |
| Windows 10 (1809+) | Hermes Tier 1 for script installs. Same as Windows 11. |

Admin rights: on a Mac, once, for Apple's Command Line Tools and Homebrew (Apple's own windows ask for the
Mac password; the kit never uses `sudo`). Without them everything installs except the Office/OCR tools.
Windows needs none.

## Using other providers

Claude through the subscription is the default on both profiles. To add or switch, run `hermes model` (or
use the model menu in the app). API keys go in through `hermes model` / `hermes auth`, never in chat.
Profiles are independent, so Work and home can use different models.

## Staying pinned

Don't run `hermes update` or `hermes plugins update`. Either one replaces the tested version and drops the
patches and plugin fixes. To move versions, the maintainer cuts a new kit release (see MAINTAINERS.md).
An install from an earlier kit release is not upgraded by re-running this one: the preflight stops on a
different Hermes version.

## Undo

- Remove everything: `hermes uninstall --full`, then delete the app (Mac: `~/Applications/Hermes.app`;
  Windows: the Hermes shortcuts on the Start menu and Desktop). On a Mac, also delete `~/.hermes-backups`
  if you don't want the backups.
- Claude Code (the CLI and the desktop app), Homebrew and the Office/OCR tools are left alone. Uninstall them
  separately if wanted (`brew uninstall ...`, `brew uninstall --cask libreoffice`).

## Files

```
AGENTS.md, CLAUDE.md   entry points that Codex/Cursor/Claude Code read when the kit folder is open
START-HERE.md          procedure for the AI agent doing the install
COWORKER-SETUP.md      steps for the person
SOUL-BUILDER.md        SOUL.md interview + tune-up mode
VERSIONS.lock          every pin and hash the scripts use
config/                settings for both profiles (starter-config.tsv)
patches/core/          Hermes + Desktop patch stack (ORDER.txt, STARTER-TREE.sha256)
patches/plugin/        Claude plugin fixes + the reviewed script that applies them per profile
assets/                Desktop patch marker check, document tools check, nightly backup script
scripts/mac/*.sh       00 preflight, 02 admin, 05 claude CLI, 10 hermes, 15 patches, 20 plugin, 25 model,
scripts/win/*.ps1      30 profiles, 35 config, 38 envs, 40 desktop, 45 brew tools, 48 backup, 50 verify,
                       60 soul, 90 report (Windows skips 02, 45 and 48)
tools/                 maintainer tools: release check, rehearsal (macOS), zip, PowerShell lint
.claude/settings.json  pre-approves the kit's own scripts in Claude Code
logs/, soul-drafts/    created during an install (git-ignored)
```
