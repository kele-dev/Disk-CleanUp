# Integration tests for skills/win-cleanup/scripts/audit.ps1
# Compatible with Windows PowerShell 5.1+ and PowerShell 7+
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$AuditScript = Join-Path $RepoRoot 'skills\win-cleanup\scripts\audit.ps1'

$script:Passed = 0
$script:Failed = 0
$script:Skipped = 0

function Invoke-Audit {
    param(
        [string[]]$Arguments
    )

    if (-not (Test-Path -LiteralPath $AuditScript)) {
        return [PSCustomObject]@{
            ExitCode = -1
            StdOut   = ''
            StdErr   = "Script not found: $AuditScript"
        }
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $quotedArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $AuditScript + '"'))
    foreach ($a in $Arguments) {
        if ($a -match '\s') {
            $quotedArgs += ('"' + $a.Replace('"', '\"') + '"')
        } else {
            $quotedArgs += $a
        }
    }
    $psi.Arguments = ($quotedArgs -join ' ')
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()

    return [PSCustomObject]@{
        ExitCode = $proc.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )
    if (-not $Condition) {
        throw "Assertion failed: $Message"
    }
}

# Ends the current check as skipped; it counts as neither passed nor failed
function Skip-TestCase {
    param([string]$Reason)
    throw "SKIP: $Reason"
}

function Run-TestCase {
    param(
        [string]$Name,
        [scriptblock]$Body
    )
    try {
        & $Body
        $script:Passed++
        Write-Output "PASS: $Name"
    } catch {
        $message = $_.Exception.Message
        if ($message.StartsWith('SKIP: ', [StringComparison]::Ordinal)) {
            $script:Skipped++
            Write-Output "SKIP: $Name — $($message.Substring(6))"
        } else {
            $script:Failed++
            Write-Output "FAIL: $Name — $message"
        }
    }
}

$TempRoot = Join-Path ([IO.Path]::GetTempPath()) ("disk-cleanup-test-" + [Guid]::NewGuid().ToString('N'))
$JunctionPath = $null

