---
name: linux-cleanup
description: Free disk space on this Linux machine safely. Measure what uses space, delete only user caches of tools that are not running without asking, ask before any personal file or config, give the user sudo commands for system cleanup, and report the space gained. Use for /linux-cleanup, "bersihkan storage", "penyimpanan penuh", "kosongkan disk", "free up space" or "disk full" on Linux or WSL.
allowed-tools: Bash, Read
---
# linux-cleanup

Reply in the user's language (usually Indonesian). Work read-only until step 3. Never run `sudo` yourself, even where it works without a password: system cleanup goes to the user as in step 6.

## 0. Check the system

```bash
uname -s
. /etc/os-release && echo "$ID $ID_LIKE"
grep -qi microsoft /proc/version && echo WSL
```

If `uname -s` is not `Linux`, stop: on macOS use the `mac-cleanup` skill, and on Windows use the `win-cleanup` skill from the same repository. Use `ID` and `ID_LIKE` to pick the package manager in step 6 (`debian`/`ubuntu`: apt; `fedora`/`rhel`: dnf; `arch`: pacman; `opensuse`: zypper). On WSL, deleting files frees space inside Linux, but Windows gets it back only after the user compacts the WSL disk from Windows: say so in the report.

### Quoting

Put every path and name you read from the disk in **single** quotes, in every command of this skill, and write the path in full from `/`: `'/home/<user>/Downloads/$old'`. In double quotes the shell expands `$` and backticks, so `"$HOME/Downloads/$old"` becomes `$HOME/Downloads/` and the whole folder is deleted. Write a `'` inside a name as `'\''`. `~` and `$HOME` do not expand in single quotes. Double quotes are only for the fixed paths printed that way in this skill.

## 1. Baseline

```bash
df -h -x tmpfs -x devtmpfs -x squashfs -x overlay
df -h / "$HOME"
```

Record the free space of the filesystems that hold `/` and `$HOME`. `df -h` reports GiB; graphical tools often report decimal GB (30 GiB ≈ 32 GB). Compare the same unit before and after, and say which one you are quoting.

Filesystem snapshots (Btrfs with Snapper or Timeshift) keep deleted data. If `command -v snapper` or `command -v timeshift` finds one, tell the user that snapshots may hold the space, and give the listing command (`sudo snapper list`, `sudo timeshift --list`) as in step 6. Never delete a snapshot yourself.

## 2. Measure

Find where the space goes, largest first. Scan the home folder once and read the saved result; do not guess, and do not re-run `du` on folders already in the file.

```bash
T="${TMPDIR:-/tmp}"
du -xh -d 3 ~ 2>"$T/linux-cleanup-du.err" >"$T/linux-cleanup-du.txt"
sort -rh "$T/linux-cleanup-du.txt" | head -30
grep -F "$HOME/.cache/" "$T/linux-cleanup-du.txt" | sort -rh | head -15
grep -F "$HOME/Downloads/" "$T/linux-cleanup-du.txt" | sort -rh | head -10
wc -l <"$T/linux-cleanup-du.err"
du -xh -d 1 /var 2>/dev/null | sort -rh | head -10
journalctl --disk-usage 2>/dev/null
```

The scan can take minutes: give it a long timeout (for example `timeout: 300000` in Claude Code). `-x` keeps it on one filesystem, so mounted drives and network shares are not scanned. If the error count is above 0, some folders could not be read and their sizes are too low: say so. Sizes under `/var` are incomplete without `sudo`; use them only to point at likely system cleanup (package cache, logs, Docker) for step 6. To go deeper into one folder, run `du -xh -d 1 '<full path>' | sort -rh | head -15`.

## 3. Delete safe items without asking

These are user caches that regenerate. Measure each with `du -sh '<full path>'` first, then delete it, and list each with that size in the report:

- Subfolders of `~/.cache` whose tool is not running (check with `pgrep -il '<tool name>'`; otherwise ask the user to quit it first), such as `pip`, `pypoetry`, `yarn`, `go-build`, `thumbnails`, and browser caches (`google-chrome`, `mozilla`, `chromium`) while that browser is closed. Model and data stores under `~/.cache` (such as `huggingface`, `lm-studio`, `torch`, `whisper` and `ms-playwright`) hold large downloads: handle them under step 5.
- `~/.npm/_cacache`, `~/.gradle/caches`, and `~/.cargo/registry/cache` (downloaded crate archives; keep `~/.cargo/registry/index` and `~/.cargo/bin`).
- Package stores with their own prune command, when the tool is installed: `pnpm store prune`, `go clean -cache` (not `-modcache`, which other projects may need offline), `pip cache purge`.

Never delete these in this step, even when the IDE is closed or uninstalled: `~/.cache/JetBrains`, `~/.cache/Google/AndroidStudio*`, and any other folder in which `find '<full path>' -maxdepth 4 -type d -name LocalHistory` finds something. JetBrains IDEs and Android Studio keep Local History there: earlier versions of the user's files, including edits that were never committed. It does not regenerate, so handle these folders under step 5.

Never delete under `/` outside your home folder in this step, and never touch `~/.config` or `~/.local/share` here: on Linux they hold settings and data, not caches.

### How to delete

Paths can contain spaces, and one mistake removes the wrong folder. For every item:

