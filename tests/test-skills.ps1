# Structural, frontmatter, safety-guard, read-only, and syntax validator for Disk-CleanUp skills
# Compatible with Windows PowerShell 5.1+ and PowerShell 7+
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )
    if (-not $Condition) {
        throw "Assertion failed: $Message"
    }
}

function Run-Check {
    param(
        [string]$Name,
        [scriptblock]$Body
    )
    try {
        & $Body
        $script:Passed++
        Write-Output "PASS: $Name"
    } catch {
        $script:Failed++
        Write-Output "FAIL: $Name — $($_.Exception.Message)"
    }
}

function Test-Frontmatter {
    param(
        [string]$FilePath,
        [string]$ExpectedName,
        [string[]]$RequiredDescriptionTerms
    )
    Assert-True (Test-Path -LiteralPath $FilePath) "File missing: $FilePath"
    $raw = [IO.File]::ReadAllText($FilePath)
    Assert-True ($raw -match '(?s)^---\r?\n(.*?)\r?\n---') "Missing YAML frontmatter delimiters in $FilePath"
    $fm = $Matches[1]
    Assert-True ($fm -match ("(?m)^name:\s*" + [Regex]::Escape($ExpectedName) + "\s*$")) "Expected 'name: $ExpectedName' in $FilePath frontmatter"
    Assert-True ($fm -match '(?m)^description:\s*(.+)$') "Missing 'description:' in $FilePath frontmatter"
    $desc = $Matches[1].Trim()
    Assert-True ($desc.Length -ge 20) "Description too short in $FilePath"
    foreach ($term in $RequiredDescriptionTerms) {
        Assert-True ($desc -match [Regex]::Escape($term)) "Expected '$term' in $FilePath description"
    }
}

function Test-Guards {
    param(
        [string]$FilePath,
        [string[]]$RequiredSubstrings
    )
    Assert-True (Test-Path -LiteralPath $FilePath) "File missing: $FilePath"
    $raw = [IO.File]::ReadAllText($FilePath)
    foreach ($needle in $RequiredSubstrings) {
        Assert-True ($raw.IndexOf($needle, [StringComparison]::Ordinal) -ge 0) "Missing required guard '$needle' in $FilePath"
    }
}

function Find-BannedPowerShellCommands {
    param([string]$CodeText)
    $banned = @(
        'Remove-Item', 'Clear-RecycleBin', 'Set-Content', 'Out-File',
        'Add-Content', 'New-Item', 'Invoke-Expression', 'iex',
        'rm', 'del', 'rmdir', 'ri', 'ni', 'sc', 'mi', 'Move-Item', 'Copy-Item'
    )
    $parseErrors = $null
    $tokens = [System.Management.Automation.PSParser]::Tokenize($CodeText, [ref]$parseErrors)
    $hits = New-Object 'System.Collections.Generic.List[string]'
    foreach ($tok in $tokens) {
        if ($tok.Type -eq [System.Management.Automation.PSTokenType]::Command) {
            foreach ($b in $banned) {
                if ($tok.Content.Equals($b, [StringComparison]::OrdinalIgnoreCase)) {
                    $hits.Add(("{0} (line {1})" -f $tok.Content, $tok.StartLine))
                }
            }
        }
    }
    return $hits.ToArray()
}

function Find-BannedBashCommands {
    param([string]$CodeText)
    $bannedPatterns = @(
        '\brm\b',
        '\bunlink\b',
        '\brmdir\b',
        '\beval\b',
        '\btee\b',
        '\bmv\b',
        '\bcp\b',
        '\bchmod\b',
        '\bchown\b',
        '\bmktemp\b'
    )
    $hits = New-Object 'System.Collections.Generic.List[string]'
    # Replace multi-line single-quoted strings with newline-preserving placeholders
    $maskedText = [Regex]::Replace($CodeText, "(?s)'[^']*'", {
        param($m)
        $nlCount = ([Regex]::Matches($m.Value, "`n")).Count
        return ("''" + ("`n" * $nlCount))
    })
    $lines = $maskedText -split "`r?`n"
    $inHeredoc = $false
    $heredocTag = ''
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($inHeredoc) {
            if ($line.Trim() -eq $heredocTag) {
                $inHeredoc = $false
                $heredocTag = ''
            }
            continue
        }
        if ($line -match '^\s*#') { continue }
        if ($line -match "<<-?\s*'?([A-Za-z_][A-Za-z0-9_]*)'?") {
            $inHeredoc = $true
            $heredocTag = $Matches[1]
        }
        $codePart = [Regex]::Replace($line, '\s+#.*$', '')
        # Strip single- and double-quoted string literals before checking shell operators/commands
        $unquoted = [Regex]::Replace($codePart, "'[^']*'", "''")
        $unquoted = [Regex]::Replace($unquoted, '"(?:\\.|[^"\\])*"', '""')
        foreach ($pat in $bannedPatterns) {
            if ($unquoted -match $pat) {
                $hits.Add(("{0} (line {1})" -f $Matches[0], ($i + 1)))
            }
        }
        # Detect file-writing redirections outside /dev/null and fd duplications (>&2, 2>&1)
        $noNullRedir = $unquoted -replace '2?>/dev/null', '' -replace '\d*>&\d+', ''
        if ($noNullRedir -match '(?:^|\s)>{1,2}\s*[^&=\s]') {
            $hits.Add(("file-redirection (line {0})" -f ($i + 1)))
        }
    }
    return $hits.ToArray()
}

