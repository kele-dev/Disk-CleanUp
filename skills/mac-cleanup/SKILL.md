---
name: mac-cleanup
description: Free disk space on this Mac safely. Measure what uses space, delete only caches and leftovers of uninstalled apps without asking, ask before any personal file, and report the space gained. Use for /mac-cleanup, "bersihkan storage", "penyimpanan penuh", "kosongkan disk", "free up space", or removing leftovers of an uninstalled app.
allowed-tools: Bash, Read
---
# mac-cleanup

Reply in the user's language (usually Indonesian). Work read-only until step 3.

Prefer the bundled read-only helper script `<skill-dir>/scripts/audit.sh` (where `<skill-dir>` is the folder containing this `SKILL.md`) for consistent measurements, or use the manual bash fallbacks shown below if the script is unavailable.

## 1. Baseline

```bash
bash "<skill-dir>/scripts/audit.sh" baseline
```

Manual fallback:

```bash
df -h / | tail -1
diskutil info / | grep -E "Container (Total|Free)"
tmutil listlocalsnapshots /
```

Record both numbers. `df` reports GiB; Finder and `diskutil` report decimal GB (30 GiB ≈ 32 GB). Always compare the same unit before and after, and say which one you are quoting.

Local Time Machine snapshots keep deleted data until macOS purges it, so free space can lag behind deletions. If snapshots exist, tell the user that macOS frees them when space is needed. Ask before `tmutil deletelocalsnapshots <date>`; if it needs `sudo`, give it to the user as in step 6.

## 2. Measure

Find where the space goes, largest first. Drill down one level at a time; do not guess.

```bash
bash "<skill-dir>/scripts/audit.sh" measure
bash "<skill-dir>/scripts/audit.sh" measure "$HOME/Library/Application Support" 15
bash "<skill-dir>/scripts/audit.sh" measure "$HOME/Downloads" 10
```

Manual fallback:

```bash
cd ~ && du -sh Library/Caches Library/Developer "Library/Application Support" Library/Containers "Library/Group Containers" Library/Logs Downloads Desktop Documents Movies Music Pictures .Trash .npm .cache .gradle .cocoapods 2>/dev/null | sort -rh
du -sh ~/Library/Application\ Support/* 2>/dev/null | sort -rh | head -15
du -sh ~/Downloads/* 2>/dev/null | sort -rh | head -10
ls /Applications /Applications/Utilities /Library/LaunchAgents /Library/LaunchDaemons | grep -i <vendor>
```

Large `du` runs can take minutes: give them a long timeout (for example `timeout: 300000` in Claude Code).

## 3. Delete safe items without asking

These regenerate or belong to apps that are gone. Delete them, then list each with its size in the report:

- `~/Library/Application Support/Google/GoogleUpdater/crx_cache` (installer cache).
- `~/Library/Caches/<app>` of apps that are not running (check with `pgrep -il <name>`; otherwise ask the user to quit the app first), and `~/Library/Logs/*`. Skip `com.apple.*`, `CloudKit` and `com.apple.bird` (iCloud Drive): macOS and iCloud use them.
- Package manager caches: `~/.npm/_cacache`, subfolders of `~/.cache` whose tool is not running, `~/Library/Caches/Homebrew` (or `brew cleanup`), `~/.gradle/caches`. Model and data stores under `~/.cache` (such as `huggingface` and `lm-studio`) hold large user downloads: handle them under step 5.
- Xcode: `~/Library/Developer/Xcode/DerivedData`, `~/Library/Developer/CoreSimulator/Caches`.
- Xcode device support: `~/Library/Developer/Xcode/iOS DeviceSupport` (re-created when a device connects), and unavailable simulators with `xcrun simctl delete unavailable`.
- Leftovers of an app that is confirmed uninstalled (see the check below): its folders in `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Preferences/<bundle-id>.plist`. Use exact folder names only. A group container shared by a vendor's apps (such as Adobe or Microsoft `UBF8T346G9.Office`) is a leftover only when no app of that vendor remains; otherwise handle it under step 5.

