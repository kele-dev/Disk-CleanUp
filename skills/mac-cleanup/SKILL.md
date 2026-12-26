---
name: mac-cleanup
description: Free disk space on this Mac safely. Measure what uses space, delete only caches and leftovers of uninstalled apps without asking, ask before any personal file, and report the space gained. Use for /mac-cleanup, "bersihkan storage", "penyimpanan penuh", "kosongkan disk", "free up space", or removing leftovers of an uninstalled app.
allowed-tools: Bash, Read
---
# mac-cleanup

Reply in the user's language (usually Indonesian). Work read-only until step 3.

This skill is for macOS only. If `uname -s` does not print `Darwin`, stop: on Linux use the `linux-cleanup` skill, and on Windows use the `win-cleanup` skill from the same repository.

Prefer the bundled read-only helper script `<skill-dir>/scripts/audit.sh` (where `<skill-dir>` is the folder containing this `SKILL.md`) for consistent measurements, or use the manual bash fallbacks shown below if the script is unavailable.

### Quoting

Put every path and name you read from the disk in **single** quotes, in every command of this skill, and write the path in full from `/`: `'/Users/<user>/Downloads/$old'`. In double quotes the shell expands `$` and backticks, so `"$HOME/Downloads/$old"` becomes `$HOME/Downloads/` and the whole folder is deleted. Write a `'` inside a name as `'\''`. `~` and `$HOME` do not expand in single quotes. Double quotes are only for the fixed paths printed that way in this skill.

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

Find where the space goes, largest first. Use `audit.sh` to measure priority locations and drill down, or run the one-pass home-folder scan fallback and read the saved result; do not guess, and do not re-run `du` on folders already measured.

```bash
bash "<skill-dir>/scripts/audit.sh" measure
bash "<skill-dir>/scripts/audit.sh" measure "$HOME/Library/Application Support" 15
bash "<skill-dir>/scripts/audit.sh" measure "$HOME/Downloads" 10
```

Manual fallback (one-pass scan):

```bash
T="${TMPDIR:-/tmp}"
du -xh -d 3 ~ 2>"$T/mac-cleanup-du.err" >"$T/mac-cleanup-du.txt"
sort -rh "$T/mac-cleanup-du.txt" | head -30
grep -F "$HOME/Library/Application Support/" "$T/mac-cleanup-du.txt" | sort -rh | head -15
grep -F "$HOME/Downloads/" "$T/mac-cleanup-du.txt" | sort -rh | head -10
wc -l <"$T/mac-cleanup-du.err"
ls /Applications /Applications/Utilities ~/Library/LaunchAgents /Library/LaunchAgents /Library/LaunchDaemons /Library/PrivilegedHelperTools | grep -i '<vendor>'
```

Large scans can take minutes: give them a long timeout (for example `timeout: 300000` in Claude Code). If the error count is above 0, or `measure` and `duplicates` print a `Note:` line about items that could not be read (`skippedCount` above 0 in JSON), macOS privacy blocked some folders and their sizes or matches are too low: say so, and mention that giving the terminal app Full Disk Access (System Settings > Privacy & Security) gives full numbers. To go deeper into one folder manually, run `du -xh -d 1 '<full path>' | sort -rh | head -15`.

## 3. Delete safe items without asking

These regenerate or belong to apps that are gone. Measure each with `du -sh '<full path>'` first, then delete it following "How to delete" below, and list each with that size in the report:

