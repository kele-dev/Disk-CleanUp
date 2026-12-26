# Runs the delete commands written in skills/win-cleanup/SKILL.md against folders with special names,
# and checks that only the named folder goes. Compatible with Windows PowerShell 5.1+.
# Every delete here happens inside one folder under TEMP.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$Skill = [IO.File]::ReadAllText((Join-Path $RepoRoot 'skills\win-cleanup\SKILL.md')).Replace("`r`n", "`n")
$GitBash = 'C:\Program Files\Git\bin\bash.exe'
$Sandbox = Join-Path ([IO.Path]::GetTempPath()) ('delete-rules-' + [Guid]::NewGuid().ToString('N'))
$OriginalTemp = $env:TEMP
$OriginalLocation = Get-Location
$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Run-Check {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:Passed++
        Write-Output "PASS: $Name"
    } catch {
        $script:Failed++
        Write-Output "FAIL: $Name - $($_.Exception.Message)"
    }
}

# First regex group in SKILL.md, so the tests run the commands as the skill words them
function Get-SkillText {
    param([string]$Pattern)
    $match = [regex]::Match($Skill, $Pattern)
    Assert-True $match.Success "SKILL.md has no text matching: $Pattern"
    return $match.Groups[1].Value
}

# A name as the "Quoting" section says: every single quote doubled, curly ones too
function Get-QuotedPath {
    param([string]$Path)
    return [regex]::Replace($Path, "['\u2018\u2019\u201A\u201B]", '$0$0')
}

function New-Fixture {
    param([string]$Name)
    $parent = Join-Path (Join-Path $Sandbox ([Guid]::NewGuid().ToString('N'))) 'Downloads'
    foreach ($folder in @($Name, 'a', 'b', 'keep')) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($parent, $folder))
        [IO.File]::WriteAllText([IO.Path]::Combine($parent, $folder, 'file.txt'), 'x')
    }
    # A relative "b" left over from a split path would hit this folder
    Set-Location -LiteralPath $parent
    return $parent
}

function Assert-OnlyTargetDeleted {
    param([string]$Parent, [string]$Name)
    Assert-True (-not [IO.Directory]::Exists([IO.Path]::Combine($Parent, $Name))) "[$Name] was not deleted"
    foreach ($folder in @('a', 'b', 'keep')) {
        Assert-True ([IO.File]::Exists([IO.Path]::Combine($Parent, $folder, 'file.txt'))) "deleting [$Name] also hit [$folder]"
    }
}

# Runs a snippet through the Git Bash wrapper that SKILL.md gives
function Invoke-ThroughGitBash {
    param([string]$Snippet)
    $wrapper = Get-SkillText '(?s)```bash\n(powershell .*?)\n```'
    $lines = $wrapper -split "`n"
    $script = (@($lines[0], $Snippet) + $lines[2..($lines.Count - 1)]) -join "`n"
    $file = Join-Path $Sandbox 'wrapper.sh'
    [IO.File]::WriteAllText($file, $script + "`n", (New-Object Text.UTF8Encoding($false)))
    $ErrorActionPreference = 'Continue'
    & $GitBash $file 2>&1 | ForEach-Object { "$_" }
}

$Names = @(
    '$old', '$HOME', '$(1)', 'a`b', "it's", ('Bob' + [char]0x2019 + 's'), ('caf' + [char]0xE9),
    'x y', 'a&b', 'a,b', 'a;b', 'a=b', 'a^b', 'a!b', '(a) [b]', '-rf'
)

