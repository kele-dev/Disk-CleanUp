# Disk CleanUp Multi-OS Architecture Design Spec

- **Date:** 2026-12-17
- **Repository:** `Disk-CleanUp` (`https://github.com/kele-dev/Disk-CleanUp.git`)
- **Status:** Draft for review

---

## 1. Purpose & Success Criteria

Expand **Disk-CleanUp** from a macOS-only prose skill into a **multi-OS (macOS + Windows)** repository containing two self-contained agent skills (`mac-cleanup` and `win-cleanup`), each backed by a **strictly read-only helper script** for accurate, consistent measurement and verification.

### Core Goals
1. Support both **macOS** and **Windows** safely across all supported `SKILL.md` coding agents (Claude Code, Codex, Antigravity, OpenCode, and omp).
2. Provide **strictly read-only** helper scripts (`scripts/audit.sh` for macOS, `scripts/audit.ps1` for Windows) with zero external dependencies so baseline numbers, folder sizes, installed-app checks, and duplicate hashing are consistent and reliable.
3. Keep all deletions explicit and transparent: the agent runs deletion commands directly following strict safety rules, never hidden inside helper scripts.
4. Preserve every safety invariant established in Improvement Cycle 001 for `mac-cleanup` with zero regressions, and enforce equivalent safety invariants for `win-cleanup`.

### Must Not Fail (Safety Invariants)
- Zero personal file loss without explicit user selection.
- Zero deletion of OS system files, cloud-synced data, active browser profiles, AI coding agent data, or in-use files.
- Zero deletion of leftovers belonging to still-installed apps.
- Reported before/after disk space always uses the same unit and matches native OS tools.

### Out of Scope
- Linux support (deferred; not part of this milestone).
- Auto-deleting CLI / GUI desktop application or destructive helper scripts.
- External runtime dependencies (Node.js, Python, GNU coreutils, `jq`, or PowerShell 7-only syntax).

---

## 2. Repository Structure (Option A: Self-Contained Multi-Skill)

The root `SKILL.md` is removed to avoid duplicate skill discovery and trigger overlap when an agent scans the repository. Each OS skill lives in its own self-contained folder under `skills/`:

```text
Disk-CleanUp/
├── LICENSE
├── README.md                          # Multi-OS install guide, safety summary, v1->v2 migration note
├── skills/
│   ├── mac-cleanup/
│   │   ├── SKILL.md                   # macOS skill (updated to call scripts/audit.sh + manual fallback)
│   │   └── scripts/
│   │       └── audit.sh               # Bash/POSIX read-only helper for macOS
│   └── win-cleanup/
│       ├── SKILL.md                   # Windows skill (calls scripts/audit.ps1 + manual fallback)
│       └── scripts/
│           └── audit.ps1              # Windows PowerShell 5.1+ read-only helper
├── tests/
│   ├── test-skills.ps1                # Frontmatter, structure, safety guards, static read-only & syntax checks
│   └── test-win-audit.ps1             # Integration tests for audit.ps1 using isolated temp fixtures
└── docs/
    ├── improvement/
    │   ├── GOALS.md                   # Updated profile reflecting macOS + Windows + read-only scripts + tests
    │   ├── BACKLOG.md                 # Preserved history
    │   ├── DASHBOARD.md               # Preserved dashboard
    │   └── cycles/                    # Preserved cycle reports
    └── superpowers/
        └── specs/
            └── 2026-12-17-multi-os-cleanup-design.md
```

### Self-Contained Installation Model
Users clone the repository once and copy or symlink only the skill folder for their OS (`skills/mac-cleanup` on macOS, `skills/win-cleanup` on Windows) into their agent's skills directory. Because each skill bundles its own `scripts/` directory, it has no cross-folder runtime dependency.

---

## 3. Read-Only Helper Script Contract

Both helper scripts are **strictly read-only**. They must never invoke write or delete operations (no `Remove-Item`, `rm`, `del`, `Clear-RecycleBin`, `Set-Content`, `Out-File`, `New-Item`, `Invoke-Expression`, `eval`, or file redirection to user paths).

Both scripts expose four parallel actions with human-readable structured text output by default and an optional JSON mode (`-Json` on Windows, `--json` on macOS):

