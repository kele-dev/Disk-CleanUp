<#
.SYNOPSIS
    Strictly read-only Windows disk audit helper for the win-cleanup skill.
.DESCRIPTION
    Measures disk baseline, directory sizes, installed application evidence,
    and duplicate files without modifying or deleting any file on disk.
    Compatible with Windows PowerShell 5.1+ and PowerShell 7+.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Baseline', 'Measure', 'CheckApp', 'Duplicates')]
    [string]$Action,

    [string]$Drive = 'C',

    [string]$Path = '',

    [int]$Top = 15,

    [string]$Name = '',

    [string]$Id = '',

    [double]$MinSizeMB = 1,

    [int]$MaxFiles = 5000,

    [switch]$Json
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Exit-CleanError {
    param([string]$Message)
    [Console]::Error.WriteLine("ERROR: $Message")
    exit 1
}

function Convert-ToGiB {
    param([double]$Bytes)
    return [Math]::Round($Bytes / 1073741824.0, 2)
}

function Convert-ToDecimalGB {
    param([double]$Bytes)
    return [Math]::Round($Bytes / 1000000000.0, 2)
}

function Format-HumanSize {
    param([double]$Bytes)
    if ($Bytes -ge 1073741824.0) {
        return ('{0:N2} GiB ({1:N2} GB)' -f (Convert-ToGiB $Bytes), (Convert-ToDecimalGB $Bytes))
    } elseif ($Bytes -ge 1048576.0) {
        return ('{0:N2} MiB' -f ($Bytes / 1048576.0))
    } elseif ($Bytes -ge 1024.0) {
        return ('{0:N1} KiB' -f ($Bytes / 1024.0))
    }
    return ('{0:N0} B' -f $Bytes)
}