Before deleting any app's leftovers, prove the app is uninstalled using `bash "<skill-dir>/scripts/audit.sh" check-app "<name>" "<bundle-id>"` (only auto-delete on `Verdict: NOT_FOUND`; treat `AMBIGUOUS` as step 5). Manual fallback checks every install location: `ls /Applications /Applications/Utilities ~/Applications /System/Applications /System/Applications/Utilities | grep -i <name>`, `mdfind "kMDItemCFBundleIdentifier == '<bundle-id>'"`, `command -v <tool>` and `brew list | grep -i <name>` for command-line tools, and `pgrep -il <name>`. Never treat `com.apple.*` folders, `MobileSync` (iPhone backups), `AddressBook`, `CallHistoryDB` or `Knowledge` as leftovers. If you cannot tie a folder to an uninstalled app with certainty, handle it under step 5 (ask first) instead of deleting it.

## 4. Never delete

- `/private/var/vm` (swap) and `/private/var/folders` (macOS temp): macOS manages them; a restart clears them.
- Browser profile data (Chrome `Extensions`, `File System`, `IndexedDB`): tell the user to clean it in the browser (`chrome://extensions`, Settings > Privacy > Delete browsing data) and warn that site logins are lost.
- Files of AI coding agents: `~/Library/Application Support/Claude`, `~/.claude`, `~/.codex`, `~/.agents`, `~/.gemini`, `~/.config/opencode`, `~/.local/share/opencode`, `~/Library/Application Support/Antigravity`, and the folders of whichever agent runs this skill (such as omp). They are in use.
- Anything under `/System`.

## 5. Ask before personal files

Downloads, Desktop, Documents, Pictures, Movies, project folders, documents of any kind: show a table (item, size, note) and ask which to delete. Delete only what the user names. Suggest candidates with a reason, such as an editor file (`.psd`) whose app is uninstalled while a PDF copy exists, or installers (`.dmg`, `.pkg`, `.zip`) already installed.

Trash: show the size of `~/.Trash` and its largest items, and empty it only when the user says so. Items there can still be restored.

Docker: show `docker system df` and ask before `docker system prune`; it removes stopped containers, dangling images and build cache. Never delete `Docker.raw` directly.

Duplicates: run `bash "<skill-dir>/scripts/audit.sh" duplicates "$HOME/Downloads" 1` or compare with `md5 -q`; only byte-identical files are duplicates. Files with similar names but different hashes are versions or other people's documents: list them with size, page count (`mdls -raw -name kMDItemNumberOfPages`) and date, and let the user choose. Never pick for them.

## 6. Files in /Applications or /Library (need sudo)

First list the exact paths with `ls -d` and show them to the user. Write every path in full and in quotes. Never use a wildcard after an app or vendor name: `Microsoft*` also removes Word and Excel. Never leave a placeholder empty: `/Applications/*` removes every app.

The agent cannot type the password. Give the user one command in a `text` block and tell them to run it in the macOS Terminal app, not in the agent's chat box (shell escapes there, such as `!` in Claude Code, may not accept a password):

```text
sudo rm -rf "/Applications/<Exact App Name>.app" "/Library/LaunchAgents/<exact-label>.plist" "/Library/LaunchDaemons/<exact-label>.plist"
```

If it prints `Operation not permitted`: System Settings > Privacy & Security > App Management > enable Terminal, quit Terminal with Cmd+Q, reopen, run again. Warn first, in full sentences, that the app stops working and must be reinstalled to use again. Then re-check with `ls` and `pgrep`.

## 7. Report

Before and after free space (same unit), a short list of what was deleted with sizes, and a table of the remaining large items you did not delete with the reason. Note that a small deletion (under ~0.5 GB) may not change the rounded `df` figure. After removing an app with background services, suggest one restart, which also frees swap and temp space.
