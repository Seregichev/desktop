# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../pending-replacement.ps1"

$source = 'C:\Program Files\Nextcloud\bin\NCOverlays.dll.nextcloud-update'
$destination = 'C:\Program Files\Nextcloud\bin\NCOverlays.dll'

function Assert-Queue([string]$Case, [string[]]$Moves, [bool]$Expected) {
    $actual = Test-PendingReplacement $Moves $source $destination
    if ($actual -ne $Expected) { throw "$Case returned $actual, expected $Expected." }
    Write-Host "Passed $Case"
}

# GitHub Windows runner 46768206346 reported both entries with *1.
Assert-Queue 'runner replacement' @(
    '*1\??\C:\Program Files\Nextcloud\bin\NCOverlays.dll.nextcloud-update',
    '*1!\??\C:\Program Files\Nextcloud\bin\NCOverlays.dll'
) $true

Assert-Queue 'VM replacement with unrelated deletion' @(
    '\??\C:\Temp\cleanup.tmp', '',
    ("\??\$source").ToUpperInvariant(), "!\??\$destination"
) $true

Assert-Queue 'wrong target' @("*1\??\$source", '*1!\??\C:\Other\NCOverlays.dll') $false
Assert-Queue 'missing overwrite flag' @("\??\$source", "\??\$destination") $false
Assert-Queue 'entries from different pairs' @(
    '\??\C:\Temp\cleanup.tmp', "\??\$source",
    "!\??\$destination", ''
) $false
Assert-Queue 'truncated replacement' @("\??\$source") $false
Assert-Queue 'empty queue' @() $false