function Test-IsReparsePoint {
    param([IO.FileSystemInfo]$Entry)
    return (($Entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Test-IsSkippedFile {
    param([IO.FileSystemInfo]$Entry)
    # ReparsePoint (0x400) | Offline (0x1000) | RecallOnOpen (0x40000) | RecallOnDataAccess (0x400000)
    return (([int]$Entry.Attributes -band 0x441400) -ne 0)
}

function Get-DirectorySizeSafe {
    param([string]$TargetPath)

    $totalBytes = [int64]0
    $skipped = 0

    $exists = $false
    try {
        $exists = Test-Path -LiteralPath $TargetPath -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{ Bytes = [int64]0; SkippedCount = 1; Exists = $true }
    }
    if (-not $exists) {
        return [PSCustomObject]@{ Bytes = [int64]0; SkippedCount = 0; Exists = $false }
    }

    try {
        $rootInfo = Get-Item -LiteralPath $TargetPath -Force -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{ Bytes = [int64]0; SkippedCount = 1; Exists = $true }
    }

    if (-not $rootInfo.PSIsContainer) {
        if (Test-IsSkippedFile $rootInfo) {
            return [PSCustomObject]@{ Bytes = [int64]0; SkippedCount = 1; Exists = $true }
        }
        return [PSCustomObject]@{ Bytes = [int64]$rootInfo.Length; SkippedCount = 0; Exists = $true }
    }

    if (Test-IsReparsePoint $rootInfo) {
        return [PSCustomObject]@{ Bytes = [int64]0; SkippedCount = 1; Exists = $true }
    }

    $stack = New-Object 'System.Collections.Generic.Stack[IO.DirectoryInfo]'
    $stack.Push([IO.DirectoryInfo]$rootInfo)

    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        try {
            $files = $current.GetFiles()
            foreach ($f in $files) {
                if (Test-IsSkippedFile $f) {
                    $skipped++
                    continue
                }
                $totalBytes += $f.Length
            }
        } catch {
            $skipped++
        }

        try {
            $dirs = $current.GetDirectories()
            foreach ($d in $dirs) {
                if (Test-IsReparsePoint $d) {
                    $skipped++
                    continue
                }
                $stack.Push($d)
            }
        } catch {
            $skipped++
        }
    }

    return [PSCustomObject]@{
        Bytes        = $totalBytes
        SkippedCount = $skipped
        Exists       = $true
    }
}

function Get-RecycleBinSummary {
    # Primary source: the current user's own $Recycle.Bin\<SID> folder on each fixed drive.
    # The Shell namespace below reports 0 bytes for deleted folders, so it is only a fallback.
    $bytes = [int64]0
    $count = 0
    $available = $false
    $drives = New-Object 'System.Collections.Generic.List[string]'

    $sid = $null
    try {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    } catch {
        $sid = $null
    }

    if (-not [string]::IsNullOrWhiteSpace($sid)) {
        foreach ($drv in [IO.DriveInfo]::GetDrives()) {
            try {
                if (-not $drv.IsReady -or $drv.DriveType -ne [IO.DriveType]::Fixed) { continue }
                $binRoot = Join-Path $drv.RootDirectory.FullName '$Recycle.Bin'
                $binPath = Join-Path $binRoot $sid
                if (-not (Test-Path -LiteralPath $binPath)) { continue }
                $available = $true
                $sz = Get-DirectorySizeSafe -TargetPath $binPath
                $driveCount = @(Get-ChildItem -LiteralPath $binPath -Force -Filter '$R*' -ErrorAction Stop).Count
                $bytes += $sz.Bytes
                $count += $driveCount
                if ($driveCount -gt 0) {
                    $drives.Add($drv.Name.Substring(0, 1).ToUpperInvariant())
                }
            } catch {
                # Skip a drive whose Recycle Bin cannot be read
            }
        }
    }

    if ($available) {
        return [PSCustomObject]@{
            Available = $true
            ItemCount = $count
            Bytes     = $bytes
            Drives    = $drives.ToArray()
        }
    }

    try {
        $shell = New-Object -ComObject Shell.Application
        $bin = $shell.Namespace(0xA)
        if ($null -ne $bin) {
            $available = $true
            foreach ($item in $bin.Items()) {
                $count++
                try {
                    $sz = $item.Size
                    if ($sz -gt 0) {
                        $bytes += [int64]$sz
                    }
                } catch {
                    # Some virtual shell items may not expose Size
                }
            }
        }
    } catch {
        $available = $false
    }

    return [PSCustomObject]@{
        Available = $available
        ItemCount = $count
        Bytes     = $bytes
        Drives    = $drives.ToArray()
    }
}

function Get-ShadowStorageNote {
    param([string]$DriveLetter)
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'vssadmin.exe'
        $psi.Arguments = "list shadowstorage /for=${DriveLetter}:"
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true

        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $out = $proc.StandardOutput.ReadToEnd()
        $err = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()

        if ($proc.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($out)) {
            $lines = @($out -split "`r?`n" | Where-Object { $_ -match 'Used Shadow Copy Storage|Allocated Shadow Copy Storage|Maximum Shadow Copy Storage|No items found' })
            if ($lines.Count -gt 0) {
                return (($lines | ForEach-Object { $_.Trim() }) -join '; ')
            }
            return 'Shadow storage queried (no shadow copies reported).'
        }
        if ($out -match 'permissions|elevated|administrator' -or $err -match 'permissions|elevated|administrator') {
            return 'Requires Administrator privileges to inspect Volume Shadow Copies / Restore Points.'
        }
        return 'Volume Shadow Copy info unavailable in current session.'
    } catch {
        return 'Volume Shadow Copy info unavailable in current session.'
    }
}

function Invoke-BaselineAction {
    param([string]$DriveInput)

    $cleanDrive = $DriveInput.Trim().TrimEnd(':', '\').ToUpperInvariant()
    if ($cleanDrive.Length -ne 1 -or $cleanDrive -notmatch '^[A-Z]$') {
        Exit-CleanError "Invalid drive letter: '$DriveInput'. Provide a single letter like C or D."
    }

    $driveInfo = $null
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.Name.Substring(0, 1).ToUpperInvariant() -eq $cleanDrive) {
            $driveInfo = $d
            break
        }
    }

    if ($null -eq $driveInfo -or -not $driveInfo.IsReady) {
        Exit-CleanError "Drive ${cleanDrive}: is not available or not ready."
    }

    $totalBytes = [int64]$driveInfo.TotalSize
    $freeBytes = [int64]$driveInfo.AvailableFreeSpace
    $usedBytes = [int64]($totalBytes - $freeBytes)
    $shadowNote = Get-ShadowStorageNote -DriveLetter $cleanDrive

    $result = [PSCustomObject]@{
        Drive             = $cleanDrive
        TotalBytes        = $totalBytes
        UsedBytes         = $usedBytes
        FreeBytes         = $freeBytes
        TotalGiB          = Convert-ToGiB $totalBytes
        UsedGiB           = Convert-ToGiB $usedBytes
        FreeGiB           = Convert-ToGiB $freeBytes
        TotalGB           = Convert-ToDecimalGB $totalBytes
        UsedGB            = Convert-ToDecimalGB $usedBytes
        FreeGB            = Convert-ToDecimalGB $freeBytes
        ShadowStorageNote = $shadowNote
    }

    if ($Json) {
        $result | ConvertTo-Json -Depth 4
        return
    }

    Write-Output "=== Baseline Drive ${cleanDrive}: ==="
    Write-Output ("Total : {0:N2} GiB (Windows Explorer) | {1:N2} GB (decimal)" -f $result.TotalGiB, $result.TotalGB)
    Write-Output ("Used  : {0:N2} GiB (Windows Explorer) | {1:N2} GB (decimal)" -f $result.UsedGiB, $result.UsedGB)
    Write-Output ("Free  : {0:N2} GiB (Windows Explorer) | {1:N2} GB (decimal)" -f $result.FreeGiB, $result.FreeGB)
    Write-Output ("Shadow: {0}" -f $result.ShadowStorageNote)
}

