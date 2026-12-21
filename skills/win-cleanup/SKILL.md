---
name: win-cleanup
description: Free disk space on this Windows PC safely. Measure what uses space, delete only caches and leftovers of uninstalled apps without asking, ask before any personal file, and report the space gained. Use for /win-cleanup, "bersihkan storage", "penyimpanan penuh", "kosongkan disk", "free up space", "disk C penuh", or removing leftovers of an uninstalled app on Windows.
allowed-tools: Bash, Read
---
# win-cleanup

Reply in the user's language (usually Indonesian). Work strictly read-only until step 3.

Prefer the bundled read-only helper script `<skill-dir>\scripts\audit.ps1` (where `<skill-dir>` is the folder containing this `SKILL.md`) for consistent, safe measurements. Always invoke it with `-NoProfile -ExecutionPolicy Bypass`. If the helper script is unavailable, fall back to the manual PowerShell commands noted in each step.

## 1. Baseline

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Baseline -Drive C
```

Replace `C` with another drive letter if the user asks to clean another drive. Manual fallback:

```powershell
Get-PSDrive -Name C | Select-Object Name, @{N='UsedGiB';E={[math]::Round($_.Used/1GB,2)}}, @{N='FreeGiB';E={[math]::Round($_.Free/1GB,2)}}
```

Record both **GiB** (binary, which Windows File Explorer displays as "GB") and **decimal GB** (`10^9`). Always compare before and after in the same unit, and state which unit you are quoting.

If Volume Shadow Copies / System Restore Points are reported (or if inspection requires Administrator privileges), note that Restore Points and pending Windows Update caches can hold freed space until Windows clears them. Never delete Shadow Copies automatically; ask before providing any `vssadmin` command in step 6.

## 2. Measure

Find where the space goes, largest first. Drill down one level at a time; do not guess.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Measure
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Measure -Path "$env:LOCALAPPDATA" -Top 15
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Measure -Path "$env:USERPROFILE\Downloads" -Top 10
```

Large directory scans can take minutes on full drives: give them a generous command timeout. Always pass `-LiteralPath` when inspecting paths manually so folders containing `[` `]` or spaces are never glob-expanded.

## 3. Delete safe items without asking

These regenerate or belong to apps confirmed uninstalled. Delete them explicitly using quoted `-LiteralPath` paths (never unquoted variables or wildcards), then list each deleted item with its size in the report. Because Windows PowerShell 5.1 `Remove-Item -Recurse -Force` can follow NTFS junctions and directory symlinks, always filter out `ReparsePoint` entries (`Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }`) before recursive deletion (inspect or remove junctions non-recursively with `.Delete()` or `cmd /c rmdir`):

- Non-locked temporary files in `$env:TEMP` (skip files currently held open by running processes; never abort if a locked file throws an error) and crash dumps in `%LOCALAPPDATA%\CrashDumps`.
- App cache subfolders (`Cache`, `Code Cache`, `GPUCache`, `DawnCache`) under `%LOCALAPPDATA%\<App>` **only when the app is not running** (check with `Get-Process` or `audit.ps1 -Action CheckApp`; otherwise ask the user to quit the app first). Skip Windows and system folders (`Microsoft`, `Packages`, `ConnectedDevicesPlatform`, `Comms`, `ElevatedDiagnostics`, `FontCache`), cloud folders (`OneDrive`), GPU driver folders (`NVIDIA`, `AMD`, `Intel`), and browser profiles.
- Package manager and build caches whose tool is not running: `%LOCALAPPDATA%\npm-cache`, `%LOCALAPPDATA%\pnpm-cache`, `%LOCALAPPDATA%\Yarn\Cache`, `%LOCALAPPDATA%\pip\cache`, `%LOCALAPPDATA%\uv\cache`, `%LOCALAPPDATA%\NuGet\v3-cache`, and `%USERPROFILE%\.gradle\caches`. Model and data stores under `%USERPROFILE%\.cache` (such as `huggingface`, `ollama`, `lm-studio`, or `.ollama` / `.lmstudio`) hold large user downloads: handle them under step 5.
- Leftovers of an app **confirmed uninstalled** (`Verdict: NOT_FOUND` below): its exact folders under `%LOCALAPPDATA%` and `%APPDATA%`. Use exact folder names with `-LiteralPath` only. A shared vendor folder (such as `Adobe`, `JetBrains`, or `Microsoft`) is a leftover only when no app from that vendor remains; otherwise handle it under step 5.

