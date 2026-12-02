# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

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