- `~/Library/Application Support/Google/GoogleUpdater/crx_cache` (installer cache).
- `~/Library/Caches/<app>` of apps that are not running (check with `pgrep -il '<app name>'`, using the app's name rather than its bundle ID; otherwise ask the user to quit the app first), and `~/Library/Logs/*`. Skip `com.apple.*`, `CloudKit` and `com.apple.bird` (iCloud Drive): macOS and iCloud use them.
- Package manager caches: `~/.npm/_cacache`, subfolders of `~/.cache` whose tool is not running, `~/Library/Caches/Homebrew` (or `brew cleanup` when `command -v brew` finds it), `~/.gradle/caches`. Model and data stores under `~/.cache` (such as `huggingface`, `lm-studio`, `torch`, `whisper` and `ms-playwright`) hold large downloads: handle them under step 5.
- Xcode: `~/Library/Developer/Xcode/DerivedData`, `~/Library/Developer/CoreSimulator/Caches`.
- Xcode device support: `~/Library/Developer/Xcode/iOS DeviceSupport` (re-created when a device connects), and unavailable simulators with `xcrun simctl delete unavailable`. Run `xcrun` only when `xcode-select -p` and `xcrun --find simctl` both succeed; otherwise macOS opens a developer-tools install dialog.
- Leftovers of an app that is confirmed uninstalled (see the check below): its folders in `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Preferences/<bundle-id>.plist`. Use exact folder names only. A group container shared by a vendor's apps (such as Adobe or Microsoft `UBF8T346G9.Office`) is a leftover only when no app of that vendor remains; otherwise handle it under step 5.

Never delete these in this step, even when the IDE is closed or uninstalled: `~/Library/Caches/JetBrains`, `~/Library/Caches/Google/AndroidStudio*`, and any other folder in which `find '<full path>' -maxdepth 4 -type d -name LocalHistory` finds something. JetBrains IDEs and Android Studio keep Local History there: earlier versions of the user's files, including edits that were never committed. It does not regenerate, so handle these folders under step 5.

Before deleting any app's leftovers, prove the app is uninstalled using `bash "<skill-dir>/scripts/audit.sh" check-app '<name>' '<bundle-id>'` (only auto-delete on `Verdict: NOT_FOUND`; treat `AMBIGUOUS` as step 5; a call without a bundle ID can never return `NOT_FOUND`, so pass the bundle ID when known). Manual fallback searches by name and by bundle ID in every install location, including subfolders such as `/Applications/Setapp` and `~/Applications/JetBrains Toolbox`:

```bash
find /Applications ~/Applications /System/Applications -maxdepth 3 -iname '*<name>*.app' 2>/dev/null
mdfind 'kMDItemCFBundleIdentifier == "<bundle-id>"'
mdutil -s /
pgrep -il '<name>'
```

Also check `command -v '<tool>'` and `brew list --formula; brew list --cask` (filtered with `grep -i '<name>'`) for command-line tools and Homebrew apps. An empty `mdfind` result counts only when `mdutil -s /` says indexing is enabled. Never treat `com.apple.*` folders, `MobileSync` (iPhone backups), `AddressBook`, `CallHistoryDB` or `Knowledge` as leftovers. If you cannot tie a folder to an uninstalled app with certainty, handle it under step 5 (ask first) instead of deleting it.

### How to delete

Paths here contain spaces, and one mistake removes the wrong folder. For every item:

1. Show it with `ls -ld '<full path>'`. Go on only if it prints exactly the path you mean; if it prints another path or an error, stop and leave the item. If the output starts with `l`, it is a symlink: remove only the link with `rm -- '<full path>'`, and never add a trailing slash (on macOS, `rm -rf link/` deletes the contents of the folder the link points to).
2. Delete it with one command: `rm -rf -- '<full path>'`, for example `rm -rf -- '/Users/<user>/Library/Caches/com.example.app'`. Write the path as "Quoting" says.
3. Never build a path from a variable or a placeholder that could be empty, never `cd` into a folder and delete a relative path, and never use a wildcard after a partial name. If a path would end at a parent folder (such as `~/Library/Caches` or `~/.cache`), stop.
4. Never use `sudo` in this step. Anything that needs it goes to step 6.

## 4. Never delete

- `/private/var/vm` (swap) and `/private/var/folders` (macOS temp): macOS manages them; a restart clears them.
- Browser profile data (Chrome `Extensions`, `File System`, `IndexedDB`): tell the user to clean it in the browser (`chrome://extensions`, Settings > Privacy > Delete browsing data) and warn that site logins are lost.
- iCloud Drive and other cloud drives (`~/Library/Mobile Documents`, `~/Library/CloudStorage`): deleting there deletes the files on every device. Tell the user to use "Remove Download" in Finder instead.
- `~/Library/Keychains`, `~/Library/Mail`, `~/Library/Messages` and Photos libraries (`*.photoslibrary`): they hold passwords, mail, messages and photos that cannot be recreated.
- Files of AI coding agents: `~/Library/Application Support/Claude`, `~/.claude`, `~/.codex`, `~/.agents`, `~/.gemini`, `~/.config/opencode`, `~/.local/share/opencode`, `~/Library/Application Support/Antigravity`, their folders in `~/Library/Caches` (such as `claude-cli-nodejs`), and the folders of whichever agent runs this skill (such as omp). They are in use.
- Anything under `/System`.

## 5. Ask before personal files

Downloads, Desktop, Documents, Pictures, Movies, project folders, documents of any kind: show a table (item, size, note) and ask which to delete. Delete only what the user names, following "How to delete" in step 3. Suggest candidates with a reason, such as an editor file (`.psd`) whose app is uninstalled while a PDF copy exists, or installers (`.dmg`, `.pkg`, `.zip`) already installed.

iPhone and iPad backups (`~/Library/Application Support/MobileSync/Backup`): show their size and tell the user to remove old ones in Finder (select the device, then Manage Backups) rather than deleting the folders.

Leftover login items: a `~/Library/LaunchAgents/<label>.plist` whose app is confirmed uninstalled (the check in step 3) keeps trying to start a program that is gone. Never touch `com.apple.*` agents. For each candidate, show the exact file with `ls -l '<full path>'` and the program it starts with `plutil -p '<full path>' | grep -A3 -E "Program|ProgramArguments"`; if that program still exists, the agent is not a leftover. List the candidates and ask which to remove. For each one the user names, stop it with `launchctl bootout gui/$(id -u) '<full path>'` (an error that it is not loaded is fine), then delete the file as in "How to delete" in step 3.

JetBrains and Android Studio caches (step 3): show the size of each version's folder, say that deleting it also deletes Local History (earlier versions of files, including edits that were never committed), and ask. To clear caches but keep Local History, the user can run File > Invalidate Caches in the IDE and leave "Clear file system cache and Local History" unticked.

Trash: show the size of `~/.Trash` and its largest items, and empty it only when the user says so. Items there can still be restored.

Docker: when `docker info` succeeds, show `docker system df` and ask before `docker system prune`; it removes stopped containers, dangling images and build cache. Never delete `Docker.raw` directly.

Duplicates: run `bash "<skill-dir>/scripts/audit.sh" duplicates "$HOME/Downloads" 1`, or compare only files of equal size (group them with `stat -f '%z %N'`) and hash those with `md5 -q`; only byte-identical files are duplicates. Files with similar names but different hashes are versions or other people's documents: list them with size, page count (`mdls -raw -name kMDItemNumberOfPages`) and date, and let the user choose. Never pick for them. A `Note:` line in the output means the result is incomplete and must be passed on to the user.

## 6. Files in /Applications or /Library (need sudo)

If the vendor ships an uninstaller (an "Uninstall" app or menu item), suggest it first: it also removes parts you cannot see.

Otherwise list the exact paths with `ls -d` and show them to the user. Write every path in full and in single quotes. Never use a wildcard after an app or vendor name: `Microsoft*` also removes Word and Excel. Never leave a placeholder empty: `/Applications/*` removes every app.

The agent cannot type the password. Give the user one command in a `text` block and tell them to run it in the macOS Terminal app, not in the agent's chat box (shell escapes there, such as `!` in Claude Code, may not accept a password). Include only the paths that `ls -d` showed:

```text
sudo rm -rf '/Applications/<Exact App Name>.app' '/Library/LaunchAgents/<exact-label>.plist' '/Library/LaunchDaemons/<exact-label>.plist' '/Library/PrivilegedHelperTools/<exact-label>'
```

If it prints `Operation not permitted`: System Settings > Privacy & Security > App Management > enable Terminal, quit Terminal with Cmd+Q, reopen, run again. Warn first, in full sentences, that the app stops working and must be reinstalled to use again. Then re-check with `ls` and `pgrep`.

## 7. Report

Before and after free space (same unit), a short list of what was deleted with sizes, and a table of the remaining large items you did not delete with the reason. Note that a small deletion (under ~0.5 GB) may not change the rounded `df` figure, and that files a running app still holds open free their space only when that app quits. After removing an app with background services, suggest one restart, which also frees swap and temp space. If the manual scan files were created in step 2, remove them at the end with `rm -f -- "${TMPDIR:-/tmp}/mac-cleanup-du.txt" "${TMPDIR:-/tmp}/mac-cleanup-du.err"`.