function Invoke-MeasureAction {
    param(
        [string]$TargetPath,
        [int]$Limit
    )

    if ($Limit -lt 1) {
        Exit-CleanError "Parameter -Top must be at least 1."
    }

    $items = New-Object 'System.Collections.Generic.List[object]'
    $totalSkipped = 0
    $mode = 'Priority'
    $rootLabel = 'Windows Priority Locations'

    if ([string]::IsNullOrWhiteSpace($TargetPath)) {
        $userProfile = $env:USERPROFILE
        $localAppData = $env:LOCALAPPDATA
        $appData = $env:APPDATA
        $programData = $env:ProgramData

        $systemTemp = if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) { Join-Path $env:SystemRoot 'Temp' } else { 'C:\Windows\Temp' }

        $candidates = @(
            $env:TEMP,
            $systemTemp,
            $localAppData,
            $appData,
            $programData,
            (Join-Path $userProfile 'Downloads'),
            (Join-Path $userProfile 'Desktop'),
            (Join-Path $userProfile 'Documents'),
            (Join-Path $userProfile 'Pictures'),
            (Join-Path $userProfile 'Videos'),
            (Join-Path $localAppData 'npm-cache'),
            (Join-Path $localAppData 'pnpm-cache'),
            (Join-Path $localAppData 'Yarn\Cache'),
            (Join-Path $localAppData 'pip\cache'),
            (Join-Path $localAppData 'uv\cache'),
            (Join-Path $localAppData 'NuGet\v3-cache'),
            (Join-Path $userProfile '.gradle'),
            (Join-Path $userProfile '.nuget'),
            (Join-Path $userProfile '.cache')
        )

        $seen = @{}
        foreach ($cand in $candidates) {
            if ([string]::IsNullOrWhiteSpace($cand)) { continue }
            $key = $cand.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true

            $candExists = $false
            try {
                $candExists = Test-Path -LiteralPath $cand -ErrorAction Stop
            } catch {
                $totalSkipped++
                continue
            }
            if ($candExists) {
                $sz = Get-DirectorySizeSafe -TargetPath $cand
                $totalSkipped += $sz.SkippedCount
                $items.Add([PSCustomObject]@{
                    Path  = $cand
                    Bytes = $sz.Bytes
                    GiB   = Convert-ToGiB $sz.Bytes
                    GB    = Convert-ToDecimalGB $sz.Bytes
                    Type  = 'Directory'
                })
            }
        }

        $binSummary = Get-RecycleBinSummary
        if ($binSummary.Available) {
            $items.Add([PSCustomObject]@{
                Path  = ("Recycle Bin ({0} items; drives: {1})" -f $binSummary.ItemCount, $(if (@($binSummary.Drives).Count -gt 0) { @($binSummary.Drives) -join ', ' } else { 'unknown' }))
                Bytes = $binSummary.Bytes
                GiB   = Convert-ToGiB $binSummary.Bytes
                GB    = Convert-ToDecimalGB $binSummary.Bytes
                Type  = 'RecycleBin'
            })
        }
    } else {
        $mode = 'DrillDown'
        $pathExists = $false
        try {
            $pathExists = Test-Path -LiteralPath $TargetPath -ErrorAction Stop
        } catch {
            Exit-CleanError "Invalid path: $TargetPath ($($_.Exception.Message))"
        }
        if (-not $pathExists) {
            Exit-CleanError "Path not found: $TargetPath"
        }

        try {
            $resolved = Get-Item -LiteralPath $TargetPath -Force -ErrorAction Stop
        } catch {
            Exit-CleanError "Cannot inspect path: $TargetPath ($($_.Exception.Message))"
        }

        $rootLabel = $resolved.FullName
        if (-not $resolved.PSIsContainer) {
            if (Test-IsSkippedFile $resolved) {
                $totalSkipped++
                $items.Add([PSCustomObject]@{
                    Path  = $resolved.FullName
                    Bytes = [int64]0
                    GiB   = 0.0
                    GB    = 0.0
                    Type  = 'CloudOrReparse'
                })
            } else {
                $items.Add([PSCustomObject]@{
                    Path  = $resolved.FullName
                    Bytes = [int64]$resolved.Length
                    GiB   = Convert-ToGiB $resolved.Length
                    GB    = Convert-ToDecimalGB $resolved.Length
                    Type  = 'File'
                })
            }
        } else {
            $children = @()
            try {
                $children = @(Get-ChildItem -LiteralPath $resolved.FullName -Force -ErrorAction Stop)
            } catch {
                Exit-CleanError "Cannot list directory: $($resolved.FullName) ($($_.Exception.Message))"
            }

            foreach ($child in $children) {
                if ($child.PSIsContainer) {
                    if (Test-IsReparsePoint $child) {
                        $totalSkipped++
                        $items.Add([PSCustomObject]@{
                            Path  = $child.FullName
                            Bytes = [int64]0
                            GiB   = 0.0
                            GB    = 0.0
                            Type  = 'ReparsePoint'
                        })
                    } else {
                        $sz = Get-DirectorySizeSafe -TargetPath $child.FullName
                        $totalSkipped += $sz.SkippedCount
                        $items.Add([PSCustomObject]@{
                            Path  = $child.FullName
                            Bytes = $sz.Bytes
                            GiB   = Convert-ToGiB $sz.Bytes
                            GB    = Convert-ToDecimalGB $sz.Bytes
                            Type  = 'Directory'
                        })
                    }
                } else {
                    if (Test-IsSkippedFile $child) {
                        $totalSkipped++
                        $items.Add([PSCustomObject]@{
                            Path  = $child.FullName
                            Bytes = [int64]0
                            GiB   = 0.0
                            GB    = 0.0
                            Type  = 'CloudOrReparse'
                        })
                    } else {
                        $items.Add([PSCustomObject]@{
                            Path  = $child.FullName
                            Bytes = [int64]$child.Length
                            GiB   = Convert-ToGiB $child.Length
                            GB    = Convert-ToDecimalGB $child.Length
                            Type  = 'File'
                        })
                    }
                }
            }
        }
    }

    $sorted = @($items | Sort-Object -Property Bytes -Descending | Select-Object -First $Limit)

    $result = [PSCustomObject]@{
        Mode         = $mode
        RootPath     = $rootLabel
        SkippedCount = $totalSkipped
        Items        = $sorted
    }

    if ($Json) {
        $result | ConvertTo-Json -Depth 5
        return
    }

    Write-Output "=== Measure ($mode): $rootLabel ==="
    if ($sorted.Count -eq 0) {
        Write-Output "(no items)"
    } else {
        foreach ($it in $sorted) {
            Write-Output ("{0,-24}  [{1,-12}]  {2}" -f (Format-HumanSize $it.Bytes), $it.Type, $it.Path)
        }
    }
    if ($totalSkipped -gt 0) {
        Write-Output ("Note: {0} inaccessible entries or reparse points were skipped." -f $totalSkipped)
    }
    if ($mode -eq 'Priority') {
        Write-Output "Note: priority locations overlap (TEMP and package caches sit inside LOCALAPPDATA); do not add rows together."
    }
}