Before deleting any app's leftovers, prove the app is uninstalled using `audit.ps1 -Action CheckApp`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action CheckApp -Name "<AppName>"
```

It checks Registry Uninstall keys (`HKLM`, `WOW6432Node`, `HKCU`), Microsoft Store / Appx packages, `Program Files`, `Program Files (x86)`, `%LOCALAPPDATA%\Programs`, CLI `PATH`, running processes, and Windows Services. Only auto-delete leftovers when the verdict is `NOT_FOUND` with zero critical warnings. If the verdict is `INSTALLED` or `AMBIGUOUS` (for example, restricted permissions prevented checking Registry or Appx), **do not auto-delete** — handle it under step 5 (ask first). Never treat Windows/system or cloud folders (`Microsoft`, `Windows`, `Packages`, `OneDrive`, `ElevatedDiagnostics`, `FontCache`, `NVIDIA`, `AMD`, `Intel`) as leftovers.

## 4. Never delete

- Core Windows system folders and files: anything under `C:\Windows\System32`, `C:\Windows\SysWOW64`, `C:\Windows\WinSxS` (never delete manually; suggest `DISM` in step 6 if WinSxS is large), `C:\pagefile.sys`, `C:\hiberfil.sys`, `C:\swapfile.sys`, and `C:\System Volume Information`.
- Browser profile data (Chrome, Edge, Brave, Firefox: `Extensions`, `IndexedDB`, `Local Storage`, `Login Data`, `Bookmarks`, `Cookies`): tell the user to clean it inside the browser settings and warn that site logins and saved sessions may be lost.
- Files of AI coding agents: `%USERPROFILE%\.claude`, `%USERPROFILE%\.codex`, `%USERPROFILE%\.agents`, `%USERPROFILE%\.gemini`, `%USERPROFILE%\.config\opencode`, `%APPDATA%\Claude`, `%APPDATA%\Antigravity`, `%LOCALAPPDATA%\Programs\Antigravity`, and the folders of whichever agent runs this skill (such as omp). They are in use.
- Cloud sync folders (`OneDrive`, `Google Drive`, `Dropbox`, `iCloudDrive`): deleting local synced files can propagate deletions to cloud storage.
- Raw WSL or Docker virtual disk files (`*.vhdx`, such as `ext4.vhdx` or `docker_data.vhdx`): deleting them destroys Linux environments or container volumes.

## 5. Ask before personal files

`Downloads`, `Desktop`, `Documents`, `Pictures`, `Videos`, project folders (including `node_modules`, `target`, `bin`, `obj`), and personal documents of any kind: show a table `(item, size, note)` and ask which to delete. Delete only what the user explicitly names, using `-LiteralPath` and filtering out `ReparsePoint` entries (especially inside `node_modules`, which frequently contain NTFS junctions). Suggest candidates with a clear reason, such as `.exe`, `.msi`, or `.zip` installers already installed, or duplicate exports.

Recycle Bin: show the Recycle Bin size and item count (from `audit.ps1 -Action Measure`), and empty it (`Clear-RecycleBin`) **only when the user explicitly says so**. Items in the Recycle Bin can still be restored.

AI model stores: `%USERPROFILE%\.cache\huggingface`, `%USERPROFILE%\.ollama`, `%USERPROFILE%\.lmstudio`, and `ComfyUI\models` hold multi-GB user downloads — list their sizes and ask before deleting.

Docker and WSL: show `docker system df` and ask before `docker system prune` (removes stopped containers, dangling images, and build cache). Never delete `*.vhdx` directly; for oversized WSL virtual disks, explain how to compact them safely after `wsl --shutdown`.

Duplicates: verify with `audit.ps1 -Action Duplicates`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Duplicates -Path "$env:USERPROFILE\Downloads" -MinSizeMB 1
```

Only byte-identical files with matching **SHA-256** hashes are duplicates. Files with similar names but different hashes are versions or distinct documents: list them with size and last-modified date, and let the user choose. Never pick for them.

## 6. Protected files (need Administrator PowerShell)

First inspect exact paths read-only using `Get-Item -LiteralPath ... -Force` (verifying the target is not a `ReparsePoint` before recursive removal) and show them to the user. Write every path in full, in quotes, and with `-LiteralPath`. Never use a wildcard after an app or vendor name (`Microsoft*` also removes Office and system components). Never leave a placeholder empty (`C:\Program Files\*` removes every installed app).

The agent cannot approve a Windows UAC elevation prompt. Give the user exact commands in a `text` block and tell them to run them in **PowerShell (Run as Administrator)**:

```text
Remove-Item -LiteralPath "C:\Program Files\<Exact App Folder>" -Recurse -Force
```

Common elevated Windows cleanup commands (only suggest when measured large, and warn in full sentences about their impact first):

- **Windows Update download cache** (pending updates will be re-downloaded when Windows Update runs again):
  ```text
  Stop-Service -Name wuauserv -Force; try { Get-ChildItem -LiteralPath "C:\Windows\SoftwareDistribution\Download" -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Remove-Item -Recurse -Force } finally { Start-Service -Name wuauserv }
  ```
- **Windows Component Store (`WinSxS`) cleanup** (removes superseded Windows update backups; installed updates can no longer be uninstalled afterwards):
  ```text
  dism /Online /Cleanup-Image /StartComponentCleanup
  ```
- **System Temp (`C:\Windows\Temp`)** (skips locked files in use by services and avoids following NTFS junctions):
  ```text
  Get-ChildItem -LiteralPath "C:\Windows\Temp" -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  ```

Warn clearly before any elevated app-folder removal that the app will stop working and must be reinstalled to use again. Re-check with `Test-Path -LiteralPath` and `Get-Process` afterwards.

## 7. Report

Show before and after free space using the **same unit** (GiB and/or decimal GB), a short list of what was deleted with sizes, and a table of remaining large items you did not delete with the reason. Note that a small deletion (under ~0.5 GB) may not visibly change rounded drive figures. After cleaning Windows Update caches, system temp files, or background services, suggest one restart to release locked files and temporary storage.
