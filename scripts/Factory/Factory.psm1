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

# Strict mode throws on a missing property; JSON from other tools is checked with this instead.
# Returns nothing (not $null) when the property is absent, so @() around it stays empty.
function Get-OptionalProperty {
    param($InputObject, [string] $Name)

    if ($null -ne $InputObject -and $InputObject.PSObject.Properties[$Name] -and $null -ne $InputObject.$Name) {
        $InputObject.$Name
    }
}

function Read-OutdatedReport {
    <#
    .SYNOPSIS
    Reads a dotnet-outdated JSON report and returns every outdated package once.

    .DESCRIPTION
    A package is outdated when its resolved version differs from its latest version; the tool's
    UpgradeSeverity is ignored because it can be non-"None" for matching pre-release versions.
    dotnet-outdated writes no report when nothing is outdated, so a missing report is accepted
    only when -ToolOutputPath shows the tool's "No outdated dependencies were detected" line.
    Returns objects with Name, Current and Latest, sorted by Name.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [string] $ToolOutputPath
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        $toolOutput = if ($ToolOutputPath -and (Test-Path -LiteralPath $ToolOutputPath)) {
            Get-Content -LiteralPath $ToolOutputPath -Raw
        }
        if ($toolOutput -notmatch 'No outdated dependencies were detected') {
            throw "The report '$Path' was not written and the tool never said that everything is current. Treating this as a failed check, not as 'nothing outdated'."
        }
        return @()
    }

    $report = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $dependencies = @(
        foreach ($project in @(Get-OptionalProperty $report 'Projects')) {
            foreach ($targetFramework in @(Get-OptionalProperty $project 'TargetFrameworks')) {
                @(Get-OptionalProperty $targetFramework 'Dependencies')
            }
        }
    ) | Where-Object { (Get-OptionalProperty $_ 'ResolvedVersion') -and (Get-OptionalProperty $_ 'LatestVersion') }

    if (@($dependencies).Count -eq 0) {
        throw "'$Path' has no dependency with both 'ResolvedVersion' and 'LatestVersion'; the dotnet-outdated report schema may have changed. Refusing to infer that nothing is outdated."
    }

    $outdated = [ordered]@{}
    foreach ($dependency in $dependencies) {
        if ($dependency.ResolvedVersion -ne $dependency.LatestVersion) {
            $outdated[$dependency.Name] = [pscustomobject]@{
                Name    = $dependency.Name
                Current = $dependency.ResolvedVersion
                Latest  = $dependency.LatestVersion
            }
        }
    }

    @($outdated.Values | Sort-Object -Property Name)
}

function Get-BundledAnalyzerId {
    <#
    .SYNOPSIS
    Returns the Bundled analyzer package ids: the dependencies listed in the Package's nuspec.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string] $NuspecPath
    )

    $nuspec = [xml](Get-Content -LiteralPath $NuspecPath -Raw)
    $ids = @($nuspec.package.metadata.dependencies.dependency | ForEach-Object { $_.id })
    if ($ids.Count -eq 0) {
        throw "No <dependency> elements found in '$NuspecPath'; refusing to classify packages against an empty list."
    }

    $ids
}

function Select-BumpPath {
    <#
    .SYNOPSIS
    Sorts outdated packages into Bundled analyzers and other packages and picks the Factory path.

    .DESCRIPTION
    Path is 'Analyzer' when any Bundled analyzer is outdated (the other packages are bumped on the
    same branch), 'Lightweight' when only other packages are outdated, and 'None' otherwise.
    A Bundled analyzer whose latest version is a pre-release is never bumped; it is returned in
    Skipped instead. Package ids compare case-insensitively, as NuGet ids do.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [pscustomobject[]] $Package,

        [Parameter(Mandatory)]
        [string[]] $AnalyzerId
    )

    $analyzers = [System.Collections.Generic.List[object]]::new()
    $others = [System.Collections.Generic.List[object]]::new()
    $skipped = [System.Collections.Generic.List[object]]::new()

    foreach ($candidate in $Package) {
        if ($AnalyzerId -notcontains $candidate.Name) {
            $others.Add($candidate)
        }
        elseif ($candidate.Latest -match '-') {
            $skipped.Add($candidate)
        }
        else {
            $analyzers.Add($candidate)
        }
    }

    $path = if ($analyzers.Count -gt 0) { 'Analyzer' } elseif ($others.Count -gt 0) { 'Lightweight' } else { 'None' }

    [pscustomobject]@{
        Path      = $path
        Analyzers = $analyzers.ToArray()
        Others    = $others.ToArray()
        Skipped   = $skipped.ToArray()
    }
}

