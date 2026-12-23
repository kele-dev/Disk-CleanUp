# PRD: improvement cycle 004 (IC-017, IC-024)

Branch: `improve/cycle-004` from `origin/main`. User asked for both items on 2026-12-23.

Goal: the static read-only checkers must not be easy to bypass, and a skipped check must never count as passed.

Non-goals: any change to `audit.sh`, `audit.ps1`, or CI; removing or weakening an existing assertion.

Constraints: Windows PowerShell 5.1 and PowerShell 7, `Set-StrictMode -Version Latest`. Keep the UTF-8 BOM and line endings of both test files. PowerShell is not available on the Mac used for development; the CI `windows` job is the real check.

Known limits (accepted): code inside single-quoted strings that another interpreter runs (`awk 'system(...)'`, `sh -c '...'`) and names built at run time in Bash are not scanned.

## Task 1 (IC-017): `tests/test-skills.ps1`

### 1a. Replace the whole function `Find-BannedPowerShellCommands`

```powershell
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
```

### 1b. Changes inside `Find-BannedBashCommands`

Keep `$bannedPatterns`, the `qheredoc` and `comment` states, and the final line loop as they are.

- Comment above the tokenizer: `# State-machine tokenizer: strips comments, quoted text and quoted heredocs, but keeps command substitutions inside double quotes and quoted single words, because the shell runs those`
- New variables next to `$pendingHeredoc`:
  ```powershell
    $simpleWord = '^[A-Za-z0-9_./-]*$'
    $wordStart = -1
    $depth = 0
    $frames = New-Object 'System.Collections.Generic.Stack[object]' # open $( ) and backticks inside double quotes
  ```
- `single` state, closing quote: replace `[void]$sb.Append("'")` with
  ```powershell
                $word = $CodeText.Substring($wordStart, $i - $wordStart)
                [void]$sb.Append($(if ($word -match $simpleWord) { $word } else { "''" }))
  ```
- `double` state, replace the whole `if ($state -eq 'double') { ... }` block with
  ```powershell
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
  ```
- `normal` state:
  - Backslash branch: append the escaped character itself when it is a letter, digit or underscore (`\rm` runs `rm`), else a space:
    `[void]$sb.Append($(if ([string]$next -match '^[A-Za-z0-9_]$') { $next } else { ' ' }))`
  - Opening `'` and `"` branches: remove the `$sb.Append(...)` line, and after `$i++` add `$wordStart = $i`.
  - Directly after those two branches (before the `#` branch) add
    ```powershell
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
    ```
- Right after `$hits` is created, before the line loop:
  ```powershell
    # Fail closed: an unbalanced quote or substitution means the rest of the file was not scanned reliably
    if ($state -eq 'single' -or $state -eq 'double' -or $frames.Count -gt 0) {
        $hits.Add('unbalanced quoting or command substitution')
    }
  ```

### 1c. New self-tests, after the two existing static checker self-tests (keep those unchanged)

```powershell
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
```

Commit: `improve(security): close bypasses in the static read-only checkers`

## Task 2 (IC-024): both test files

Runner in `tests/test-skills.ps1` (`Run-Check`) and `tests/test-win-audit.ps1` (`Run-TestCase`):

- Add `$script:Skipped = 0` after `$script:Failed = 0`.
- Add before the runner function (named `Skip-Check` in test-skills.ps1, `Skip-TestCase` in test-win-audit.ps1):
  ```powershell
# Ends the current check as skipped; it counts as neither passed nor failed
function Skip-Check {
    param([string]$Reason)
    throw "SKIP: $Reason"
}
  ```
- Replace the runner's `catch` body:
  ```powershell
        $message = $_.Exception.Message
        if ($message.StartsWith('SKIP: ', [StringComparison]::Ordinal)) {
            $script:Skipped++
            Write-Output "SKIP: $Name — $($message.Substring(6))"
        } else {
            $script:Failed++
            Write-Output "FAIL: $Name — $message"
        }
  ```
- Summary line: `"Summary: $script:Passed passed, $script:Failed failed, $script:Skipped skipped"`. Exit codes stay as they are.

Use it:

- test-skills.ps1, `bash -n` check: replace the `Write-Output "INFO: no runnable bash ..."` line with `Skip-Check 'no runnable bash interpreter available in this environment'`.
- test-win-audit.ps1, case 5 (reparse points): in the `$null -eq $JunctionPath` branch drop the INFO line, keep the measurement and its assertion, then call `Skip-TestCase 'junction could not be created; only the non-junction measurement was checked'`.
- test-win-audit.ps1, case 16 (`rmdir /s /q`): replace the INFO line and the `return` with `Skip-TestCase 'junction could not be created; delete rule not tested'`.

New self-test in test-skills.ps1, first in the static checker self-test section:

```powershell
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
```

Commit: `improve(observability): count skipped checks separately in the PowerShell tests`

## Acceptance

- CI `windows`: test-skills.ps1 `20 passed, 0 failed, 0 skipped`; test-win-audit.ps1 `17 passed, 0 failed, 0 skipped`. `macos` and `shellcheck` stay green.
- The new bypass self-tests fail on the old checkers (known from reading the old code; the old PowerShell checker sees only command tokens, the old Bash checker drops all double-quoted text).

Risk: the stricter checkers flag something legitimate in `audit.ps1` or `audit.sh`. A Python port of the Bash scanner reports 0 hits on the current `audit.sh`; `audit.ps1` uses none of the flagged commands or members per grep. If CI shows a hit, judge it; never loosen a rule just to get green.