### 3.1 Action Matrix

| Action | Windows (`audit.ps1`) | macOS (`audit.sh`) | Purpose |
|---|---|---|---|
| **Baseline** | `powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>/scripts/audit.ps1" -Action Baseline [-Drive C] [-Json]` | `bash "<skill>/scripts/audit.sh" baseline [--json]` | Report drive capacity, used, and free space in **both GiB (binary, 1024^3) and decimal GB (1000^3)**, plus Volume Shadow Copy storage (Windows) or APFS local snapshots (macOS). |
| **Measure** | `... -Action Measure [-Path "<dir>"] [-Top 15] [-Json]` | `... measure [path] [top] [--json]` | Without `Path`: measure OS priority locations sorted descending by size. With `Path`: measure immediate children (one level deep) of `Path`, sorted descending, limited to `Top`. |
| **CheckApp** | `... -Action CheckApp -Name "<name>" [-Id "<id>"] [-Json]` | `... check-app "<name>" [bundle-id] [--json]` | Inspect all OS install locations, package catalogs, CLI PATH, and running processes for `<name>` (and optional ID). Emit evidence per source and a deterministic verdict: `INSTALLED`, `NOT_FOUND`, or `AMBIGUOUS`. |
| **Duplicates** | `... -Action Duplicates -Path "<dir>" [-MinSizeMB 1] [-MaxFiles 5000] [-Json]` (`MinSizeMB` is a `[double]`, allowing `0` or fractional MB for small-file scans/tests) | `... duplicates "<dir>" [min_mb] [--json]` | Group files >= `MinSizeMB` by identical file size first, then hash candidates (`SHA-256` on Windows via `Get-FileHash`, `md5 -q` on macOS). Report exact byte-identical groups separately from similar-name files with different hashes. |

### 3.2 Deterministic `CheckApp` Verdict Rules
- **`INSTALLED`**: Any match found in installed applications, Store/Appx packages, CLI binaries, services, or running processes.
- **`NOT_FOUND`**: All required checks ran cleanly with zero matches and no unreadable/errored critical source.
- **`AMBIGUOUS`**: Input `<name>` is too short (< 3 chars), contains wildcard characters, or one or more critical install sources could not be queried (e.g., permission error or unavailable command). Skills must treat `AMBIGUOUS` as **ask first (Step 5)** and never auto-delete leftovers.

### 3.3 Platform Compatibility & Edge-Case Handling

#### Windows (`skills/win-cleanup/scripts/audit.ps1`)
- Compatible with **Windows PowerShell 5.1** and **PowerShell 7+** (`Set-StrictMode -Version Latest`; no PS7-only operators such as `??`, `?.`, or `&&`).
- **Reparse point & junction safety**: Skip directories with `[IO.FileAttributes]::ReparsePoint` during recursive size measurement to prevent infinite loops (e.g., `Application Data` junctions) and double-counting.
- **Literal paths**: Always pass `-LiteralPath` to `Test-Path`, `Get-Item`, `Get-ChildItem`, and `Get-FileHash` so folders containing `[` `]` or spaces work safely.
- **Non-fatal access errors**: Catch `UnauthorizedAccessException`, `PathTooLongException`, and missing paths per item; record a `SkippedCount` or warning note without aborting the run.
- **Recycle Bin sizing**: Read `$Recycle.Bin` safely via Shell COM (`Shell.Application` namespace `0xA`) so item counts and sizes are reported without requiring Administrator privileges or deleting anything.
- **Shadow Copy / Restore Points**: Attempt `vssadmin list shadowstorage` and catch non-admin failures cleanly (`Requires Administrator privileges to inspect shadow storage`).

