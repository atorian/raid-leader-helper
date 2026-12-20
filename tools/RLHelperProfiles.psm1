Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ProfileHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes(($Text -replace "`r`n", "`n"))
        return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '')
    } finally { $sha.Dispose() }
}

function Read-SavedProfiles([string]$Text) {
    # WoW's serializer uses one tab for root fields and two for profile entries.
    # Parse only that generated format; never execute Lua or inspect character data.
    if ($Text -notmatch '(?m)^RLHelperDB = \{\r?$') { throw 'Expected a WoW RLHelperDB file.' }
    $block = [regex]::Match($Text, '(?ms)^\t\["profiles"\] = (?<table>\{\r?\n.*?^\t\}),?\r?$')
    if (-not $block.Success) { throw 'Unrecognized RLHelper profiles table; no files were changed.' }
    $table = $block.Groups['table']
    $body = $table.Value.Substring(1, $table.Length - 2)
    $pattern = '(?ms)^\t\t(?<key>\["(?:\\.|[^"\\\r\n])*"\]) = (?<value>\{\r?\n.*?^\t\t\}),?\r?$'
    $profiles = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($entry in [regex]::Matches($body, $pattern)) {
        $profiles.Add($entry.Groups['key'].Value, $entry.Groups['value'].Value)
    }
    if (-not [string]::IsNullOrWhiteSpace([regex]::Replace($body, $pattern, ''))) {
        throw 'Unrecognized profile entry; no files were changed.'
    }
    return @{ Profiles = $profiles; Start = $table.Index; Length = $table.Length }
}

function Write-AtomicText([string]$Path, [string]$Text) {
    $temporary = $Path + '.rlhelper-' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temporary, $Text, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) {
            [IO.File]::Replace($temporary, $Path, $Path + '.rlhelper-sync.bak')
        } else {
            [IO.File]::Move($temporary, $Path)
        }
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Sync-RLHelperProfiles {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$GameDirectory)

    if (Get-Process -Name Wow -ErrorAction SilentlyContinue) {
        throw 'Close WoW before synchronizing RLHelper profiles.'
    }
    $accountsPath = Join-Path $GameDirectory 'WTF\Account'
    if (-not (Test-Path -LiteralPath $accountsPath -PathType Container)) {
        throw 'The selected game directory has no WTF\Account folder.'
    }
    $statePath = Join-Path $GameDirectory 'WTF\RLHelperSharedProfiles.json'
    $firstSync = -not [IO.File]::Exists($statePath)
    $shared = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $previous = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    if (-not $firstSync) {
        $state = [IO.File]::ReadAllText($statePath) | ConvertFrom-Json
        if ($state.SchemaVersion -ne 1) { throw 'Unsupported shared profile format.' }
        foreach ($profile in $state.Profiles) { $shared.Add($profile.Key, $profile.Value) }
        foreach ($account in $state.Accounts) {
            $hashes = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
            foreach ($profile in $account.Profiles) { $hashes.Add($profile.Key, $profile.Hash) }
            $previous.Add($account.Name, $hashes)
        }
    }

    # Read and validate every input before writing anything. Newest file wins only
    # during the initial merge; later merges compare each profile with its snapshot.
    $records = @(foreach ($account in Get-ChildItem -LiteralPath $accountsPath -Directory) {
        $path = Join-Path $account.FullName 'SavedVariables\RLHelper.lua'
        $text = if ([IO.File]::Exists($path)) { [IO.File]::ReadAllText($path) } else {
            "`r`nRLHelperDB = {`r`n`t[`"profiles`"] = {`r`n`t},`r`n}`r`n"
        }
        $parsed = Read-SavedProfiles $text
        [pscustomobject]@{ Name = $account.Name; Path = $path; Text = $text; Parsed = $parsed
            Modified = if ([IO.File]::Exists($path)) { [IO.File]::GetLastWriteTimeUtc($path) } else { [datetime]::MinValue } }
    })
    foreach ($record in ($records | Sort-Object Modified, Name)) {
        foreach ($entry in $record.Parsed.Profiles.GetEnumerator()) {
            $changed = $previous.ContainsKey($record.Name) -and
                $previous[$record.Name].ContainsKey($entry.Key) -and
                $previous[$record.Name][$entry.Key] -ne (Get-ProfileHash $entry.Value)
            if ($firstSync -or -not $shared.ContainsKey($entry.Key) -or $changed) {
                $shared[$entry.Key] = $entry.Value
            }
        }
    }
    if ($shared.Count -eq 0) { return }
    $table = "{`r`n"
    $profiles = @(foreach ($key in ($shared.Keys | Sort-Object -CaseSensitive)) {
        $value = $shared[$key] -replace '\r?\n', "`r`n"
        $table += "`t`t$key = $value,`r`n"
        [pscustomobject]@{ Key = $key; Value = $value }
    })
    $table += "`t}"
    $snapshots = @(foreach ($profile in $profiles) {
        [pscustomobject]@{ Key = $profile.Key; Hash = Get-ProfileHash $profile.Value }
    })
    foreach ($record in $records) {
        $text = $record.Text.Substring(0, $record.Parsed.Start) + $table +
            $record.Text.Substring($record.Parsed.Start + $record.Parsed.Length)
        if ($text -cne $record.Text) {
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($record.Path)) | Out-Null
            Write-AtomicText $record.Path $text
        }
    }
    $state = [ordered]@{ SchemaVersion = 1; Profiles = $profiles; Accounts = @(
        foreach ($record in $records) { [pscustomobject]@{ Name = $record.Name; Profiles = $snapshots } }
    ) }
    Write-AtomicText $statePath ($state | ConvertTo-Json -Depth 8)
}

Export-ModuleMember -Function Sync-RLHelperProfiles