function Test-PowerShellSyntax {
    param([string]$FilePath)
    Assert-True (Test-Path -LiteralPath $FilePath) "File missing: $FilePath"
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($FilePath, [ref]$tokens, [ref]$errors)
    $errList = @($errors)
    Assert-True ($errList.Count -eq 0) ("PowerShell parse errors in {0}: {1}" -f $FilePath, (($errList | ForEach-Object { $_.Message }) -join '; '))
}

# --- Static checker self-tests (Review Focus #5) ---
Run-Check 'Static PowerShell read-only checker ignores comments and catches executable Remove-Item' {
    $safeComment = "# Never call Remove-Item or Clear-RecycleBin here`nWrite-Output 'ok'"
    $hitsSafe = @(Find-BannedPowerShellCommands -CodeText $safeComment)
    Assert-True ($hitsSafe.Count -eq 0) "Expected 0 hits on comment-only mention, got: $($hitsSafe -join ', ')"

    $badCode = "Write-Output 'hi'`nRemove-Item -LiteralPath 'C:\temp\x'"
    $hitsBad = @(Find-BannedPowerShellCommands -CodeText $badCode)
    Assert-True ($hitsBad.Count -ge 1) "Expected Remove-Item to be flagged, got 0 hits"
}

Run-Check 'Static Bash read-only checker ignores comments/strings and catches executable rm and file writes' {
    $safeComment = "# Never run rm -rf or eval here`nprintf 'usage: <name> >= 1\n' 2>/dev/null`nawk '`n  if (NR > 1) print 1`n'"
    $hitsSafe = @(Find-BannedBashCommands -CodeText $safeComment)
    Assert-True ($hitsSafe.Count -eq 0) "Expected 0 hits on safe bash snippet, got: $($hitsSafe -join ', ')"

    $badCode = "echo hi`nrm -rf /tmp/x"
    $hitsBad = @(Find-BannedBashCommands -CodeText $badCode)
    Assert-True ($hitsBad.Count -ge 1) "Expected rm to be flagged, got 0 hits"

    $badWrite = "echo hi > /tmp/out.txt"
    $hitsWrite = @(Find-BannedBashCommands -CodeText $badWrite)
    Assert-True ($hitsWrite.Count -ge 1) "Expected file redirection to be flagged, got 0 hits"
}

# --- Windows cleanup skill checks ---
$WinSkill = Join-Path $RepoRoot 'skills\win-cleanup\SKILL.md'
$WinAudit = Join-Path $RepoRoot 'skills\win-cleanup\scripts\audit.ps1'
$WinTest  = Join-Path $RepoRoot 'tests\test-win-audit.ps1'

Run-Check 'skills/win-cleanup files exist' {
    Assert-True (Test-Path -LiteralPath $WinSkill) "Missing $WinSkill"
    Assert-True (Test-Path -LiteralPath $WinAudit) "Missing $WinAudit"
}

Run-Check 'skills/win-cleanup/SKILL.md frontmatter is valid' {
    Test-Frontmatter -FilePath $WinSkill -ExpectedName 'win-cleanup' -RequiredDescriptionTerms @('Windows', '/win-cleanup')
}

Run-Check 'skills/win-cleanup/SKILL.md contains all required Windows safety guards' {
    Test-Guards -FilePath $WinSkill -RequiredSubstrings @(
        '-LiteralPath',
        'Never use a wildcard',
        'Recycle Bin',
        'pagefile.sys',
        'WinSxS',
        '*.vhdx',
        '.claude',
        '.codex',
        '.gemini',
        'Antigravity',
        'OneDrive',
        'huggingface',
        'ollama',
        'audit.ps1',
        '-ExecutionPolicy Bypass'
    )
}

Run-Check 'skills/win-cleanup/scripts/audit.ps1 is strictly read-only' {
    Assert-True (Test-Path -LiteralPath $WinAudit) "Missing $WinAudit"
    $code = [IO.File]::ReadAllText($WinAudit)
    $hits = @(Find-BannedPowerShellCommands -CodeText $code)
    Assert-True ($hits.Count -eq 0) "Banned destructive/write commands found in audit.ps1: $($hits -join ', ')"
}

Run-Check 'PowerShell AST syntax checks pass for audit.ps1 and test-win-audit.ps1' {
    Test-PowerShellSyntax -FilePath $WinAudit
    Test-PowerShellSyntax -FilePath $WinTest
}