#### macOS (`skills/mac-cleanup/scripts/audit.sh`)
- Standard `/bin/bash` (macOS 3.2 compatible — no associative arrays or Bash 4+ features) using only built-in macOS utilities (`df`, `diskutil`, `tmutil`, `du`, `sort`, `head`, `awk`, `find`, `mdfind`, `pgrep`, `md5`, `stat`, `mdls`, `python3` not required).
- Always double-quote path variables (`"$target"`), no `eval`, and handle TCC / Full Disk Access permission errors per item without aborting.
- `baseline`: runs `df -h /`, `diskutil info /` (`Container Total`/`Container Free`), and `tmutil listlocalsnapshots /`.
- `measure`: measures priority macOS directories (matching `mac-cleanup` Step 2) or drills into a given path one level deep; includes a note about large `du` durations.
- `check-app`: checks `/Applications`, `/Applications/Utilities`, `~/Applications`, `/System/Applications`, `/System/Applications/Utilities`, `mdfind` (when bundle ID given), `command -v`, `brew list` (if `brew` exists), and `pgrep -il`.
- `duplicates`: groups files >= `min_mb` (default 1 MB) by size, computes `md5 -q` for size collisions, and outputs identical-hash groups plus metadata (`stat` size/date, `mdls -raw -name kMDItemNumberOfPages` for documents when available).

---

## 4. Skill Designs

### 4.1 `skills/win-cleanup/SKILL.md`

- **Frontmatter:**
  - `name: win-cleanup`
  - `description: Free disk space on this Windows PC safely. Measure what uses space, delete only caches and leftovers of uninstalled apps without asking, ask before any personal file, and report the space gained. Use for /win-cleanup, "bersihkan storage", "penyimpanan penuh", "kosongkan disk", "free up space", "disk C penuh", or removing leftovers of an uninstalled app on Windows.`
  - `allowed-tools: Bash, Read`
