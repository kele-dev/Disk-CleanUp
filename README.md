# Disk CleanUp

[![Release](https://img.shields.io/github/v/release/kele-dev/Disk-CleanUp)](https://github.com/kele-dev/Disk-CleanUp/releases/latest) [![License](https://img.shields.io/github/license/kele-dev/Disk-CleanUp)](LICENSE)

Agent skills that free disk space safely: `mac-cleanup` for macOS (the repository root) and `linux-cleanup` for Linux and WSL (the `linux-cleanup` folder). They work in Claude Code, Codex, Antigravity, OpenCode and omp.

The sections below describe `mac-cleanup`. For Linux, see [Linux](#linux).

## Install

Clone the repository into the skills folder of your agent, then start a new session.

| Agent | Skills folder |
|---|---|
| Claude Code | `~/.claude/skills/mac-cleanup` |
| Codex | `~/.agents/skills/mac-cleanup` |
| OpenCode | `~/.agents/skills/mac-cleanup` or `~/.config/opencode/skills/mac-cleanup` |
| Antigravity | `~/.gemini/config/skills/mac-cleanup` |
| omp and other agents that load `SKILL.md` folders | that agent's skills folder |

Example for Claude Code:

```bash
git clone https://github.com/kele-dev/Disk-CleanUp.git ~/.claude/skills/mac-cleanup
```

## Usage

Type `/mac-cleanup`, or ask in plain words, for example:

- `bersihkan storage`
- `penyimpanan penuh`
- `kosongkan disk`
- `free up space`

## What it does

1. **Baseline**: records free space with `df` and `diskutil`, so before and after use the same unit, and lists local Time Machine snapshots that can hold freed space.
2. **Measure**: scans your home folder once and lists where the space goes, largest first. It tells you when macOS privacy settings hide some folders.
3. **Delete safe items**: removes caches, logs, and leftovers of apps that are no longer installed, one quoted full path at a time.
4. **Never delete**: skips macOS-managed folders, browser profile data, iCloud and cloud drives, keychains, mail, messages, photos, the files of AI coding agents, and anything under `/System`.
5. **Ask before personal files**: shows personal files in a table and deletes only what you name.
6. **Files that need sudo**: gives you one command to run yourself in Terminal for protected files in `/Applications` or `/Library`.
7. **Report**: shows free space before and after, what was deleted with sizes, and what large items were kept and why.

## Deleted without asking

- Installer caches and caches of apps that are not running under `~/Library/Caches` (system and iCloud caches are skipped), plus `~/Library/Logs`
- Package manager caches (npm, Homebrew, Gradle, `~/.cache`)
- Xcode DerivedData, CoreSimulator caches, iOS DeviceSupport, and unavailable simulators
- Leftovers of apps confirmed uninstalled (checked in every install location, including subfolders such as Setapp, and by bundle ID)

Each item is measured first, checked with `ls -ld`, and deleted with its full path in quotes. Symlinks are removed as links only, and nothing in this group uses `sudo`.

## Never deleted

- `/private/var/vm` (swap) and `/private/var/folders` (macOS temp)
- Browser profile data (cleaned in the browser instead)
- iCloud Drive and other cloud drives (`~/Library/Mobile Documents`, `~/Library/CloudStorage`)
- Keychains, Mail, Messages and Photos libraries
- Files and caches of AI coding agents in use (Claude, Codex, Antigravity, OpenCode, omp)
- Anything under `/System`

## Asks first

- Downloads, Desktop, Documents, Pictures, Movies, and project folders
- Duplicates, confirmed by equal size and identical `md5` hashes only
- Emptying `~/.Trash`
- Model downloads under `~/.cache` (such as Hugging Face, LM Studio, PyTorch, Whisper and Playwright browsers)
- iPhone and iPad backups (removed in Finder, not by deleting folders)
- Login items (`~/Library/LaunchAgents`) of apps confirmed uninstalled, stopped with `launchctl` before the file is removed
- Docker containers, images and build cache (`docker system prune`)
- Any personal document you have not named

## Files that need sudo

If the app has its own uninstaller, the skill suggests that first. Otherwise it cannot type your password, so it gives you a `sudo rm -rf` command to run in the macOS Terminal app, not in the chat box. If you see `Operation not permitted`, enable Terminal under System Settings > Privacy & Security > App Management, quit and reopen Terminal, then run the command again. The app will stop working and must be reinstalled to use again.

## Update or remove

Update with `git -C ~/.claude/skills/mac-cleanup pull` (use your agent's skills folder from the table above). Remove the skill by deleting that folder.

## Requirements

- macOS
- Optional: Full Disk Access for your terminal app, so sizes of protected folders are counted
- An agent that loads `SKILL.md` skills: Claude Code, Codex, Antigravity, OpenCode or omp

## Linux

`linux-cleanup` follows the same rules, with Linux paths and tools.

Install: clone the repository anywhere, then link the `linux-cleanup` folder into your agent's skills folder (see the table above). Example for Claude Code:

```bash
git clone https://github.com/kele-dev/Disk-CleanUp.git ~/.local/share/disk-cleanup
ln -s ~/.local/share/disk-cleanup/linux-cleanup ~/.claude/skills/linux-cleanup
```

Type `/linux-cleanup`, or ask in plain words as above.

- **Deleted without asking**: caches under `~/.cache` of tools that are not running (pip, Poetry, Yarn, Go build cache, thumbnails, closed browsers), npm, Gradle and Cargo download caches, and `pnpm store prune`, `go clean -cache`, `pip cache purge` where installed.
- **Never deleted**: system folders (`/usr`, `/etc`, `/boot`, `/var/lib` and others), swap files, keys (`~/.ssh`, `~/.gnupg`, keyrings), browser profiles, synced folders, and the files of AI coding agents.
- **Asks first**: personal folders, the Trash (`~/.local/share/Trash`), leftovers in `~/.config` and `~/.local/share`, model downloads, Docker, and duplicates (equal size and identical `md5sum` only).
- **Needs sudo**: the skill never runs `sudo`. It gives you the commands for the package cache (apt, dnf, pacman, zypper), the systemd journal, unused Flatpak runtimes and old Snap revisions, and shows what `apt-get autoremove` would remove before you run it.
- **WSL**: Windows gets the space back only after you compact the WSL disk from Windows.

Requirements: Linux with Bash and GNU coreutils.

## License

MIT. See [LICENSE](LICENSE).