function ConvertFrom-ForcePackage {
    <#
    .SYNOPSIS
    Parses the force_package dispatch input, 'Name@version', into Name and Version.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Value
    )

    if ($Value -notmatch '^(?<name>[A-Za-z0-9_.-]+)@(?<version>[0-9][A-Za-z0-9.+-]*)$') {
        throw "force_package must be Name@version (for example Shouldly@4.4.0), not '$Value'."
    }

    [pscustomobject]@{
        Name    = $Matches['name']
        Version = $Matches['version']
    }
}

# Matches one PackageReference/PackageVersion start tag, with its Include and version attributes in
# either order. The attribute name is matched case-insensitively because this repo's
# Directory.Packages.props writes `version=` in lower case.
$script:PackageTagPattern = '(?is)<(?:PackageReference|PackageVersion)\b[^>]*>'
$script:IncludePattern = '(?i)\bInclude\s*=\s*"(?<name>[^"]*)"'
$script:VersionPattern = '(?i)\bVersion\s*=\s*"(?<version>[^"]*)"'
$script:ExcludedFolders = @('bin', 'obj', '.git', 'node_modules', 'TestResults')

function Find-VersionReference {
    <#
    .SYNOPSIS
    Finds every version reference to a package in the .props and .csproj files under a root.

    .DESCRIPTION
    A version reference is a PackageReference or PackageVersion element whose Include matches the
    package id (case-insensitively) and that carries a Version attribute. Build output folders
    (bin, obj) are skipped. Returns objects with Path (relative to Root), Version, Index and Length
    (the position of the version value in the file text).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [string] $Root
    )

    $rootPath = (Resolve-Path -LiteralPath $Root).ProviderPath
    $files = Get-ChildItem -LiteralPath $rootPath -Recurse -File -Include '*.props', '*.csproj' |
        Where-Object {
            $segments = [System.IO.Path]::GetRelativePath($rootPath, $_.FullName) -split '[\\/]'
            -not ($segments | Where-Object { $script:ExcludedFolders -contains $_ })
        } |
        Sort-Object -Property FullName

    foreach ($file in $files) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        foreach ($tag in [regex]::Matches($text, $script:PackageTagPattern)) {
            $include = [regex]::Match($tag.Value, $script:IncludePattern)
            $version = [regex]::Match($tag.Value, $script:VersionPattern)
            if ($include.Success -and $version.Success -and $include.Groups['name'].Value -ieq $Name) {
                $value = $version.Groups['version']
                [pscustomobject]@{
                    Path    = [System.IO.Path]::GetRelativePath($rootPath, $file.FullName)
                    Version = $value.Value
                    Index   = $tag.Index + $value.Index
                    Length  = $value.Length
                }
            }
        }
    }
}

function Update-VersionReference {
    <#
    .SYNOPSIS
    Moves a package's single version reference to a new version.

    .DESCRIPTION
    Throws, changing nothing, when the package has no version reference or more than one: the
    Factory never guesses which reference to change. Only the version value is rewritten; the
    file's encoding (including a UTF-8 BOM) and line endings are kept. Returns Name, Path, From
    and To.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [string] $Version,

        [Parameter(Mandatory)]
        [string] $Root
    )

    $found = @(Find-VersionReference -Name $Name -Root $Root)
    if ($found.Count -eq 0) {
        throw "Found no version reference to '$Name' in the .props or .csproj files under '$Root'."
    }
    if ($found.Count -gt 1) {
        $where = ($found | ForEach-Object { "$($_.Path) ($($_.Version))" }) -join ', '
        throw "Found $($found.Count) version references to '$Name': $where. Refusing to guess which one to change."
    }

    $reference = $found[0]
    $fullPath = Join-Path (Resolve-Path -LiteralPath $Root).ProviderPath $reference.Path
    if ($PSCmdlet.ShouldProcess($reference.Path, "Update $Name from $($reference.Version) to $Version")) {
        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $text = [System.IO.File]::ReadAllText($fullPath)
        $updated = $text.Substring(0, $reference.Index) + $Version + $text.Substring($reference.Index + $reference.Length)
        [System.IO.File]::WriteAllText($fullPath, $updated, [System.Text.UTF8Encoding]::new($hasBom))
    }

    [pscustomobject]@{
        Name = $Name
        Path = $reference.Path
        From = $reference.Version
        To   = $Version
    }
}

