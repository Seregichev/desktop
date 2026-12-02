# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

$ErrorActionPreference='Stop'
$install=Join-Path $PSScriptRoot 'fixture-app'
if (Test-Path -LiteralPath $install) { throw 'Use a fresh directory for this test.' }
$main=Join-Path $install 'bin\nextcloud.exe'
$dll=Join-Path $install 'bin\NCOverlays.dll'
$staged="$dll.nextcloud-update"
$guarded=Join-Path $install 'bin\guarded.dat'
$fixtureId = (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'fixture-id.txt')).Trim()
if ($fixtureId -notmatch '^[0-9a-f]{32}$') { throw 'Unexpected recovery fixture ID.' }
$product = "HKCU:\Software\NextcloudCodexRecovery-$fixtureId"
$uninstall = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\NextcloudCodexRecovery-$fixtureId"
if ((Test-Path -LiteralPath $product) -or (Test-Path -LiteralPath $uninstall)) {
    throw 'This recovery fixture already exists. Generate a new fixture.'
}
function Invoke-Fixture([string]$Name,[int]$Expected) {
    $exe=Join-Path $PSScriptRoot "$Name.exe"
    $process=Start-Process -FilePath $exe -ArgumentList "/S /D=$install" -Wait -PassThru
    "fixture $Name exit $($process.ExitCode), expected $Expected"
    if($process.ExitCode -ne $Expected){throw 'Unexpected installer result'}
}
Start-Transcript -LiteralPath "$PSScriptRoot/recovery-run.txt"
try {
    Invoke-Fixture old 0
    Set-Content -LiteralPath $staged -Value 'abandoned file from an interrupted setup'
    Invoke-Fixture new 0
    if(Test-Path -LiteralPath $staged){throw 'Stale DLL file remains'}
    if((Get-Content -Raw -LiteralPath $main) -notmatch 'new payload'){throw 'Updated files were not installed'}
    'PASS unqueued staging file recovered'

    Invoke-Fixture old 0
    $oldExe=(Get-FileHash -LiteralPath $main).Hash
    $oldDll=(Get-FileHash -LiteralPath $dll).Hash
    $stream=[IO.File]::Open($guarded,'Open','Read','Read')
    try {
        Invoke-Fixture new 15
    } finally { $stream.Dispose() }
    if((Get-FileHash -LiteralPath $main).Hash -ne $oldExe){throw 'Original EXE was not restored'}
    if((Get-FileHash -LiteralPath $dll).Hash -ne $oldDll){throw 'Original DLL was not restored'}
    if(!(Test-Path -LiteralPath (Join-Path $install 'uninstall.exe'))){throw 'Original uninstaller was not restored'}
    if((Get-ItemPropertyValue -LiteralPath $product -Name Install_Dir) -ne $install){throw 'Product metadata was not restored'}
    if((Get-ItemPropertyValue -LiteralPath $uninstall -Name DisplayVersion) -ne 'old-fixture'){throw 'Uninstall metadata was not restored'}
    'PASS failed Robocopy rolled back'
} catch {
    $_ | Out-Host
    exit 1
} finally {
    foreach ($key in $product, $uninstall) {
        if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key }
    }
    Stop-Transcript
}