try {
    [void][IO.Directory]::CreateDirectory($Sandbox)

    # --- Controls: these fixtures catch the old wording ---
    Run-Check 'control: a double-quoted path with $ deletes the parent folder' {
        $parent = New-Fixture '$old'
        Set-Location -LiteralPath $Sandbox
        $old = ''
        Invoke-Expression "cmd /c rmdir /s /q `"$parent\`$old`""
        Assert-True (-not [IO.Directory]::Exists($parent)) 'Expected the parent folder to be gone'
    }
    Run-Check 'control: without inner quotes, cmd deletes another folder' {
        $parent = New-Fixture 'a,b'
        Invoke-Expression "cmd /c rmdir /s /q '$parent\a,b'"
        Assert-True (-not [IO.Directory]::Exists("$parent\a")) 'Expected folder a to be gone'
        Assert-True (-not [IO.Directory]::Exists("$parent\b")) 'Expected folder b to be gone'
    }
    Run-Check 'control: cmd expands %NAME% even inside quotes' {
        $parent = New-Fixture '%DELETE_RULES_TEST%'
        $env:DELETE_RULES_TEST = 'keep'
        Invoke-Expression "cmd /c 'rmdir /s /q `"$parent\%DELETE_RULES_TEST%`"'"
        Assert-True (-not [IO.Directory]::Exists("$parent\keep")) 'Expected folder keep to be gone'
    }

    # --- The rules as written ---
    Run-Check 'the skill never deletes a path with %' {
        [void](Get-SkillText '(If the path contains `%`, do not delete it)')
    }
    Run-Check 'no delete goes to cmd without inner quotes, and no placeholder is in double quotes' {
        Assert-True (-not $Skill.Contains('cmd /c rmdir')) 'found "cmd /c rmdir"'
        Assert-True ($Skill -notmatch '-(LiteralPath|Path|Name) "[^"]*<') 'found a placeholder in double quotes'
    }
    foreach ($name in $Names) {
        Run-Check "PowerShell deletes only [$name]" {
            $parent = New-Fixture $name
            $path = Get-QuotedPath "$parent\$name"
            $show = (Get-SkillText '`(Get-Item -LiteralPath ''<full path>'' -Force) \|').Replace('<full path>', $path)
            Assert-True ((Invoke-Expression $show).FullName -ceq "$parent\$name") 'Get-Item shows another path'
            Invoke-Expression (Get-SkillText '`(cmd /c ''rmdir /s /q "<full path>"'')`').Replace('<full path>', $path)
            Assert-OnlyTargetDeleted $parent $name
        }
        Run-Check "Git Bash deletes only [$name]" {
            $parent = New-Fixture $name
            $path = Get-QuotedPath "$parent\$name"
            $output = Invoke-ThroughGitBash (Get-SkillText '`(cmd /c ''rmdir /s /q "<full path>"'')`').Replace('<full path>', $path)
            try { Assert-OnlyTargetDeleted $parent $name } catch { throw "$($_.Exception.Message). Output: $output" }
        }
    }

    foreach ($runner in @('PowerShell', 'Git Bash')) {
        Run-Check "the TEMP snippet deletes only inside TEMP ($runner)" {
            $parent = New-Fixture 'Temp'
            $temp = "$parent\Temp"
            foreach ($folder in @('a,b', 'x&y', '$old', '%DELETE_RULES_TEST%', 'x y')) {
                [void][IO.Directory]::CreateDirectory("$temp\$folder")
            }
            [void](& cmd.exe /c mklink /J "$temp\link" "$parent\keep")
            $env:DELETE_RULES_TEST = '..\keep'
            $env:TEMP = $temp
            try {
                $snippet = Get-SkillText '(?s)```powershell\n(\$t = \$env:TEMP\n.*?)\n```'
                if ($runner -eq 'Git Bash') { [void](Invoke-ThroughGitBash $snippet) } else { Invoke-Expression $snippet }
            } finally {
                $env:TEMP = $OriginalTemp
            }
            $left = @([IO.Directory]::GetFileSystemEntries($temp) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object)
            Assert-True (($left -join '|') -eq '%DELETE_RULES_TEST%|link') "Left in TEMP: $($left -join '|')"
            foreach ($folder in @('a', 'b', 'keep')) {
                Assert-True ([IO.File]::Exists("$parent\$folder\file.txt")) "the TEMP snippet also hit [$folder]"
            }
        }
    }

    Run-Check 'step 3 skips Local History and step 5 asks before it' {
        $step3 = Get-SkillText '(?s)\n(## 3\. .*?)\n## 4\. '
        $step5 = Get-SkillText '(?s)\n(## 5\. .*?)\n## 6\. '
        foreach ($needle in @('%LOCALAPPDATA%\JetBrains', 'AndroidStudio', 'LocalHistory')) {
            Assert-True $step3.Contains($needle) "step 3 does not name $needle"
        }
        Assert-True $step5.Contains('deletes Local History') 'step 5 does not ask before Local History'
    }
    Run-Check 'the Local History check finds it, and only it' {
        $command = Get-SkillText '`(Get-ChildItem -LiteralPath ''<full path>''[^`]*LocalHistory[^`]*)`'
        $caches = Join-Path $Sandbox 'caches'
        [void][IO.Directory]::CreateDirectory("$caches\JetBrains\IntelliJIdea2026.3\LocalHistory")
        [void][IO.Directory]::CreateDirectory("$caches\pip\cache")
        Assert-True (@(Invoke-Expression $command.Replace('<full path>', "$caches\JetBrains")).Count -eq 1) 'missed it below JetBrains'
        Assert-True (@(Invoke-Expression $command.Replace('<full path>', "$caches\JetBrains\IntelliJIdea2026.3")).Count -eq 1) 'missed it in the version folder'
        Assert-True (@(Invoke-Expression $command.Replace('<full path>', "$caches\pip")).Count -eq 0) 'found it in pip'
    }
}
finally {
    $env:TEMP = $OriginalTemp
    Set-Location -LiteralPath $OriginalLocation
    if ([IO.Directory]::Exists($Sandbox)) {
        try { [IO.Directory]::Delete($Sandbox, $true) } catch { }
    }
}

Write-Output ""
Write-Output "Summary: $script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) { exit 1 }
exit 0
