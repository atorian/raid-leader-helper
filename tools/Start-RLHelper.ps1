param(
    [string]$GameDirectory = (Join-Path $PSScriptRoot '..\..\..\..'),
    [switch]$SyncOnly,
    [switch]$ShowErrors
)
$ErrorActionPreference = 'Stop'
$mutex = $null
$locked = $false
try {
    $GameDirectory = (Resolve-Path -LiteralPath $GameDirectory).Path
    Import-Module (Join-Path $PSScriptRoot 'RLHelperProfiles.psm1') -Force
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $id = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($GameDirectory.ToLowerInvariant())))
    } finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, ('Local\RLHelperProfiles-' + $id))
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'RLHelper is already launching or running WoW.' }
    $executable = Join-Path $GameDirectory 'Wow.exe'
    if (-not $SyncOnly -and -not [IO.File]::Exists($executable)) { throw 'Wow.exe was not found.' }
    Sync-RLHelperProfiles -GameDirectory $GameDirectory
    if (-not $SyncOnly) {
        $game = Start-Process -FilePath $executable -WorkingDirectory $GameDirectory -WindowStyle Normal -PassThru
        $game.WaitForExit()
        Sync-RLHelperProfiles -GameDirectory $GameDirectory
    }
} catch {
    if (-not $ShowErrors) { throw }
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'RLHelper') | Out-Null
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
