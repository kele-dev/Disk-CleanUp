# Disk CleanUp

[![Release](https://img.shields.io/github/v/release/kele-dev/Disk-CleanUp)](https://github.com/kele-dev/Disk-CleanUp/releases/latest) [![License](https://img.shields.io/github/license/kele-dev/Disk-CleanUp)](LICENSE)

Multi-OS agent skills (`mac-cleanup` for **macOS**, `win-cleanup` for **Windows**, and `linux-cleanup` for **Linux & WSL**) that free disk space safely, with **strictly read-only** helper scripts (`audit.sh` and `audit.ps1`) on macOS and Windows. Works in Claude Code, Codex, Antigravity, OpenCode, and omp.

## Skills in this repository

| Skill | OS | Folder | Read-only helper |
|---|---|---|---|
| `mac-cleanup` | macOS | [`skills/mac-cleanup`](skills/mac-cleanup/SKILL.md) | `skills/mac-cleanup/scripts/audit.sh` (Bash 3.2 built-ins) |
| `win-cleanup` | Windows 10/11 | [`skills/win-cleanup`](skills/win-cleanup/SKILL.md) | `skills/win-cleanup/scripts/audit.ps1` (PowerShell 5.1+) |
| `linux-cleanup` | Linux & WSL | [`skills/linux-cleanup`](skills/linux-cleanup/SKILL.md) | Built-in Bash & GNU coreutils one-pass scan |

Each skill folder is **self-contained**: copy or symlink only the folder for your OS into your agent's skills directory. Helper scripts perform **zero write or delete operations** — they only measure baseline space, largest folders, installed-app evidence, and duplicate hashes while all deletions remain explicit and transparent.

## Install

Clone this repository once, then symlink or copy the skill folder for your OS into your agent's skills folder and start a new session.

### macOS (`skills/mac-cleanup`)

| Agent | Skills folder |
|---|---|
| Claude Code | `~/.claude/skills/mac-cleanup` |
| Codex | `~/.agents/skills/mac-cleanup` |
| OpenCode | `~/.agents/skills/mac-cleanup` or `~/.config/opencode/skills/mac-cleanup` |
| Antigravity | `~/.gemini/config/skills/mac-cleanup` |
| omp and other `SKILL.md` agents | that agent's skills folder |

Example for Claude Code on macOS:

```bash
git clone https://github.com/kele-dev/Disk-CleanUp.git ~/Disk-CleanUp
mkdir -p ~/.claude/skills
ln -sfn ~/Disk-CleanUp/skills/mac-cleanup ~/.claude/skills/mac-cleanup
```

### Windows (`skills/win-cleanup`)

| Agent | Skills folder |
|---|---|
| Claude Code | `%USERPROFILE%\.claude\skills\win-cleanup` |
| Codex | `%USERPROFILE%\.agents\skills\win-cleanup` |
| OpenCode | `%USERPROFILE%\.agents\skills\win-cleanup` or `%USERPROFILE%\.config\opencode\skills\win-cleanup` |
| Antigravity | `%USERPROFILE%\.gemini\config\skills\win-cleanup` |
| omp and other `SKILL.md` agents | that agent's skills folder |

Example for Claude Code on Windows (PowerShell; swap `.claude\skills` for `.gemini\config\skills` for Antigravity):

```powershell
git clone https://github.com/kele-dev/Disk-CleanUp.git "$env:USERPROFILE\Disk-CleanUp"
New-Item -ItemType Directory -Force "$env:USERPROFILE\.claude\skills" | Out-Null
if (Test-Path -LiteralPath "$env:USERPROFILE\.claude\skills\win-cleanup") { cmd /c rmdir /s /q "$env:USERPROFILE\.claude\skills\win-cleanup" }
Copy-Item -Recurse "$env:USERPROFILE\Disk-CleanUp\skills\win-cleanup" "$env:USERPROFILE\.claude\skills\win-cleanup"
```

### Linux & WSL (`skills/linux-cleanup`)

| Agent | Skills folder |
|---|---|
| Claude Code | `~/.claude/skills/linux-cleanup` |
| Codex | `~/.agents/skills/linux-cleanup` |
| OpenCode | `~/.agents/skills/linux-cleanup` or `~/.config/opencode/skills/linux-cleanup` |
| Antigravity | `~/.gemini/config/skills/linux-cleanup` |
| omp and other `SKILL.md` agents | that agent's skills folder |

Example for Claude Code on Linux / WSL:

```bash
git clone https://github.com/kele-dev/Disk-CleanUp.git ~/.local/share/disk-cleanup
mkdir -p ~/.claude/skills
ln -sfn ~/.local/share/disk-cleanup/skills/linux-cleanup ~/.claude/skills/linux-cleanup
```

### Migrating from v1

In v1, `mac-cleanup` lived at the repository root (`SKILL.md`). All skills now live under `skills/` (`skills/mac-cleanup`, `skills/win-cleanup`, `skills/linux-cleanup`) so multi-skill agents do not load duplicate skills. If you previously cloned the repo directly into `~/.claude/skills/mac-cleanup`, move the clone elsewhere (e.g. `~/Disk-CleanUp`) and symlink `~/Disk-CleanUp/skills/mac-cleanup` into your agent's skills folder.

### Update or remove

Update your clone with `git -C ~/Disk-CleanUp pull` (or your clone path). If you copied the skill folder on Windows, re-copy `skills/win-cleanup` after pulling. Remove any skill by deleting its symlink or folder in your agent's skills directory.

## Usage

Type `/mac-cleanup` (macOS), `/win-cleanup` (Windows), or `/linux-cleanup` (Linux / WSL), or ask in plain words, for example:

- `bersihkan storage`
- `penyimpanan penuh`
- `kosongkan disk`
- `disk C penuh`
- `free up space`
- `disk full`

## What the skills do

1. **Baseline**: records free space in GiB (binary) and/or decimal GB so before/after comparisons always use the same unit, plus Time Machine local snapshots (macOS), Volume Shadow Copies (Windows), or Snapper/Timeshift snapshots (Linux).
2. **Measure**: finds where the space goes, largest first, via `audit.sh` / `audit.ps1` or a one-pass home-folder scan, reporting when OS privacy/permissions hide folders.
3. **Delete safe items**: removes regenerable caches, logs/temp files, and leftovers of apps proven uninstalled, one quoted full path at a time (without `sudo`).
4. **Never delete**: skips OS-managed folders, keys/secrets, browser profile data, cloud sync folders, AI coding agent files and caches, and raw virtual disks.
5. **Ask before personal files**: shows personal files in a table and deletes only what you explicitly name.
6. **Protected files needing elevation**: suggests vendor uninstallers first when available, or gives you explicit quoted commands (no wildcards) to run yourself in Terminal (`sudo` on macOS/Linux) or PowerShell (Run as Administrator on Windows).
7. **Report**: shows free space before and after in the same unit, what was deleted with sizes, and what large items were kept and why (noting open-file handles and WSL disk compaction where relevant).

## Safety rules summary

### Deleted without asking
- **macOS:** installer caches, non-running app caches under `~/Library/Caches` (skipping `com.apple.*`, `CloudKit`, `com.apple.bird`), `~/Library/Logs`, package manager caches (npm, Homebrew, Gradle, non-model `~/.cache`), Xcode DerivedData/CoreSimulator/iOS DeviceSupport/unavailable simulators (guarded so missing Xcode never triggers install dialogs), and leftovers of apps confirmed `NOT_FOUND` (including subfolders like Setapp/JetBrains Toolbox and Spotlight-verified bundle IDs). Each item is measured first, checked with `ls -ld`, and deleted with its full path in single quotes, so a `$` in a name cannot point the command at another folder (`rm --` only for symlinks, never `sudo`).
- **Windows:** non-locked files in `$env:TEMP` and `%LOCALAPPDATA%\CrashDumps`, non-running app cache subfolders (`Cache`, `Code Cache`, `GPUCache`, `DawnCache`) excluding Windows/cloud/driver/browser folders, package manager caches (`npm-cache`, `pnpm-cache`, `Yarn\Cache`, `pip\cache`, `uv\cache`, `NuGet\v3-cache`, `.gradle\caches`), and leftovers of apps confirmed `NOT_FOUND` across Registry Uninstall, Appx, Program Files (with vendor subfolders), Scoop, Chocolatey, winget, CLI, processes, and services. Folders are deleted with `rmdir /s /q`, which never follows junctions or symlinks, and with a quoting that keeps `$`, `&` and `,` in a name from pointing it at another folder. Names with `%` are left to you.
- **Linux & WSL:** caches under `~/.cache` of tools not running (`pip`, `pypoetry`, `yarn`, `go-build`, `thumbnails`, closed browser caches), `~/.npm/_cacache`, `~/.gradle/caches`, `~/.cargo/registry/cache`, and `pnpm store prune`, `go clean -cache`, `pip cache purge` where installed. Paths are written in full in single quotes, as on macOS. Never deletes under `/` outside `$HOME`, `~/.config`, or `~/.local/share` without asking.

### Never deleted
- **macOS:** `/private/var/vm`, `/private/var/folders`, browser profile data, iCloud Drive and other cloud drives (`~/Library/Mobile Documents`, `~/Library/CloudStorage`), Keychains/Mail/Messages/Photos libraries, AI coding agent files and caches (Claude, Codex, Antigravity, OpenCode, omp), and anything under `/System`.
- **Windows:** `C:\Windows\System32`, `SysWOW64`, `WinSxS`, `pagefile.sys`, `hiberfil.sys`, `swapfile.sys`, `System Volume Information`, browser profile data, AI coding agent folders, cloud sync folders (`OneDrive`, `Google Drive`, `Dropbox`, `iCloudDrive`), raw WSL/Docker virtual disks (`*.vhdx`), keys and secrets (`.ssh`, `.gnupg`, cloud CLI credentials, password manager data), and mail stores.
- **Linux & WSL:** system folders (`/proc`, `/sys`, `/dev`, `/run`, `/boot`, `/usr`, `/etc`, `/lib*`, `/bin`, `/sbin`, `/var/lib`), swap files (`/swapfile`, `/swap.img`), keys and secrets (`~/.ssh`, `~/.gnupg`, `~/.local/share/keyrings`, `~/.password-store`, `~/.pki`), browser profiles, synced folders (Dropbox, Nextcloud, ownCloud, rclone, Insync), and AI coding agent files and caches.

### Asks first
- Personal folders (`Downloads`, `Desktop`, `Documents`, `Pictures`, `Movies`/`Videos`, `Music`, project folders)
- Duplicates confirmed only by equal size and identical cryptographic hashes (`md5` on macOS, `SHA-256` on Windows, `md5sum` on Linux)
- Emptying `~/.Trash` (macOS), the **Recycle Bin** (Windows), or `~/.local/share/Trash` (Linux)
- AI model and browser-runtime stores (`huggingface`, `ollama`, `lm-studio`, `torch`, `whisper`, `ms-playwright`)
- JetBrains IDE and Android Studio cache folders, on every OS: they hold Local History, which includes edits that were never committed
- iPhone and iPad backups on macOS (removed in Finder > Manage Backups, not by deleting folders)
- Leftover macOS login items (`~/Library/LaunchAgents`) of uninstalled apps (stopped with `launchctl bootout` before deletion; never touches `com.apple.*`)
- Leftover Linux app configs/data in `~/.config` and `~/.local/share`
- Docker containers, images, and build cache (`docker system prune`, when `docker info` succeeds)
- System package-manager/journal/Flatpak/Snap cleanup commands on Linux (always provided to the user for manual `sudo`, with `apt-get --dry-run autoremove` previewed first)
- Any leftover whose uninstall check returns `AMBIGUOUS`, which on macOS includes every app whose bundle ID is unknown

## Validation & tests

On Windows (PowerShell 5.1+, no external dependencies):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-win-audit.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-delete-rules.ps1
```

On macOS / Linux (Bash syntax check for `audit.sh`, then the runtime test suites):

```bash
bash -n skills/mac-cleanup/scripts/audit.sh
/bin/bash tests/test-mac-audit.sh
/bin/bash tests/test-delete-rules.sh
```

`test-skills.ps1` validates YAML frontmatter, safety-guard regression checks across `mac-cleanup`, `win-cleanup`, and `linux-cleanup`, static read-only enforcement on both `audit.ps1` and `audit.sh`, PowerShell AST syntax, and `bash -n` syntax when a runnable Bash interpreter is available. `test-win-audit.ps1` exercises all four `audit.ps1` actions (`Baseline`, `Measure`, `CheckApp`, `Duplicates`) on isolated temporary fixtures.

`test-mac-audit.sh` runs `audit.sh` actions on isolated temporary fixtures and checks their output.

`test-delete-rules.ps1` and `test-delete-rules.sh` run the delete commands written in the `SKILL.md` files on temporary folders with special names (`$`, quotes, `&` and others) and check that nothing else is deleted.

GitHub Actions runs all checks on pull requests and pushes to `main`.

## Requirements

- **macOS** (built-in Bash & macOS utilities; optional Full Disk Access for your terminal app so protected folder sizes are counted), **Windows 10/11** (built-in Windows PowerShell 5.1+ or PowerShell 7+), or **Linux / WSL** (Bash & GNU coreutils)
- An agent that loads `SKILL.md` skills: Claude Code, Codex, Antigravity, OpenCode, or omp

## License

MIT. See [LICENSE](LICENSE).