- **Language & Execution Mode:** Reply in the user's language (usually Indonesian). Strictly read-only until Step 3.
- **7-Step Workflow:**
  1. **Baseline:** Run `audit.ps1 -Action Baseline -Drive C` (or the requested drive letter). Record both GiB (Windows Explorer unit) and decimal GB; always compare before and after in the same unit. Note Shadow Copies / Restore Points if present.
  2. **Measure:** Run `audit.ps1 -Action Measure` to inspect priority Windows locations (`$env:TEMP`, `C:\Windows\Temp`, `$env:LOCALAPPDATA`, `$env:APPDATA`, `C:\ProgramData`, user profile folders `Downloads`/`Desktop`/`Documents`/`Pictures`/`Videos`, package caches, Recycle Bin). Drill down one level at a time using `-Path "<dir>" -Top 15`.
  3. **Delete safe items without asking:**
     - Non-locked files inside `$env:TEMP` (skip files held open by active processes) and `%LOCALAPPDATA%\CrashDumps`.
     - App cache subfolders (`Cache`, `Code Cache`, `GPUCache`, `DawnCache`) under `%LOCALAPPDATA%\<App>` only when the app is confirmed not running (`Get-Process` / `CheckApp`), excluding Windows system folders (`Microsoft`, `Packages`, `ConnectedDevicesPlatform`, `Comms`, `ElevatedDiagnostics`, `FontCache`), cloud folders (`OneDrive`), GPU driver folders (`NVIDIA`, `AMD`, `Intel`), and browser profiles.
     - Package manager & build caches when their tools are not running: `%LOCALAPPDATA%\npm-cache`, `%LOCALAPPDATA%\pnpm-cache`, `%LOCALAPPDATA%\Yarn\Cache`, `%LOCALAPPDATA%\pip\cache`, `%LOCALAPPDATA%\uv\cache`, `%LOCALAPPDATA%\NuGet\v3-cache`, `%USERPROFILE%\.gradle\caches`.
     - Leftovers of apps confirmed `NOT_FOUND` via `audit.ps1 -Action CheckApp -Name "<name>"` across Registry Uninstall keys (HKLM, WOW6432Node, HKCU), Appx/Store packages, `Program Files`, `Program Files (x86)`, `%LOCALAPPDATA%\Programs`, CLI/winget, running processes, and Windows Services. Shared vendor folders (`Adobe`, `JetBrains`, `Microsoft`) are leftovers only when no app from that vendor remains; `AMBIGUOUS` or uncertain folders move to Step 5.
     - Deletions must always use explicit quoted `-LiteralPath` targets (never unquoted variables or prefix globs).
  4. **Never delete:**
     - `C:\Windows` core system folders (`System32`, `SysWOW64`, `WinSxS`), `pagefile.sys`, `hiberfil.sys`, `swapfile.sys`, `System Volume Information`.
     - Browser profile data (Chrome, Edge, Brave, Firefox: `Extensions`, `IndexedDB`, `Local Storage`, `Login Data`, `Bookmarks`, `Cookies`): instruct the user to clean via browser settings and warn about lost logins.
     - AI coding agent files in use: `%USERPROFILE%\.claude`, `%USERPROFILE%\.codex`, `%USERPROFILE%\.agents`, `%USERPROFILE%\.gemini`, `%USERPROFILE%\.config\opencode`, `%APPDATA%\Claude`, `%APPDATA%\Antigravity`, `%LOCALAPPDATA%\Programs\Antigravity`, and the folders of whichever agent runs the skill.
     - Cloud sync folders (OneDrive, Google Drive, Dropbox, iCloud Drive) where local deletion propagates to cloud storage.
     - Raw WSL or Docker virtual disk files (`*.vhdx`).
  5. **Ask before personal files & high-impact caches:**
     - `Downloads`, `Desktop`, `Documents`, `Pictures`, `Videos`, project folders (`node_modules`, `target`, `bin`, `obj`): present a table `(item, size, note)` and delete only what the user explicitly names. Suggest candidates (already-installed `.exe`/`.msi`/`.zip` installers, old exports).
     - **Recycle Bin**: show total size and largest items; empty (`Clear-RecycleBin`) only when the user explicitly confirms.
     - **AI Model & Data Stores**: `%USERPROFILE%\.cache\huggingface`, `%USERPROFILE%\.ollama`, `%USERPROFILE%\.lmstudio`, `ComfyUI\models` — always ask first.
     - **Docker & WSL**: show `docker system df` and ask before `docker system prune`. For oversized WSL `.vhdx`, suggest `wsl --shutdown` + VHD compaction instructions rather than deleting the file.
     - **Duplicates**: verify with `audit.ps1 -Action Duplicates -Path "<dir>"` (SHA-256). Only byte-identical files are duplicates; list similar-name files with different hashes (size + modified date) so the user chooses.
  6. **Protected files needing Administrator privileges:**
     - First inspect exact paths read-only (`Get-Item -LiteralPath`). Write every path in full, quoted, with `-LiteralPath` — never wildcards (`Microsoft*`) and never empty placeholders (`C:\Program Files\*`).
     - Because the agent cannot approve Windows UAC prompts, provide exact commands in a `text` block for the user to run in an **elevated PowerShell (Run as Administrator)** — covering protected leftovers in `Program Files` / `ProgramData`, `C:\Windows\Temp`, Windows Update download cache (`Stop-Service wuauserv` -> clean `C:\Windows\SoftwareDistribution\Download\*` -> `Start-Service wuauserv`), and Component Store cleanup (`dism /Online /Cleanup-Image /StartComponentCleanup`).
     - Warn in full sentences about consequences before giving the command, then re-verify afterwards.
  7. **Report:**
     - Before and after free space (same unit), deleted items with sizes, table of kept large items with reasons, note that small deletions (< ~0.5 GB) may not visibly shift rounded numbers, and suggest a restart after cleaning background services, Windows Update cache, or system temp files.

### 4.2 `skills/mac-cleanup/SKILL.md`
- Migrated from the root `SKILL.md` into `skills/mac-cleanup/SKILL.md`.
- Retains **100% of Cycle 001 safety rules and guard checks** (`MobileSync`, `Never use a wildcard`, `empty it only when the user says so`, `~/.codex`, `com.apple.bird`, `simctl delete unavailable`, `tmutil listlocalsnapshots /`, agent-neutral wording).
- Integrates `bash "<skill-dir>/scripts/audit.sh"` for `baseline`, `measure`, `check-app`, and `duplicates`, while retaining concise manual command fallbacks in case the script cannot be invoked.

---

## 5. Testing & Validation Strategy

