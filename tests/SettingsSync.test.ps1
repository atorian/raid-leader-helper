$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\tools\RLHelperProfiles.psm1') -Force
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('rlhelper-profiles-test-' + [guid]::NewGuid().ToString('N'))
$checks = 0
$originalGetProcess = Get-Item Function:\Get-Process -ErrorAction SilentlyContinue
$global:RLHelperSyncTestRunning = $false
function global:Get-Process {
    param($Name, $ErrorAction)
    if ($global:RLHelperSyncTestRunning) { return [pscustomobject]@{ Id = 123 } }
}

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:checks++
}
function New-Profile([int]$Score) {
    return "{`r`n`t`t`t[`"score`"] = $Score,`r`n`t`t`t[`"enabled`"] = false,`r`n`t`t`t[`"text`"] = `"Braces { } and \`"quotes\`"`",`r`n`t`t}"
}
function New-SavedFile([string]$Account, [System.Collections.IDictionary]$Profiles) {
    $path = Join-Path $testRoot "WTF\Account\$Account\SavedVariables\RLHelper.lua"
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
    $text = "`r`nRLHelperDB = {`r`n`t[`"char`"] = {`r`n`t`t[`"$Account - Realm`"] = {`r`n`t`t`t[`"history`"] = `"$Account history { untouched }`",`r`n`t`t},`r`n`t},`r`n`t[`"profileKeys`"] = {`r`n`t`t[`"$Account - Realm`"] = `"Default`",`r`n`t},`r`n`t[`"profiles`"] = {`r`n"
    foreach ($key in $Profiles.Keys) { $text += "`t`t[`"$key`"] = $(New-Profile $Profiles[$key]),`r`n" }
    $text += "`t},`r`n}`r`n"
    [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
    return $path
}
function Without-Profiles([string]$Text) {
    return [regex]::Replace($Text, '(?ms)^\t\["profiles"\] = \{\r?\n.*?^\t\},?\r?$', '<profiles>')
}

