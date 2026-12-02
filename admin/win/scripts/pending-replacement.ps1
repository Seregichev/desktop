# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

param([string]$Source, [string]$Destination)

function Get-PendingMoves {
    $key = Get-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction Stop
    try {
        return ,$key.GetValue('PendingFileRenameOperations')
    } finally {
        $key.Dispose()
    }
}

function Test-PendingReplacement {
    param([string[]]$Moves, [string]$Source, [string]$Destination)

    $expectedSource = '\??\' + $Source
    $expectedDestination = '!\??\' + $Destination
    for ($index = 0; $index + 1 -lt $Moves.Count; $index += 2) {
        $entrySource = $Moves[$index] -replace '^\*[0-9]+(?=\\\?{2}\\)', ''
        $entryDestination = $Moves[$index + 1] -replace '^\*[0-9]+(?=!\\\?{2}\\)', ''
        if ($entrySource -ieq $expectedSource -and $entryDestination -ieq $expectedDestination) {
            return $true
        }
    }
    return $false
}

if ($MyInvocation.InvocationName -ne '.') {
    if (!$Source -or !$Destination) { exit 20 }
    try {
        if (Test-PendingReplacement (Get-PendingMoves) $Source $Destination) { exit 10 }
        exit 0
    } catch {
        Write-Error $_
        exit 20
    }
}