# Factory naming. The PRD title is shared by both paths' PR titles; the Analyzer bump branch carries
# the PRD number (AGENTS.md's PRD-linked rule), the Lightweight bump branch does not.
$script:FactoryTitlePattern = '^Update packages \d{4}-\d{2}-\d{2}$'
$script:FactoryBranchPattern = '^feat/(\d+-)?update-packages-\d{4}-\d{2}-\d{2}$'

function Find-OpenFactoryWork {
    <#
    .SYNOPSIS
    Returns the earlier Factory PRDs and PRs that are still open.

    .DESCRIPTION
    Takes the open issues (number, title, labels) and open PRs (number, headRefName) as returned by
    `gh ... --json`. A Factory PRD is an issue labelled `prd` titled `Update packages YYYY-MM-DD`;
    a Factory PR is one whose branch is `feat/[<PRD>-]update-packages-YYYY-MM-DD`. Returns objects
    with Kind ('PRD' or 'PR'), Number and Title, PRDs first.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Issue,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $PullRequest
    )

    foreach ($candidate in $Issue) {
        $labels = @(Get-OptionalProperty $candidate 'labels' | ForEach-Object { $_.name })
        if ($labels -contains 'prd' -and $candidate.title -match $script:FactoryTitlePattern) {
            [pscustomobject]@{ Kind = 'PRD'; Number = [int]$candidate.number; Title = $candidate.title }
        }
    }

    foreach ($candidate in $PullRequest) {
        if ($candidate.headRefName -match $script:FactoryBranchPattern) {
            [pscustomobject]@{ Kind = 'PR'; Number = [int]$candidate.number; Title = (Get-OptionalProperty $candidate 'title') }
        }
    }
}

function New-LightweightChange {
    <#
    .SYNOPSIS
    Builds the branch name, PR title, commit message and PR body for a Lightweight bump.

    .DESCRIPTION
    Takes the results of Update-VersionReference (Name, Path, From, To) and the run date. The
    date is formatted as UTC yyyy-MM-dd.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject[]] $Bump,

        [Parameter(Mandatory)]
        [datetime] $Date,

        [string] $RunUrl
    )

    $day = $Date.ToUniversalTime().ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
    $title = "Update packages $day"

    $commitLines = @($title, '') + @($Bump | ForEach-Object { "Bump $($_.Name) from $($_.From) to $($_.To)" })

    $bodyLines = @(
        'Lightweight bump opened by the Factory. No PRD, no changelog entry and no Release.'
        ''
        '| Package | From | To | File |'
        '| --- | --- | --- | --- |'
    )
    $bodyLines += @($Bump | ForEach-Object { "| $($_.Name) | $($_.From) | $($_.To) | ``$($_.Path -replace '\\', '/')`` |" })
    if ($RunUrl) {
        $bodyLines += @('', "Opened by [this Factory run]($RunUrl).")
    }

    [pscustomobject]@{
        Branch        = "feat/update-packages-$day"
        Title         = $title
        CommitMessage = $commitLines -join "`n"
        Body          = $bodyLines -join "`n"
    }
}