1. Show it with `ls -ld '<full path>'`. Go on only if it prints exactly the path you mean; if it prints another path or an error, stop and leave the item. If the output starts with `l`, it is a symlink: remove only the link with `rm -- '<full path>'`, and never add a trailing slash (`rm -rf link/` deletes the contents of the folder the link points to, on Linux as on macOS).
2. Delete it with one command: `rm -rf -- '<full path>'`, for example `rm -rf -- '/home/<user>/.cache/pip'`. Write the path as "Quoting" says.
3. Never build a path from a variable or a placeholder that could be empty, never `cd` into a folder and delete a relative path, and never use a wildcard after a partial name. If a path would end at a parent folder (such as `~/.cache`, `~/.config` or `$HOME`), stop.
4. Never use `sudo` in this step. Anything that needs it goes to step 6.

## 4. Never delete

- System folders: `/proc`, `/sys`, `/dev`, `/run`, `/boot`, `/usr`, `/etc`, `/lib*`, `/bin`, `/sbin`, and `/var/lib` (package databases, `/var/lib/docker`, `/var/lib/flatpak`, `/var/lib/snapd`). The package manager and Docker clean these through their own commands in step 6.
- Swap files (`/swapfile`, `/swap.img`) and anything in `/tmp` or `/var/tmp` that a running program holds: systemd cleans them on its own schedule.
- Keys and secrets: `~/.ssh`, `~/.gnupg`, `~/.local/share/keyrings`, `~/.password-store`, `~/.pki`.
- Browser profiles (`~/.mozilla/firefox`, `~/.config/google-chrome`, `~/.config/chromium`) apart from their cache folders under `~/.cache`: tell the user to clean site data in the browser and warn that logins are lost.
- Synced folders (Dropbox, Nextcloud, ownCloud, rclone or Insync mounts): deleting there deletes the files on every device.
- Files of AI coding agents: `~/.claude`, `~/.codex`, `~/.agents`, `~/.gemini`, `~/.config/opencode`, `~/.local/share/opencode`, their folders under `~/.cache`, and the folders of whichever agent runs this skill (such as omp). They are in use.

## 5. Ask before personal files and data

Downloads, Desktop, Documents, Pictures, Videos, Music, project folders, documents of any kind: show a table (item, size, note) and ask which to delete. Delete only what the user names, following "How to delete" in step 3. Suggest candidates with a reason, such as installers and archives (`.deb`, `.rpm`, `.AppImage`, `.tar.gz`, `.zip`) already installed or extracted.

Trash: show the size of `~/.local/share/Trash` and its largest items, and empty it only when the user says so (`gio trash --empty` when `gio` exists). Items there can still be restored.

Leftovers of uninstalled apps in `~/.config/<app>` and `~/.local/share/<app>`: they hold settings and data, so ask. First check the app is really gone with `command -v '<app>'`, `pgrep -il '<app>'`, the package manager (`dpkg -l | grep -i '<app>'`, `rpm -qa | grep -i '<app>'` or `pacman -Qs '<app>'`), `flatpak list` and `snap list` when those exist, and `find ~ /opt -maxdepth 3 -iname '*<app>*.AppImage' 2>/dev/null`. If you cannot tie a folder to an uninstalled app with certainty, say so in the table.

Model stores under `~/.cache` (step 3): show their size and ask; they take long to download again.

JetBrains and Android Studio caches (step 3): show the size of each version's folder, say that deleting it also deletes Local History (earlier versions of files, including edits that were never committed), and ask. To clear caches but keep Local History, the user can run File > Invalidate Caches in the IDE and leave "Clear file system cache and Local History" unticked.

Docker: when `docker info` succeeds, show `docker system df` and ask before `docker system prune`; it removes stopped containers, dangling images and build cache. Never delete files under `/var/lib/docker` directly.

Duplicates: compare only files of equal size (group them with `stat -c '%s %n'`), then hash those with `md5sum`; only byte-identical files are duplicates. Files with similar names but different hashes are versions or other people's documents: list them with size and date, and let the user choose. Never pick for them.

## 6. System cleanup (needs sudo)

The agent does not run `sudo`. Show the user what each command removes, then give them the commands in one `text` block to run in their own terminal. Offer only the lines for the package manager that step 0 found and the tools that exist:

```text
# Debian, Ubuntu: package cache
sudo apt-get clean
# Fedora, RHEL
sudo dnf clean all
# Arch: keep the last two versions of each package
sudo paccache -rk2
# openSUSE
sudo zypper clean --all
# systemd journal: keep two weeks
sudo journalctl --vacuum-time=2weeks
# Flatpak runtimes no app uses
flatpak uninstall --unused
```

`apt-get autoremove` can remove old kernels and packages the user installed as dependencies. Run `apt-get --dry-run autoremove` yourself first (it needs no `sudo` and changes nothing), show the user the list, and give `sudo apt-get autoremove` only after they have seen it. For Snap, list disabled old revisions with `snap list --all | awk '$NF ~ /disabled/'` and give one `sudo snap remove '<name>' --revision=<rev>` line per revision, written in full. Never write a wildcard or an empty placeholder in these commands.

## 7. Report

Before and after free space (same unit), a short list of what was deleted with sizes, and a table of the remaining large items you did not delete with the reason. Note that a small deletion (under ~0.5 GB) may not change the rounded `df` figure, and that files a running program still holds open free their space only when it exits (`lsof +L1` lists them, where installed). On WSL, add that Windows gets the space back only after the WSL disk is compacted. At the end, remove the two scan files from step 2 with `rm -f -- "${TMPDIR:-/tmp}/linux-cleanup-du.txt" "${TMPDIR:-/tmp}/linux-cleanup-du.err"`.