### 5.1 `tests/test-skills.ps1`
Runs on Windows (PowerShell 5.1+) with zero external test framework dependencies, returning exit code `0` on full pass and non-zero on any failure:
1. **Structure check:** Root `SKILL.md` does not exist; `skills/mac-cleanup/SKILL.md`, `skills/mac-cleanup/scripts/audit.sh`, `skills/win-cleanup/SKILL.md`, and `skills/win-cleanup/scripts/audit.ps1` all exist.
2. **YAML frontmatter validation:** Parses frontmatter delimiters (`---`) and verifies required keys (`name`, `description`) match expected skill names (`mac-cleanup`, `win-cleanup`).
3. **Safety guard regression checks:**
   - All Cycle 001 guards present in `skills/mac-cleanup/SKILL.md`.
   - Equivalent Windows safety guards present in `skills/win-cleanup/SKILL.md` (`-LiteralPath`, `Never use a wildcard`, Recycle Bin confirmation, `pagefile.sys`, `WinSxS`, `*.vhdx`, AI agent paths including `.codex`/`.gemini`, OneDrive/cloud sync protection, `huggingface`/`ollama`).
4. **Static read-only enforcement:** Scans non-comment code in `audit.ps1` and `audit.sh` using word-boundary regex checks and fails if any destructive/write command appears (`\bRemove-Item\b`, `\bClear-RecycleBin\b`, `\bSet-Content\b`, `\bOut-File\b`, `\bAdd-Content\b`, `\bNew-Item\b`, `\bInvoke-Expression\b`, `\biex\b`, `\brm\b`, `\bunlink\b`, `\brmdir\b`, `\beval\b`).
5. **Syntax verification:**
   - Parses `audit.ps1` via `[System.Management.Automation.Language.Parser]::ParseFile` and fails on any parse error.
   - If `bash` is available on `PATH`, runs `bash -n skills/mac-cleanup/scripts/audit.sh`.

### 5.2 `tests/test-win-audit.ps1`
Executes `skills/win-cleanup/scripts/audit.ps1` directly against live/isolated fixtures on Windows:
1. `Baseline` (text and `-Json`): verifies valid drive report with positive `TotalGiB`, `TotalGB`, `FreeGiB`, `FreeGB`, and consistent unit conversion (`GB > GiB`).
2. `Measure` on an isolated temp fixture containing nested folders, spaces, and bracket characters (`Folder [1]`): verifies accurate byte totals, descending sort, and `-Top` truncation.
3. `Measure` junction/reparse-point safety (when symlink/junction creation is permitted in temp): verifies junction targets are not double-counted or infinitely recursed.
4. `CheckApp`:
   - Known installed Windows binary (e.g. `powershell` or `cmd`) -> `INSTALLED`.
   - Non-existent random app name (`__NonExistentApp_9f8a7b6c__`) -> `NOT_FOUND`.
   - Too-short or wildcard name (`ab`, `App*`) -> `AMBIGUOUS`.
5. `Duplicates` on an isolated temp fixture containing:
   - Two byte-identical files >= threshold -> grouped as exact duplicate with matching SHA-256 hash.
   - Two similarly named files (`report.txt`, `report-final.txt`) with different contents -> NOT marked as identical duplicates; listed separately as similar-name candidates.
   - One file below `-MinSizeMB` threshold -> excluded.
   - `-Json` mode returns valid JSON matching expected counts.

---

## 6. Documentation & Migration Updates

### 6.1 `README.md`
- Presents both `mac-cleanup` (macOS) and `win-cleanup` (Windows) clearly.
- Provides copy-pasteable install instructions for **macOS** and **Windows** across all 5 supported agents (Claude Code, Codex, OpenCode, Antigravity, omp).
- Includes a concise **Migrating from v1** note explaining that the root `SKILL.md` moved to `skills/mac-cleanup/SKILL.md`.
- Summarizes what each skill deletes automatically, never deletes, asks before deleting, and delegates to elevated terminal (`sudo` / Run as Administrator), plus how to run the validation test suite.

### 6.2 `docs/improvement/GOALS.md`
Update the goal profile with a new `History` row dated `2026-12-17`:
- **Purpose:** Multi-OS agent skills (`mac-cleanup` and `win-cleanup`) with strictly read-only helper scripts that free disk space on macOS and Windows safely.
- **Out of scope:** Linux support; destructive automation scripts or GUI apps; external runtime dependencies.
- **Constraints:** macOS (Bash/POSIX built-ins) and Windows (PowerShell 5.1+ built-ins); works in Claude Code, Codex, Antigravity, OpenCode, and omp; read-only helper scripts + shell and file-read tools only; lightweight local validation tests.