try {
    $a = New-SavedFile 'AccountA' ([ordered]@{ Default = 0; 'Guild: A' = 100 })
    $b = New-SavedFile 'AccountB' ([ordered]@{ 'Guild: A' = 200; 'Guild: B' = 300 })
    [IO.File]::SetLastWriteTimeUtc($a, [datetime]'2026-01-01')
    [IO.File]::SetLastWriteTimeUtc($b, [datetime]'2026-01-02')
    $originalA, $originalB = [IO.File]::ReadAllText($a), [IO.File]::ReadAllText($b)
    Sync-RLHelperProfiles $testRoot
    $mergedA, $mergedB = [IO.File]::ReadAllText($a), [IO.File]::ReadAllText($b)
    Assert-True ($mergedA.Contains((New-Profile 200))) 'Initial merge must select the newest version of a shared guild.'
    Assert-True ($mergedA.Contains((New-Profile 0))) 'Explicit zero and false must survive.'
    Assert-True ($mergedA.Contains((New-Profile 300))) 'Different guilds must be retained.'
    Assert-True ((Without-Profiles $originalA) -ceq (Without-Profiles $mergedA)) 'Account A character data or profile selection changed.'
    Assert-True ((Without-Profiles $originalB) -ceq (Without-Profiles $mergedB)) 'Account B character data or profile selection changed.'
    Assert-True ([IO.File]::ReadAllText($a + '.rlhelper-sync.bak') -ceq $originalA) 'The original account file must be backed up.'

    [IO.File]::WriteAllText($a, $mergedA.Replace((New-Profile 200), (New-Profile 400)))
    Sync-RLHelperProfiles $testRoot
    Assert-True ([IO.File]::ReadAllText($b).Contains((New-Profile 400))) 'An edit on A must reach B.'
    $updatedB = [IO.File]::ReadAllText($b).Replace((New-Profile 300), (New-Profile 500))
    [IO.File]::WriteAllText($b, $updatedB)
    Sync-RLHelperProfiles $testRoot
    Assert-True ([IO.File]::ReadAllText($a).Contains((New-Profile 500))) 'An edit on B must reach A.'
    Assert-True ([IO.File]::ReadAllText($a).Contains((New-Profile 400))) 'Editing another guild must preserve A.'
    $mtime = [IO.File]::GetLastWriteTimeUtc($a)
    & (Join-Path $PSScriptRoot '..\tools\Start-RLHelper.ps1') -GameDirectory $testRoot -SyncOnly
    Assert-True ([IO.File]::GetLastWriteTimeUtc($a) -eq $mtime) 'An unchanged account file must not be rewritten.'

    # Simulate the client writing settings on exit without starting an actual game.
    [IO.File]::WriteAllText((Join-Path $testRoot 'Wow.exe'), '')
    function Start-Process {
        param($FilePath, $WorkingDirectory, $WindowStyle, [switch]$PassThru)
        Assert-True ($FilePath -eq (Join-Path $testRoot 'Wow.exe')) 'The launcher must start the selected game.'
        Assert-True ($WorkingDirectory -eq $testRoot -and $WindowStyle -eq 'Normal') 'WoW must use its game directory and a visible window.'
        $savePath = $a
        $beforeValue = New-Profile 500
        $afterValue = New-Profile 550
        $process = [pscustomobject]@{}
        $process | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {
            [IO.File]::WriteAllText($savePath, [IO.File]::ReadAllText($savePath).Replace($beforeValue, $afterValue))
        }.GetNewClosure()
        return $process
    }
    try { & (Join-Path $PSScriptRoot '..\tools\Start-RLHelper.ps1') -GameDirectory $testRoot }
    finally { Remove-Item Function:\Start-Process }
    Assert-True ([IO.File]::ReadAllText($b).Contains((New-Profile 550))) 'The launcher must publish settings after the client exits.'

    [IO.Directory]::CreateDirectory((Join-Path $testRoot 'WTF\Account\AccountC')) | Out-Null
    Sync-RLHelperProfiles $testRoot
    $c = Join-Path $testRoot 'WTF\Account\AccountC\SavedVariables\RLHelper.lua'
    Assert-True ([IO.File]::ReadAllText($c).Contains((New-Profile 400))) 'An account without RLHelper data must receive the shared profiles.'
    $d = New-SavedFile 'AccountD' ([ordered]@{ 'Guild: A' = 1; 'Guild: C' = 600 })
    Sync-RLHelperProfiles $testRoot
    Assert-True ([IO.File]::ReadAllText($d).Contains((New-Profile 400))) 'A newly discovered account must not overwrite an established shared guild.'
    Assert-True ([IO.File]::ReadAllText($a).Contains((New-Profile 600))) 'A newly discovered guild must be added.'

    $before = [IO.File]::ReadAllText($a)
    $global:RLHelperSyncTestRunning = $true
    $rejected = $false
    try { Sync-RLHelperProfiles $testRoot } catch { $rejected = $true }
    $global:RLHelperSyncTestRunning = $false
    Assert-True $rejected 'Synchronization must refuse a running client.'
    Assert-True ([IO.File]::ReadAllText($a) -ceq $before) 'A running client must leave saved files untouched.'

    $e = New-SavedFile 'AccountE' ([ordered]@{ 'Guild: E' = 700 })
    [IO.File]::WriteAllText($e, 'RLHelperDB = unsupported')
    $before = [IO.File]::ReadAllText($a)
    $manifestPath = Join-Path $testRoot 'WTF\RLHelperSharedProfiles.json'
    $manifest = [IO.File]::ReadAllText($manifestPath)
    $rejected = $false
    try { Sync-RLHelperProfiles $testRoot } catch { $rejected = $true }
    Assert-True $rejected 'An unrecognized saved file must stop synchronization.'
    Assert-True ([IO.File]::ReadAllText($a) -ceq $before) 'Failed validation must not change another account.'
    Assert-True ([IO.File]::ReadAllText($manifestPath) -ceq $manifest) 'Failed validation must not change the shared store.'
    Write-Output "$checks settings synchronization checks passed."
} finally {
    if ($originalGetProcess) { Set-Item Function:\global:Get-Process $originalGetProcess.ScriptBlock }
    else { Remove-Item Function:\Get-Process }
    Remove-Variable RLHelperSyncTestRunning -Scope Global
    $resolvedRoot = [IO.Path]::GetFullPath($testRoot)
    $tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if ($resolvedRoot.StartsWith($tempParent, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolvedRoot).StartsWith('rlhelper-profiles-test-')) {
        Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
    }
}
