# Disk CleanUp Multi-OS Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Expand Disk-CleanUp into a multi-OS (macOS + Windows) self-contained multi-skill repository (`skills/win-cleanup` and `skills/mac-cleanup`) with strictly read-only helper scripts (`audit.ps1` and `audit.sh`), regression tests, and updated multi-agent documentation.

**Architecture:** Remove the root `SKILL.md` and package each OS skill independently under `skills/<os>-cleanup/` with its own co-located read-only `scripts/` helper. Helper scripts handle only read-only analysis (`Baseline`/`baseline`, `Measure`/`measure`, `CheckApp`/`check-app`, `Duplicates`/`duplicates`, with optional JSON output), while all deletions remain explicit in `SKILL.md` workflows. Verification runs natively on Windows PowerShell 5.1+ via zero-dependency scripts in `tests/`.

**Tech Stack:** Markdown (`SKILL.md` YAML frontmatter), Windows PowerShell 5.1+ (`audit.ps1`, `tests/*.ps1`), macOS built-in Bash 3.2/POSIX (`audit.sh`), Git.

**Spec:** [2026-12-17-multi-os-cleanup-design.md](file:///C:/Users/Design%20Boedjang/Documents/Disk%20CleanUp/docs/superpowers/specs/2026-12-17-multi-os-cleanup-design.md)

## Global Constraints

- Strictly read-only helper scripts: zero write/delete commands (`Remove-Item`, `Clear-RecycleBin`, `Set-Content`, `Out-File`, `Add-Content`, `New-Item`, `Invoke-Expression`, `iex`, `rm`, `unlink`, `rmdir`, `eval`) in `audit.ps1` and `audit.sh`.
- Zero external runtime dependencies: `audit.ps1` and `tests/*.ps1` must run on Windows PowerShell 5.1+ (`Set-StrictMode -Version Latest`, no PS7-only `??`, `?.`, `&&`); `audit.sh` must run on macOS `/bin/bash` 3.2 using only built-in macOS utilities.
- All supported agents (`Claude Code`, `Codex`, `Antigravity`, `OpenCode`, `omp`) must be documented with agent-neutral wording in both `SKILL.md` files.
- Zero regression of Cycle 001 safety guards in `skills/mac-cleanup/SKILL.md`, and full parity of Windows safety guards in `skills/win-cleanup/SKILL.md`.
- Every file path in PowerShell uses `-LiteralPath`; every file path in Bash is double-quoted.

## Review Focus

1. Non-existent `-Drive` (e.g. `Z`) or `-Path` passed to `audit.ps1` exits non-zero with a clean message and no raw stack trace (tested in Task 1).
2. Empty directory or directory with only sub-threshold files passed to `-Action Duplicates` returns 0 groups/pairs cleanly under `Set-StrictMode -Version Latest` in text and `-Json` modes (tested in Task 1).
3. Directory names containing PowerShell wildcard characters (`[`, `]`) and spaces in `Measure` and `Duplicates` are scanned literally rather than glob-expanded (tested in Task 1).
4. Short (< 3 chars), whitespace, or wildcard app names (`ab`, `App*`) passed to `CheckApp` return `AMBIGUOUS` rather than `NOT_FOUND` (tested in Task 1).
5. Static read-only audit in `tests/test-skills.ps1` strips comment lines before word-boundary regex scanning so explanatory comments never false-positive while executable destructive calls always fail (tested in Tasks 2 & 3).

---

## File Map

| File | Responsibility |
|---|---|
| `skills/win-cleanup/scripts/audit.ps1` | Strictly read-only Windows PowerShell 5.1+ helper implementing `Baseline`, `Measure`, `CheckApp`, `Duplicates` (+ `-Json`). |
| `tests/test-win-audit.ps1` | Zero-dependency integration test suite verifying all `audit.ps1` actions, `-Json` output, and edge cases on isolated temp fixtures. |
| `skills/win-cleanup/SKILL.md` | Windows 7-step safe disk cleanup skill referencing `scripts/audit.ps1` with manual PowerShell fallbacks and Windows safety rules. |
| `skills/mac-cleanup/scripts/audit.sh` | Strictly read-only macOS Bash 3.2 helper implementing `baseline`, `measure`, `check-app`, `duplicates` (+ `--json`). |
| `skills/mac-cleanup/SKILL.md` | Migrated macOS skill preserving all Cycle 001 safety guards while integrating `scripts/audit.sh` + manual bash fallbacks. |
| `SKILL.md` (root) | Deleted to prevent duplicate skill discovery across multi-skill agents. |
| `.gitattributes` | Enforces `eol=lf` for `*.sh` so `audit.sh` always runs cleanly on macOS even when edited/committed on Windows. |
| `tests/test-skills.ps1` | Structural, YAML frontmatter, safety-guard regression, static read-only enforcement, and syntax validation for both skills and scripts. |
| `README.md` | Multi-OS installation guide (5 agents x 2 OSes), safety summaries, v1->v2 migration note, and test instructions. |
| `docs/improvement/GOALS.md` | Updated project goal profile reflecting macOS + Windows, read-only helper scripts, and validation tests. |

---

### Task 1: Windows Read-Only Helper Script (`audit.ps1`) & Integration Tests

**Files:**
- Create: `tests/test-win-audit.ps1`
- Create: `skills/win-cleanup/scripts/audit.ps1`

**Interfaces:**
- Produces: CLI contract of `skills/win-cleanup/scripts/audit.ps1`:
  - Parameters:
    - `[ValidateSet('Baseline','Measure','CheckApp','Duplicates')][string]$Action` (Mandatory)
    - `[string]$Drive = 'C'` (for `Baseline`)
    - `[string]$Path = ''` (for `Measure` optional drill-down, mandatory for `Duplicates`)
    - `[int]$Top = 15` (for `Measure`)
    - `[string]$Name = ''` (for `CheckApp`)
    - `[string]$Id = ''` (optional PackageFamilyName/AppId for `CheckApp`)
    - `[double]$MinSizeMB = 1` (for `Duplicates`)
    - `[int]$MaxFiles = 5000` (for `Duplicates`)
    - `[switch]$Json`
  - JSON schemas:
    - `Baseline`: `{ Drive, TotalBytes, UsedBytes, FreeBytes, TotalGiB, UsedGiB, FreeGiB, TotalGB, UsedGB, FreeGB, ShadowStorageNote }`
    - `Measure`: `{ Mode, RootPath, SkippedCount, Items: [{ Path, Bytes, GiB, GB, Type }] }`
    - `CheckApp`: `{ Name, Id, Verdict, Matches: [{ Source, Detail }], Warnings: [] }` where `Verdict` in `('INSTALLED','NOT_FOUND','AMBIGUOUS')`
    - `Duplicates`: `{ RootPath, MinSizeMB, ScannedFiles, ExactGroups: [{ Hash, SizeBytes, Files: [{ Path, LastWriteTime }] }], SimilarNamePairs: [{ NameA, PathA, SizeA, LastWriteTimeA, NameB, PathB, SizeB, LastWriteTimeB }] }`

- [ ] **Step 1: Write failing integration test suite `tests/test-win-audit.ps1`**

Write `tests/test-win-audit.ps1` (PowerShell 5.1+, `Set-StrictMode -Version Latest`) that runs `powershell -NoProfile -ExecutionPolicy Bypass -File skills/win-cleanup/scripts/audit.ps1` and asserts:
1. `Baseline -Drive C -Json`: exit code 0, valid JSON, `TotalGiB > 0`, `FreeGiB >= 0`, `TotalGB > TotalGiB`, `FreeGB >= FreeGiB`.
2. `Baseline -Drive C` (text mode): exit code 0, output contains `GiB` and `GB`.
3. `Baseline -Drive Z` (or first unused drive letter): non-zero exit code, clean error message, no PowerShell stack trace (`At line:` absent).
4. `Measure -Path <tempRoot> -Top 2 -Json` on an isolated temp fixture containing:
   - `Big Folder [1]` with 12 KB file
   - `Medium Folder` with 6 KB file
   - `Small Folder` with 1 KB file
   Assert exit code 0, `Items.Count -eq 2`, first item ends with `Big Folder [1]` and `Bytes -eq 12288`, second ends with `Medium Folder` and `Bytes -eq 6144`.
5. `Measure` with a directory junction (`cmd /c mklink /J ...`) pointing to `Big Folder [1]`: if junction creation succeeds, assert `Measure -Path <junctionParent>` does not double-count or infinite-loop (junction item reported with `Bytes -eq 0` or skipped).
6. `Measure -Path <missingPath>`: non-zero exit code, clean error message.
7. `CheckApp -Name powershell -Json`: exit code 0, `Verdict -eq 'INSTALLED'`, `Matches.Count -ge 1`.
8. `CheckApp -Name __NonExistentApp_9f8a7b6c__ -Json`: exit code 0, `Verdict -eq 'NOT_FOUND'`, `Matches.Count -eq 0`.
9. `CheckApp -Name ab -Json` and `CheckApp -Name 'App*' -Json`: exit code 0, `Verdict -eq 'AMBIGUOUS'`.
10. `Duplicates -Path <dupRoot> -MinSizeMB 0.001 -Json` on fixture containing:
    - `doc.txt` (2048 bytes, content A) and `sub [1]\doc-copy.txt` (2048 bytes, content A) -> 1 exact duplicate group with 2 files and matching 64-char hex SHA-256 hash.
    - `report.txt` (2048 bytes, content B) and `report-final.txt` (2060 bytes, content C) -> NOT in `ExactGroups`, reported in `SimilarNamePairs`.
    - `tiny.txt` (100 bytes) -> excluded by `-MinSizeMB 0.001`.
11. `Duplicates -Path <emptyDir> -MinSizeMB 0 -Json`: exit code 0, `ExactGroups.Count -eq 0`, `SimilarNamePairs.Count -eq 0`.
Always clean up the isolated temp fixture in `finally`. Print clear `PASS`/`FAIL` per case and exit `1` on any failure.

- [ ] **Step 2: Run `tests/test-win-audit.ps1` to verify it fails**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-win-audit.ps1`
Expected: FAIL because `skills/win-cleanup/scripts/audit.ps1` does not exist yet.

- [ ] **Step 3: Implement `skills/win-cleanup/scripts/audit.ps1`**

Implement `skills/win-cleanup/scripts/audit.ps1` following the spec & Interfaces above:
- Strict read-only: zero write/delete cmdlets or redirections.
- Helper `Get-DirectorySizeSafe([string]$LiteralPath)`: iterative stack/queue traversal (no deep recursion) using `[IO.DirectoryInfo]`/`Get-ChildItem -LiteralPath -Force`, skipping any directory with `[IO.FileAttributes]::ReparsePoint`, accumulating `Bytes` and `SkippedCount` across `UnauthorizedAccessException`/`PathTooLongException`.
- Helper `Get-RecycleBinSummary`: reads Shell COM `Namespace(0xA)` safely inside `try/catch` (returns count + bytes, non-fatal if unavailable in headless/sandbox sessions).
- `Baseline`: resolves drive via `[IO.DriveInfo]` / `Get-PSDrive`, computes `GiB = Bytes / 1GB` and `GB = Bytes / 1e9`, queries `vssadmin list shadowstorage` non-fatally.
- `Measure`: without `-Path`, measures priority Windows locations (`$env:TEMP`, `C:\Windows\Temp`, `$env:LOCALAPPDATA`, `$env:APPDATA`, `C:\ProgramData`, `Downloads`, `Desktop`, `Documents`, `Pictures`, `Videos`, `.npm`, `%LOCALAPPDATA%\npm-cache`, `.gradle`, `.nuget`, `%LOCALAPPDATA%\pip\cache`, `%LOCALAPPDATA%\uv\cache`, `%USERPROFILE%\.cache`, plus Recycle Bin summary). With `-Path`, measures immediate children (files + folders) using `-LiteralPath`, sorts descending by `Bytes`, returns top `-Top`.
- `CheckApp`: validates `Name` (empty/whitespace, `< 3` chars, or wildcard `[*?]` -> `AMBIGUOUS`). Queries 6 sources: Registry Uninstall (`HKLM`, `WOW6432Node`, `HKCU`), `Get-AppxPackage`, standard install dirs (`Program Files`, `Program Files (x86)`, `LocalAppData\Programs`), CLI (`Get-Command`, `winget list` if available with safe timeout/catch), `Get-Process`, and `Get-Service`. Emits `INSTALLED` if any match, `AMBIGUOUS` if critical sources failed with zero matches, else `NOT_FOUND`.
- `Duplicates`: walks `-LiteralPath` (skipping reparse points, capped at `-MaxFiles`), filters `Length -ge [int64]($MinSizeMB * 1MB)`, groups by `Length`, hashes size-collision groups with `Get-FileHash -LiteralPath -Algorithm SHA256`, builds `ExactGroups` (hash count >= 2). Separately compares non-identical files sharing a normalized base stem (lowercased, stripping trailing copy/version/date suffixes like `-final`, `_v2`, ` (1)`) to populate `SimilarNamePairs`.
- Ensure PS 5.1 JSON arrays stay arrays (`@(...)`) even when 0 or 1 items.

- [ ] **Step 4: Run `tests/test-win-audit.ps1` to verify all tests pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-win-audit.ps1`
Expected: All 11 test cases print `PASS` and exit code is `0`.

- [ ] **Step 5: Commit Task 1**

```powershell
git add skills/win-cleanup/scripts/audit.ps1 tests/test-win-audit.ps1
git commit -m "feat(win-cleanup): add read-only PowerShell audit helper and tests"
```

---

### Task 2: Windows Cleanup Skill (`skills/win-cleanup/SKILL.md`) & Skill Validator Foundation (`tests/test-skills.ps1`)

**Files:**
- Create: `tests/test-skills.ps1`
- Create: `skills/win-cleanup/SKILL.md`

**Interfaces:**
- Consumes: `skills/win-cleanup/scripts/audit.ps1` CLI contract from Task 1.
- Produces:
  - `skills/win-cleanup/SKILL.md` with YAML frontmatter `name: win-cleanup` and 7-step workflow.
  - `tests/test-skills.ps1` with reusable helper functions (`Test-Frontmatter`, `Test-StaticReadOnly`, `Test-Guards`) ready for Task 3 to enable macOS checks.

- [ ] **Step 1: Write failing validator `tests/test-skills.ps1` for `win-cleanup`**

Create `tests/test-skills.ps1` asserting:
1. `skills/win-cleanup/SKILL.md` and `skills/win-cleanup/scripts/audit.ps1` exist.
2. `skills/win-cleanup/SKILL.md` has valid YAML frontmatter delimited by `---` containing `name: win-cleanup` and a non-empty `description` mentioning Windows and `/win-cleanup`.
3. Windows safety guards present in `skills/win-cleanup/SKILL.md`:
   - `-LiteralPath`
   - `Never use a wildcard`
   - `Recycle Bin` confirmation rule (must ask before emptying)
   - `pagefile.sys`, `WinSxS`, `*.vhdx`
   - AI agent protection (`.claude`, `.codex`, `.gemini`, `Antigravity`)
   - Cloud sync protection (`OneDrive`)
   - AI model store protection (`huggingface`, `ollama`)
   - `audit.ps1` invocation with `-ExecutionPolicy Bypass`
4. Static read-only check on `skills/win-cleanup/scripts/audit.ps1`: strips comment-only lines (`^\s*#`) and inline `#` comments outside quotes (or uses PowerShell tokenizer `[System.Management.Automation.PSParser]::Tokenize` to inspect only `Command` / `CommandArgument` / non-comment tokens!) and fails if any banned token matches (`Remove-Item`, `Clear-RecycleBin`, `Set-Content`, `Out-File`, `Add-Content`, `New-Item`, `Invoke-Expression`, `iex`, `rm`, `del`, `rmdir`, `ri`, `ni`, `sc`). Include a self-test asserting a synthetic comment `# do not use Remove-Item` passes while executable `Remove-Item foo` fails the static checker!
5. PowerShell AST syntax check via `[System.Management.Automation.Language.Parser]::ParseFile` on `skills/win-cleanup/scripts/audit.ps1` and `tests/test-win-audit.ps1` reports zero parse errors.

- [ ] **Step 2: Run `tests/test-skills.ps1` to verify it fails**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1`
Expected: FAIL because `skills/win-cleanup/SKILL.md` does not exist yet.

- [ ] **Step 3: Create `skills/win-cleanup/SKILL.md`**

Author `skills/win-cleanup/SKILL.md` matching Spec Section 4.1 verbatim in structure and safety rules:
- Frontmatter: `name: win-cleanup`, multi-language trigger description, `allowed-tools: Bash, Read`.
- Agent-neutral wording (works across Claude Code, Codex, Antigravity, OpenCode, omp).
- 7 numbered sections (`1. Baseline` through `7. Report`) using `powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action ...` with concise manual PowerShell fallback commands.
- Every safety guard tested in Step 1 explicitly stated in crisp, unambiguous instructions.

- [ ] **Step 4: Run `tests/test-skills.ps1` to verify it passes**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1`
Expected: All `win-cleanup` checks print `PASS` and exit code is `0`.

- [ ] **Step 5: Commit Task 2**

```powershell
git add skills/win-cleanup/SKILL.md tests/test-skills.ps1
git commit -m "feat(win-cleanup): add Windows safe disk cleanup skill and validator"
```

---

### Task 3: macOS Skill Migration (`skills/mac-cleanup/`), Read-Only Bash Helper (`audit.sh`), & Remove Root `SKILL.md`

**Files:**
- Modify: `tests/test-skills.ps1`
- Create: `skills/mac-cleanup/scripts/audit.sh`
- Create: `skills/mac-cleanup/SKILL.md`
- Create: `.gitattributes`
- Delete: `SKILL.md`

**Interfaces:**
- Consumes: `Test-Frontmatter`, `Test-StaticReadOnly`, `Test-Guards` in `tests/test-skills.ps1` from Task 2; original safety content from root `SKILL.md`.
- Produces:
  - `skills/mac-cleanup/scripts/audit.sh` supporting `baseline`, `measure [path] [top]`, `check-app <name> [bundle-id]`, `duplicates <dir> [min_mb]`, plus `--json`.
  - `skills/mac-cleanup/SKILL.md` with `name: mac-cleanup` and all Cycle 001 safety guards intact.

- [ ] **Step 1: Extend `tests/test-skills.ps1` with failing macOS & migration checks**

Add checks to `tests/test-skills.ps1`:
1. Root `SKILL.md` does NOT exist.
2. `skills/mac-cleanup/SKILL.md` and `skills/mac-cleanup/scripts/audit.sh` exist.
3. `skills/mac-cleanup/SKILL.md` has valid YAML frontmatter with `name: mac-cleanup` and non-empty `description`.
4. All Cycle 001 regression guards present in `skills/mac-cleanup/SKILL.md`:
   - `MobileSync`
   - `Never use a wildcard`
   - `empty it only when the user says so`
   - `~/.codex`
   - `com.apple.bird`
   - `simctl delete unavailable`
   - `tmutil listlocalsnapshots /`
   - `audit.sh` invocation
5. Static read-only enforcement on `skills/mac-cleanup/scripts/audit.sh`: strips `#` comment lines and checks word-boundary regex for banned commands (`\brm\b`, `\bunlink\b`, `\brmdir\b`, `\beval\b`, `\btee\b`, `\bmv\b`, `\bcp\b`, `\bchmod\b`, `\bchown\b`, `\bmktemp\b` or file-writing redirections outside `/dev/null`). Includes a synthetic self-test verifying comments pass and `rm -rf /tmp/x` fails.
6. Shell syntax check: if `bash` is found via `Get-Command bash`, runs `bash -n skills/mac-cleanup/scripts/audit.sh` and asserts exit code `0` (also verifies LF line endings on `audit.sh` so macOS never hits `\r` shebang errors!).

- [ ] **Step 2: Run `tests/test-skills.ps1` to verify the new macOS checks fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1`
Expected: FAIL because root `SKILL.md` still exists and `skills/mac-cleanup/` does not exist yet.

- [ ] **Step 3: Create `skills/mac-cleanup/scripts/audit.sh` (LF line endings) and `.gitattributes`**

Create `.gitattributes` containing `*.sh text eol=lf` so Git preserves LF endings for shell scripts across Windows and macOS. Implement `skills/mac-cleanup/scripts/audit.sh` (`#!/usr/bin/env bash`, Bash 3.2 compatible, built-in macOS utilities only, strictly read-only, LF line endings):
- `baseline [--json]`: runs `df -h /`, `diskutil info /` (`Container Total`/`Free`), `tmutil listlocalsnapshots /`.
- `measure [path] [top] [--json]`: without path, runs `du -sh` across the macOS priority directories sorted descending (`sort -rh`); with path, drills down one level limited to `top` (default 15), always double-quoting `"$target"`.
- `check-app <name> [bundle-id] [--json]`: rejects empty/`< 3` char/wildcard names with verdict `AMBIGUOUS`; checks `/Applications`, `/Applications/Utilities`, `~/Applications`, `/System/Applications`, `/System/Applications/Utilities`, `mdfind` (when bundle-id provided), `command -v`, `brew list` (if `brew` exists), and `pgrep -il`; outputs matches and deterministic `INSTALLED` / `NOT_FOUND` / `AMBIGUOUS` verdict.
- `duplicates <dir> [min_mb] [--json]`: finds regular files >= `min_mb` (default 1 MB), groups by size via `stat -f '%z'` + `awk`, hashes only size collisions with `md5 -q`, outputs byte-identical groups and separates similar-name non-identical files with size, modified date, and optional `mdls -raw -name kMDItemNumberOfPages`.

- [ ] **Step 4: Create `skills/mac-cleanup/SKILL.md` and delete root `SKILL.md`**

Migrate root `SKILL.md` content to `skills/mac-cleanup/SKILL.md`, keeping every Cycle 001 rule and guard intact while updating Steps 1, 2, 3, and 5 to invoke `bash "<skill-dir>/scripts/audit.sh"` with concise manual fallbacks. Delete the root `SKILL.md`.

- [ ] **Step 5: Run `tests/test-skills.ps1` and `tests/test-win-audit.ps1` to verify all pass**

Run:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-win-audit.ps1
```
Expected: Both scripts exit `0` with all checks `PASS` (including `bash -n` if Git Bash is present and LF check on `audit.sh`).

- [ ] **Step 6: Commit Task 3**

```powershell
git add -A skills/mac-cleanup tests/test-skills.ps1 .gitattributes SKILL.md
git commit -m "feat(mac-cleanup): migrate macOS skill and add read-only audit helper"
```

---

### Task 4: Multi-OS Documentation (`README.md`) & Project Goals Update (`docs/improvement/GOALS.md`)

**Files:**
- Modify: `README.md`
- Modify: `docs/improvement/GOALS.md`
- Modify: `tests/test-skills.ps1` (add lightweight README & GOALS sanity checks)

**Interfaces:**
- Consumes: Final skill directory paths (`skills/mac-cleanup`, `skills/win-cleanup`), helper scripts, and test commands from Tasks 1-3.
- Produces: Complete user-facing multi-OS docs and updated `GOALS.md` profile.

- [ ] **Step 1: Add failing documentation checks to `tests/test-skills.ps1`**

Append checks to `tests/test-skills.ps1`:
1. `README.md` mentions both `skills/mac-cleanup` and `skills/win-cleanup`, all 5 agents (`Claude Code`, `Codex`, `OpenCode`, `Antigravity`, `omp`), v1 migration note, and test commands (`test-skills.ps1`, `test-win-audit.ps1`).
2. `docs/improvement/GOALS.md` reflects both `macOS` and `Windows` and records a `2026-12-17` entry in the `History` table.

- [ ] **Step 2: Run `tests/test-skills.ps1` to verify the new doc checks fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1`
Expected: FAIL on the new `README.md` and `GOALS.md` assertions.

- [ ] **Step 3: Update `README.md` and `docs/improvement/GOALS.md`**

- Rewrite `README.md` cleanly for multi-OS (`mac-cleanup` + `win-cleanup`):
  - Overview of both skills and read-only helper scripts (`audit.sh`, `audit.ps1`).
  - Install tables & copy-paste commands for **macOS** and **Windows** across Claude Code, Codex, OpenCode, Antigravity, and omp.
  - **Migrating from v1** note explaining root `SKILL.md` moved to `skills/mac-cleanup/SKILL.md`.
  - Concise comparison/summaries for macOS & Windows: deleted without asking, never deleted, asks first, and elevated terminal commands (`sudo` / Run as Administrator).
  - Running validation tests on Windows (`test-skills.ps1`, `test-win-audit.ps1`).
- Update `docs/improvement/GOALS.md` Profile, Sources, and History (`2026-12-17`) per Spec Section 6.2.

- [ ] **Step 4: Run full verification suite**

Run:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-skills.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-win-audit.ps1
```
Expected: Both exit `0` with zero failures.

- [ ] **Step 5: Commit Task 4**

```powershell
git add README.md docs/improvement/GOALS.md tests/test-skills.ps1
git commit -m "docs: update README and project goals for multi-OS cleanup skills"
```
