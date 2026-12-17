# Disk CleanUp

[![Release](https://img.shields.io/github/v/release/kele-dev/Disk-CleanUp)](https://github.com/kele-dev/Disk-CleanUp/releases/latest) [![License](https://img.shields.io/github/license/kele-dev/Disk-CleanUp)](LICENSE)

Multi-OS agent skills (`mac-cleanup` for **macOS** and `win-cleanup` for **Windows**) that free disk space safely, backed by **strictly read-only** helper scripts (`audit.sh` and `audit.ps1`). Works in Claude Code, Codex, Antigravity, OpenCode, and omp.

## Skills in this repository

| Skill | OS | Folder | Read-only helper |
|---|---|---|---|
| `mac-cleanup` | macOS | [`skills/mac-cleanup`](skills/mac-cleanup/SKILL.md) | `skills/mac-cleanup/scripts/audit.sh` (Bash 3.2 built-ins) |
| `win-cleanup` | Windows 10/11 | [`skills/win-cleanup`](skills/win-cleanup/SKILL.md) | `skills/win-cleanup/scripts/audit.ps1` (PowerShell 5.1+) |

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
ln -s ~/Disk-CleanUp/skills/mac-cleanup ~/.claude/skills/mac-cleanup
```

### Windows (`skills/win-cleanup`)

| Agent | Skills folder |
|---|---|
| Claude Code | `%USERPROFILE%\.claude\skills\win-cleanup` |
| Codex | `%USERPROFILE%\.agents\skills\win-cleanup` |
| OpenCode | `%USERPROFILE%\.agents\skills\win-cleanup` or `%USERPROFILE%\.config\opencode\skills\win-cleanup` |
| Antigravity | `%USERPROFILE%\.gemini\config\skills\win-cleanup` |
| omp and other `SKILL.md` agents | that agent's skills folder |

Example for Claude Code / Antigravity on Windows (PowerShell):

```powershell
git clone https://github.com/kele-dev/Disk-CleanUp.git "$env:USERPROFILE\Disk-CleanUp"
Copy-Item -Recurse "$env:USERPROFILE\Disk-CleanUp\skills\win-cleanup" "$env:USERPROFILE\.claude\skills\win-cleanup"
```

### Migrating from v1

In v1, `mac-cleanup` lived at the repository root (`SKILL.md`). It now lives at `skills/mac-cleanup/SKILL.md` alongside `skills/win-cleanup/SKILL.md` so multi-skill agents do not load duplicate skills. If you previously cloned the repo directly into `~/.claude/skills/mac-cleanup`, move the clone elsewhere (e.g. `~/Disk-CleanUp`) and symlink `~/Disk-CleanUp/skills/mac-cleanup` into your agent's skills folder.

## Usage

Type `/mac-cleanup` (macOS) or `/win-cleanup` (Windows), or ask in plain words, for example:

- `bersihkan storage`
- `penyimpanan penuh`
- `kosongkan disk`
- `disk C penuh`
- `free up space`

## What both skills do

1. **Baseline**: records free space in both GiB (binary) and decimal GB so before/after comparisons always use the same unit, plus Time Machine local snapshots (macOS) or Volume Shadow Copies (Windows).
2. **Measure**: finds where the space goes, largest first, drilling down one level at a time via `audit.sh` / `audit.ps1`.
3. **Delete safe items**: removes regenerable caches, logs/temp files, and leftovers of apps proven uninstalled.
4. **Never delete**: skips OS-managed folders, active browser profile data, AI coding agent folders, cloud sync folders, and raw virtual disks.
5. **Ask before personal files**: shows personal files in a table and deletes only what you explicitly name.
6. **Protected files needing elevation**: gives you explicit quoted commands (no wildcards) to run yourself in Terminal (`sudo` on macOS) or PowerShell (Run as Administrator on Windows).
7. **Report**: shows free space before and after in the same unit, what was deleted with sizes, and what large items were kept and why.

## Safety rules summary

### Deleted without asking
- **macOS:** installer caches, non-running app caches under `~/Library/Caches` (skipping `com.apple.*`, `CloudKit`, `com.apple.bird`), `~/Library/Logs`, package manager caches (npm, Homebrew, Gradle, non-model `~/.cache`), Xcode DerivedData/CoreSimulator/iOS DeviceSupport/unavailable simulators, and leftovers of apps confirmed `NOT_FOUND`.
- **Windows:** non-locked files in `$env:TEMP` and `%LOCALAPPDATA%\CrashDumps`, non-running app cache subfolders (`Cache`, `Code Cache`, `GPUCache`, `DawnCache`) excluding Windows/cloud/driver/browser folders, package manager caches (`npm-cache`, `pnpm-cache`, `Yarn\Cache`, `pip\cache`, `uv\cache`, `NuGet\v3-cache`, `.gradle\caches`), and leftovers of apps confirmed `NOT_FOUND` across Registry Uninstall, Appx, Program Files, CLI, processes, and services.

### Never deleted
- **macOS:** `/private/var/vm`, `/private/var/folders`, browser profile data, AI coding agent folders (Claude, Codex, Antigravity, OpenCode, omp), and anything under `/System`.
- **Windows:** `C:\Windows\System32`, `SysWOW64`, `WinSxS`, `pagefile.sys`, `hiberfil.sys`, `swapfile.sys`, `System Volume Information`, browser profile data, AI coding agent folders, cloud sync folders (`OneDrive`, `Google Drive`, `Dropbox`), and raw WSL/Docker virtual disks (`*.vhdx`).

### Asks first
- Personal folders (`Downloads`, `Desktop`, `Documents`, `Pictures`, `Movies`/`Videos`, project folders)
- Duplicates confirmed only by identical cryptographic hashes (`md5` on macOS, `SHA-256` on Windows)
- Emptying `~/.Trash` (macOS) or the **Recycle Bin** (Windows)
- AI model stores (`huggingface`, `ollama`, `lm-studio`)
- Docker containers, images, and build cache (`docker system prune`)
- Any leftover whose uninstall check returns `AMBIGUOUS`

## Validation & tests

On Windows (PowerShell 5.1+, no external dependencies):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-win-audit.ps1
```

`test-skills.ps1` validates YAML frontmatter, safety-guard regression checks, static read-only enforcement on both `audit.ps1` and `audit.sh`, PowerShell AST syntax, and `bash -n` syntax when a runnable Bash interpreter is available. `test-win-audit.ps1` exercises all four `audit.ps1` actions (`Baseline`, `Measure`, `CheckApp`, `Duplicates`) on isolated temporary fixtures.

## Requirements

- **macOS** (built-in Bash & macOS utilities) or **Windows 10/11** (built-in Windows PowerShell 5.1+ or PowerShell 7+)
- An agent that loads `SKILL.md` skills: Claude Code, Codex, Antigravity, OpenCode, or omp

## License

MIT. See [LICENSE](LICENSE).