try {
    [void][IO.Directory]::CreateDirectory($TempRoot)

    # Measure fixture with spaces and PowerShell wildcard characters [ ]
    $MeasureRoot = Join-Path $TempRoot 'measure-fixture'
    $BigDir = Join-Path $MeasureRoot 'Big Folder [1]'
    $MedDir = Join-Path $MeasureRoot 'Medium Folder'
    $SmallDir = Join-Path $MeasureRoot 'Small Folder'
    [void][IO.Directory]::CreateDirectory($BigDir)
    [void][IO.Directory]::CreateDirectory($MedDir)
    [void][IO.Directory]::CreateDirectory($SmallDir)

    [IO.File]::WriteAllBytes((Join-Path $BigDir 'big.bin'), (New-Object byte[] 12288))
    [IO.File]::WriteAllBytes((Join-Path $MedDir 'med.bin'), (New-Object byte[] 6144))
    [IO.File]::WriteAllBytes((Join-Path $SmallDir 'small.bin'), (New-Object byte[] 1024))

    # Junction fixture
    $JunctionRoot = Join-Path $TempRoot 'junction-fixture'
    [void][IO.Directory]::CreateDirectory($JunctionRoot)
    [IO.File]::WriteAllBytes((Join-Path $JunctionRoot 'real.bin'), (New-Object byte[] 4096))
    $JunctionCandidate = Join-Path $JunctionRoot 'LinkToBig'
    try {
        $mkPsi = New-Object System.Diagnostics.ProcessStartInfo
        $mkPsi.FileName = 'cmd.exe'
        $mkPsi.Arguments = "/c mklink /J `"$JunctionCandidate`" `"$BigDir`""
        $mkPsi.RedirectStandardOutput = $true
        $mkPsi.RedirectStandardError = $true
        $mkPsi.UseShellExecute = $false
        $mkPsi.CreateNoWindow = $true
        $mkProc = New-Object System.Diagnostics.Process
        $mkProc.StartInfo = $mkPsi
        [void]$mkProc.Start()
        [void]$mkProc.StandardOutput.ReadToEnd()
        [void]$mkProc.StandardError.ReadToEnd()
        $mkProc.WaitForExit()
        if ($mkProc.ExitCode -eq 0 -and (Test-Path -LiteralPath $JunctionCandidate)) {
            $JunctionPath = $JunctionCandidate
        }
    } catch {
        $JunctionPath = $null
    }

    # Duplicates fixture
    $DupRoot = Join-Path $TempRoot 'dup-fixture'
    $DupSub = Join-Path $DupRoot 'sub [1]'
    [void][IO.Directory]::CreateDirectory($DupSub)

    $contentA = New-Object byte[] 2048
    for ($i = 0; $i -lt $contentA.Length; $i++) { $contentA[$i] = [byte](($i * 13 + 7) % 251) }
    $contentB = New-Object byte[] 2048
    for ($i = 0; $i -lt $contentB.Length; $i++) { $contentB[$i] = [byte](($i * 17 + 3) % 251) }
    $contentC = New-Object byte[] 2060
    for ($i = 0; $i -lt $contentC.Length; $i++) { $contentC[$i] = [byte](($i * 19 + 5) % 251) }

    [IO.File]::WriteAllBytes((Join-Path $DupRoot 'doc.txt'), $contentA)
    [IO.File]::WriteAllBytes((Join-Path $DupSub 'doc-copy.txt'), $contentA)
    [IO.File]::WriteAllBytes((Join-Path $DupRoot 'report.txt'), $contentB)
    [IO.File]::WriteAllBytes((Join-Path $DupRoot 'report-final.txt'), $contentC)
    [IO.File]::WriteAllBytes((Join-Path $DupRoot 'tiny.txt'), (New-Object byte[] 100))

    $EmptyDir = Join-Path $TempRoot 'empty-fixture'
    [void][IO.Directory]::CreateDirectory($EmptyDir)

    # Find an unused drive letter for negative Baseline test
    $usedDrives = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
    $unusedDrive = $null
    foreach ($letter in @('Z','Y','X','W','V','U','T','S','R','Q','P','O','N','M')) {
        if ($usedDrives -notcontains $letter) {
            $unusedDrive = $letter
            break
        }
    }

    # 1. Baseline JSON on C:
    Run-TestCase 'Baseline -Drive C -Json returns valid GiB and decimal GB metrics' {
        $res = Invoke-Audit @('-Action', 'Baseline', '-Drive', 'C', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        Assert-True ($obj.Drive -eq 'C') "Expected Drive C, got $($obj.Drive)"
        Assert-True ([double]$obj.TotalGiB -gt 0) "Expected TotalGiB > 0"
        Assert-True ([double]$obj.FreeGiB -ge 0) "Expected FreeGiB >= 0"
        Assert-True ([double]$obj.TotalGB -gt [double]$obj.TotalGiB) "Expected decimal TotalGB > binary TotalGiB"
        Assert-True ([double]$obj.FreeGB -ge [double]$obj.FreeGiB) "Expected decimal FreeGB >= binary FreeGiB"
    }

    # 2. Baseline text on C:
    Run-TestCase 'Baseline -Drive C text output includes GiB and GB units' {
        $res = Invoke-Audit @('-Action', 'Baseline', '-Drive', 'C')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        Assert-True ($res.StdOut -match 'GiB') "Expected GiB in output"
        Assert-True ($res.StdOut -match '\bGB\b') "Expected GB in output"
    }

    # 3. Baseline invalid drive
    Run-TestCase 'Baseline with unused drive exits non-zero cleanly without stack trace' {
        Assert-True ($null -ne $unusedDrive) "No unused drive letter available"
        $res = Invoke-Audit @('-Action', 'Baseline', '-Drive', $unusedDrive)
        Assert-True ($res.ExitCode -gt 0) "Expected positive non-zero exit code for unused drive $unusedDrive, got $($res.ExitCode)"
        $combined = $res.StdOut + "`n" + $res.StdErr
        Assert-True ($combined -notmatch 'At line:') "Expected no raw PowerShell stack trace, got: $combined"
    }

    # 4. Measure fixture with spaces and brackets [ ] + Top
    Run-TestCase 'Measure handles spaces, brackets [ ], sorting, and -Top' {
        $res = Invoke-Audit @('-Action', 'Measure', '-Path', $MeasureRoot, '-Top', '2', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        $items = @($obj.Items)
        Assert-True ($items.Count -eq 2) "Expected 2 items, got $($items.Count)"
        Assert-True ($items[0].Path.EndsWith('Big Folder [1]')) "Expected first item Big Folder [1], got $($items[0].Path)"
        Assert-True ([int64]$items[0].Bytes -eq 12288) "Expected 12288 bytes, got $($items[0].Bytes)"
        Assert-True ($items[1].Path.EndsWith('Medium Folder')) "Expected second item Medium Folder, got $($items[1].Path)"
        Assert-True ([int64]$items[1].Bytes -eq 6144) "Expected 6144 bytes, got $($items[1].Bytes)"
    }

    # 5. Measure junction / reparse point safety
    Run-TestCase 'Measure skips reparse points / junctions without double-counting' {
        if ($null -eq $JunctionPath) {
            $res = Invoke-Audit @('-Action', 'Measure', '-Path', $JunctionRoot, '-Json')
            Assert-True ($res.ExitCode -eq 0) "Expected exit 0"
            Skip-TestCase 'junction could not be created; only the non-junction measurement was checked'
        } else {
            $res = Invoke-Audit @('-Action', 'Measure', '-Path', $JunctionRoot, '-Json')
            Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
            $obj = $res.StdOut | ConvertFrom-Json
            $linkItem = @($obj.Items | Where-Object { $_.Path.EndsWith('LinkToBig') })
            if ($linkItem.Count -gt 0) {
                Assert-True ([int64]$linkItem[0].Bytes -eq 0) "Expected junction LinkToBig bytes to be 0 (not followed), got $($linkItem[0].Bytes)"
            }
            $realItem = @($obj.Items | Where-Object { $_.Path.EndsWith('real.bin') })
            Assert-True ($realItem.Count -eq 1 -and [int64]$realItem[0].Bytes -eq 4096) "Expected real.bin 4096 bytes"
        }
    }

    # 6. Measure missing path & illegal path characters
    Run-TestCase 'Measure with missing path or illegal characters exits non-zero cleanly' {
        $missing = Join-Path $TempRoot 'does-not-exist-xyz'
        $res = Invoke-Audit @('-Action', 'Measure', '-Path', $missing)
        Assert-True ($res.ExitCode -gt 0) "Expected positive non-zero exit code, got $($res.ExitCode)"
        $combined = $res.StdOut + "`n" + $res.StdErr
        Assert-True ($combined -notmatch 'At line:') "Expected no raw stack trace, got: $combined"

        $resBad = Invoke-Audit @('-Action', 'Measure', '-Path', 'C:\bad|path')
        Assert-True ($resBad.ExitCode -gt 0) "Expected positive non-zero exit code for illegal path, got $($resBad.ExitCode)"
        $combinedBad = $resBad.StdOut + "`n" + $resBad.StdErr
        Assert-True ($combinedBad -notmatch 'At line:') "Expected no raw stack trace for illegal path, got: $combinedBad"
    }

    # 7. CheckApp installed binary
    Run-TestCase 'CheckApp reports INSTALLED for powershell' {
        $res = Invoke-Audit @('-Action', 'CheckApp', '-Name', 'powershell', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        Assert-True ($obj.Verdict -eq 'INSTALLED') "Expected INSTALLED, got $($obj.Verdict)"
        Assert-True (@($obj.Matches).Count -ge 1) "Expected at least 1 match"
    }

    # 8. CheckApp nonexistent app (independent critical-source probe: HKLM Uninstall + Appx)
    Run-TestCase 'CheckApp reports NOT_FOUND (or fail-closed AMBIGUOUS when restricted) for nonexistent app' {
        $res = Invoke-Audit @('-Action', 'CheckApp', '-Name', '__NonExistentApp_9f8a7b6c__', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        Assert-True (@($obj.Matches).Count -eq 0) "Expected 0 matches"

        $criticalReadable = $true
        try {
            [void](Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction Stop)
        } catch {
            $criticalReadable = $false
        }
        if ($criticalReadable) {
            $appxCmd = Get-Command -Name 'Get-AppxPackage' -ErrorAction SilentlyContinue
            if ($null -ne $appxCmd) {
                try {
                    [void](Get-AppxPackage -ErrorAction Stop)
                } catch {
                    $criticalReadable = $false
                }
            }
        }

        if ($criticalReadable) {
            Assert-True ($obj.Verdict -eq 'NOT_FOUND') "Expected NOT_FOUND when critical sources are readable, got $($obj.Verdict). Warnings: $(@($obj.Warnings) -join '; ')"
        } else {
            Assert-True ($obj.Verdict -eq 'AMBIGUOUS') "Expected fail-closed AMBIGUOUS when critical sources are restricted, got $($obj.Verdict). Warnings: $(@($obj.Warnings) -join '; ')"
            Assert-True (@($obj.Warnings).Count -ge 1) "Expected warnings explaining restricted install sources"
        }
    }

    # 9. CheckApp short or wildcard name -> AMBIGUOUS
    Run-TestCase 'CheckApp reports AMBIGUOUS for short or wildcard names' {
        $resShort = Invoke-Audit @('-Action', 'CheckApp', '-Name', 'ab', '-Json')
        Assert-True ($resShort.ExitCode -eq 0) "Expected exit 0 for short name"
        $objShort = $resShort.StdOut | ConvertFrom-Json
        Assert-True ($objShort.Verdict -eq 'AMBIGUOUS') "Expected AMBIGUOUS for 'ab', got $($objShort.Verdict)"

        $resWild = Invoke-Audit @('-Action', 'CheckApp', '-Name', 'App*', '-Json')
        Assert-True ($resWild.ExitCode -eq 0) "Expected exit 0 for wildcard name"
        $objWild = $resWild.StdOut | ConvertFrom-Json
        Assert-True ($objWild.Verdict -eq 'AMBIGUOUS') "Expected AMBIGUOUS for 'App*', got $($objWild.Verdict)"

        $resBracket = Invoke-Audit @('-Action', 'CheckApp', '-Name', 'App[1]', '-Json')
        Assert-True ($resBracket.ExitCode -eq 0) "Expected exit 0 for bracket wildcard name"
        $objBracket = $resBracket.StdOut | ConvertFrom-Json
        Assert-True ($objBracket.Verdict -eq 'AMBIGUOUS') "Expected AMBIGUOUS for 'App[1]', got $($objBracket.Verdict)"

        $resIdWild = Invoke-Audit @('-Action', 'CheckApp', '-Name', 'ValidApp', '-Id', 'com.test*', '-Json')
        Assert-True ($resIdWild.ExitCode -eq 0) "Expected exit 0 for wildcard Id"
        $objIdWild = $resIdWild.StdOut | ConvertFrom-Json
        Assert-True ($objIdWild.Verdict -eq 'AMBIGUOUS') "Expected AMBIGUOUS for Id 'com.test*', got $($objIdWild.Verdict)"
    }

    # 10. Duplicates exact SHA-256 vs similar names vs threshold
    Run-TestCase 'Duplicates separates exact SHA-256 matches from similar-name files and respects MinSizeMB' {
        $res = Invoke-Audit @('-Action', 'Duplicates', '-Path', $DupRoot, '-MinSizeMB', '0.001', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        $exact = @($obj.ExactGroups)
        Assert-True ($exact.Count -eq 1) "Expected 1 exact duplicate group, got $($exact.Count)"
        Assert-True ($exact[0].Hash -match '^[0-9A-Fa-f]{64}$') "Expected 64-char SHA-256 hash, got $($exact[0].Hash)"
        Assert-True (@($exact[0].Files).Count -eq 2) "Expected 2 files in exact group, got $(@($exact[0].Files).Count)"
        Assert-True ([int64]$exact[0].SizeBytes -eq 2048) "Expected SizeBytes 2048, got $($exact[0].SizeBytes)"

        $similar = @($obj.SimilarNamePairs)
        Assert-True ($similar.Count -ge 1) "Expected at least 1 similar-name pair for report.txt / report-final.txt"
        $foundReportPair = @($similar | Where-Object {
            ($_.NameA -eq 'report.txt' -and $_.NameB -eq 'report-final.txt') -or
            ($_.NameB -eq 'report.txt' -and $_.NameA -eq 'report-final.txt')
        })
        Assert-True ($foundReportPair.Count -eq 1) "Expected similar-name pair (report.txt, report-final.txt)"

        # Verify tiny.txt (100 bytes < 0.001 MB = 1048 bytes) was excluded
        Assert-True ([int]$obj.ScannedFiles -eq 4) "Expected 4 scanned files above threshold, got $($obj.ScannedFiles)"
        Assert-True ($obj.FileCapReached -eq $false) "Expected FileCapReached false for 4 files under the default cap"
    }

    # 10b. Duplicates reports when -MaxFiles stops the scan early
    Run-TestCase 'Duplicates sets FileCapReached when -MaxFiles is hit' {
        $res = Invoke-Audit @('-Action', 'Duplicates', '-Path', $DupRoot, '-MinSizeMB', '0.001', '-MaxFiles', '2', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        Assert-True ([int]$obj.ScannedFiles -eq 2) "Expected 2 scanned files, got $($obj.ScannedFiles)"
        Assert-True ($obj.FileCapReached -eq $true) "Expected FileCapReached true"
    }

    # 11. Duplicates on empty directory
    Run-TestCase 'Duplicates handles empty directory cleanly in JSON mode' {
        $res = Invoke-Audit @('-Action', 'Duplicates', '-Path', $EmptyDir, '-MinSizeMB', '0', '-Json')
        Assert-True ($res.ExitCode -eq 0) "Expected exit 0, got $($res.ExitCode). StdErr: $($res.StdErr)"
        $obj = $res.StdOut | ConvertFrom-Json
        Assert-True (@($obj.ExactGroups).Count -eq 0) "Expected 0 exact groups"
        Assert-True (@($obj.SimilarNamePairs).Count -eq 0) "Expected 0 similar pairs"
        Assert-True ([int]$obj.ScannedFiles -eq 0) "Expected 0 scanned files"
    }

    # 12. Duplicates illegal path characters exit cleanly without stack trace
    Run-TestCase 'Duplicates with illegal path characters exits non-zero cleanly' {
        $resBad = Invoke-Audit @('-Action', 'Duplicates', '-Path', 'C:\bad|path')
        Assert-True ($resBad.ExitCode -gt 0) "Expected positive non-zero exit code, got $($resBad.ExitCode)"
        $combinedBad = $resBad.StdOut + "`n" + $resBad.StdErr
        Assert-True ($combinedBad -notmatch 'At line:') "Expected no raw stack trace for illegal path, got: $combinedBad"
    }

    # 13. Duplicates caps SimilarNamePairs to prevent O(n^2) explosion on large dated folders
    Run-TestCase 'Duplicates caps SimilarNamePairs on large same-stem series' {
        $SeriesDir = Join-Path $TempRoot 'series-fixture'
        [void][IO.Directory]::CreateDirectory($SeriesDir)
        for ($n = 1; $n -le 30; $n++) {
            $fname = ("photo ({0}).txt" -f $n)
            $bytes = [Text.Encoding]::UTF8.GetBytes(("unique-content-number-{0}-padding" -f $n) * 40)
            [IO.File]::WriteAllBytes((Join-Path $SeriesDir $fname), $bytes)
        }
        $resSeries = Invoke-Audit @('-Action', 'Duplicates', '-Path', $SeriesDir, '-MinSizeMB', '0', '-Json')
        Assert-True ($resSeries.ExitCode -eq 0) "Expected exit 0, got $($resSeries.ExitCode). StdErr: $($resSeries.StdErr)"
        $objSeries = $resSeries.StdOut | ConvertFrom-Json
        Assert-True (@($objSeries.SimilarNamePairs).Count -le 200) "Expected SimilarNamePairs to be capped <= 200, got $(@($objSeries.SimilarNamePairs).Count)"
    }

    # 14. Measure and Duplicates skip Offline / cloud-only files without hashing or counting local bytes
    Run-TestCase 'Measure and Duplicates skip Offline cloud-only files' {
        $CloudDir = Join-Path $TempRoot 'cloud-fixture'
        [void][IO.Directory]::CreateDirectory($CloudDir)
        $localFile = Join-Path $CloudDir 'local.bin'
        $offlineFile = Join-Path $CloudDir 'cloud-only.bin'
        $payload = New-Object byte[] 2048
        for ($i = 0; $i -lt $payload.Length; $i++) { $payload[$i] = [byte](($i * 11 + 3) % 251) }
        [IO.File]::WriteAllBytes($localFile, $payload)
        [IO.File]::WriteAllBytes($offlineFile, $payload)
        try {
            $fi = New-Object IO.FileInfo $offlineFile
            $fi.Attributes = $fi.Attributes -bor [IO.FileAttributes]::Offline

            $resM = Invoke-Audit @('-Action', 'Measure', '-Path', $CloudDir, '-Json')
            Assert-True ($resM.ExitCode -eq 0) "Expected Measure exit 0, got $($resM.ExitCode). StdErr: $($resM.StdErr)"
            $objM = $resM.StdOut | ConvertFrom-Json
            Assert-True ([int]$objM.SkippedCount -ge 1) "Expected SkippedCount >= 1 for Offline file, got $($objM.SkippedCount)"
            $cloudEntry = @($objM.Items | Where-Object { $_.Path.EndsWith('cloud-only.bin') })
            Assert-True ($cloudEntry.Count -eq 1 -and [int64]$cloudEntry[0].Bytes -eq 0) "Expected cloud-only.bin bytes to be 0"

            $resD = Invoke-Audit @('-Action', 'Duplicates', '-Path', $CloudDir, '-MinSizeMB', '0.001', '-Json')
            Assert-True ($resD.ExitCode -eq 0) "Expected Duplicates exit 0, got $($resD.ExitCode). StdErr: $($resD.StdErr)"
            $objD = $resD.StdOut | ConvertFrom-Json
            Assert-True ([int]$objD.ScannedFiles -eq 1) "Expected ScannedFiles 1 (Offline file skipped), got $($objD.ScannedFiles)"
            Assert-True (@($objD.ExactGroups).Count -eq 0) "Expected 0 ExactGroups when duplicate is Offline"
        } finally {
            if (Test-Path -LiteralPath $offlineFile) {
                try { [IO.File]::SetAttributes($offlineFile, [IO.FileAttributes]::Normal) } catch { }
            }
        }
    }

    # 15. Measure handles restricted/ACL-denied subfolder cleanly without unhandled UnauthorizedAccessException
    Run-TestCase 'Measure skips ACL-denied subfolder without unhandled exception' {
        $AclParent = Join-Path $TempRoot 'acl-fixture'
        $AclDenied = Join-Path $AclParent 'denied-sub'
        [void][IO.Directory]::CreateDirectory($AclDenied)
        [IO.File]::WriteAllBytes((Join-Path $AclParent 'ok.bin'), (New-Object byte[] 1024))
        [IO.File]::WriteAllBytes((Join-Path $AclDenied 'secret.bin'), (New-Object byte[] 2048))

        $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $denyRule = New-Object Security.AccessControl.FileSystemAccessRule(
            $currentUser,
            [Security.AccessControl.FileSystemRights]::ReadAndExecute,
            ([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),
            [Security.AccessControl.PropagationFlags]::None,
            [Security.AccessControl.AccessControlType]::Deny
        )
        $origAcl = Get-Acl -LiteralPath $AclDenied
        $denyApplied = $false
        try {
            $newAcl = Get-Acl -LiteralPath $AclDenied
            $newAcl.AddAccessRule($denyRule)
            Set-Acl -LiteralPath $AclDenied -AclObject $newAcl
            $denyApplied = $true

            $resAcl = Invoke-Audit @('-Action', 'Measure', '-Path', $AclParent, '-Json')
            Assert-True ($resAcl.ExitCode -eq 0) "Expected exit 0 on ACL-denied subfolder, got $($resAcl.ExitCode). StdErr: $($resAcl.StdErr)"
            $combinedAcl = $resAcl.StdOut + "`n" + $resAcl.StdErr
            Assert-True ($combinedAcl -notmatch 'At line:') "Expected no raw stack trace, got: $combinedAcl"
            $objAcl = $resAcl.StdOut | ConvertFrom-Json
            Assert-True ([int]$objAcl.SkippedCount -ge 1) "Expected SkippedCount >= 1 for ACL-denied subfolder, got $($objAcl.SkippedCount)"
        } finally {
            if ($denyApplied) {
                try {
                    Set-Acl -LiteralPath $AclDenied -AclObject $origAcl
                } catch {
                    # Ensure explicit deny rule is stripped even if Set-Acl with full descriptor fails
                    try {
                        $restoreAcl = [IO.Directory]::GetAccessControl($AclDenied)
                        [void]$restoreAcl.RemoveAccessRuleSpecific($denyRule)
                        [IO.Directory]::SetAccessControl($AclDenied, $restoreAcl)
                    } catch { }
                }
            }
        }
    }

    # 16. The skill's delete rule: rmdir /s /q removes a folder without following a junction inside it
    Run-TestCase 'rmdir /s /q removes a folder but keeps the target of a junction inside it' {
        $DelRoot = Join-Path $TempRoot 'delete-fixture'
        $DelTarget = Join-Path $DelRoot 'Target Keep'
        $DelOuter = Join-Path $DelRoot 'Outer Cache'
        [void][IO.Directory]::CreateDirectory($DelTarget)
        [void][IO.Directory]::CreateDirectory($DelOuter)
        $keepFile = Join-Path $DelTarget 'keep.bin'
        [IO.File]::WriteAllBytes($keepFile, (New-Object byte[] 512))
        [IO.File]::WriteAllBytes((Join-Path $DelOuter 'cache.bin'), (New-Object byte[] 512))
        $innerLink = Join-Path $DelOuter 'LinkToTarget'

        $mk = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', 'mklink', '/J', ('"' + $innerLink + '"'), ('"' + $DelTarget + '"')) -NoNewWindow -Wait -PassThru -RedirectStandardOutput (Join-Path $TempRoot 'mklink.out') -RedirectStandardError (Join-Path $TempRoot 'mklink.err')
        if ($mk.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $innerLink)) {
            Skip-TestCase 'junction could not be created; delete rule not tested'
        }

        $rd = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', 'rmdir', '/s', '/q', ('"' + $DelOuter + '"')) -NoNewWindow -Wait -PassThru
        Assert-True ($rd.ExitCode -eq 0) "Expected rmdir exit 0, got $($rd.ExitCode)"
        Assert-True (-not (Test-Path -LiteralPath $DelOuter)) "Expected Outer Cache to be removed"
        Assert-True (Test-Path -LiteralPath $keepFile) "Expected the junction target file to survive rmdir /s /q"
    }
}
finally {
    if ($null -ne $JunctionPath -and (Test-Path -LiteralPath $JunctionPath)) {
        try { [IO.Directory]::Delete($JunctionPath, $false) } catch { }
    }
    if (Test-Path -LiteralPath $TempRoot) {
        try { [IO.Directory]::Delete($TempRoot, $true) } catch { }
    }
}

Write-Output ""
Write-Output "Summary: $script:Passed passed, $script:Failed failed, $script:Skipped skipped"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
