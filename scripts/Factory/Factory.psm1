#Requires -Version 7
# Factory module: the pure, deterministic logic shared by the Factory workflow, the release-tag
# script and the /update-nuget-packages skill. Functions here take inputs and return values; they
# never call git, gh, dotnet or claude. Tests live in ./tests and run with Invoke-Pester.

Set-StrictMode -Version Latest

function Get-NextVersionTag {
    <#
    .SYNOPSIS
    Computes the next release tag from a list of existing git tags.

    .DESCRIPTION
    Only tags of the exact form vX.Y.Z are considered; anything else is ignored. The highest tag is
    chosen by numeric comparison of its parts. When no tag qualifies, the previous tag is v0.0.0.
    Returns an object with Previous (the highest existing tag) and Next (the bumped tag).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [AllowNull()]
        [string[]] $Tag,

        [ValidateSet('Major', 'Minor', 'Patch')]
        [string] $Bump = 'Patch'
    )

    $highest = [version]'0.0.0'
    foreach ($candidate in @($Tag)) {
        if ($candidate -match '^v(\d+)\.(\d+)\.(\d+)$') {
            $parsed = [version]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
            if ($parsed -gt $highest) {
                $highest = $parsed
            }
        }
    }

    $next = switch ($Bump) {
        'Major' { [version]::new($highest.Major + 1, 0, 0) }
        'Minor' { [version]::new($highest.Major, $highest.Minor + 1, 0) }
        default { [version]::new($highest.Major, $highest.Minor, $highest.Build + 1) }
    }

    [pscustomobject]@{
        Previous = "v$highest"
        Next     = "v$next"
    }
}

Export-ModuleMember -Function Get-NextVersionTag