# --- macOS cleanup skill migration & safety checks ---
$RootSkill = Join-Path $RepoRoot 'SKILL.md'
$MacSkill  = Join-Path $RepoRoot 'skills\mac-cleanup\SKILL.md'
$MacAudit  = Join-Path $RepoRoot 'skills\mac-cleanup\scripts\audit.sh'

Run-Check 'Root SKILL.md is removed and skills/mac-cleanup files exist' {
    Assert-True (-not (Test-Path -LiteralPath $RootSkill)) "Root SKILL.md should be removed to prevent duplicate skill discovery"
    Assert-True (Test-Path -LiteralPath $MacSkill) "Missing $MacSkill"
    Assert-True (Test-Path -LiteralPath $MacAudit) "Missing $MacAudit"
}

Run-Check 'skills/mac-cleanup/SKILL.md frontmatter is valid' {
    Test-Frontmatter -FilePath $MacSkill -ExpectedName 'mac-cleanup' -RequiredDescriptionTerms @('Mac', '/mac-cleanup')
}

Run-Check 'skills/mac-cleanup/SKILL.md preserves all Cycle 001 safety guards and audit.sh integration' {
    Test-Guards -FilePath $MacSkill -RequiredSubstrings @(
        'MobileSync',
        'Never use a wildcard',
        'empty it only when the user says so',
        '~/.codex',
        'com.apple.bird',
        'simctl delete unavailable',
        'tmutil listlocalsnapshots /',
        'audit.sh'
    )
}

Run-Check 'skills/mac-cleanup/scripts/audit.sh is strictly read-only and uses LF line endings' {
    Assert-True (Test-Path -LiteralPath $MacAudit) "Missing $MacAudit"
    $raw = [IO.File]::ReadAllText($MacAudit)
    Assert-True (-not $raw.Contains("`r`n")) "audit.sh must use LF line endings, not CRLF"
    $hits = @(Find-BannedBashCommands -CodeText $raw)
    Assert-True ($hits.Count -eq 0) "Banned destructive/write commands found in audit.sh: $($hits -join ', ')"
}

Run-Check 'skills/mac-cleanup/scripts/audit.sh passes bash -n syntax check (when runnable bash is available)' {
    Assert-True (Test-Path -LiteralPath $MacAudit) "Missing $MacAudit"
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath 'C:\Program Files\Git\bin\bash.exe') {
        $candidates.Add('C:\Program Files\Git\bin\bash.exe')
    }
    foreach ($cmd in @(Get-Command -Name 'bash' -All -ErrorAction SilentlyContinue)) {
        if ($cmd.Source -and ($candidates -notcontains $cmd.Source)) {
            $candidates.Add($cmd.Source)
        }
    }

    $workingBash = $null
    foreach ($cand in $candidates) {
        try {
            $probe = New-Object System.Diagnostics.ProcessStartInfo
            $probe.FileName = $cand
            $probe.Arguments = '-c "exit 0"'
            $probe.RedirectStandardOutput = $true
            $probe.RedirectStandardError = $true
            $probe.UseShellExecute = $false
            $probe.CreateNoWindow = $true
            $p = New-Object System.Diagnostics.Process
            $p.StartInfo = $probe
            [void]$p.Start()
            [void]$p.StandardOutput.ReadToEnd()
            [void]$p.StandardError.ReadToEnd()
            $p.WaitForExit()
            if ($p.ExitCode -eq 0) {
                $workingBash = $cand
                break
            }
        } catch {
            # Try next candidate
        }
    }

    if ($null -eq $workingBash) {
        Write-Output "INFO: no runnable bash interpreter available in this environment; skipping bash -n syntax check"
    } else {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $workingBash
        $psi.Arguments = ('-n "' + $MacAudit + '"')
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $err = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        Assert-True ($proc.ExitCode -eq 0) "bash -n failed (exit $($proc.ExitCode)): $err"
    }
}

# --- Documentation checks (README.md & docs/improvement/GOALS.md) ---
$ReadmePath = Join-Path $RepoRoot 'README.md'
$GoalsPath  = Join-Path $RepoRoot 'docs\improvement\GOALS.md'

Run-Check 'README.md documents both mac-cleanup and win-cleanup, all 5 agents, migration, and tests' {
    Test-Guards -FilePath $ReadmePath -RequiredSubstrings @(
        'skills/mac-cleanup',
        'skills/win-cleanup',
        'Claude Code',
        'Codex',
        'OpenCode',
        'Antigravity',
        'omp',
        'Migrating from v1',
        'test-skills.ps1',
        'test-win-audit.ps1'
    )
}

Run-Check 'docs/improvement/GOALS.md reflects multi-OS macOS + Windows scope and 2026-12-17 history' {
    Test-Guards -FilePath $GoalsPath -RequiredSubstrings @(
        'macOS',
        'Windows',
        'win-cleanup',
        '2026-12-17'
    )
}

Write-Output ""
Write-Output "Summary: $script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
