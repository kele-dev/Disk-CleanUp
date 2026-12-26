---
name: win-cleanup
description: Free disk space on this Windows PC safely. Measure what uses space, delete only caches and leftovers of uninstalled apps without asking, ask before any personal file, and report the space gained. Use for /win-cleanup, "bersihkan storage", "penyimpanan penuh", "kosongkan disk", "free up space", "disk C penuh", or removing leftovers of an uninstalled app on Windows.
allowed-tools: Bash, Read
---
# win-cleanup

Reply in the user's language (usually Indonesian). Work strictly read-only until step 3.

Prefer the bundled read-only helper script `<skill-dir>\scripts\audit.ps1` (where `<skill-dir>` is the folder containing this `SKILL.md`) for consistent, safe measurements. Always invoke it with `-NoProfile -ExecutionPolicy Bypass`. If the helper script is unavailable, fall back to the manual PowerShell commands noted in each step.

### Running the commands

Every snippet in this skill is PowerShell. If your shell tool runs PowerShell, run it as written. If it runs Bash (Claude Code on Windows uses Git Bash), put the snippet, unchanged, between the two `EOF` lines here:

```bash
powershell -NoProfile -ExecutionPolicy Bypass -Command "$(cat <<'EOF'
& "<skill-dir>\scripts\audit.ps1" -Action Measure -Path "$env:LOCALAPPDATA" -Top 15
EOF
)"
```

Keep the quotes in `<<'EOF'`: without them Bash changes the snippet before PowerShell sees it, for example `$env:TEMP` into `:TEMP`.

### Quoting

Put every path and name you read from the disk in **single** quotes, in every command of this skill, and write the path in full from the drive letter: `'C:\Users\<user>\Downloads\$old'`. In double quotes PowerShell expands `$` and backticks, so `"C:\Users\<user>\Downloads\$old"` becomes `C:\Users\<user>\Downloads\` and the whole folder is deleted. Double every single quote inside a name, including curly ones (`Bob's` becomes `Bob''s`, `Bob’s` becomes `Bob’’s`), because PowerShell ends the string at those too. Double quotes are only for the fixed paths printed that way in this skill.

## 1. Baseline

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Baseline -Drive C
```

Replace `C` with another drive letter if the user asks to clean another drive. Manual fallback:

```powershell
Get-PSDrive -Name C | Select-Object Name, @{N="UsedGiB";E={[math]::Round($_.Used/1GB,2)}}, @{N="FreeGiB";E={[math]::Round($_.Free/1GB,2)}}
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

The first command lists priority locations that overlap (`TEMP` and the package caches sit inside `%LOCALAPPDATA%`), so never add its rows together. Large directory scans can take minutes on full drives: give them a generous command timeout. Always pass `-LiteralPath` when inspecting paths manually so folders containing `[` `]` or spaces are never glob-expanded.

## 3. Delete safe items without asking

These regenerate or belong to apps confirmed uninstalled. Measure each item first (`audit.ps1 -Action Measure -Path '<full path>'`), then delete it as *How to delete* below says, and list each deleted item with that size in the report:

- Non-locked temporary files in `$env:TEMP` (skip files currently held open by running processes; never abort if a locked file throws an error) and crash dumps in `%LOCALAPPDATA%\CrashDumps`.
- App cache subfolders (`Cache`, `Code Cache`, `GPUCache`, `DawnCache`) under `%LOCALAPPDATA%\<App>` **only when the app is not running** (check with `Get-Process` or `audit.ps1 -Action CheckApp`; otherwise ask the user to quit the app first). Skip Windows and system folders (`Microsoft`, `Packages`, `ConnectedDevicesPlatform`, `Comms`, `ElevatedDiagnostics`, `FontCache`), cloud folders (`OneDrive`), GPU driver folders (`NVIDIA`, `AMD`, `Intel`), browser profiles, and folders of AI coding agents (step 4).
- Package manager and build caches whose tool is not running: `%LOCALAPPDATA%\npm-cache`, `%LOCALAPPDATA%\pnpm-cache`, `%LOCALAPPDATA%\Yarn\Cache`, `%LOCALAPPDATA%\pip\cache`, `%LOCALAPPDATA%\uv\cache`, `%LOCALAPPDATA%\NuGet\v3-cache`, and `%USERPROFILE%\.gradle\caches`. Model and data stores under `%USERPROFILE%\.cache` (such as `huggingface`, `ollama`, `lm-studio`, or `.ollama` / `.lmstudio`) hold large user downloads: handle them under step 5.
- Leftovers of an app **confirmed uninstalled** (`Verdict: NOT_FOUND` below): its exact folders under `%LOCALAPPDATA%` and `%APPDATA%`. Use exact folder names with `-LiteralPath` only. A shared vendor folder (such as `Adobe` or `Microsoft`) is a leftover only when no app from that vendor remains; otherwise handle it under step 5.