function Invoke-CheckAppAction {
    param(
        [string]$AppName,
        [string]$AppId
    )

    $trimmedName = if ($null -eq $AppName) { '' } else { $AppName.Trim() }
    $trimmedId = if ($null -eq $AppId) { '' } else { $AppId.Trim() }

    $foundMatches = New-Object 'System.Collections.Generic.List[object]'
    $warnings = New-Object 'System.Collections.Generic.List[string]'

    $invalidId = (-not [string]::IsNullOrWhiteSpace($trimmedId)) -and ($trimmedId -match '[\*\?\[\]]')
    if ([string]::IsNullOrWhiteSpace($trimmedName) -or $trimmedName.Length -lt 3 -or $trimmedName -match '[\*\?\[\]]' -or $invalidId) {
        $warnings.Add('App name is too short (< 3 chars), empty, or name/id contains wildcard characters; cannot safely prove app is uninstalled.')
        $earlyResult = [PSCustomObject]@{
            Name     = $trimmedName
            Id       = $trimmedId
            Verdict  = 'AMBIGUOUS'
            Matches  = @()
            Warnings = $warnings.ToArray()
        }
        if ($Json) {
            $earlyResult | ConvertTo-Json -Depth 5
            return
        }
        Write-Output "=== CheckApp: $trimmedName ==="
        Write-Output "Verdict : AMBIGUOUS"
        Write-Output ("Warning : {0}" -f $warnings[0])
        return
    }

    $escapedName = [Regex]::Escape($trimmedName)
    $escapedId = if (-not [string]::IsNullOrWhiteSpace($trimmedId)) { [Regex]::Escape($trimmedId) } else { $null }
    $criticalFailures = 0

    # 1. Registry Uninstall keys (HKLM, WOW6432Node, HKCU)
    $regRoots = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Optional = $false; VerifyAbsence = $false },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Optional = $true; VerifyAbsence = $false },
        @{ Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Optional = $false; VerifyAbsence = $true }
    )
    foreach ($regEntry in $regRoots) {
        $regRoot = $regEntry.Path
        $unreadableSubkeys = 0
        try {
            $subKeys = @(Get-ChildItem -LiteralPath $regRoot -ErrorAction Stop)
            foreach ($sk in $subKeys) {
                try {
                    $props = Get-ItemProperty -LiteralPath $sk.PSPath -ErrorAction Stop
                    $displayName = ''
                    if ($props.PSObject.Properties['DisplayName']) { $displayName = [string]$props.DisplayName }
                    $publisher = ''
                    if ($props.PSObject.Properties['Publisher']) { $publisher = [string]$props.Publisher }
                    $keyName = $sk.PSChildName

                    $hit = ($displayName -match $escapedName) -or ($keyName -match $escapedName)
                    if (-not $hit -and $null -ne $escapedId) {
                        $hit = ($keyName -match $escapedId) -or ($displayName -match $escapedId)
                    }
                    if ($hit) {
                        $detail = if (-not [string]::IsNullOrWhiteSpace($displayName)) { "$displayName ($publisher)" } else { $keyName }
                        $foundMatches.Add([PSCustomObject]@{ Source = 'RegistryUninstall'; Detail = $detail })
                    }
                } catch {
                    $unreadableSubkeys++
                }
            }
            if ($unreadableSubkeys -gt 0) {
                $criticalFailures++
                $warnings.Add("Could not read $unreadableSubkeys uninstall subkey(s) under $regRoot")
            }
        } catch [System.Management.Automation.ItemNotFoundException] {
            $confirmedAbsent = $regEntry.Optional
            if (-not $confirmedAbsent -and $regEntry.VerifyAbsence) {
                # A profile with no per-user installs has no HKCU Uninstall key. Accept that
                # only when the parent key can be read and does not list it.
                try {
                    $parentKey = Get-Item -LiteralPath (Split-Path -Path $regRoot -Parent) -ErrorAction Stop
                    $confirmedAbsent = @($parentKey.GetSubKeyNames()) -notcontains (Split-Path -Path $regRoot -Leaf)
                } catch {
                    $confirmedAbsent = $false
                }
            }
            if (-not $confirmedAbsent) {
                $criticalFailures++
                $warnings.Add("Could not find $regRoot")
            }
        } catch {
            $criticalFailures++
            $warnings.Add("Could not read $regRoot")
        }
    }

    # 2. Microsoft Store / Appx packages
    try {
        $appxCmd = Get-Command -Name 'Get-AppxPackage' -ErrorAction SilentlyContinue
        if ($null -ne $appxCmd) {
            $pkgs = @(Get-AppxPackage -ErrorAction Stop)
            foreach ($pkg in $pkgs) {
                $hit = ($pkg.Name -match $escapedName) -or ($pkg.PackageFamilyName -match $escapedName)
                if (-not $hit -and $null -ne $escapedId) {
                    $hit = ($pkg.Name -match $escapedId) -or ($pkg.PackageFamilyName -match $escapedId)
                }
                if ($hit) {
                    $foundMatches.Add([PSCustomObject]@{ Source = 'AppxPackage'; Detail = $pkg.PackageFamilyName })
                }
            }
        }
    } catch {
        $criticalFailures++
        $warnings.Add("Could not query Appx packages: $($_.Exception.Message.Trim())")
    }

    # 3. Standard Install Directories, including one level of vendor subfolders
    #    (for example Program Files\JetBrains\<App>). WindowsApps is covered by Appx above.
    $installDirs = @(
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        (Join-Path $env:LOCALAPPDATA 'Programs')
    )
    foreach ($idir in $installDirs) {
        if ([string]::IsNullOrWhiteSpace($idir)) { continue }
        $idirExists = $false
        try {
            $idirExists = Test-Path -LiteralPath $idir -ErrorAction Stop
        } catch {
            $criticalFailures++
            $warnings.Add("Could not inspect install dir: $idir")
            continue
        }
        if (-not $idirExists) { continue }
        try {
            $entries = @(Get-ChildItem -LiteralPath $idir -ErrorAction Stop)
            foreach ($entry in $entries) {
                if ($entry.Name -match $escapedName) {
                    $foundMatches.Add([PSCustomObject]@{ Source = 'InstallDir'; Detail = $entry.FullName })
                    continue
                }
                if (-not $entry.PSIsContainer -or (Test-IsReparsePoint $entry) -or $entry.Name -eq 'WindowsApps') { continue }
                try {
                    foreach ($sub in @(Get-ChildItem -LiteralPath $entry.FullName -Directory -ErrorAction Stop)) {
                        if ($sub.Name -match $escapedName) {
                            $foundMatches.Add([PSCustomObject]@{ Source = 'InstallDir'; Detail = $sub.FullName })
                        }
                    }
                } catch {
                    # A single unreadable vendor folder does not hide the app from the other checks
                }
            }
        } catch {
            $criticalFailures++
            $warnings.Add("Could not inspect install dir: $idir")
        }
    }

    # 3b. Package manager install folders (Scoop, Chocolatey, winget). Missing folders are skipped.
    $scoopUser = if (-not [string]::IsNullOrWhiteSpace($env:SCOOP)) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
    $scoopGlobal = if (-not [string]::IsNullOrWhiteSpace($env:SCOOP_GLOBAL)) { $env:SCOOP_GLOBAL } elseif (-not [string]::IsNullOrWhiteSpace($env:ProgramData)) { Join-Path $env:ProgramData 'scoop' } else { $null }
    $chocoRoot = if (-not [string]::IsNullOrWhiteSpace($env:ChocolateyInstall)) { $env:ChocolateyInstall } elseif (-not [string]::IsNullOrWhiteSpace($env:ProgramData)) { Join-Path $env:ProgramData 'chocolatey' } else { $null }
    $pkgDirs = @(
        (Join-Path $scoopUser 'apps'),
        $(if ($null -ne $scoopGlobal) { Join-Path $scoopGlobal 'apps' } else { $null }),
        $(if ($null -ne $chocoRoot) { Join-Path $chocoRoot 'lib' } else { $null }),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links')
    )
    foreach ($pdir in $pkgDirs) {
        if ([string]::IsNullOrWhiteSpace($pdir)) { continue }
        $pdirExists = $false
        try {
            $pdirExists = Test-Path -LiteralPath $pdir -ErrorAction Stop
        } catch {
            $criticalFailures++
            $warnings.Add("Could not inspect package folder: $pdir")
            continue
        }
        if (-not $pdirExists) { continue }
        try {
            foreach ($entry in @(Get-ChildItem -LiteralPath $pdir -Force -ErrorAction Stop)) {
                if ($entry.Name -match $escapedName) {
                    $foundMatches.Add([PSCustomObject]@{ Source = 'PackageManager'; Detail = $entry.FullName })
                }
            }
        } catch {
            $criticalFailures++
            $warnings.Add("Could not inspect package folder: $pdir")
        }
    }

    # 4. CLI PATH check
    try {
        $cmdMatch = @(Get-Command -Name $trimmedName -ErrorAction SilentlyContinue)
        foreach ($cm in $cmdMatch) {
            $src = if ($cm.PSObject.Properties['Source'] -and $cm.Source) { $cm.Source } else { $cm.Name }
            $foundMatches.Add([PSCustomObject]@{ Source = 'CLI'; Detail = $src })
        }
    } catch {
        $criticalFailures++
        $warnings.Add("Could not check CLI PATH for $trimmedName")
    }

    # 5. Running processes
    try {
        $procs = @(Get-Process -ErrorAction Stop | Where-Object { $_.ProcessName -match $escapedName })
        foreach ($p in $procs) {
            $foundMatches.Add([PSCustomObject]@{ Source = 'Process'; Detail = ("{0} (PID {1})" -f $p.ProcessName, $p.Id) })
        }
    } catch {
        $criticalFailures++
        $warnings.Add("Could not query running processes")
    }

    # 6. Windows Services
    try {
        $svcs = @(Get-Service -ErrorAction Stop | Where-Object { $_.Name -match $escapedName -or $_.DisplayName -match $escapedName })
        foreach ($s in $svcs) {
            $foundMatches.Add([PSCustomObject]@{ Source = 'Service'; Detail = ("{0} ({1}, {2})" -f $s.Name, $s.DisplayName, $s.Status) })
        }
    } catch {
        $criticalFailures++
        $warnings.Add("Could not query Windows services")
    }

    $verdict = 'NOT_FOUND'
    if ($foundMatches.Count -gt 0) {
        $verdict = 'INSTALLED'
    } elseif ($criticalFailures -gt 0 -or $warnings.Count -gt 0) {
        $verdict = 'AMBIGUOUS'
    }

    $result = [PSCustomObject]@{
        Name     = $trimmedName
        Id       = $trimmedId
        Verdict  = $verdict
        Matches  = $foundMatches.ToArray()
        Warnings = $warnings.ToArray()
    }

    if ($Json) {
        $result | ConvertTo-Json -Depth 5
        return
    }

    Write-Output "=== CheckApp: $trimmedName ==="
    Write-Output "Verdict : $verdict"
    if ($foundMatches.Count -gt 0) {
        Write-Output "Matches :"
        foreach ($m in $foundMatches) {
            Write-Output ("  - [{0}] {1}" -f $m.Source, $m.Detail)
        }
    } else {
        Write-Output "Matches : none"
    }
    if ($warnings.Count -gt 0) {
        Write-Output "Warnings:"
        foreach ($w in $warnings) {
            Write-Output ("  - {0}" -f $w)
        }
    }
}