function Get-MergeAction {
    <#
    .SYNOPSIS
    Decides the await-merge job's next move from one `gh pr view --json
    state,mergeStateStatus,statusCheckRollup` snapshot.

    .DESCRIPTION
    Returns Action and Reason. Action is one of:
    - Merged: the PR is merged.
    - Wait: checks are running, or they passed and auto-merge has not landed yet.
    - UpdateBranch: the PR is BEHIND main and the branch has not been updated yet (-BranchUpdated).
    - Fail: the PR was closed, has conflicts, a check failed, or it is BEHIND again after its one
      update with no checks left to run. The Factory never retries or updates twice.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object] $PullRequest,

        [switch] $BranchUpdated
    )

    $result = { param($Action, $Reason) [pscustomobject]@{ Action = $Action; Reason = $Reason } }

    switch ($PullRequest.state) {
        'MERGED' { return & $result 'Merged' 'The PR is merged.' }
        'CLOSED' { return & $result 'Fail' 'The PR was closed without merging.' }
    }

    $failedConclusions = 'FAILURE', 'CANCELLED', 'TIMED_OUT', 'ACTION_REQUIRED', 'STARTUP_FAILURE', 'ERROR'
    $pending = $false
    foreach ($check in @(Get-OptionalProperty $PullRequest 'statusCheckRollup')) {
        $name = Get-OptionalProperty $check 'name'
        if (-not $name) { $name = Get-OptionalProperty $check 'context' }
        # CheckRun reports status + conclusion; a commit StatusContext reports only state.
        $conclusion = Get-OptionalProperty $check 'conclusion'
        if (-not $conclusion) { $conclusion = Get-OptionalProperty $check 'state' }
        $status = Get-OptionalProperty $check 'status'

        if ($failedConclusions -contains $conclusion) {
            return & $result 'Fail' "The check '$name' finished with $conclusion."
        }
        if (($status -and $status -ne 'COMPLETED') -or $conclusion -in 'PENDING', 'EXPECTED') {
            $pending = $true
        }
    }

    switch ($PullRequest.mergeStateStatus) {
        'DIRTY' { return & $result 'Fail' 'The PR has merge conflicts with main.' }
        'BEHIND' {
            if (-not $BranchUpdated) {
                return & $result 'UpdateBranch' 'The PR is behind main; updating the branch once.'
            }
            if (-not $pending) {
                return & $result 'Fail' 'The PR is behind main again and its branch was already updated once.'
            }
        }
    }

    if ($pending) {
        return & $result 'Wait' 'Checks are still running.'
    }
    & $result 'Wait' 'Checks passed; waiting for auto-merge.'
}

function New-FailureComment {
    <#
    .SYNOPSIS
    Builds the comment the Factory posts on its PRD or PR when a run fails.

    .DESCRIPTION
    Takes the `jobs` array of `GET /repos/{owner}/{repo}/actions/runs/{run_id}/jobs` and names the
    first job that failed (or was cancelled or timed out) and its first failed step.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Job,

        [Parameter(Mandatory)]
        [string] $RunUrl
    )

    $failed = 'failure', 'cancelled', 'timed_out'
    $failedJob = $Job | Where-Object { $failed -contains (Get-OptionalProperty $_ 'conclusion') } | Select-Object -First 1
    $footer = 'The Factory does not retry. Fix the cause, then re-run the workflow or finish by hand.'

    if (-not $failedJob) {
        return "The Factory run failed. See [this Factory run]($RunUrl).`n$footer"
    }

    $failedStep = @(Get-OptionalProperty $failedJob 'steps') |
        Where-Object { $failed -contains (Get-OptionalProperty $_ 'conclusion') } |
        Select-Object -First 1
    $where = "job ``$($failedJob.name)``"
    if ($failedStep) {
        $where += ", step ``$($failedStep.name)``"
    }

    @(
        "The Factory run failed in $where."
        ''
        "See [the failing job]($($failedJob.html_url)) in [this Factory run]($RunUrl)."
        $footer
    ) -join "`n"
}

Export-ModuleMember -Function Get-NextVersionTag, Read-OutdatedReport, Get-BundledAnalyzerId, Select-BumpPath, ConvertFrom-ForcePackage, Find-VersionReference, Update-VersionReference, Find-OpenFactoryWork, New-LightweightChange, Get-MergeAction, New-FailureComment
