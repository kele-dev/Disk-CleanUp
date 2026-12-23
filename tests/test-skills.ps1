# Structural, frontmatter, safety-guard, read-only, and syntax validator for Disk-CleanUp skills
# Compatible with Windows PowerShell 5.1+ and PowerShell 7+
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$script:Passed = 0
$script:Failed = 0
$script:Skipped = 0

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
function Skip-Check {
    param([string]$Reason)
    throw "SKIP: $Reason"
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
        'rm', 'del', 'rmdir', 'ri', 'ni', 'sc', 'mi', 'Move-Item', 'Copy-Item',
        'rd', 'erase', 'md', 'mkdir', 'move', 'mv', 'copy', 'cp', 'cpi', 'ac',
        'Clear-Content', 'clc', 'Clear-Item', 'cli', 'Set-Item', 'si',
        'Rename-Item', 'rni', 'ren', 'Set-ItemProperty', 'sp', 'New-ItemProperty',
        'Remove-ItemProperty', 'rp', 'Clear-ItemProperty', 'clp', 'Set-Acl',
        'Tee-Object', 'tee', 'Export-Csv', 'epcsv', 'Export-Clixml',
        'Start-Process', 'saps', 'start', 'Invoke-Item', 'ii',
        'Stop-Process', 'spps', 'kill', 'Stop-Service', 'spsv',
        'cmd', 'powershell', 'pwsh'
    )
    # Any static member of these types that is not listed here is flagged
    $timeReads = @(
        'GetCreationTime', 'GetCreationTimeUtc', 'GetLastAccessTime',
        'GetLastAccessTimeUtc', 'GetLastWriteTime', 'GetLastWriteTimeUtc'
    )
    $readOnlyMembers = @{
        'IO.File' = @('Exists', 'ReadAllText', 'ReadAllLines', 'ReadAllBytes', 'ReadLines', 'OpenRead', 'OpenText', 'GetAttributes') + $timeReads
        'IO.Directory' = @('Exists', 'GetFiles', 'GetDirectories', 'GetFileSystemEntries', 'EnumerateFiles', 'EnumerateDirectories', 'EnumerateFileSystemEntries', 'GetParent', 'GetCurrentDirectory', 'GetDirectoryRoot', 'GetLogicalDrives') + $timeReads
        'Diagnostics.Process' = @('GetCurrentProcess', 'GetProcessById', 'GetProcesses', 'GetProcessesByName')
        'Microsoft.Win32.Registry' = @('GetValue')
        'Microsoft.VisualBasic.FileIO.FileSystem' = @()
        'ScriptBlock' = @()
        'Management.Automation.ScriptBlock' = @()
        'IO.StreamWriter' = @()
        'IO.BinaryWriter' = @()
        'IO.FileStream' = @()
    }
    $writerTypes = @('IO.StreamWriter', 'IO.BinaryWriter', 'IO.FileStream')
    $bannedMethods = @(
        'Delete', 'MoveTo', 'OpenWrite', 'CreateText', 'AppendText', 'SetAccessControl',
        'DeleteSubKey', 'DeleteSubKeyTree', 'DeleteValue', 'SetValue', 'CreateSubKey',
        'InvokeVerb', 'InvokeVerbEx', 'MoveHere', 'CopyHere', 'InvokeScript'
    )

    $hits = New-Object 'System.Collections.Generic.List[string]'
    $parseTokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($CodeText, [ref]$parseTokens, [ref]$parseErrors)
    foreach ($parseError in @($parseErrors)) {
        $hits.Add(("parse error (line {0})" -f $parseError.Extent.StartLineNumber))
    }
    # 'using namespace System.IO' would hide the full type name from the checks below
    foreach ($usingNode in @($ast.UsingStatements)) {
        $hits.Add(("using statement (line {0})" -f $usingNode.Extent.StartLineNumber))
    }

    foreach ($node in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $line = $node.Extent.StartLineNumber
        $name = $node.GetCommandName()
        if ([string]::IsNullOrEmpty($name)) {
            $hits.Add(("dynamic command (line {0})" -f $line))
            continue
        }
        # Drop a module or folder prefix and a program extension
        $leaf = @($name -split '[\\/]')[-1] -replace '\.(exe|com|cmd|bat)$', ''
        if ($banned -contains $leaf) {
            $hits.Add(("{0} (line {1})" -f $name, $line))
        }
        if ($leaf -eq 'New-Object') {
            foreach ($element in $node.CommandElements) {
                if ($element -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                    $writerTypes -contains ($element.Value -replace '^System\.', '')) {
                    $hits.Add(("New-Object {0} (line {1})" -f $element.Value, $line))
                }
            }
        }
    }

    foreach ($node in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] }, $true)) {
        $line = $node.Extent.StartLineNumber
        $member = $null
        if ($node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
            $member = $node.Member.Value
        }
        if ($node.Static) {
            if ($node.Expression -isnot [System.Management.Automation.Language.TypeExpressionAst]) {
                $hits.Add(("dynamic static member (line {0})" -f $line))
                continue
            }
            $typeName = $node.Expression.TypeName.FullName -replace '^System\.', ''
            if ($readOnlyMembers.ContainsKey($typeName) -and
                ($null -eq $member -or $readOnlyMembers[$typeName] -notcontains $member)) {
                $hits.Add(("[{0}]::{1} (line {2})" -f $typeName, $member, $line))
            }
        } elseif ($node -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) {
            if ($null -eq $member) {
                $hits.Add(("dynamic method call (line {0})" -f $line))
            } elseif ($bannedMethods -contains $member) {
                $hits.Add((".{0}() (line {1})" -f $member, $line))
            }
        }
    }

    # Every redirection to a file is a write, except to $null
    foreach ($node in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FileRedirectionAst] }, $true)) {
        $target = $node.Location
        $toNull = ($target -is [System.Management.Automation.Language.VariableExpressionAst]) -and ($target.VariablePath.UserPath -eq 'null')
        if (-not $toNull) {
            $hits.Add(("file-redirection (line {0})" -f $node.Extent.StartLineNumber))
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

    # State-machine tokenizer: strips comments, quoted text and quoted heredocs, but keeps command substitutions inside double quotes and quoted single words, because the shell runs those
    $sb = New-Object System.Text.StringBuilder
    $state = 'normal' # normal, single, double, comment, qheredoc
    $heredocTag = ''
    $pendingHeredoc = $false
    $simpleWord = '^[A-Za-z0-9_./-]*$'
    $wordStart = -1
    $depth = 0
    $frames = New-Object 'System.Collections.Generic.Stack[object]' # open $( ) and backticks inside double quotes
    $len = $CodeText.Length
    $i = 0

    while ($i -lt $len) {
        $ch = $CodeText[$i]
        $next = if ($i + 1 -lt $len) { $CodeText[$i + 1] } else { [char]0 }

        if ($state -eq 'qheredoc') {
            # Read full line and compare trimmed text to heredocTag
            $lineStart = $i
            while ($i -lt $len -and $CodeText[$i] -ne "`n") { $i++ }
            $lineStr = $CodeText.Substring($lineStart, $i - $lineStart).TrimEnd("`r")
            if ($lineStr.Trim() -eq $heredocTag) {
                $state = 'normal'
                $heredocTag = ''
            }
            if ($i -lt $len -and $CodeText[$i] -eq "`n") {
                [void]$sb.Append("`n")
                $i++
            }
            continue
        }

        if ($state -eq 'comment') {
            if ($ch -eq "`n") {
                [void]$sb.Append("`n")
                $state = if ($pendingHeredoc) { $pendingHeredoc = $false; 'qheredoc' } else { 'normal' }
            }
            $i++
            continue
        }

        if ($state -eq 'single') {
            if ($ch -eq "'") {
                $word = $CodeText.Substring($wordStart, $i - $wordStart)
                [void]$sb.Append($(if ($word -match $simpleWord) { $word } else { "''" }))
                $state = 'normal'
            } elseif ($ch -eq "`n") {
                [void]$sb.Append("`n")
            }
            $i++
            continue
        }

        if ($state -eq 'double') {
            if ($ch -eq '\' -and $next -ne [char]0) {
                if ($next -eq "`n") { [void]$sb.Append("`n") }
                $i += 2
                continue
            }
            if ($ch -eq '"') {
                $word = if ($wordStart -ge 0) { $CodeText.Substring($wordStart, $i - $wordStart) } else { ' ' }
                [void]$sb.Append($(if ($word -match $simpleWord) { $word } else { '""' }))
                $state = 'normal'
                $i++
                continue
            }
            if (($ch -eq '$' -and $next -eq '(') -or $ch -eq '`') {
                $kind = if ($ch -eq '$') { 'paren' } else { 'backtick' }
                $frames.Push([PSCustomObject]@{ Kind = $kind; Depth = $depth })
                $depth = 0
                $wordStart = -1
                [void]$sb.Append($(if ($kind -eq 'paren') { '"$(' } else { '"`' }))
                $state = 'normal'
                $i += $(if ($kind -eq 'paren') { 2 } else { 1 })
                continue
            }
            if ($ch -eq "`n") {
                [void]$sb.Append("`n")
            }
            $i++
            continue
        }

        # state -eq 'normal'
        if ($ch -eq '\' -and $next -ne [char]0 -and $next -ne "`n") {
            [void]$sb.Append($(if ([string]$next -match '^[A-Za-z0-9_]$') { $next } else { ' ' }))
            $i += 2
            continue
        }
        if ($ch -eq "'") {
            $state = 'single'
            $i++
            $wordStart = $i
            continue
        }
        if ($ch -eq '"') {
            $state = 'double'
            $i++
            $wordStart = $i
            continue
        }
        if ($frames.Count -gt 0) {
            $frame = $frames.Peek()
            $closes = $false
            if ($frame.Kind -eq 'paren') {
                if ($ch -eq '(') {
                    $depth++
                } elseif ($ch -eq ')') {
                    if ($depth -eq 0) { $closes = $true } else { $depth-- }
                }
            } elseif ($ch -eq '`') {
                $closes = $true
            }
            if ($closes) {
                [void]$frames.Pop()
                $depth = $frame.Depth
                $wordStart = -1
                $state = 'double'
                [void]$sb.Append($ch)
                $i++
                continue
            }
        }
        if ($ch -eq '#') {
            $prev = if ($i -gt 0) { $CodeText[$i - 1] } else { "`n" }
            if ($prev -eq "`n" -or $prev -eq "`r" -or $prev -eq ' ' -or $prev -eq "`t" -or $prev -eq ';' -or $prev -eq '(') {
                $state = 'comment'
                $i++
                continue
            }
        }
        if ($ch -eq '<' -and $next -eq '<') {
            # Only quoted heredocs (<<'TAG' or <<"TAG") disable shell command substitution
            $rest = $CodeText.Substring($i, [Math]::Min(64, $len - $i))
            if ($rest -match "^<<-?\s*(['""])([A-Za-z_][A-Za-z0-9_]*)\1") {
                $pendingHeredoc = $true
                $heredocTag = $Matches[2]
                [void]$sb.Append('<<')
                $i += $Matches[0].Length
                continue
            }
        }
        if ($ch -eq "`n") {
            [void]$sb.Append("`n")
            if ($pendingHeredoc) {
                $pendingHeredoc = $false
                $state = 'qheredoc'
            }
            $i++
            continue
        }

        [void]$sb.Append($ch)
        $i++
    }

    $hits = New-Object 'System.Collections.Generic.List[string]'
    # Fail closed: an unbalanced quote or substitution means the rest of the file was not scanned reliably
    if ($state -eq 'single' -or $state -eq 'double' -or $frames.Count -gt 0) {
        $hits.Add('unbalanced quoting or command substitution')
    }
    $lines = $sb.ToString() -split "`r?`n"
    for ($ln = 0; $ln -lt $lines.Count; $ln++) {
        $codeLine = $lines[$ln]
        if ([string]::IsNullOrWhiteSpace($codeLine)) { continue }
        foreach ($pat in $bannedPatterns) {
            if ($codeLine -match $pat) {
                $hits.Add(("{0} (line {1})" -f $Matches[0], ($ln + 1)))
            }
        }
        # Detect file-writing redirections outside /dev/null and fd duplications (>&2, 2>&1)
        $noNullRedir = $codeLine -replace '\d*>{1,2}\s*/dev/null', '' -replace '\d*>&\d+', ''
        if ($noNullRedir -match '(?:^|[^<])>{1,2}\s*[^&=\s]') {
            $hits.Add(("file-redirection (line {0})" -f ($ln + 1)))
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
Run-Check 'Skipped checks are counted as skipped, not as passed' {
    $before = @($script:Passed, $script:Failed, $script:Skipped)
    $output = @(Run-Check 'probe' { Skip-Check 'probe reason' })
    $after = @($script:Passed, $script:Failed, $script:Skipped)
    $script:Skipped = $before[2]
    Assert-True ($after[0] -eq $before[0]) "Expected a skipped check not to count as passed"
    Assert-True ($after[1] -eq $before[1]) "Expected a skipped check not to count as failed"
    Assert-True ($after[2] -eq ($before[2] + 1)) "Expected the skipped counter to increase by 1"
    Assert-True ($output[0].StartsWith('SKIP: probe')) "Expected a SKIP line, got: $($output[0])"
}

Run-Check 'Static PowerShell read-only checker ignores comments and catches executable Remove-Item' {
    $safeComment = "# Never call Remove-Item or Clear-RecycleBin here`nWrite-Output 'ok'"
    $hitsSafe = @(Find-BannedPowerShellCommands -CodeText $safeComment)
    Assert-True ($hitsSafe.Count -eq 0) "Expected 0 hits on comment-only mention, got: $($hitsSafe -join ', ')"

    $badCode = "Write-Output 'hi'`nRemove-Item -LiteralPath 'C:\temp\x'"
    $hitsBad = @(Find-BannedPowerShellCommands -CodeText $badCode)
    Assert-True ($hitsBad.Count -ge 1) "Expected Remove-Item to be flagged, got 0 hits"
}

Run-Check 'Static Bash read-only checker ignores comments/strings and catches executable rm, file writes, and apostrophe tricks' {
    $safeComment = "# Don't ever run rm -rf or eval here`nprintf 'usage: <name> >= 1\n' 2>/dev/null`nawk '`n  if (NR > 1) print 1`n'"
    $hitsSafe = @(Find-BannedBashCommands -CodeText $safeComment)
    Assert-True ($hitsSafe.Count -eq 0) "Expected 0 hits on safe bash snippet, got: $($hitsSafe -join ', ')"

    $badCode = "echo hi`nrm -rf /tmp/x"
    $hitsBad = @(Find-BannedBashCommands -CodeText $badCode)
    Assert-True ($hitsBad.Count -ge 1) "Expected rm to be flagged, got 0 hits"

    $badApostrophe = "# Don't touch user files`nrm -rf /tmp/x # it's bad"
    $hitsApos = @(Find-BannedBashCommands -CodeText $badApostrophe)
    Assert-True ($hitsApos.Count -ge 1) "Expected rm between comment apostrophes to be flagged, got 0 hits"

    $badWrite = "echo hi>/tmp/out.txt"
    $hitsWrite = @(Find-BannedBashCommands -CodeText $badWrite)
    Assert-True ($hitsWrite.Count -ge 1) "Expected unspaced file redirection to be flagged, got 0 hits"

    $badHashQuote = 'echo "item #1" > /tmp/pwn.txt'
    $hitsHash = @(Find-BannedBashCommands -CodeText $badHashQuote)
    Assert-True ($hitsHash.Count -ge 1) "Expected redirection after quoted # to be flagged, got 0 hits"

    $badHeredoc = "cat <<EOF`n`$(rm -rf /tmp/x)`nEOF"
    $hitsHeredoc = @(Find-BannedBashCommands -CodeText $badHeredoc)
    Assert-True ($hitsHeredoc.Count -ge 1) "Expected command in unquoted heredoc to be flagged, got 0 hits"
}

Run-Check 'Static PowerShell read-only checker catches redirections, .NET file APIs, and indirect commands' {
    $badCases = @(
        'Write-Output 1 > C:\temp\x.txt',
        'Write-Output 1 >> $log',
        '[IO.File]::Delete("C:\x")',
        '[System.IO.File]::WriteAllText("C:\x", "y")',
        '[IO.Directory]::Delete("C:\x", $true)',
        '(Get-Item C:\x).Delete()',
        'Start-Process notepad',
        '[Diagnostics.Process]::Start("notepad")',
        'New-Object System.IO.StreamWriter "C:\x"',
        'Microsoft.PowerShell.Management\Remove-Item C:\x',
        '& "Remove-Item" C:\x',
        '& $command C:\x',
        'Rem`ove-Item C:\x',
        '$x = "$(Remove-Item C:\x)"',
        'cmd.exe /c del C:\x',
        "using namespace System.IO`n[File]::Delete('C:\x')"
    )
    foreach ($case in $badCases) {
        $hits = @(Find-BannedPowerShellCommands -CodeText $case)
        Assert-True ($hits.Count -ge 1) "Expected a hit, got 0 for: $case"
    }
    $safeCases = @(
        'Get-ChildItem C:\ 2>$null | Out-Null',
        'Get-Item C:\x 2>&1',
        '[IO.File]::Exists("C:\x")',
        '[void][Math]::Floor(1.5)',
        "Write-Output 'Remove-Item > [IO.File]::Delete'"
    )
    foreach ($case in $safeCases) {
        $hits = @(Find-BannedPowerShellCommands -CodeText $case)
        Assert-True ($hits.Count -eq 0) "Expected 0 hits, got $($hits -join ', ') for: $case"
    }
}

Run-Check 'Static Bash read-only checker catches command substitutions, escapes, and quoted command names' {
    $badCases = @(
        'x="$(rm -rf /tmp/x)"',
        'x="`rm -rf /tmp/x`"',
        'echo "a $(printf "%s" "$(rm -f /tmp/x)") b"',
        '\rm -rf /tmp/x',
        'r\m -rf /tmp/x',
        '"rm" -rf /tmp/x',
        "r''m -f /tmp/x",
        "'/bin/rm' -f /tmp/x",
        'x="$(echo hi > /tmp/out)"',
        "x=`"`$(date)`"`nrm -f /tmp/x",
        'x="$(date'
    )
    foreach ($case in $badCases) {
        $hits = @(Find-BannedBashCommands -CodeText $case)
        Assert-True ($hits.Count -ge 1) "Expected a hit, got 0 for: $case"
    }
    $safeCases = @(
        'echo "never rm $(date) or eval"',
        'echo "a \$(rm x)"',
        'x="$( (date) 2>/dev/null )"; echo "mv it"',
        "printf 'rm it\n' >&2"
    )
    foreach ($case in $safeCases) {
        $hits = @(Find-BannedBashCommands -CodeText $case)
        Assert-True ($hits.Count -eq 0) "Expected 0 hits, got $($hits -join ', ') for: $case"
    }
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
        'ReparsePoint',
        'FileAttributes',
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
        '-ExecutionPolicy Bypass',
        'rmdir /s /q',
        'LinkType',
        '.ssh',
        '-DriveLetter',
        'single** quotes'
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

Run-Check 'skills/mac-cleanup/SKILL.md preserves all safety guards and audit.sh integration' {
    Test-Guards -FilePath $MacSkill -RequiredSubstrings @(
        'MobileSync',
        'Never use a wildcard',
        'empty it only when the user says so',
        '~/.codex',
        'com.apple.bird',
        'simctl delete unavailable',
        'tmutil listlocalsnapshots /',
        '~/Library/CloudStorage',
        '~/Library/Mobile Documents',
        '~/Library/Keychains',
        'launchctl bootout',
        'PrivilegedHelperTools',
        'How to delete',
        'xcode-select -p',
        'mdutil -s /',
        'audit.sh'
    )
}

Run-Check 'skills/mac-cleanup/scripts/audit.sh is strictly read-only, LF, and Bash 3.2 / safety hardened' {
    Assert-True (Test-Path -LiteralPath $MacAudit) "Missing $MacAudit"
    $raw = [IO.File]::ReadAllText($MacAudit)
    Assert-True (-not $raw.Contains("`r`n")) "audit.sh must use LF line endings, not CRLF"
    $hits = @(Find-BannedBashCommands -CodeText $raw)
    Assert-True ($hits.Count -eq 0) "Banned destructive/write commands found in audit.sh: $($hits -join ', ')"
    Assert-True ($raw -notmatch 'for\s+\w+\s+in\s+"\$@"') "audit.sh must not use 'for arg in \"`$@\"' (crashes macOS Bash 3.2 under set -u)"
    Assert-True ($raw -match 'find -H "\$target"') "audit.sh must use 'find -H' so symlink roots like /tmp work on macOS"
    Assert-True ($raw -notmatch 'gsub\(/\\\\/, "\\\\\\\\"\)') "audit.sh must not use broken BWK awk gsub backslash escape"
    Assert-True ($raw -match 'Could not read') "audit.sh check-app must warn and fail closed (AMBIGUOUS) on unreadable install directories"
    Assert-True ($raw -match 'Invalid bundle_id') "audit.sh check-app must validate bundle_id before mdfind query"
    Assert-True ($raw -match 'command -v --') "audit.sh must guard command -v operand with --"
    Assert-True ($raw -match 'du -sh --') "audit.sh must guard du -sh operands with --"
    Assert-True ($raw -match 'md5 -q --') "audit.sh must guard md5 -q operand with --"
    Assert-True ($raw -match 'Could not query Homebrew packages') "audit.sh check-app must warn and fail closed when brew list fails"
    Assert-True ($raw -match 'ps -eo pid=,comm=') "audit.sh check-app must match running processes literally via ps and grep -iF"
    Assert-True ($raw -notmatch 'pgrep -il') "audit.sh check-app must not pass unescaped app names to pgrep -il"
    Assert-True ($raw -notmatch '<<') "audit.sh must not use heredocs or here-strings (Bash 3.2 writes temp files and fails on full disks)"
    Assert-True ($raw -match 'similarNamePairs|Similar-name') "audit.sh duplicates must detect similar-name non-identical files"
    Assert-True ($raw -match '\^\[0-9\]\+\(\\\.\[0-9\]\+\)\?\$') "audit.sh duplicates must validate min_mb numerically"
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
        Skip-Check 'no runnable bash interpreter available in this environment'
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

# --- Linux cleanup skill checks ---
$RootLinuxSkill = Join-Path $RepoRoot 'linux-cleanup\SKILL.md'
$LinuxSkill     = Join-Path $RepoRoot 'skills\linux-cleanup\SKILL.md'

Run-Check 'Root linux-cleanup/SKILL.md is absent and skills/linux-cleanup/SKILL.md exists' {
    Assert-True (-not (Test-Path -LiteralPath $RootLinuxSkill)) "Root linux-cleanup/SKILL.md should not exist; use skills/linux-cleanup/SKILL.md"
    Assert-True (Test-Path -LiteralPath $LinuxSkill) "Missing $LinuxSkill"
}

Run-Check 'skills/linux-cleanup/SKILL.md frontmatter is valid' {
    Test-Frontmatter -FilePath $LinuxSkill -ExpectedName 'linux-cleanup' -RequiredDescriptionTerms @('Linux', '/linux-cleanup')
}

Run-Check 'skills/linux-cleanup/SKILL.md contains all required Linux safety guards' {
    Test-Guards -FilePath $LinuxSkill -RequiredSubstrings @(
        'Never run `sudo`',
        '/var/lib/docker',
        '~/.ssh',
        '~/.claude',
        '~/.codex',
        '~/.gemini',
        '~/.local/share/Trash',
        'apt-get --dry-run autoremove',
        'rm -rf --',
        'How to delete',
        'WSL'
    )
}

# --- Documentation checks (README.md & docs/improvement/GOALS.md) ---
$ReadmePath = Join-Path $RepoRoot 'README.md'
$GoalsPath  = Join-Path $RepoRoot 'docs\improvement\GOALS.md'

Run-Check 'README.md documents mac-cleanup, win-cleanup, linux-cleanup, all 5 agents, migration, and tests' {
    Test-Guards -FilePath $ReadmePath -RequiredSubstrings @(
        'skills/mac-cleanup',
        'skills/win-cleanup',
        'skills/linux-cleanup',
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

Run-Check 'docs/improvement/GOALS.md reflects multi-OS macOS + Windows + Linux scope' {
    Test-Guards -FilePath $GoalsPath -RequiredSubstrings @(
        'macOS',
        'Windows',
        'Linux',
        'mac-cleanup',
        'win-cleanup',
        'linux-cleanup'
    )
}

Write-Output ""
Write-Output "Summary: $script:Passed passed, $script:Failed failed, $script:Skipped skipped"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