function Get-NormalizedStem {
    param([string]$FileName)
    $stem = [IO.Path]::GetFileNameWithoutExtension($FileName).ToLowerInvariant()
    # Strip common trailing version/copy markers: " (1)", "-copy", "_final", "-v2", " copy"
    $norm = [Regex]::Replace($stem, '(\s*\(\d+\)|\s*[-_\s](copy|final|rev\d*|v\d+|backup|old|new|draft|edited|\d{4}[-_]?\d{2}[-_]?\d{2}))+$', '')
    return $norm.Trim()
}

function Invoke-DuplicatesAction {
    param(
        [string]$TargetPath,
        [double]$MinMB,
        [int]$FileCap
    )

    if ([string]::IsNullOrWhiteSpace($TargetPath)) {
        Exit-CleanError "Duplicates requires an existing -Path."
    }

    $pathExists = $false
    try {
        $pathExists = Test-Path -LiteralPath $TargetPath -ErrorAction Stop
    } catch {
        Exit-CleanError "Invalid path: '$TargetPath' ($($_.Exception.Message))"
    }
    if (-not $pathExists) {
        Exit-CleanError "Duplicates requires an existing -Path. Not found: '$TargetPath'"
    }

    if ($MinMB -lt 0) {
        Exit-CleanError "Parameter -MinSizeMB must be >= 0."
    }

    try {
        $rootInfo = Get-Item -LiteralPath $TargetPath -Force -ErrorAction Stop
    } catch {
        Exit-CleanError "Cannot inspect path: '$TargetPath' ($($_.Exception.Message))"
    }
    if (-not $rootInfo.PSIsContainer) {
        Exit-CleanError "Duplicates -Path must be a directory: $TargetPath"
    }

    $minBytes = [int64][Math]::Floor($MinMB * 1048576.0)
    $collected = New-Object 'System.Collections.Generic.List[IO.FileInfo]'
    $stack = New-Object 'System.Collections.Generic.Stack[IO.DirectoryInfo]'
    $stack.Push([IO.DirectoryInfo]$rootInfo)

    while ($stack.Count -gt 0 -and $collected.Count -lt $FileCap) {
        $current = $stack.Pop()
        try {
            foreach ($f in $current.GetFiles()) {
                if (Test-IsSkippedFile $f) {
                    continue
                }
                if ($f.Length -ge $minBytes) {
                    $collected.Add($f)
                    if ($collected.Count -ge $FileCap) { break }
                }
            }
        } catch {
            # Skip unreadable folder
        }

        if ($collected.Count -ge $FileCap) { break }

        try {
            foreach ($d in $current.GetDirectories()) {
                if (-not (Test-IsReparsePoint $d)) {
                    $stack.Push($d)
                }
            }
        } catch {
            # Skip unreadable folder
        }
    }

    # Group by identical file size first, then SHA-256 hash collisions
    $bySize = @{}
    foreach ($f in $collected) {
        $k = $f.Length
        if (-not $bySize.ContainsKey($k)) {
            $bySize[$k] = New-Object 'System.Collections.Generic.List[IO.FileInfo]'
        }
        $bySize[$k].Add($f)
    }

    $exactGroups = New-Object 'System.Collections.Generic.List[object]'
    $exactPathSet = @{}

    foreach ($sizeKey in $bySize.Keys) {
        $candidates = $bySize[$sizeKey]
        if ($candidates.Count -lt 2) { continue }

        $byHash = @{}
        foreach ($file in $candidates) {
            try {
                $h = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                if (-not $byHash.ContainsKey($h)) {
                    $byHash[$h] = New-Object 'System.Collections.Generic.List[IO.FileInfo]'
                }
                $byHash[$h].Add($file)
            } catch {
                # Skip locked/unreadable file
            }
        }

        foreach ($hashKey in $byHash.Keys) {
            $grp = $byHash[$hashKey]
            if ($grp.Count -lt 2) { continue }

            $fileList = New-Object 'System.Collections.Generic.List[object]'
            foreach ($gf in ($grp | Sort-Object FullName)) {
                $exactPathSet[$gf.FullName] = $hashKey
                $fileList.Add([PSCustomObject]@{
                    Path          = $gf.FullName
                    LastWriteTime = $gf.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
                })
            }

            $exactGroups.Add([PSCustomObject]@{
                Hash      = $hashKey
                SizeBytes = [int64]$sizeKey
                Files     = $fileList.ToArray()
            })
        }
    }

    $sortedExact = @($exactGroups | Sort-Object -Property SizeBytes -Descending)

    # Find similar-name files with different contents (same extension & normalized stem, not same exact hash)
    $byStemExt = @{}
    foreach ($f in $collected) {
        $norm = Get-NormalizedStem -FileName $f.Name
        if ($norm.Length -lt 2) { continue }
        $key = ($norm + '|' + $f.Extension.ToLowerInvariant())
        if (-not $byStemExt.ContainsKey($key)) {
            $byStemExt[$key] = New-Object 'System.Collections.Generic.List[IO.FileInfo]'
        }
        $byStemExt[$key].Add($f)
    }

    $similarPairs = New-Object 'System.Collections.Generic.List[object]'
    $maxSimilarPairs = 200
    $maxGroupForPairs = 25
    $similarTruncated = $false
    foreach ($k in $byStemExt.Keys) {
        if ($similarPairs.Count -ge $maxSimilarPairs) {
            $similarTruncated = $true
            break
        }
        $groupFiles = @($byStemExt[$k] | Sort-Object FullName)
        if ($groupFiles.Count -lt 2) { continue }
        if ($groupFiles.Count -gt $maxGroupForPairs) {
            $similarTruncated = $true
            $groupFiles = @($groupFiles | Select-Object -First $maxGroupForPairs)
        }

        for ($i = 0; $i -lt $groupFiles.Count; $i++) {
            if ($similarPairs.Count -ge $maxSimilarPairs) {
                $similarTruncated = $true
                break
            }
            for ($j = $i + 1; $j -lt $groupFiles.Count; $j++) {
                if ($similarPairs.Count -ge $maxSimilarPairs) {
                    $similarTruncated = $true
                    break
                }
                $fa = $groupFiles[$i]
                $fb = $groupFiles[$j]

                # Exclude pairs already proven byte-identical
                if ($exactPathSet.ContainsKey($fa.FullName) -and $exactPathSet.ContainsKey($fb.FullName) -and
                    $exactPathSet[$fa.FullName] -eq $exactPathSet[$fb.FullName]) {
                    continue
                }

                $similarPairs.Add([PSCustomObject]@{
                    NameA          = $fa.Name
                    PathA          = $fa.FullName
                    SizeA          = [int64]$fa.Length
                    LastWriteTimeA = $fa.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
                    NameB          = $fb.Name
                    PathB          = $fb.FullName
                    SizeB          = [int64]$fb.Length
                    LastWriteTimeB = $fb.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
                })
            }
        }
    }

    $fileCapReached = ($collected.Count -ge $FileCap)

    $result = [PSCustomObject]@{
        RootPath              = $rootInfo.FullName
        MinSizeMB             = $MinMB
        ScannedFiles          = $collected.Count
        FileCapReached        = $fileCapReached
        ExactGroups           = $sortedExact
        SimilarNamePairs      = $similarPairs.ToArray()
        SimilarPairsTruncated = $similarTruncated
    }

    if ($Json) {
        $result | ConvertTo-Json -Depth 6
        return
    }

    Write-Output ("=== Duplicates: {0} (min {1} MB, scanned {2} files) ===" -f $result.RootPath, $MinMB, $result.ScannedFiles)
    if ($fileCapReached) {
        Write-Output ("Note: stopped at {0} files (-MaxFiles), so results may be incomplete. Narrow -Path or raise -MaxFiles." -f $FileCap)
    }
    Write-Output ("Exact SHA-256 duplicate groups: {0}" -f $sortedExact.Count)
    foreach ($g in $sortedExact) {
        Write-Output ("  Hash {0} ({1}):" -f $g.Hash.Substring(0, 12), (Format-HumanSize $g.SizeBytes))
        foreach ($f in $g.Files) {
            Write-Output ("    - {0}  [{1}]" -f $f.Path, $f.LastWriteTime)
        }
    }
    Write-Output ("Similar-name non-identical pairs (user must choose): {0}" -f $similarPairs.Count)
    foreach ($p in $similarPairs) {
        Write-Output ("  - {0} ({1}, {2})  vs  {3} ({4}, {5})" -f $p.PathA, (Format-HumanSize $p.SizeA), $p.LastWriteTimeA, $p.PathB, (Format-HumanSize $p.SizeB), $p.LastWriteTimeB)
    }
}

switch ($Action) {
    'Baseline'   { Invoke-BaselineAction -DriveInput $Drive }
    'Measure'    { Invoke-MeasureAction -TargetPath $Path -Limit $Top }
    'CheckApp'   { Invoke-CheckAppAction -AppName $Name -AppId $Id }
    'Duplicates' { Invoke-DuplicatesAction -TargetPath $Path -MinMB $MinSizeMB -FileCap $MaxFiles }
}
