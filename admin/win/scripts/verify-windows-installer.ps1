# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Integration', 'FreeUpgrade', 'LoadedUpgrade', 'AfterRestart')]
    [string]$Scenario = 'Integration',
    [string]$InstallerPath,
    [string]$EvidencePath,
    [switch]$RequireDifferentDll
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/pending-replacement.ps1"

function Get-InstallDirectory {
    $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry32')
    try {
        $product = $machine.OpenSubKey('Software\Nextcloud GmbH\Nextcloud')
        if (!$product) { throw 'Nextcloud all-users installation registry entry is missing.' }
        try {
            $directory = $product.GetValue('Install_Dir')
            if (!$directory -or $product.GetValue('Install_Mode') -ne 'AllUsers') {
                throw 'Expected an all-users Nextcloud installation.'
            }
            return $directory
        } finally {
            $product.Dispose()
        }
    } finally {
        $machine.Dispose()
    }
}

function Assert-ShellIntegration([string]$Directory) {
    $client = Join-Path $Directory 'bin\nextcloud.exe'
    $dll = Join-Path $Directory 'bin\NCOverlays.dll'
    $shortcut = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Nextcloud.lnk'
    foreach ($path in $client, $dll, $shortcut) {
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing $path" }
    }
    $shell = New-Object -ComObject WScript.Shell
    if ($shell.CreateShortcut($shortcut).TargetPath -ine $client) {
        throw "The Start Menu shortcut does not point to $client."
    }

    $registry = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\ShellIconOverlayIdentifiers'
    $identifiers = Get-ChildItem -LiteralPath $registry
    foreach ($status in 'OK', 'OKShared', 'Sync', 'Warning', 'Error') {
        $handler = @($identifiers | Where-Object { $_.PSChildName.Trim() -ieq "Nextcloud$status" })
        if ($handler.Count -ne 1) { throw "Expected one Nextcloud $status overlay registration." }
        $classId = $handler[0].GetValue('')
        $server = Get-Item -LiteralPath "HKLM:\SOFTWARE\Classes\CLSID\$classId\InprocServer32"
        if ($server.GetValue('') -ine $dll) { throw "Nextcloud $status points to the wrong DLL." }
    }
    Write-Host "Verified the Start Menu shortcut and five x64 overlay registrations in $Directory."
}

function Invoke-Installer([int]$ExpectedExitCode) {
    $process = Start-Process -FilePath $installer -ArgumentList '/S /AllUsers' -Wait -PassThru -WindowStyle Hidden
    if ($process.ExitCode -ne $ExpectedExitCode) {
        throw "Installer exit code was $($process.ExitCode), expected $ExpectedExitCode."
    }
    Write-Host "Installer exit code $($process.ExitCode)."
}

function Get-DllHash([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Get-PendingMoves {
    $key = Get-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
    try {
        return ,$key.GetValue('PendingFileRenameOperations')
    } finally {
        $key.Dispose()
    }
}

if ($env:OS -ne 'Windows_NT' -or ![Environment]::Is64BitProcess) {
    throw 'Run this verification with 64-bit PowerShell on Windows.'
}

if ($Scenario -eq 'AfterRestart') {
    if (!$EvidencePath) { throw 'AfterRestart requires -EvidencePath from LoadedUpgrade.' }
    $record = Get-Content -Raw -LiteralPath $EvidencePath | ConvertFrom-Json
    $directory = Get-InstallDirectory
    $dll = Join-Path $directory 'bin\NCOverlays.dll'
    $pending = "$dll.nextcloud-update"
    if ($record.dll -ine $dll) { throw "The recorded DLL path differs from $dll." }
    if ((Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks -le $record.bootTicks) {
        throw 'Windows has not restarted since the update was queued.'
    }
    if ((Test-Path -LiteralPath $pending) -or (Test-PendingReplacement (Get-PendingMoves) $pending $dll)) {
        throw "Windows did not consume the pending replacement for $dll."
    }
    if ((Get-DllHash $dll) -ne $record.stagedHash) { throw "Unexpected post-restart hash for $dll." }
    Assert-ShellIntegration $directory
    Write-Host "Windows consumed the pending DLL replacement. SHA-256 $($record.stagedHash)."
    return
}

if (!$InstallerPath) { throw "$Scenario requires -InstallerPath." }
$installer = (Resolve-Path -LiteralPath $InstallerPath).ProviderPath
if ($Scenario -eq 'Integration') {
    Invoke-Installer 0
    Assert-ShellIntegration (Get-InstallDirectory)
    return
}

$directory = Get-InstallDirectory
$dll = Join-Path $directory 'bin\NCOverlays.dll'
$pending = "$dll.nextcloud-update"
if ((Test-Path -LiteralPath $pending) -or (Test-PendingReplacement (Get-PendingMoves) $pending $dll)) {
    throw 'Complete the previous Nextcloud update and restart before testing a new upgrade.'
}
$oldHash = Get-DllHash $dll

if ($Scenario -eq 'FreeUpgrade') {
    Invoke-Installer 0
    if ((Test-Path -LiteralPath $pending) -or (Test-PendingReplacement (Get-PendingMoves) $pending $dll)) {
        throw 'The free DLL upgrade unexpectedly queued a replacement.'
    }
    $installedHash = Get-DllHash $dll
    if ($RequireDifferentDll -and $installedHash -eq $oldHash) { throw 'The old and installed DLLs have the same hash.' }
    if (!$RequireDifferentDll -and $installedHash -ne $oldHash) { throw 'The reinstalled DLL has a different hash.' }
    Assert-ShellIntegration $directory
    Write-Host "Installed overlay SHA-256 $installedHash."
    return
}

# NativeLibrary is unavailable in Windows PowerShell.
if (!('NextcloudInstallerTest.NativeMethods' -as [type])) {
    Add-Type -Namespace NextcloudInstallerTest -Name NativeMethods -MemberDefinition @'
    [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
    public static extern System.IntPtr LoadLibrary(string fileName);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    public static extern bool FreeLibrary(System.IntPtr module);
'@
}
$module = [NextcloudInstallerTest.NativeMethods]::LoadLibrary($dll)
if ($module -eq [IntPtr]::Zero) {
    throw "Could not load $dll. Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
}
try {
    Invoke-Installer 3010
    $stagedHash = Get-DllHash $pending
    if ((Get-DllHash $dll) -ne $oldHash) { throw 'The loaded DLL changed before Windows restarted.' }
    if ($RequireDifferentDll -and $stagedHash -eq $oldHash) { throw 'The old and staged DLLs have the same hash.' }
    if (!$RequireDifferentDll -and $stagedHash -ne $oldHash) { throw 'The staged reinstall DLL has a different hash.' }
    $moves = Get-PendingMoves
    if (!(Test-PendingReplacement $moves $pending $dll)) {
        $related = $moves | Where-Object { $_ -like '*NCOverlays.dll*' }
        throw "Missing queued replacement '$pending' -> '$dll'. Registry entries: $($related -join ' | ')"
    }
    if ($EvidencePath) {
        [pscustomobject]@{
            dll = $dll
            oldHash = $oldHash
            stagedHash = $stagedHash
            bootTicks = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks
        } | ConvertTo-Json | Set-Content -LiteralPath $EvidencePath -Encoding ascii
    }
    Write-Host "Windows queued replacement from SHA-256 $oldHash to $stagedHash."
} finally {
    [void][NextcloudInstallerTest.NativeMethods]::FreeLibrary($module)
}