Never delete these in this step, even when the IDE is closed or uninstalled: `%LOCALAPPDATA%\JetBrains`, `%LOCALAPPDATA%\Google\AndroidStudio*`, and any other folder in which `Get-ChildItem -LiteralPath '<full path>' -Directory -Recurse -Depth 3 -Force -Filter LocalHistory -ErrorAction SilentlyContinue` finds something. JetBrains IDEs and Android Studio keep Local History there: earlier versions of the user's files, including edits that were never committed. It does not regenerate, so handle these folders under step 5.

Before deleting any app's leftovers, prove the app is uninstalled using `audit.ps1 -Action CheckApp`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action CheckApp -Name '<AppName>'
```

It checks Registry Uninstall keys (`HKLM`, `WOW6432Node`, `HKCU`), Microsoft Store / Appx packages, `Program Files`, `Program Files (x86)` and `%LOCALAPPDATA%\Programs` including one level of vendor subfolders (such as `Program Files\JetBrains\<App>`), Scoop, Chocolatey and winget package folders, CLI `PATH`, running processes, and Windows Services. Run it with the leftover folder's name and, when the app's display name differs, with that name too; treat the app as uninstalled only when every run says `NOT_FOUND`. Portable apps unpacked somewhere else (for example `D:\Tools`) are invisible to every check: if the folder could belong to one the user still runs, handle it under step 5. Only auto-delete leftovers when the verdict is `NOT_FOUND` with zero critical warnings. If the verdict is `INSTALLED` or `AMBIGUOUS` (for example, restricted permissions prevented checking Registry or Appx), **do not auto-delete** — handle it under step 5 (ask first). Never treat Windows/system or cloud folders (`Microsoft`, `Windows`, `Packages`, `OneDrive`, `ElevatedDiagnostics`, `FontCache`, `NVIDIA`, `AMD`, `Intel`) as leftovers.

### How to delete

Windows paths contain spaces, folders can be links, and one mistake removes the wrong data. For every item:

1. Show it first: `Get-Item -LiteralPath '<full path>' -Force | Format-List FullName, Attributes, LinkType, Target`. Go on only if `FullName` is exactly the path you mean; if it is another path or an error, stop and leave the item. If `LinkType` is `Junction` or `SymbolicLink`, or `Attributes` contains `ReparsePoint`, do not delete it in this step: list it in the report as a link and say where it points.
2. Delete a folder with `cmd /c 'rmdir /s /q "<full path>"'`, with both kinds of quotes exactly as shown: without the inner ones, `cmd` splits a path at `&`, `,`, `;` or `=` and can delete another folder. If the path contains `%`, do not delete it: `cmd` replaces `%NAME%` even inside quotes, so a folder named `%USERNAME%` can become the user's own profile. List it in the report and tell the user to delete it in File Explorer. `rmdir /s` removes junctions and symlinks found inside the folder as links and never follows them. Do not use `Remove-Item -Recurse` for folders: in Windows PowerShell 5.1 it can follow a junction inside the folder and delete the files it points to. Delete a single file with `Remove-Item -LiteralPath '<full path>' -Force`.
3. Write every path as "Quoting" says. Never build a path from a placeholder or variable that could be empty, never `Set-Location` into a folder and delete a relative path, and never use a wildcard after a partial name. If a path would end at a parent folder (such as `%LOCALAPPDATA%`, `%APPDATA%`, `%USERPROFILE%`, `Program Files` or a drive root), stop.
4. Never run an elevated (Administrator) shell yourself in this step. Anything that needs it goes to step 6.
5. Check afterwards with `Test-Path -LiteralPath '<full path>'`. A folder that is still there held files in use: measure what is left and say so in the report.

For the contents of `TEMP`, the most common case, use this snippet. It stops if `TEMP` is empty or does not end in a `Temp` folder, and it skips links, names with `%`, and files in use:

```powershell
$t = $env:TEMP
if ([string]::IsNullOrWhiteSpace($t) -or (Split-Path -Leaf $t) -ne "Temp") { throw "TEMP looks wrong: $t" }
Get-ChildItem -LiteralPath $t -Force | ForEach-Object {
  if (($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $_.FullName.Contains("%")) { return }
  if ($_.PSIsContainer) { cmd /c "rmdir /s /q `"$($_.FullName)`"" 2>$null }
  else { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
}
```

## 4. Never delete

- Core Windows system folders and files: anything under `C:\Windows\System32`, `C:\Windows\SysWOW64`, `C:\Windows\WinSxS` (never delete manually; suggest `DISM` in step 6 if WinSxS is large), `C:\pagefile.sys`, `C:\hiberfil.sys`, `C:\swapfile.sys`, and `C:\System Volume Information`.
- Browser profile data (Chrome, Edge, Brave, Firefox: `Extensions`, `IndexedDB`, `Local Storage`, `Login Data`, `Bookmarks`, `Cookies`): tell the user to clean it inside the browser settings and warn that site logins and saved sessions may be lost.
- Files of AI coding agents: `%USERPROFILE%\.claude`, `%USERPROFILE%\.codex`, `%USERPROFILE%\.agents`, `%USERPROFILE%\.gemini`, `%USERPROFILE%\.config\opencode`, `%APPDATA%\Claude`, `%APPDATA%\Antigravity`, `%LOCALAPPDATA%\Programs\Antigravity`, their cache and log folders under `%LOCALAPPDATA%` and `%APPDATA%` (any folder whose name contains `claude`, `codex`, `gemini`, `opencode` or `antigravity`), and the folders of whichever agent runs this skill (such as omp). They are in use, and a process name such as `node` does not match the folder name.
- Keys and secrets: `%USERPROFILE%\.ssh`, `%USERPROFILE%\.gnupg`, `%APPDATA%\gnupg`, `%USERPROFILE%\.aws`, `%USERPROFILE%\.azure`, `%USERPROFILE%\.kube`, password manager data (such as `%APPDATA%\Bitwarden`, `%LOCALAPPDATA%\1Password`, KeePass `*.kdbx` files), and mail stores (Outlook `*.pst` / `*.ost`, `%APPDATA%\Thunderbird\Profiles`). They cannot be recreated.
- Cloud sync folders (`OneDrive`, `Google Drive`, `Dropbox`, `iCloudDrive`): deleting local synced files can propagate deletions to cloud storage.
- Raw WSL or Docker virtual disk files (`*.vhdx`, such as `ext4.vhdx` or `docker_data.vhdx`): deleting them destroys Linux environments or container volumes.

## 5. Ask before personal files

`Downloads`, `Desktop`, `Documents`, `Pictures`, `Videos`, project folders (including `node_modules`, `target`, `bin`, `obj`), and personal documents of any kind: show a table `(item, size, note)` and ask which to delete. Delete only what the user explicitly names, following *How to delete* above (never following NTFS junctions, especially inside `node_modules`). Suggest candidates with a clear reason, such as `.exe`, `.msi`, or `.zip` installers already installed, or duplicate exports.

Recycle Bin: show the Recycle Bin size, item count and drives (from `audit.ps1 -Action Measure`), and empty it **only when the user explicitly says so**, one named drive at a time: `Clear-RecycleBin -DriveLetter C -Force`. Without `-DriveLetter` it empties the Recycle Bin on every drive, and without `-Force` it waits for a confirmation the agent cannot type. Items in the Recycle Bin can still be restored until it is emptied.

JetBrains and Android Studio caches (step 3): show the size of each version's folder, say that deleting it also deletes Local History (earlier versions of files, including edits that were never committed), and ask. To clear caches but keep Local History, the user can run File > Invalidate Caches in the IDE and leave "Clear file system cache and Local History" unticked.

AI model stores: `%USERPROFILE%\.cache\huggingface`, `%USERPROFILE%\.ollama`, `%USERPROFILE%\.lmstudio`, and `ComfyUI\models` hold multi-GB user downloads — list their sizes and ask before deleting.

Docker and WSL: show `docker system df` and ask before `docker system prune` (removes stopped containers, dangling images, and build cache). Never delete `*.vhdx` directly; for oversized WSL virtual disks, explain how to compact them safely after `wsl --shutdown`.

Duplicates: verify with `audit.ps1 -Action Duplicates`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\audit.ps1" -Action Duplicates -Path "$env:USERPROFILE\Downloads" -MinSizeMB 1
```

If the output says the scan stopped at `-MaxFiles`, the list is incomplete: say so, or rerun on a smaller folder. Only byte-identical files with matching **SHA-256** hashes are duplicates. Files with similar names but different hashes are versions or distinct documents: list them with size and last-modified date, and let the user choose. Never pick for them.

## 6. Protected files (need Administrator PowerShell)

First inspect exact paths read-only using `Get-Item -LiteralPath ... -Force` (verifying the target is not a `ReparsePoint` / checking `LinkType`) and show them to the user. Write every path in full, in single quotes, and with `-LiteralPath`. Never use a wildcard after an app or vendor name (`Microsoft*` also removes Office and system components). Never leave a placeholder empty (`C:\Program Files\*` removes every installed app).

The agent cannot approve a Windows UAC elevation prompt. Give the user exact commands in a `text` block and tell them to run them in **PowerShell (Run as Administrator)**:

```text
cmd /c 'rmdir /s /q "C:\Program Files\<Exact App Folder>"'
```

Common elevated Windows cleanup commands (only suggest when measured large, and warn in full sentences about their impact first):

- **Windows Update download cache** (pending updates will be re-downloaded when Windows Update runs again):
  ```text
  Stop-Service -Name wuauserv -Force; try { Get-ChildItem -LiteralPath "C:\Windows\SoftwareDistribution\Download" -Force -ErrorAction SilentlyContinue | ForEach-Object { if (($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $_.FullName.Contains("%")) { return }; if ($_.PSIsContainer) { cmd /c "rmdir /s /q `"$($_.FullName)`"" } else { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } } } finally { Start-Service -Name wuauserv }
  ```
- **Windows Component Store (`WinSxS`) cleanup** (removes superseded Windows update backups; installed updates can no longer be uninstalled afterwards):
  ```text
  dism /Online /Cleanup-Image /StartComponentCleanup
  ```
- **System Temp (`C:\Windows\Temp`)** (skips locked files in use by services and avoids following NTFS junctions):
  ```text
  Get-ChildItem -LiteralPath "C:\Windows\Temp" -Force -ErrorAction SilentlyContinue | ForEach-Object { if (($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $_.FullName.Contains("%")) { return }; if ($_.PSIsContainer) { cmd /c "rmdir /s /q `"$($_.FullName)`"" 2>$null } else { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } }
  ```

Warn clearly before any elevated app-folder removal that the app will stop working and must be reinstalled to use again. Re-check with `Test-Path -LiteralPath` and `Get-Process` afterwards.

## 7. Report

Show before and after free space using the **same unit** (GiB and/or decimal GB), a short list of what was deleted with sizes, and a table of remaining large items you did not delete with the reason. Note that a small deletion (under ~0.5 GB) may not visibly change rounded drive figures. After cleaning Windows Update caches, system temp files, or background services, suggest one restart to release locked files and temporary storage.
