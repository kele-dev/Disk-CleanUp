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

function Test-PowerShellSyntax {
    param([string]$FilePath)
    Assert-True (Test-Path -LiteralPath $FilePath) "File missing: $FilePath"
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($FilePath, [ref]$tokens, [ref]$errors)
    $errList = @($errors)
    Assert-True ($errList.Count -eq 0) ("PowerShell parse errors in {0}: {1}" -f $FilePath, (($errList | ForEach-Object { $_.Message }) -join '; '))
}

# --- Static checker self-test (Review Focus #5) ---
Run-Check 'Static PowerShell read-only checker ignores comments and catches executable Remove-Item' {
    $safeComment = "# Never call Remove-Item or Clear-RecycleBin here`nWrite-Output 'ok'"
    $hitsSafe = @(Find-BannedPowerShellCommands -CodeText $safeComment)
    Assert-True ($hitsSafe.Count -eq 0) "Expected 0 hits on comment-only mention, got: $($hitsSafe -join ', ')"

    $badCode = "Write-Output 'hi'`nRemove-Item -LiteralPath 'C:\temp\x'"
    $hitsBad = @(Find-BannedPowerShellCommands -CodeText $badCode)
    Assert-True ($hitsBad.Count -ge 1) "Expected Remove-Item to be flagged, got 0 hits"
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

Write-Output ""
Write-Output "Summary: $script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
