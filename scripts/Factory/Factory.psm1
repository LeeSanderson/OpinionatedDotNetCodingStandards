#Requires -Version 7
# Factory module: the pure, deterministic logic shared by the Factory workflow, the release-tag
# script and the /update-nuget-packages skill. Functions here take inputs and return values; they
# never call git, gh, dotnet or claude. Tests live in ./tests and run with Invoke-Pester.

Set-StrictMode -Version Latest

#region Claude co-author
# The trailer every Factory commit that holds Claude's edits ends with (Tickets, build repair,
# release notes). The author stays Opinionated Factory.

$script:ClaudeCoAuthor = 'Co-Authored-By: Claude <noreply@anthropic.com>'

function Add-ClaudeCoAuthor {
    <#
    .SYNOPSIS
    Ends a commit message with the Claude co-author trailer, once.

    .DESCRIPTION
    Factory commits that contain Claude's edits carry this trailer; the author stays Opinionated
    Factory.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Message
    )

    if ($Message -match "(?m)^$([regex]::Escape($script:ClaudeCoAuthor))\s*$") {
        return $Message
    }
    $Message.TrimEnd() + "`n`n" + $script:ClaudeCoAuthor
}
#endregion Claude co-author

#region Versions
# Release tag arithmetic for the release-tag script and the Factory.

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
#endregion Versions

#region Outdated report and bump path
# Reading dotnet-outdated's report and choosing the Analyzer, Lightweight or no bump.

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
#endregion Outdated report and bump path

#region Version references
# Finding and moving the single version reference of a package that isn't a Bundled analyzer.

# Matches one PackageReference/PackageVersion start tag, with its Include and version attributes in
# either order. The attribute name is matched case-insensitively because this repo's
# Directory.Packages.props writes `version=` in lower case.
$script:PackageTagPattern = '(?is)<(?:PackageReference|PackageVersion)\b[^>]*>'
$script:IncludePattern = '(?i)\bInclude\s*=\s*"(?<name>[^"]*)"'
$script:VersionPattern = '(?i)\bVersion\s*=\s*"(?<version>[^"]*)"'
# 'fixtures' holds the Pester tests' sample projects, whose references are not real ones.
$script:ExcludedFolders = @('bin', 'obj', '.git', 'node_modules', 'TestResults', 'fixtures')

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
#endregion Version references

#region Lightweight bump and open Factory work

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
#endregion Lightweight bump and open Factory work

#region Merge and failure notification
# Waiting for a PR to merge, and what the Factory posts when a run fails.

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
#endregion Merge and failure notification

#region Analyzer editorconfigs
# Reading the editorconfig generator's output and the curated analyzer editorconfigs.

function Get-FailureNotificationAction {
    <#
    .SYNOPSIS
    Decides how notify-failure reports a failed run: Comment on the PRD or PR (-Number), OpenIssue
    when the run failed before either existed, or None on a dry run.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string] $Number,

        [switch] $DryRun
    )

    if ($DryRun) { return 'None' }
    if ([string]::IsNullOrWhiteSpace($Number)) { return 'OpenIssue' }
    'Comment'
}

function New-FailureIssue {
    <#
    .SYNOPSIS
    Builds the tracking issue notify-failure opens when a run failed before it created a PRD or PR
    (detect, the bump, the outdated gate, build repair): Title and Body.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Job,

        [Parameter(Mandatory)]
        [string] $RunUrl,

        [string] $Note
    )

    $failed = 'failure', 'cancelled', 'timed_out'
    $failedJob = @($Job) | Where-Object { $failed -contains (Get-OptionalProperty $_ 'conclusion') } | Select-Object -First 1
    $title = 'Factory run failed'
    if ($failedJob) {
        $title += " in $($failedJob.name)"
        $failedStep = @(Get-OptionalProperty $failedJob 'steps') |
            Where-Object { $failed -contains (Get-OptionalProperty $_ 'conclusion') } |
            Select-Object -First 1
        if ($failedStep) {
            $title += ": $($failedStep.name)"
        }
    }

    $body = (New-FailureComment -Job $Job -RunUrl $RunUrl) +
        "`n`nThe run failed before it created a PRD or PR, so the Factory opened this issue instead. Nothing was pushed. Close it once the cause is fixed."
    if (-not [string]::IsNullOrWhiteSpace($Note)) {
        $body += "`n`n$Note"
    }
    [pscustomobject]@{ Title = $title; Body = $body }
}

function Read-EditorConfigUpdate {
    <#
    .SYNOPSIS
    Parses the console output of scripts/UpdateAnalyzerEditorConfigs.cs.

    .DESCRIPTION
    The script prints one block per editorconfig: the file name, then `Added:` and `Stale:` lines
    listing rule IDs (or `(none)`). Returns one object per block with EditorConfig, Package (the
    file name without `Analyzer.` / `.editorconfig`, and StyleCop's `.Unstable` suffix), Added and
    Stale. Throws when the output has no block, or a block lacks either line, so a crashed
    generator is never read as "no new rules".
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text
    )

    $blocks = [System.Collections.Generic.List[object]]::new()
    $current = $null
    foreach ($line in ($Text -split '\r?\n')) {
        if ($line -match '^(?<file>Analyzer\.\S+\.editorconfig):$') {
            $file = $Matches['file']
            $package = $file -replace '^Analyzer\.', '' -replace '\.editorconfig$', '' -replace '\.Unstable$', ''
            $current = [ordered]@{ EditorConfig = $file; Package = $package; Added = $null; Stale = $null }
            $blocks.Add($current)
        }
        elseif ($null -ne $current -and $line -match '^\s+(?<kind>Added|Stale): (?<ids>.+)$') {
            $ids = $Matches['ids'].Trim()
            # Assigned directly: an `if` expression would unroll the empty array into $null.
            $list = [string[]]@()
            if ($ids -ne '(none)') { $list = [string[]]($ids -split ',\s*') }
            $current[$Matches['kind']] = $list
        }
    }

    if ($blocks.Count -eq 0) {
        throw "The editorconfig generator output has no editorconfig blocks; it probably failed. Output:`n$Text"
    }

    foreach ($block in $blocks) {
        if ($null -eq $block.Added -or $null -eq $block.Stale) {
            throw "The generator output for '$($block.EditorConfig)' has no Added: or Stale: line."
        }
        [pscustomobject]$block
    }
}

function Get-NewlyStaleRule {
    <#
    .SYNOPSIS
    Returns the rules that became stale with this bump.

    .DESCRIPTION
    The generator reports every stale block still in a file on every run, so a rule is newly stale
    only when it is Stale after the bump and was not Stale before it. Takes two results of
    Read-EditorConfigUpdate and returns Id, Package and EditorConfig, in the order of -After.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Before,

        [Parameter(Mandatory)]
        [object[]] $After
    )

    $previous = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($block in $Before) {
        foreach ($id in @($block.Stale)) { [void]$previous.Add($id) }
    }

    foreach ($block in $After) {
        foreach ($id in @($block.Stale)) {
            if (-not $previous.Contains($id)) {
                [pscustomobject]@{ Id = $id; Package = $block.Package; EditorConfig = $block.EditorConfig }
            }
        }
    }
}

function Read-EditorConfigRule {
    <#
    .SYNOPSIS
    Reads the rule blocks of a generated analyzer editorconfig.

    .DESCRIPTION
    Each rule is a `dotnet_diagnostic.<Id>.severity = <value>` line under a contiguous block of
    comment lines written by the generator: `# <Id>: <Title>`, an optional `# Help link: <url>`
    and `# Enabled: <bool>, Severity: <upstream default>`. Header comments above the first block
    are separated by a blank line, so they are never read as part of a rule. Returns Id, Title,
    HelpLink (empty when absent), Enabled, DefaultSeverity and Severity (the curated value).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $lines = (Get-Content -LiteralPath $Path -Raw) -split '\r?\n'
    for ($index = 0; $index -lt $lines.Count; $index++) {
        if ($lines[$index] -notmatch '^dotnet_diagnostic\.(?<id>.+?)\.severity\s*=\s*(?<severity>\S+)\s*$') {
            continue
        }

        $rule = [ordered]@{
            Id              = $Matches['id']
            Title           = ''
            HelpLink        = ''
            Enabled         = $true
            DefaultSeverity = ''
            Severity        = $Matches['severity']
        }
        for ($above = $index - 1; $above -ge 0 -and $lines[$above].StartsWith('#'); $above--) {
            $comment = $lines[$above]
            if ($comment -match '^# Help link: (?<url>\S+)\s*$') {
                $rule.HelpLink = $Matches['url']
            }
            elseif ($comment -match '^# Enabled: (?<enabled>\w+), Severity: (?<severity>\w+)\s*$') {
                $rule.Enabled = $Matches['enabled'] -eq 'True'
                $rule.DefaultSeverity = $Matches['severity']
            }
            elseif ($comment.StartsWith("# $($rule.Id): ", [System.StringComparison]::Ordinal)) {
                $rule.Title = $comment.Substring("# $($rule.Id): ".Length).TrimEnd()
            }
        }

        [pscustomobject]$rule
    }
}
#endregion Analyzer editorconfigs

#region Rule docs and test files
# Help links, test method names, Rule doc discovery and where each Added rule's test goes.

# Help links the repo's Rule docs use, by rule ID prefix. {id} is the rule ID as written, {lower}
# lower-cased, {digits} its number. Sonar's editorconfig carries no help links, and StyleCop's
# points at a site the repo's Rule docs don't use, so both are always computed.
$script:HelpLinkPattern = @{
    CA  = 'https://learn.microsoft.com/dotnet/fundamentals/code-analysis/quality-rules/{lower}'
    IDE = 'https://learn.microsoft.com/dotnet/fundamentals/code-analysis/style-rules/{lower}'
    MA  = 'https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/{id}.md'
    NOC = 'https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/{id}.md'
    RS  = 'https://github.com/dotnet/roslyn/blob/main/src/RoslynAnalyzers/Microsoft.CodeAnalysis.BannedApiAnalyzers/BannedApiAnalyzers.Help.md'
    S   = 'https://rules.sonarsource.com/csharp/RSPEC-{digits}/'
    SA  = 'https://github.com/DotNetAnalyzers/StyleCopAnalyzers/blob/master/documentation/{id}.md'
    SX  = 'https://github.com/DotNetAnalyzers/StyleCopAnalyzers/blob/master/documentation/{id}.md'
}
$script:AlwaysComputedHelpLink = @('S', 'SA', 'SX')

function Get-RuleIdPrefix {
    param([string] $RuleId)

    if ($RuleId -notmatch '^(?<prefix>[A-Za-z]+)(?<digits>\d+)$') {
        throw "'$RuleId' is not a rule ID (letters followed by digits)."
    }
    [pscustomobject]@{ Prefix = $Matches['prefix'].ToUpperInvariant(); Digits = $Matches['digits'] }
}

function Get-RuleHelpLink {
    <#
    .SYNOPSIS
    Returns the HelpLink a Rule doc for this rule should carry.

    .DESCRIPTION
    Uses the editorconfig's `# Help link:` when there is one, except for Sonar (S) and StyleCop
    (SA, SX) rules, whose links are always computed in the form the repo's Rule docs use. Without
    an editorconfig link the per-prefix pattern is used. Returns nothing for an unknown prefix.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $RuleId,

        [string] $EditorConfigHelpLink
    )

    $parts = Get-RuleIdPrefix -RuleId $RuleId
    if ($EditorConfigHelpLink -and $script:AlwaysComputedHelpLink -notcontains $parts.Prefix) {
        return $EditorConfigHelpLink
    }

    $pattern = $script:HelpLinkPattern[$parts.Prefix]
    if (-not $pattern) {
        return
    }
    $pattern.Replace('{id}', $RuleId).Replace('{lower}', $RuleId.ToLowerInvariant()).Replace('{digits}', [string][int64]$parts.Digits)
}

function ConvertTo-TestMethodName {
    <#
    .SYNOPSIS
    Suggests a test method name for a rule from its title.

    .DESCRIPTION
    Splits the title on anything that is not a letter or digit, capitalises the first letter of
    each word and joins them ("Do not use string.Empty" -> DoNotUseStringEmpty). The Ticket check
    runs `--filter-method "*<name>*"`, so when an existing method name (-ExistingName) already
    contains the suggestion, the rule ID is appended to keep the filter to this one test.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Title,

        [Parameter(Mandatory)]
        [string] $RuleId,

        [AllowEmptyCollection()]
        [string[]] $ExistingName = @()
    )

    $words = @($Title -split '[^\p{L}\p{Nd}]+' | Where-Object { $_ })
    $name = -join ($words | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) })

    if (-not $name) {
        $name = "Report$RuleId"
    }
    elseif ([char]::IsDigit($name[0])) {
        $name = "${RuleId}_$name"
    }

    $clash = @($ExistingName | Where-Object { $_.IndexOf($name, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 })
    if ($clash.Count -gt 0) {
        $name += $RuleId
    }
    $name
}

function Find-RuleDoc {
    <#
    .SYNOPSIS
    Finds every [RuleDoc] attribute in the test sources under a root.

    .DESCRIPTION
    Matches `RuleDoc("<id>"` in *.cs files, skipping build output (bin, obj), so a rule ID that
    only appears in an assertion such as HasError("<id>") is never counted. Returns RuleId, Path
    (relative to Root, with forward slashes) and MethodName: the test method the attribute sits
    on, or empty for a class-level (untestable) Rule doc.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [string] $Root
    )

    $rootPath = (Resolve-Path -LiteralPath $Root).ProviderPath
    $files = Get-ChildItem -LiteralPath $rootPath -Recurse -File -Filter '*.cs' |
        Where-Object {
            $segments = [System.IO.Path]::GetRelativePath($rootPath, $_.FullName) -split '[\\/]'
            -not ($segments | Where-Object { $script:ExcludedFolders -contains $_ })
        } |
        Sort-Object -Property FullName

    $declaration = [regex]'(?m)^\s*public\s+(?:static\s+)?(?:(?<class>class)|async\s+Task|void)\s+(?<name>\w+)'
    foreach ($file in $files) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        $relative = [System.IO.Path]::GetRelativePath($rootPath, $file.FullName) -replace '\\', '/'
        foreach ($match in [regex]::Matches($text, 'RuleDoc\(\s*"(?<id>[^"]+)"')) {
            $owner = $declaration.Match($text, $match.Index)
            $method = if ($owner.Success -and -not $owner.Groups['class'].Success) { $owner.Groups['name'].Value } else { '' }
            [pscustomobject]@{
                RuleId     = $match.Groups['id'].Value
                Path       = $relative
                MethodName = $method
            }
        }
    }
}

# Where each rule family's tests live, relative to the test project. Folder families split into
# more <Base><Group>Should.cs files in the folder; top-level families split next to their file.
$script:TestFamily = @{
    CA  = @{ Folder = 'CodeAnalysisRules'; Base = 'CodeAnalysisRules' }
    S   = @{ Folder = 'SonarAnalyzerRules'; Base = 'SonarAnalyzerRules' }
    MA  = @{ Folder = 'MeziantouAnalyzers'; Base = 'MeziantouAnalyzers' }
    IDE = @{ Folder = 'CodingStandards'; Base = 'CodingStandards' }
    SA  = @{ Folder = ''; Base = 'StyleCopAnalyzers' }
    SX  = @{ Folder = ''; Base = 'StyleCopAnalyzers' }
    NOC = @{ Folder = ''; Base = 'NoCommentsAnalyzers' }
    RS  = @{ Folder = ''; Base = 'BannedApiAnalyzers' }
}
$script:TestFileLineLimit = 1000
$script:LinesPerTest = 40
$script:NewTestFileLines = 15
$script:TestNamespace = 'Opinionated.DotNet.CodingStandards.Tests'

function Get-RuleTestFile {
    <#
    .SYNOPSIS
    Picks the test file each rule's Positive test should go in.

    .DESCRIPTION
    Each rule ID prefix has a family of <Base>*Should.cs files (CA, S, MA and IDE in their own
    folders; SA/SX, NOC and RS at the top level). A test is put in the family file with the fewest
    lines that still stays under 1000 lines after adding about 40. Rules are assigned in order and
    each one counts against its file, so a large bump spreads out. When no file has room, a new
    split file <Base>New[N]Should.cs is chosen (IsNew), which later rules can also use.
    Returns RuleId, Path (relative to Root, forward slashes), IsNew, ClassName and Namespace.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [string[]] $RuleId,

        [Parameter(Mandatory)]
        [string] $Root
    )

    $rootPath = (Resolve-Path -LiteralPath $Root).ProviderPath
    $projected = @{}
    $created = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($id in $RuleId) {
        $prefix = (Get-RuleIdPrefix -RuleId $id).Prefix
        $family = $script:TestFamily[$prefix]
        if (-not $family) {
            throw "No test file family is known for rule $id (prefix '$prefix'). Add one to `$script:TestFamily in Factory.psm1."
        }

        $folder = if ($family.Folder) { Join-Path $rootPath $family.Folder } else { $rootPath }
        $pattern = '^' + [regex]::Escape($family.Base) + '\w*Should\.cs$'
        $existing = @(if (Test-Path -LiteralPath $folder) {
                Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Name -match $pattern } | ForEach-Object { $_.Name }
            })
        $names = @($existing) + @($created | Where-Object { (Split-Path $_ -Parent) -eq $family.Folder } | ForEach-Object { Split-Path $_ -Leaf })

        $candidates = foreach ($name in ($names | Sort-Object -Unique)) {
            $relative = if ($family.Folder) { "$($family.Folder)/$name" } else { $name }
            if (-not $projected.ContainsKey($relative)) {
                $projected[$relative] = @([System.IO.File]::ReadAllLines((Join-Path $folder $name))).Count
            }
            if ($projected[$relative] + $script:LinesPerTest -lt $script:TestFileLineLimit) {
                [pscustomobject]@{ Path = $relative; Name = $name; Lines = $projected[$relative] }
            }
        }
        $chosen = @($candidates | Sort-Object -Property Lines, Name) | Select-Object -First 1

        if (-not $chosen) {
            $suffix = 1
            do {
                $name = "$($family.Base)New$(if ($suffix -gt 1) { $suffix })Should.cs"
                $suffix++
            } while ($names -contains $name)
            $relative = if ($family.Folder) { "$($family.Folder)/$name" } else { $name }
            [void]$created.Add($relative)
            $projected[$relative] = $script:NewTestFileLines
            $chosen = [pscustomobject]@{ Path = $relative; Name = $name; Lines = $script:NewTestFileLines }
        }

        $projected[$chosen.Path] += $script:LinesPerTest
        [pscustomobject]@{
            RuleId    = $id
            Path      = $chosen.Path
            IsNew     = $created.Contains($chosen.Path)
            ClassName = [System.IO.Path]::GetFileNameWithoutExtension($chosen.Name)
            Namespace = if ($family.Folder) { "$script:TestNamespace.$($family.Folder)" } else { $script:TestNamespace }
        }
    }
}

function Get-AddedRulePlan {
    <#
    .SYNOPSIS
    Works out everything the PRD and the per-rule Tickets need for each Added rule.

    .DESCRIPTION
    Takes the parsed generator output (Read-EditorConfigUpdate) and, for each Added rule in order,
    reads its title, help link and curated severity from the regenerated editorconfig. A rule that
    already has a Rule doc in the test project gets HasRuleDoc and no Ticket fields. Every other
    rule gets a TargetFile (repo-relative), IsNewFile, ClassName, Namespace and a MethodName that
    no existing Rule-doc'd test method contains. Throws when an Added rule has no editorconfig block.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Update,

        [Parameter(Mandatory)]
        [string] $Root,

        [string] $AnalyzerDirectory = 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers',

        [string] $TestProject = 'tests/Opinionated.DotNet.CodingStandards.Tests'
    )

    $rootPath = (Resolve-Path -LiteralPath $Root).ProviderPath
    $testRoot = Join-Path $rootPath $TestProject
    $docs = @(Find-RuleDoc -Root $testRoot)
    $documented = [System.Collections.Generic.HashSet[string]]::new([string[]]@($docs | ForEach-Object { $_.RuleId }), [System.StringComparer]::OrdinalIgnoreCase)
    $methodNames = [System.Collections.Generic.List[string]]::new()
    foreach ($doc in $docs) { if ($doc.MethodName) { $methodNames.Add($doc.MethodName) } }

    $rules = [System.Collections.Generic.List[object]]::new()
    foreach ($block in $Update) {
        if (@($block.Added).Count -eq 0) { continue }
        $editorConfigRules = @(Read-EditorConfigRule -Path (Join-Path $rootPath $AnalyzerDirectory $block.EditorConfig))
        foreach ($id in $block.Added) {
            $entry = $editorConfigRules | Where-Object { $_.Id -ieq $id } | Select-Object -First 1
            if (-not $entry) {
                throw "Added rule $id has no block in $($block.EditorConfig)."
            }
            $rules.Add([ordered]@{
                    RuleId       = $id
                    Package      = $block.Package
                    EditorConfig = $block.EditorConfig
                    Title        = $entry.Title
                    HelpLink     = Get-RuleHelpLink -RuleId $id -EditorConfigHelpLink $entry.HelpLink
                    Severity     = $entry.Severity
                    HasRuleDoc   = $documented.Contains($id)
                    TargetFile   = ''
                    IsNewFile    = $false
                    ClassName    = ''
                    Namespace    = ''
                    MethodName   = ''
                })
        }
    }

    $needed = @($rules | Where-Object { -not $_.HasRuleDoc })
    if ($needed.Count -gt 0) {
        $targets = @(Get-RuleTestFile -RuleId ([string[]]@($needed | ForEach-Object { $_.RuleId })) -Root $testRoot)
        for ($index = 0; $index -lt $needed.Count; $index++) {
            $rule = $needed[$index]
            $rule.TargetFile = "$($TestProject.TrimEnd('/', '\') -replace '\\', '/')/$($targets[$index].Path)"
            $rule.IsNewFile = $targets[$index].IsNew
            $rule.ClassName = $targets[$index].ClassName
            $rule.Namespace = $targets[$index].Namespace
            $rule.MethodName = ConvertTo-TestMethodName -Title $rule.Title -RuleId $rule.RuleId -ExistingName $methodNames.ToArray()
            $methodNames.Add($rule.MethodName)
        }
    }

    foreach ($rule in $rules) { [pscustomobject]$rule }
}
#endregion Rule docs and test files

#region PRD, Tickets and setup commit
# The prepare job: analyzer versions, the PRD, its Tickets and the setup commit's allow-list.

function Update-AnalyzerVersion {
    <#
    .SYNOPSIS
    Moves a Bundled analyzer to a new version in Directory.Packages.props and the .nuspec together.

    .DESCRIPTION
    The analyzer must have exactly one version reference under Root (its Directory.Packages.props
    entry) and one <dependency> in the nuspec, at the same version. Otherwise it throws before
    changing either file, so the two never drift. Each file keeps its encoding (the nuspec's UTF-8
    BOM) and line endings. Returns Name, Path, From and To, like Update-VersionReference.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [string] $Version,

        [Parameter(Mandatory)]
        [string] $Root,

        [Parameter(Mandatory)]
        [string] $NuspecPath
    )

    $references = @(Find-VersionReference -Name $Name -Root $Root)
    if ($references.Count -ne 1) {
        throw "Bundled analyzer '$Name' has $($references.Count) version references under '$Root'; expected exactly one, in Directory.Packages.props."
    }

    $nuspecFullPath = (Resolve-Path -LiteralPath $NuspecPath).ProviderPath
    $nuspecText = [System.IO.File]::ReadAllText($nuspecFullPath)
    $dependencies = @(foreach ($tag in [regex]::Matches($nuspecText, '(?is)<dependency\b[^>]*>')) {
            $id = [regex]::Match($tag.Value, '(?i)\bid\s*=\s*"(?<id>[^"]*)"')
            $value = [regex]::Match($tag.Value, $script:VersionPattern)
            if ($id.Success -and $value.Success -and $id.Groups['id'].Value -ieq $Name) {
                [pscustomobject]@{ Version = $value.Groups['version'].Value; Index = $tag.Index + $value.Groups['version'].Index; Length = $value.Groups['version'].Length }
            }
        })
    if ($dependencies.Count -ne 1) {
        throw "The nuspec '$NuspecPath' has $($dependencies.Count) <dependency> entries for '$Name'; expected exactly one."
    }
    if ($dependencies[0].Version -ne $references[0].Version) {
        throw "'$Name' is at $($dependencies[0].Version) in the nuspec but $($references[0].Version) in $($references[0].Path). Fix the drift by hand first."
    }

    $result = Update-VersionReference -Name $Name -Version $Version -Root $Root -WhatIf:$WhatIfPreference
    if ($PSCmdlet.ShouldProcess($NuspecPath, "Update $Name from $($dependencies[0].Version) to $Version")) {
        $bytes = [System.IO.File]::ReadAllBytes($nuspecFullPath)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $updated = $nuspecText.Substring(0, $dependencies[0].Index) + $Version + $nuspecText.Substring($dependencies[0].Index + $dependencies[0].Length)
        [System.IO.File]::WriteAllText($nuspecFullPath, $updated, [System.Text.UTF8Encoding]::new($hasBom))
    }

    $result
}

# Fills @@KEY@@ tokens in one pass, so a value that happens to contain a token is never re-filled.
# Templates are normalised to LF, whatever line endings the module file was checked out with.
function Format-Template {
    param([string] $Template, [hashtable] $Value)

    $text = $Template -replace "`r`n", "`n"
    [regex]::Replace($text, '@@(?<key>[A-Z_]+)@@', {
            param($match)
            $key = $match.Groups['key'].Value
            if (-not $Value.ContainsKey($key)) { throw "Template token @@$key@@ has no value." }
            [string]$Value[$key]
        })
}

function ConvertTo-HiddenComment {
    param([string] $Name, $InputObject)

    "<!-- ${Name}: $(ConvertTo-Json -InputObject $InputObject -Compress -Depth 6) -->"
}

function Read-HiddenComment {
    param([string] $Body, [string] $Name)

    $match = [regex]::Match($Body, "<!-- ${Name}: (?<json>.+?) -->", 'Singleline')
    if (-not $match.Success) {
        throw "The body has no '<!-- ${Name}: ... -->' comment; it was not written by the Factory."
    }
    $match.Groups['json'].Value | ConvertFrom-Json
}

function Get-FactoryDay {
    param([datetime] $Date)

    $Date.ToUniversalTime().ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
}

$script:PrdTemplate = @'
## Problem Statement

The analyzer packages included in `Opinionated.DotNet.CodingStandards` have been updated to
newer versions. The updated packages expose new diagnostic rules that are not yet covered by
the test suite.

## Solution

Update the outdated analyzer package versions in `Directory.Packages.props` and `.nuspec`,
regenerate all analyzer editorconfigs, and add test coverage for each newly-discovered rule.

## Updated Packages

| Package | Old Version | New Version |
|---------|------------|------------|
@@PACKAGE_ROWS@@
@@OTHERS@@
## Newly Discovered Rules

| Rule ID | Editorconfig | Status |
|---------|-------------|--------|
@@RULE_ROWS@@

## User Stories

1. As a maintainer, I want the analyzer packages updated so that new rules are enforced on
   consuming projects.
2. As a maintainer, I want each new rule covered by a test so that the package's rule coverage
   is verified.
3. As a maintainer, I want the test suite to remain green after the update so that the package
   remains releasable.

## Implementation Decisions

- `Directory.Packages.props` and `.nuspec` versions are updated in lockstep (the
  `CheckNugetDependenciesMatchProps.cs` script enforces this).
- `scripts/UpdateAnalyzerEditorConfigs.cs` is re-run after each package bump to pick up
  added/stale rule IDs in the editorconfig files.
- Each new rule gets its own issue with guidance on how to write the test and which preconditions
  to exhaust before marking a rule untestable.

## Testing Decisions

- Each new rule needs exactly one `[RuleDoc]` attribute — either a method-level one on a
  `[Fact]` test, or a class-level one in `UntestableRules.cs`.
- Before marking any rule untestable, exhaust the precondition checklist (see AGENTS.md and each
  per-rule issue).
- Run new tests in isolation: `dotnet test --no-build -- --filter-method "*MyNewTest*"` (the test
  project runs on Microsoft.Testing.Platform, so filters go after a bare `--` and are glob-based;
  the old `--filter "FullyQualifiedName~..."` VSTest form fails on the .NET 10 SDK).
- Only run the full suite if shared helpers or package content changed.

## Out of Scope

- Rule coverage for non-analyzer dependencies (e.g., `xunit`, `CliWrap`). Any that were outdated
  are bumped on this branch — CI's repo-wide `--fail-on-updates` gate leaves no choice — but they
  are not part of the published package, so they get no issue here and no changelog entry.
- Changing rule severities for existing rules — that is a separate, deliberate change.

## Further Notes

The editorconfig update script adds every new rule at `warning`, whatever its upstream default.
Review the `Added:` output to identify rules that might warrant a different severity.
@@RUN@@
@@STATE@@

'@

function New-AnalyzerPrd {
    <#
    .SYNOPSIS
    Builds the title and body of an Analyzer bump's PRD.

    .DESCRIPTION
    Takes the Bundled analyzer bumps and other package bumps (Update-AnalyzerVersion /
    Update-VersionReference results), the Added rules (Get-AddedRulePlan) and the newly stale
    rules (Get-NewlyStaleRule). The body follows the /update-nuget-packages PRD template and ends
    with a hidden `factory-state` comment that Read-FactoryState reads back, so later jobs and
    resumed runs know what this bump changed.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object[]] $Analyzer,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Other,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Rule,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $NewlyStale,

        [Parameter(Mandatory)]
        [datetime] $Date,

        [string] $RunUrl
    )

    $day = Get-FactoryDay -Date $Date
    $shortName = { param($EditorConfig) $EditorConfig -replace '^Analyzer\.', '' }

    $packageRows = @($Analyzer | ForEach-Object { "| $($_.Name) | $($_.From) | $($_.To) |" }) -join "`n"

    $others = ''
    if (@($Other).Count -gt 0) {
        $list = (@($Other | ForEach-Object { "$($_.Name) $($_.From) → $($_.To)" }) -join ', ')
        $others = "`nOther packages bumped on this branch to satisfy CI's ``--fail-on-updates`` gate (not shipped, no`nchangelog entry): $list.`n"
    }

    $ruleRows = @(
        foreach ($entry in $Rule) {
            $status = if ($entry.HasRuleDoc) { 'Added (already has a Rule doc)' } else { 'Added' }
            "| $($entry.RuleId) | $(& $shortName $entry.EditorConfig) | $status |"
        }
        foreach ($entry in $NewlyStale) {
            "| $($entry.Id) | $(& $shortName $entry.EditorConfig) | Stale |"
        }
    )
    if ($ruleRows.Count -eq 0) {
        $ruleRows = @('| _None_ | | |')
    }

    $state = [ordered]@{
        date       = $day
        analyzers  = @($Analyzer | ForEach-Object { [ordered]@{ name = $_.Name; from = $_.From; to = $_.To } })
        others     = @($Other | ForEach-Object { [ordered]@{ name = $_.Name; from = $_.From; to = $_.To } })
        added      = @($Rule | ForEach-Object { [ordered]@{ id = $_.RuleId; package = $_.Package } })
        newlyStale = @($NewlyStale | ForEach-Object { [ordered]@{ id = $_.Id; package = $_.Package } })
    }

    $body = Format-Template -Template $script:PrdTemplate -Value @{
        PACKAGE_ROWS = $packageRows
        OTHERS       = $others
        RULE_ROWS    = $ruleRows -join "`n"
        RUN          = if ($RunUrl) { "`nOpened by [this Factory run]($RunUrl).`n" } else { '' }
        STATE        = ConvertTo-HiddenComment -Name 'factory-state' -InputObject $state
    }

    [pscustomobject]@{
        Title = "Update packages $day"
        Body  = $body
    }
}

function Read-FactoryState {
    <#
    .SYNOPSIS
    Reads the hidden `factory-state` comment from a PRD body written by New-AnalyzerPrd.

    .DESCRIPTION
    Returns an object with date, analyzers and others ({ name, from, to }), added and newlyStale
    ({ id, package }). Throws when the body has no state.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Body
    )

    Read-HiddenComment -Body $Body -Name 'factory-state'
}

$script:RuleTicketTemplate = @'
## Parent

@@PRD@@

## What to build

Add a test (or untestable declaration) for rule **@@RULEID@@** — *@@TITLE@@* — from the
`@@PACKAGE@@` analyzer.

## Acceptance criteria

- [ ] Either a `[Fact]` with `[RuleDoc("@@RULEID@@", ...)]` exists in `@@TARGET@@`, or a
      class-level `[RuleDoc("@@RULEID@@", ..., Untestable = "...")]` exists in `UntestableRules.cs`
- [ ] `RuleDocCoverageShould` reports no missing, duplicate or orphaned `[RuleDoc]` entry **for
      `@@RULEID@@`**. Other rules added by this same bump may still show as uncovered until their own
      issues land. That is expected and does not fail this issue. The final rule-reference issue
      requires the whole coverage test to pass.
- [ ] If testable: `dotnet test --no-build -- --filter-method "*@@METHOD@@*"` passes

## How to implement the test

@@INTRO@@

```csharp
[Fact]
[RuleDoc("@@RULEID@@", "@@TITLE_CS@@",
    HelpLink = "@@HELPLINK@@")]
public async Task @@METHOD@@()
{
    using var project = await CreateProjectBuilderAsync();
    await project.AddFileAsync("Program.cs", """
        namespace test;
        // TODO: add code that triggers @@RULEID@@
        public static class Program { public static int Main() => 0; }
        """);
    var buildOutput = await project.BuildAndGetOutputAsync();
    buildOutput.HasError("@@RULEID@@").ShouldBeTrue();
}
```

## Precondition checklist (exhaust before marking untestable)

Work through these in order:

1. **Add a package reference** if the rule guards on types in an external package:
   - Logging rules (`CA1727`, `CA1848`, `CA2253`, `CA2254`, `CA2017`, `CA1873`, `CA2023`):
     add `("Microsoft.Extensions.Logging.Abstractions", "10.0.0")` to `packageReferences`.
   - ASP.NET Core MVC rules (`CA5391`, `CA5395`):
     add `("Microsoft.AspNetCore.Mvc", "2.3.10")` and set
     `properties: [("NuGetAudit", "false"), ("NoWarn", "NU1903;NU1902;CA1515;CA1822")]`.

2. **Use stub types** if the rule merely requires a type to exist in the compilation (no real
   package needed — just declare a matching type with the right name/namespace in `Program.cs`).

3. **Pin `LangVersion=12`** if C# 13 might route single-argument calls to a new `ReadOnlySpan`
   overload that the analyzer can't match (known to affect `CA1842`, `CA1843`).

4. **Opt out of the `InternalsVisibleTo` suppression** if the rule is friend-assembly-sensitive
   (e.g., `CA1852`). The package injects an `InternalsVisibleTo` for the test project, which
   silences these rules. `CreateProjectBuilderAsync` has no parameter for this; add an
   `.editorconfig` to the project instead:
   ```csharp
   await project.AddFileAsync(".editorconfig", """
       [*.cs]
       dotnet_code_quality.@@RULEID@@.ignore_internalsvisibleto = true
       """);
   ```

5. **Check `EnforceOnBuild` in Roslyn source** — rules tagged `EnforceOnBuild.Never` are
   structurally silent at `dotnet build` regardless of editorconfig severity. If confirmed,
   mark untestable and cite the source file + the `EnforceOnBuild.cs` / `EnforceOnBuildValues.cs`
   reference.

6. **Check the reporting analyzer's assembly path** — if the reporting class lives in a
   `src/Features/` path (not `src/Analyzers/`), it is IDE/LSP-only and cannot run at build time.
   Mark untestable and cite the path.

7. **Check mscorlib gate** — rules that assert `System.String` is in `mscorlib` cannot fire on
   `net10.0` (it lives in `System.Private.CoreLib`). Mark untestable with that explanation.

Only move the rule to `UntestableRules.cs` after exhausting all of the above.

## Blocked by

None — can start immediately.

## User stories addressed

- User story 2 (add test coverage for each newly-discovered rule)

@@METADATA@@

'@

function New-RuleTicket {
    <#
    .SYNOPSIS
    Builds the title and body of the Ticket for one Added rule.

    .DESCRIPTION
    Takes one Get-AddedRulePlan entry and the PRD reference (e.g. '#140'). The body follows the
    /update-nuget-packages per-rule template, with the Precondition checklist, and ends with a
    hidden `factory-rule` comment (Read-RuleTicket) that carries the rule ID, title, help link,
    target test file, class, namespace and suggested method name for the implement job.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object] $Rule,

        [Parameter(Mandatory)]
        [string] $Prd
    )

    $intro = if ($Rule.IsNewFile) {
        "Create ``$($Rule.TargetFile)`` with the class ``$($Rule.ClassName)`` in namespace ``$($Rule.Namespace)``, shaped like the other test classes in its folder (``public class $($Rule.ClassName)(PackageFixture fixture, ITestOutputHelper testOutputHelper) : CodingStandardsTestBase(fixture, testOutputHelper)``), and add a ``[Fact]`` to it:"
    }
    else {
        "Add a ``[Fact]`` to ``$($Rule.TargetFile)``:"
    }

    $metadata = [ordered]@{
        ruleId     = $Rule.RuleId
        package    = $Rule.Package
        title      = $Rule.Title
        helpLink   = $Rule.HelpLink
        targetFile = $Rule.TargetFile
        isNewFile  = [bool]$Rule.IsNewFile
        className  = $Rule.ClassName
        namespace  = $Rule.Namespace
        methodName = $Rule.MethodName
    }

    $body = Format-Template -Template $script:RuleTicketTemplate -Value @{
        PRD      = $Prd
        RULEID   = $Rule.RuleId
        TITLE    = $Rule.Title
        TITLE_CS = $Rule.Title.Replace('\', '\\').Replace('"', '\"')
        PACKAGE  = $Rule.Package
        TARGET   = $Rule.TargetFile
        METHOD   = $Rule.MethodName
        HELPLINK = $Rule.HelpLink
        INTRO    = $intro
        METADATA = ConvertTo-HiddenComment -Name 'factory-rule' -InputObject $metadata
    }

    [pscustomobject]@{
        Title = "Test $($Rule.RuleId)"
        Body  = $body
    }
}

function Read-RuleTicket {
    <#
    .SYNOPSIS
    Reads the hidden `factory-rule` comment from a Ticket body written by New-RuleTicket.

    .DESCRIPTION
    Returns ruleId, package, title, helpLink, targetFile, isNewFile, className, namespace and
    methodName. Throws when the body has none (e.g. the `Update rule reference` Ticket).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Body
    )

    Read-HiddenComment -Body $Body -Name 'factory-rule'
}

$script:RuleReferenceTicketTemplate = @'
## Parent

@@PRD@@

## What to build

Regenerate `docs/rule-reference.md` now that all new rule tests from this bump have been
written (or declared untestable). The reference is generated from the editorconfig files and
the test assembly's `[RuleDoc]` attributes, so it must be regenerated **after** all per-rule
issues are complete to include the correct test links.

## Acceptance criteria

- [ ] `RuleDocCoverageShould` passes in full (every active rule covered exactly once)
- [ ] `docs/rule-reference.md` has been regenerated and the new rule IDs appear in it
- [ ] The file is committed

## How to implement

Run the generation script:

```powershell
dotnet ./scripts/GenerateRuleReference.cs
```

Verify the new rule IDs appear in `docs/rule-reference.md`, then commit.

## Blocked by

@@BLOCKERS@@

## User stories addressed

- User story 3 (test suite remains green and package remains releasable)

'@

function New-RuleReferenceTicket {
    <#
    .SYNOPSIS
    Builds the title and body of the final `Update rule reference` Ticket.

    .DESCRIPTION
    -Blocker lists every per-rule Ticket (e.g. '#141'), one line each; the native blocked-by
    edges are made separately. With no per-rule Tickets it can start immediately.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Prd,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Blocker
    )

    $blockers = if (@($Blocker).Count -gt 0) { (@($Blocker | ForEach-Object { "- $_" }) -join "`n") } else { 'None — can start immediately.' }

    [pscustomobject]@{
        Title = 'Update rule reference'
        Body  = Format-Template -Template $script:RuleReferenceTicketTemplate -Value @{ PRD = $Prd; BLOCKERS = $blockers }
    }
}

function New-AnalyzerSetupCommit {
    <#
    .SYNOPSIS
    Builds the branch name and commit message for an Analyzer bump's setup commit.

    .DESCRIPTION
    The branch is feat/<PRD>-update-packages-YYYY-MM-DD (AGENTS.md's PRD-linked rule, from the
    PRD title `Update packages YYYY-MM-DD`). The commit message lists every bump. -Prd is the PRD
    number, or a placeholder such as '<PRD>' on a dry run, which creates no PRD.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Prd,

        [Parameter(Mandatory)]
        [object[]] $Analyzer,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Other,

        [Parameter(Mandatory)]
        [datetime] $Date
    )

    $lines = @("Bump analyzer packages for PRD #$Prd", '') +
        @(@($Analyzer) + @($Other) | ForEach-Object { "Bump $($_.Name) from $($_.From) to $($_.To)" })

    [pscustomobject]@{
        Branch        = "feat/$Prd-update-packages-$(Get-FactoryDay -Date $Date)"
        CommitMessage = $lines -join "`n"
    }
}

# The files an Analyzer bump's setup commit may change: version references and regenerated
# analyzer editorconfigs. Build repair (#66) commits its own changes separately.
$script:SetupChangeAllowList = @(
    '^Directory\.Packages\.props$'
    '^packages/Opinionated\.DotNet\.CodingStandards/Opinionated\.DotNet\.CodingStandards\.nuspec$'
    '^(?:.+/)?[^/]+\.csproj$'
    '^packages/Opinionated\.DotNet\.CodingStandards/pkgsrc/config/analyzers/Analyzer\.[^/]+\.editorconfig$'
)

function Get-DisallowedSetupChange {
    <#
    .SYNOPSIS
    Returns the changed files an Analyzer bump's setup commit must not contain.

    .DESCRIPTION
    Allowed: Directory.Packages.props, the Package's .nuspec, any .csproj and the analyzer
    editorconfigs under pkgsrc/config/analyzers. Paths are repo-relative; either separator works.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Path
    )

    foreach ($candidate in $Path) {
        $normalised = $candidate -replace '\\', '/'
        if (-not ($script:SetupChangeAllowList | Where-Object { $normalised -match $_ })) {
            $candidate
        }
    }
}
# What the open-pr commit may change (Publish-FactoryChange.ps1): the setup allow-list (a
# Lightweight bump's version references, or what the freshness re-check bumped) and CHANGELOG.md.
function Get-DisallowedPublishChange {
    <#
    .SYNOPSIS
    Returns the staged files an open-pr commit must not contain.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Path
    )

    foreach ($candidate in @(Get-DisallowedSetupChange -Path $Path)) {
        if (($candidate -replace '\\', '/') -cne 'CHANGELOG.md') {
            $candidate
        }
    }
}

function Get-StaleRuleWarning {
    <#
    .SYNOPSIS
    Returns one warning per newly stale rule that still has a Positive test.

    .DESCRIPTION
    A rule the bump made stale keeps its Rule doc, but its Positive test now fails because the
    analyzer no longer reports it. No Ticket covers that; the maintainer moves it by hand.
    -NewlyStale: {Id, Package}; -RuleDoc: Find-RuleDoc's output.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $NewlyStale,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $RuleDoc
    )

    foreach ($rule in $NewlyStale) {
        $test = @($RuleDoc) | Where-Object { $_.RuleId -ieq $rule.Id -and $_.MethodName } | Select-Object -First 1
        if ($test) {
            "$($rule.Id) is no longer reported by $($rule.Package), but $($test.Path) still tests it ($($test.MethodName)). Move it to UntestableRules.cs by hand."
        }
    }
}
#endregion PRD, Tickets and setup commit

#region Implement (#63)
# The implement job's pure logic: picking the next Ticket, the Ticket diff allow-list, counting
# Rule docs, the PRD branch name, the prompt and the commit message.

function Select-NextTicket {
    <#
    .SYNOPSIS
    Picks the lowest-numbered open Ticket that has no open blockers.

    .DESCRIPTION
    -Ticket takes the PRD's sub-issues (number, state) as the REST API returns them, each with a
    blocked_by list of issues (number, state). A missing blocked_by list means no blockers.
    -Exclude lists Tickets already tried in this run, so a failed Ticket is not picked again.
    Returns nothing when no Ticket can be started.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Ticket,

        [int[]] $Exclude = @()
    )

    $Ticket |
        Where-Object { $_.state -ieq 'open' -and $Exclude -notcontains [int]$_.number } |
        Where-Object { -not (@(Get-OptionalProperty $_ 'blocked_by') | Where-Object { $_ -and $_.state -ieq 'open' }) } |
        Sort-Object -Property { [int]$_.number } |
        Select-Object -First 1
}

$script:UntestableRulesPath = 'tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs'

function Get-DisallowedTicketChange {
    <#
    .SYNOPSIS
    Returns the changed files a Ticket's diff must not contain.

    .DESCRIPTION
    A Ticket may change only its target test file (which it creates when the Ticket asks for a new
    split file) and the untestable rules catalog. -Rule is the Ticket's factory-rule metadata
    (Read-RuleTicket). Paths are repo-relative; either separator works. The comparison is
    case-sensitive, as on the Linux runner.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Path,

        [Parameter(Mandatory)]
        [object] $Rule
    )

    $allowed = @(($Rule.targetFile -replace '\\', '/'), $script:UntestableRulesPath)
    foreach ($candidate in $Path) {
        if ($allowed -cnotcontains ($candidate -replace '\\', '/')) {
            $candidate
        }
    }
}

function Measure-RuleDoc {
    <#
    .SYNOPSIS
    Counts the Rule docs for one rule ID; a Ticket passes only with exactly one.

    .DESCRIPTION
    Uses Find-RuleDoc over the test sources under -Root. Returns RuleId, Count, Passed (Count is
    1), Untestable (the one Rule doc is class-level), MethodName (the test method to filter on;
    empty when untestable or not passed) and Path (relative to Root; empty when not passed).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Root,

        [Parameter(Mandatory)]
        [string] $RuleId
    )

    $docs = @(Find-RuleDoc -Root $Root | Where-Object { $_.RuleId -ieq $RuleId })
    $single = if ($docs.Count -eq 1) { $docs[0] } else { $null }

    [pscustomobject]@{
        RuleId     = $RuleId
        Count      = $docs.Count
        Passed     = $null -ne $single
        Untestable = $null -ne $single -and -not $single.MethodName
        MethodName = if ($single) { $single.MethodName } else { '' }
        Path       = if ($single) { $single.Path } else { '' }
    }
}

function Get-PrdBranch {
    <#
    .SYNOPSIS
    Returns an Analyzer bump PRD's branch, feat/<PRD>-update-packages-YYYY-MM-DD, from its title.

    .DESCRIPTION
    Used by resume_prd, which knows only the PRD number. Throws when the title is not a Factory
    PRD title (`Update packages YYYY-MM-DD`).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [int] $Number,

        [Parameter(Mandatory)]
        [string] $Title
    )

    if ($Title -notmatch $script:FactoryTitlePattern) {
        throw "#$Number is not a Factory PRD: its title '$Title' is not 'Update packages YYYY-MM-DD'."
    }
    "feat/$Number-update-packages-$($Title.Substring('Update packages '.Length))"
}

function New-TicketPrompt {
    <#
    .SYNOPSIS
    Fills the implement-ticket prompt template for one rule Ticket.

    .DESCRIPTION
    -Template is the text of scripts/Factory/prompts/implement-ticket.md. -Body is the Ticket
    body written by New-RuleTicket; its factory-rule metadata gives the rule ID and target file,
    and the hidden comment itself is left out of the prompt. Throws when the body has no
    factory-rule metadata.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Template,

        [Parameter(Mandatory)]
        [int] $Number,

        [Parameter(Mandatory)]
        [string] $Body
    )

    $rule = Read-RuleTicket -Body $Body
    $visibleBody = [regex]::Replace($Body, '<!-- factory-rule: .+? -->', '', 'Singleline').Trim()

    Format-Template -Template $Template -Value @{
        TICKET          = $Number
        RULE_ID         = $rule.ruleId
        TARGET_FILE     = $rule.targetFile
        NEW_FILE_NOTE   = if ($rule.isNewFile) { " (it does not exist yet: create it as ``public class $($rule.className)`` in namespace ``$($rule.namespace)``, with the same constructor and base class as its sibling files)" } else { '' }
        UNTESTABLE_FILE = $script:UntestableRulesPath
        TICKET_BODY     = $visibleBody -replace "`r`n", "`n"
    }
}

function New-TicketCommitMessage {
    <#
    .SYNOPSIS
    Builds the commit message for a Ticket that passed its checks.

    .DESCRIPTION
    A rule Ticket's commit holds Claude's edits, so it ends with a Claude co-author line. The
    `Update rule reference` Ticket (-RuleReference) is done by script alone and has none. Every
    message ends its first line with (#<Ticket>).
    #>
    [CmdletBinding(DefaultParameterSetName = 'Rule')]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Rule')]
        [object] $Rule,

        [Parameter(Mandatory)]
        [int] $Number,

        [Parameter(ParameterSetName = 'Rule')]
        [switch] $Untestable,

        [Parameter(Mandatory, ParameterSetName = 'RuleReference')]
        [switch] $RuleReference
    )

    if ($RuleReference) {
        return "Update rule reference (#$Number)"
    }

    $subject = if ($Untestable) { "Declare $($Rule.ruleId) untestable (#$Number)" } else { "Test $($Rule.ruleId) ($($Rule.title)) (#$Number)" }
    Add-ClaudeCoAuthor -Message $subject
}

function New-TicketFailureComment {
    <#
    .SYNOPSIS
    Builds the comment left on a Ticket that failed its checks.

    .DESCRIPTION
    Names the check that failed and why, quotes Claude's final summary (or says there was none)
    and links the run. The Ticket stays open for resume_prd.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Check,

        [Parameter(Mandatory)]
        [string] $Detail,

        [AllowEmptyString()]
        [string] $Summary = '',

        [AllowEmptyString()]
        [string] $RunUrl = ''
    )

    $quoted = if ([string]::IsNullOrWhiteSpace($Summary)) {
        '_Claude left no summary._'
    }
    else {
        (($Summary.Trim() -replace "`r`n", "`n") -split "`n" | ForEach-Object { "> $_" }) -join "`n"
    }
    $run = if ($RunUrl) { " in [this run]($RunUrl)" } else { '' }

    @(
        "The Factory could not finish this Ticket$run. The **$Check** check failed:"
        ''
        $Detail
        ''
        "The working tree was reset, so none of Claude's edits were kept. Claude's summary:"
        ''
        $quoted
        ''
        'The Ticket stays open. Fix it by hand, or dispatch the Factory with `resume_prd` set to the PRD number to try again.'
    ) -join "`n"
}

function ConvertFrom-ClaudeResult {
    <#
    .SYNOPSIS
    Reads the JSON result of `claude -p --output-format json`. Shared by every Claude step.

    .DESCRIPTION
    Returns Completed (exit code 0, subtype success and is_error false), Subtype ('no_result'
    when the output is not a result object), Summary (Claude's final text, or a reason the run
    stopped), Turns, CostUsd and DeniedTools ('<tool>: <command or url>'). Exit code 124 is
    timeout(1)'s, used for the per-run time limit. Claude's own report never decides whether
    work is done; scripts check that.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text,

        [Parameter(Mandatory)]
        [int] $ExitCode
    )

    $json = $null
    try {
        $json = $Text | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $json = $null
    }

    if ($null -eq $json -or (Get-OptionalProperty $json 'type') -ne 'result') {
        $tail = (@(($Text -replace "`r`n", "`n").Trim() -split "`n") | Select-Object -Last 20) -join "`n"
        $reason = if ($ExitCode -eq 124) { 'Claude was stopped at the per-run time limit' } else { "Claude Code produced no result (exit code $ExitCode)" }
        return [pscustomobject]@{
            Completed   = $false
            Subtype     = 'no_result'
            Summary     = if ($tail) { "${reason}:`n$tail" } else { "$reason." }
            Turns       = 0
            CostUsd     = 0
            DeniedTools = @()
        }
    }

    $subtype = [string](Get-OptionalProperty $json 'subtype')
    $isError = [bool](Get-OptionalProperty $json 'is_error')
    $summary = [string](Get-OptionalProperty $json 'result')
    if ($subtype -eq 'error_max_turns') {
        $summary = "Claude stopped at the turn limit after $(Get-OptionalProperty $json 'num_turns') turns.`n$summary".Trim()
    }

    $denied = @(foreach ($denial in @(Get-OptionalProperty $json 'permission_denials')) {
            $toolInput = Get-OptionalProperty $denial 'tool_input'
            $detail = @(Get-OptionalProperty $toolInput 'command') + @(Get-OptionalProperty $toolInput 'url') + @(Get-OptionalProperty $toolInput 'file_path') | Select-Object -First 1
            "$($denial.tool_name): $detail"
        })

    [pscustomobject]@{
        Completed   = $ExitCode -eq 0 -and $subtype -eq 'success' -and -not $isError
        Subtype     = $subtype
        Summary     = $summary
        Turns       = [int](Get-OptionalProperty $json 'num_turns')
        CostUsd     = [double](Get-OptionalProperty $json 'total_cost_usd')
        DeniedTools = $denied
    }
}

function ConvertFrom-GitStatus {
    <#
    .SYNOPSIS
    Lists the changed paths in `git status --porcelain=v1 -z --untracked-files=all` output.

    .DESCRIPTION
    Includes untracked files, and both sides of a rename, so a diff allow-list sees every path a
    change touches. Paths are repo-relative with forward slashes.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text
    )

    $entries = @($Text -split "`0" | Where-Object { $_ })
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $entry = $entries[$i]
        $entry.Substring(3)
        # A rename or copy is followed by its source path as a separate entry.
        if ($entry[0] -in 'R', 'C' -or $entry[1] -in 'R', 'C') {
            $i++
            $entries[$i]
        }
    }
}
#endregion Implement (#63)

#region Build repair (#66)

# Build repair may change code only under these folders (ADR 0001).
$script:RepairPathAllowList = '^(?:src|tests|scripts)/'

function Get-RepairDiffViolation {
    <#
    .SYNOPSIS
    Checks Claude's build-repair diff against the allow-list and returns every violation.

    .DESCRIPTION
    -Diff is `git diff --no-renames -U0` output between the tree before Claude ran and the tree
    after it. Returns one object (Path, Reason) per broken rule; nothing means the repair is
    allowed.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Diff
    )

    foreach ($file in ConvertFrom-RepairDiff -Diff $Diff) {
        $reason = Get-RepairFileViolation -File $file
        if ($reason) {
            [pscustomobject]@{ Path = $file.Path; Reason = $reason }
            continue
        }
        foreach ($line in $file.Added) {
            if ($line -match $script:RepairSuppressionPattern) {
                [pscustomobject]@{ Path = $file.Path; Reason = "Build repair may not add a suppression: '$($line.Trim())'. A Severity change is a human decision." }
            }
            elseif ($line -match $script:RepairDirectivePattern) {
                [pscustomobject]@{ Path = $file.Path; Reason = "Build repair may not add a file-based app directive: '$($line.Trim())'. It can change NoWarn, Severity, packages or projects." }
            }
        }
    }
}

# Added lines that silence a diagnostic instead of fixing it: pragmas, SuppressMessage (and
# UnconditionalSuppressMessage, the Attribute suffix, assembly-level), #nullable disable,
# generated-code markers (analyzers skip generated code) and Severity lines in any file.
$script:RepairSuppressionPattern = '(?i)#\s*pragma\s+warning\s+disable|SuppressMessage|#\s*nullable\s+disable|<auto-generated|\bGeneratedCode\b|dotnet_diagnostic\.[^.\s]+\.severity'

# `#:property`, `#:package`, `#:sdk` and `#:project` lines in a file-based app (scripts/*.cs) set
# MSBuild properties, packages and references for that script.
$script:RepairDirectivePattern = '^\s*#:'

# MSBuild, NuGet and SDK files, by name: any of them can change NoWarn, Severity or the analyzers,
# or run an Exec task during a build.
$script:RepairBuildFilePattern = '(?i)\.(?:csproj|fsproj|vbproj|proj|sln|slnx|msbuild|props|targets|rsp|user)$|^nuget\.config$|^global\.json$'

# File-level rules; the first one broken wins. Returns nothing when the file itself is allowed.
function Get-RepairFileViolation {
    param($File)

    $path = $File.Path
    $name = ($path -split '/')[-1]
    if ($File.Quoted) {
        return 'Build repair may not add a file whose path git has to quote.'
    }
    if ($File.Deleted) {
        return 'Build repair may not delete a file.'
    }
    if ($File.Binary) {
        return 'Build repair may not change a binary file, which cannot be checked.'
    }
    if ($File.Symlink) {
        return 'Build repair may not add a symbolic link.'
    }
    if ($path -notmatch $script:RepairPathAllowList) {
        return 'Build repair may change files only under src/, tests/ and scripts/.'
    }
    if ($path -match '^scripts/Factory/') {
        return "Build repair may not change the Factory's own scripts."
    }
    if ($name -match '(?i)(?:^|\.)(?:editorconfig|globalconfig)$|\.ruleset$|^GlobalSuppressions\b|^BannedSymbols\b') {
        return 'Build repair may not add or change analyzer configuration or suppression files; a Severity change is a human decision.'
    }
    if ($name -match $script:RepairBuildFilePattern) {
        return 'Build repair may not change MSBuild, NuGet or SDK files; they can change NoWarn, Severity or the analyzers, or run code in a build.'
    }
    if ($name -notmatch '\.cs$') {
        return 'Build repair may change only C# source files (*.cs): a build error is fixed in code, and other files, such as scripts, may run later with FACTORY_TOKEN.'
    }
}

function Get-RepairEditDenyRule {
    <#
    .SYNOPSIS
    Returns the Edit permission rules that keep build-repair Claude away from the files the diff
    check rejects (Get-RepairDiffViolation). They are a soft first line; the diff check decides.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()

    $patterns = @(
        '.git/**', '.github/**', '.claude/**', 'packages/**', 'scripts/Factory/**'
        '**/*.editorconfig', '**/.editorconfig', '**/*.globalconfig', '**/.globalconfig', '**/*.ruleset'
        '**/GlobalSuppressions*', '**/BannedSymbols*'
        '**/*.csproj', '**/*.fsproj', '**/*.vbproj', '**/*.proj', '**/*.sln', '**/*.slnx', '**/*.msbuild'
        '**/*.props', '**/*.targets', '**/*.rsp', '**/*.user'
        '**/global.json', '**/nuget.config', '**/NuGet.config', '**/NuGet.Config'
    )
    [string[]]@($patterns | ForEach-Object { "Edit($_)" })
}

# Splits unified diff text into one object per file: Path and the added lines.
function ConvertFrom-RepairDiff {
    param([string] $Diff)

    $current = $null
    $inHunk = $false
    foreach ($line in ($Diff -replace "`r`n", "`n") -split "`n") {
        if ($line.StartsWith('diff --git ')) {
            if ($current) { $current }
            # With --no-renames both sides name the same path: "a/<path> b/<path>". A quoted
            # header ("a/..." "b/...") is flagged rather than unescaped.
            $header = $line.Substring('diff --git '.Length)
            $quoted = $header.StartsWith('"')
            $current = [pscustomobject]@{
                Path    = if ($quoted) { $header } else { $header.Substring(2, [int](($header.Length - 5) / 2)) }
                Quoted  = $quoted
                Deleted = $false
                Binary  = $false
                Symlink = $false
                Added   = [System.Collections.Generic.List[string]]::new()
            }
            $inHunk = $false
        }
        elseif ($null -eq $current) {
            continue
        }
        elseif (-not $inHunk -and $line.StartsWith('deleted file mode')) {
            $current.Deleted = $true
        }
        elseif (-not $inHunk -and $line -match '^(?:new file|new) mode 120000') {
            $current.Symlink = $true
        }
        elseif (-not $inHunk -and ($line.StartsWith('Binary files ') -or $line -eq 'GIT binary patch')) {
            $current.Binary = $true
        }
        elseif ($line.StartsWith('@@')) {
            $inHunk = $true
        }
        elseif ($inHunk -and $line.StartsWith('+')) {
            $current.Added.Add($line.Substring(1))
        }
    }
    if ($current) { $current }
}

function Get-BuildError {
    <#
    .SYNOPSIS
    Reads the distinct errors from `dotnet build` console output.

    .DESCRIPTION
    Each error is returned once (MSBuild repeats them in its summary), with the trailing
    "[project]" removed and -Root stripped so paths are repo-relative. Returns objects with
    RuleId ('' when the error has none) and Text, at most -Maximum of them.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Log,

        [string] $Root,

        [int] $Maximum = 100
    )

    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $count = 0
    foreach ($line in ($Log -replace "`r`n", "`n") -split "`n") {
        if ($line -notmatch '(?:^|:)\s*error\s*(?<id>[A-Za-z]+\d+)?\s*:') {
            continue
        }
        $ruleId = "$($Matches['id'])"
        $text = ($line -replace '\s+\[[^\]]+\]\s*$', '').Trim()
        if ($Root) {
            $prefix = $Root.TrimEnd('/', '\') -replace '\\', '/'
            $text = $text.Replace("$prefix/", '')
        }
        if ($seen.Add($text)) {
            [pscustomobject]@{ RuleId = $ruleId.ToUpperInvariant(); Text = $text }
            if (++$count -ge $Maximum) { break }
        }
    }
}

function Get-BuildErrorRuleId {
    param([object[]] $BuildError)

    @($BuildError | Where-Object { $_.RuleId } | ForEach-Object RuleId | Sort-Object -Unique)
}

function New-BuildRepairPrompt {
    <#
    .SYNOPSIS
    Fills the repair-build prompt template with the build errors and their rule IDs.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Template,

        [Parameter(Mandatory)]
        [object[]] $BuildError
    )

    $ruleIds = @(Get-BuildErrorRuleId -BuildError $BuildError)
    Format-Template -Template $Template -Value @{
        BUILD_ERRORS = ($BuildError.Text -join "`n")
        RULE_IDS     = if ($ruleIds.Count) { $ruleIds -join ', ' } else { '(none reported; read the errors)' }
    }
}

function New-BuildRepairCommit {
    <#
    .SYNOPSIS
    Builds the commit message for Claude's build repair, with a Claude co-author line.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object[]] $BuildError
    )

    $ruleIds = @(Get-BuildErrorRuleId -BuildError $BuildError)
    $lines = @(
        'Repair the build after the analyzer bump'
        ''
        "The bumped analyzers report new diagnostics on this repo's own code. Claude fixed the code;"
        'no Severity, editorconfig or suppression changed.'
        ''
    )
    if ($ruleIds.Count) {
        $lines += "Rules: $($ruleIds -join ', ')"
    }
    Add-ClaudeCoAuthor -Message ($lines -join "`n")
}
#endregion Build repair (#66)

#region Open PR (#64)
# The open-pr job of an Analyzer bump: the generated changelog section, the freshness re-check's
# verdict and the PR body.

$script:ChangelogWidth = 90

# Word-wraps one changelog bullet at $script:ChangelogWidth columns with a two-space continuation
# indent. A single word longer than the width stays on its own line.
function Format-ChangelogBullet {
    param([string] $Text)

    $lines = [System.Collections.Generic.List[string]]::new()
    $line = '-'
    foreach ($word in ($Text -split ' ' | Where-Object { $_ })) {
        if ($line.Length + 1 + $word.Length -gt $script:ChangelogWidth -and $line.Trim() -ne '-') {
            $lines.Add($line)
            $line = ' '
        }
        $line += " $word"
    }
    $lines.Add($line)
    $lines -join "`n"
}

# Changelog entries name a rule by its title in running text, so the first letter is lowered,
# unless the title starts with an acronym ("URIs ...") or a non-letter.
function ConvertTo-ChangelogTitle {
    param([string] $Title)

    if ($Title.Length -ge 2 -and [char]::IsUpper($Title[0]) -and -not [char]::IsUpper($Title[1])) {
        return [char]::ToLowerInvariant($Title[0]) + $Title.Substring(1)
    }
    $Title
}

function New-ChangelogSection {
    <#
    .SYNOPSIS
    Builds the changelog section of an Analyzer bump's patch Release.

    .DESCRIPTION
    -Added takes the Added rules (Id, Title, Severity: the curated editorconfig severity);
    -Analyzer the Bundled analyzer bumps (name, from, to: the factory-state shape); -Removed the
    newly Stale rules (Id, Title, Package). Packages that aren't Bundled analyzers are never
    passed in, so they never reach the changelog. `### Added` and `### Removed` are left out when
    empty; `### Changed` lists one "Bumped X from a to b." line per analyzer, by name. Bullets wrap
    at 90 columns. Returns LF text with no trailing newline.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^v\d+\.\d+\.\d+$')]
        [string] $Version,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Added,

        [Parameter(Mandatory)]
        [object[]] $Analyzer,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Removed
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("## [$Version]")

    if (@($Added).Count -gt 0) {
        $lines.AddRange([string[]]@('', '### Added', ''))
        foreach ($rule in $Added) {
            $article = if ($rule.Severity -match '^[aeiou]') { 'an' } else { 'a' }
            $lines.Add((Format-ChangelogBullet "``$($rule.Id)`` ($(ConvertTo-ChangelogTitle $rule.Title)) is enforced as $article **$($rule.Severity)**."))
        }
    }

    $lines.AddRange([string[]]@('', '### Changed', ''))
    foreach ($package in ($Analyzer | Sort-Object -Property name)) {
        $lines.Add("- Bumped $($package.name) from $($package.from) to $($package.to).")
    }

    if (@($Removed).Count -gt 0) {
        $lines.AddRange([string[]]@('', '### Removed', ''))
        foreach ($rule in $Removed) {
            $bump = $Analyzer | Where-Object { $_.name -ieq $rule.Package } | Select-Object -First 1
            $by = if ($bump) { "$($rule.Package) $($bump.to)" } else { $rule.Package }
            $lines.Add((Format-ChangelogBullet "``$($rule.Id)`` ($(ConvertTo-ChangelogTitle $rule.Title)) is no longer reported by $by."))
        }
    }

    $lines -join "`n"
}

function Add-ChangelogSection {
    <#
    .SYNOPSIS
    Inserts a release section into CHANGELOG.md text, directly below `## [Unreleased]`.

    .DESCRIPTION
    `## [Unreleased]` stays, empty, followed by one blank line and the new section, then the
    previous release. Keeps the changelog's line endings. Throws when there is no Unreleased
    heading, when Unreleased has content (it would end up under the wrong release) or when the
    changelog already has the section's version (a re-run must not add it twice).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Changelog,

        [Parameter(Mandatory)]
        [string] $Section
    )

    $newline = if ($Changelog.Contains("`r`n")) { "`r`n" } else { "`n" }
    $text = $Changelog -replace "`r`n", "`n"

    $heading = [regex]::Match($Section, '^## \[(?<version>v[^\]]+)\]')
    if (-not $heading.Success) {
        throw "The section must start with a '## [vX.Y.Z]' heading."
    }
    $version = $heading.Groups['version'].Value
    if ($text -match "(?im)^##\s*\[$([regex]::Escape($version))\]") {
        throw "The changelog already has a section for $version."
    }

    $unreleased = [regex]::Match($text, '(?m)^## \[Unreleased\][ \t]*\n(?<content>(?:(?!## ).*\n)*?)(?=## |\z)')
    if (-not $unreleased.Success) {
        throw "The changelog has no '## [Unreleased]' heading to insert $version below."
    }
    if ($unreleased.Groups['content'].Value.Trim()) {
        throw "'## [Unreleased]' has content; move it into a release by hand before the Factory adds $version."
    }

    $insertAt = $unreleased.Index + $unreleased.Length
    $updated = $text.Substring(0, $insertAt).TrimEnd("`n") + "`n`n" + ($Section -replace "`r`n", "`n").TrimEnd("`n") + "`n`n" + $text.Substring($insertAt)
    $updated -replace "`n", $newline
}

function Get-FreshnessVerdict {
    <#
    .SYNOPSIS
    Classifies the result of the open-pr job's freshness re-check.

    .DESCRIPTION
    Before the PR is pushed, the outdated gate runs again; whatever was published during the run
    is bumped in the working tree. -Analyzer and -Other are those bumps (Update-AnalyzerVersion /
    Update-VersionReference results); -Update is the editorconfig regeneration's parsed output
    (Read-EditorConfigUpdate), empty when no analyzer was bumped. Returns Action, AddedRule and
    Message. Action is:
    - Current: nothing newer was published.
    - FoldIn: only packages that aren't Bundled analyzers, or analyzer versions that add no rules.
    - Fail: a newer analyzer version adds rules, which need Rule coverage this run cannot give.
      The Message names the versions and rules and points to the skill's Extend recovery, then
      `resume_prd`; nothing may be pushed.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Analyzer,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Other,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Update,

        [Parameter(Mandatory)]
        [int] $Prd
    )

    $added = [string[]]@($Update | ForEach-Object { @($_.Added) } | Where-Object { $_ })
    $bumps = (@(@($Analyzer) + @($Other) | ForEach-Object { "$($_.Name) $($_.From) -> $($_.To)" }) -join ', ')

    if ($added.Count -gt 0) {
        $message = @(
            "A Bundled analyzer published a version with new rules while this run was going: $bumps. It adds $($added -join ', '), which need Rule coverage, so the Factory will not fold it in. Nothing was pushed."
            ''
            "To recover, check out the PRD's branch and run ``/update-nuget-packages``: it resumes PRD #$Prd, and at the freshness checkpoint choose **Extend**. That keeps the newer version, adds a Ticket for each new rule and records them in the PRD's factory-state, then pushes the bump. Finish there, or dispatch the Factory with ``resume_prd: $Prd`` to implement the new Tickets. See AGENTS.md (Factory, recovering from a freshness failure)."
        ) -join "`n"
        return [pscustomobject]@{ Action = 'Fail'; AddedRule = $added; Message = $message }
    }

    if (@($Analyzer).Count + @($Other).Count -eq 0) {
        return [pscustomobject]@{ Action = 'Current'; AddedRule = [string[]]@(); Message = 'Nothing newer was published during the run.' }
    }

    [pscustomobject]@{ Action = 'FoldIn'; AddedRule = [string[]]@(); Message = "Folded in versions published during the run: $bumps." }
}

function Merge-FactoryState {
    <#
    .SYNOPSIS
    Folds the freshness re-check's bumps into an Analyzer bump's factory-state.

    .DESCRIPTION
    -State is Read-FactoryState's result. A folded-in package keeps the version it started from
    and moves to the new target; a package new to the bump is added. Bundled analyzers (-Analyzer)
    and other packages (-Other) stay in their own lists, so other packages never reach the
    changelog or the nuspec. Rules in -NewlyStale (Get-NewlyStaleRule results) are added once.
    Returns a new state; the input is not changed.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object] $State,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Analyzer,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Other,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $NewlyStale
    )

    $merge = {
        param($Existing, $Bumps)
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($package in @($Existing)) {
            $list.Add([pscustomobject]@{ name = $package.name; from = $package.from; to = $package.to })
        }
        foreach ($bump in @($Bumps)) {
            $match = $list | Where-Object { $_.name -ieq $bump.Name } | Select-Object -First 1
            if ($match) { $match.to = $bump.To }
            else { $list.Add([pscustomobject]@{ name = $bump.Name; from = $bump.From; to = $bump.To }) }
        }
        , $list.ToArray()
    }

    $stale = [System.Collections.Generic.List[object]]::new()
    foreach ($rule in @(Get-OptionalProperty $State 'newlyStale')) {
        $stale.Add([pscustomobject]@{ id = $rule.id; package = $rule.package })
    }
    foreach ($rule in @($NewlyStale)) {
        if (-not ($stale | Where-Object { $_.id -ieq $rule.Id })) {
            $stale.Add([pscustomobject]@{ id = $rule.Id; package = $rule.Package })
        }
    }

    [pscustomobject]@{
        date       = $State.date
        # @() keeps an empty list an empty array; a bare (...) would pass $null, which the merge
        # would then treat as one package with no name.
        analyzers  = & $merge @(Get-OptionalProperty $State 'analyzers') $Analyzer
        others     = & $merge @(Get-OptionalProperty $State 'others') $Other
        added      = @(Get-OptionalProperty $State 'added')
        newlyStale = $stale.ToArray()
    }
}

# Returns a `## <Name>` section of a Markdown body, heading included and trailing blank lines
# trimmed, or nothing when the body has no such section.
function Get-MarkdownSection {
    param([string] $Body, [string] $Name)

    $match = [regex]::Match(($Body -replace "`r`n", "`n"), "(?ms)^## $([regex]::Escape($Name))[ \t]*\n.*?(?=^## |^<!--|\z)")
    if ($match.Success) {
        $match.Value.TrimEnd()
    }
}

function New-AnalyzerPr {
    <#
    .SYNOPSIS
    Builds the title, branch, body and commit message of an Analyzer bump's PR.

    .DESCRIPTION
    -State is the factory-state after the freshness re-check (Merge-FactoryState). The title is
    the PRD's (`Update packages YYYY-MM-DD`) and the branch the one prepare pushed
    (feat/<PRD>-update-packages-YYYY-MM-DD). The body opens with `Closes #<PRD>`, reuses the
    PRD's Problem Statement and Solution, lists the updated packages and shows the changelog
    section. The commit message names the changelog version and every package the re-check
    folded in (-FoldedIn: Update-AnalyzerVersion / Update-VersionReference results).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [int] $Prd,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $PrdBody,

        [Parameter(Mandatory)]
        [object] $State,

        [Parameter(Mandatory)]
        [string] $Version,

        [Parameter(Mandatory)]
        [string] $Changelog,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $FoldedIn,

        [string] $RunUrl
    )

    # -Prd 0 is an Analyzer dry run, which has no PRD; prepare's dry-run bodies use the same placeholder.
    $prdRef = if ($Prd -gt 0) { "$Prd" } else { '<PRD>' }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.AddRange([string[]]@("Closes #$prdRef", '', "Analyzer bump opened by the Factory. Merging it releases $Version."))
    foreach ($name in 'Problem Statement', 'Solution') {
        $section = Get-MarkdownSection -Body $PrdBody -Name $name
        if ($section) { $lines.AddRange([string[]]@('', $section)) }
    }

    $lines.AddRange([string[]]@('', '## Updated packages', '', '| Package | From | To |', '| --- | --- | --- |'))
    foreach ($package in @($State.analyzers)) {
        $lines.Add("| $($package.name) | $($package.from) | $($package.to) |")
    }
    $others = @(Get-OptionalProperty $State 'others')
    if ($others.Count -gt 0) {
        $list = (@($others | ForEach-Object { "$($_.name) $($_.from) → $($_.to)" }) -join ', ')
        $lines.AddRange([string[]]@('', "Other packages bumped on this branch to satisfy CI's ``--fail-on-updates`` gate (not shipped, no`nchangelog entry): $list."))
    }

    $lines.AddRange([string[]]@('', '## Changelog', '', ($Changelog -replace "`r`n", "`n").TrimEnd()))
    if ($RunUrl) {
        $lines.AddRange([string[]]@('', "Opened by [this Factory run]($RunUrl)."))
    }

    $commit = @("Add the $Version changelog for PRD #$prdRef")
    if (@($FoldedIn).Count -gt 0) {
        $commit += @('') + @($FoldedIn | ForEach-Object { "Bump $($_.Name) from $($_.From) to $($_.To)" })
    }

    [pscustomobject]@{
        Title         = "Update packages $($State.date)"
        Branch        = "feat/$prdRef-update-packages-$($State.date)"
        Body          = ($lines -join "`n") + "`n"
        CommitMessage = $commit -join "`n"
    }
}
#endregion Open PR (#64)

#region Release (#65)
# The release and await-publish jobs: tag the patch Release after the Analyzer bump PR merges, then
# watch the release.yml run that the tag push starts.

function Get-PublishAction {
    <#
    .SYNOPSIS
    Decides the await-publish job's next move from one `gh run list --workflow release.yml --json
    databaseId,status,conclusion,headBranch,url` snapshot.

    .DESCRIPTION
    For a tag push, headBranch is the tag name. Only runs for -Tag count; the newest one (highest
    databaseId) decides. Returns Action (Wait, Published or Fail), Reason, RunId and Url.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Run,

        [Parameter(Mandatory)]
        [string] $Tag
    )

    $latest = @($Run) |
        Where-Object { (Get-OptionalProperty $_ 'headBranch') -eq $Tag } |
        Sort-Object { [long]$_.databaseId } -Descending |
        Select-Object -First 1

    if (-not $latest) {
        return [pscustomobject]@{ Action = 'Wait'; Reason = "release.yml has not started for $Tag yet."; RunId = $null; Url = $null }
    }

    $result = { param($Action, $Reason) [pscustomobject]@{ Action = $Action; Reason = $Reason; RunId = $latest.databaseId; Url = $latest.url } }

    if ($latest.status -ne 'completed') {
        return & $result 'Wait' "release.yml is $($latest.status) for $Tag."
    }
    if ($latest.conclusion -eq 'success') {
        return & $result 'Published' "release.yml published $Tag."
    }
    & $result 'Fail' "release.yml finished with $($latest.conclusion) for $Tag."
}

function Get-FactoryReleaseTag {
    <#
    .SYNOPSIS
    Returns the patch tag the release job pushes, after checking it is the version open-pr wrote
    the changelog section for.

    .DESCRIPTION
    The release-tag script computes the next patch tag itself. If someone tagged a Release while
    the PR was waiting to merge, that tag would no longer match the merged changelog heading, so
    this throws instead of tagging a different version.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [AllowNull()]
        [string[]] $Tag,

        [Parameter(Mandatory)]
        [string] $Version
    )

    $next = (Get-NextVersionTag -Tag $Tag -Bump Patch).Next
    if ($next -ne $Version) {
        throw "The next patch tag is $next, but the merged changelog section is for $Version. Another Release was tagged during the run; tag this one by hand."
    }
    $next
}

function New-PublishFailureNote {
    <#
    .SYNOPSIS
    Builds the paragraph the Factory adds to its PRD failure comment when await-publish fails.

    .DESCRIPTION
    By then the tag is already pushed, so the note says so and tells the maintainer not to re-run
    the Factory for that version. -Job is the `jobs` array of `gh run view <id> --json jobs` for
    the release.yml run; the first failed job and its first failed step are named. -RunUrl and -Job
    are absent when release.yml never started.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Tag,

        [Parameter(Mandatory)]
        [string] $Reason,

        [string] $RunUrl,

        [AllowEmptyCollection()]
        [object[]] $Job = @()
    )

    $failed = 'failure', 'cancelled', 'timed_out'
    $lines = @("The tag ``$Tag`` already exists: $Reason")

    $failedJob = @($Job) | Where-Object { $failed -contains (Get-OptionalProperty $_ 'conclusion') } | Select-Object -First 1
    if ($RunUrl) {
        $where = ''
        if ($failedJob) {
            $where = "It failed in job ``$($failedJob.name)``"
            $failedStep = @(Get-OptionalProperty $failedJob 'steps') |
                Where-Object { $failed -contains (Get-OptionalProperty $_ 'conclusion') } |
                Select-Object -First 1
            if ($failedStep) {
                $where += ", step ``$($failedStep.name)``"
            }
            $where += '. '
        }
        $lines += "${where}See [the release.yml run]($RunUrl)."
    }

    $lines += 'Do not re-run the Factory for this version. Fix the cause, then re-run the failed release.yml jobs, or delete the tag with `scripts/Remove-LastReleaseTag.ps1` and tag again by hand.'
    $lines -join "`n"
}
#endregion Release (#65)

#region Release notes (#67)
# The open-pr job's best-effort release notes: Claude reads each bumped Bundled analyzer's upstream
# release notes and writes `### Changed` bullets to one file; these functions read that file and
# merge its bullets into the changelog.

function Read-ReleaseNote {
    <#
    .SYNOPSIS
    Reads the bullets Claude wrote to a release-notes output file.

    .DESCRIPTION
    Returns each `-` or `*` bullet as one line of text, without its marker; an indented line that
    follows a bullet is joined onto it. Headings, prose and blank lines are dropped, and so are
    "Bumped X from a to b." bullets, which the changelog already has. A missing or empty file
    (Claude failed or found nothing) returns nothing.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return
    }

    $bullets = [System.Collections.Generic.List[string]]::new()
    $current = $null
    foreach ($line in ((Get-Content -LiteralPath $Path -Raw) -split '\r?\n')) {
        if ($line -match '^[-*]\s+(?<text>\S.*)$') {
            if ($current) { $bullets.Add($current) }
            $current = $Matches['text'].Trim()
        }
        elseif ($current -and $line -match '^\s+(?<text>\S.*)$') {
            $current += ' ' + $Matches['text'].Trim()
        }
        else {
            if ($current) { $bullets.Add($current) }
            $current = $null
        }
    }
    if ($current) { $bullets.Add($current) }

    $bullets | Where-Object { $_ -notmatch '^Bumped \S+ from \S+ to \S+' }
}

function Add-ReleaseNote {
    <#
    .SYNOPSIS
    Adds release-note bullets to a version's `### Changed` list.

    .DESCRIPTION
    -Changelog is CHANGELOG.md text or the changelog section on its own. The bullets go directly
    after the last "- Bumped X from a to b." line under `## [<Version>]` -> `### Changed`, wrapped
    at 90 columns like the generated bullets. Keeps the text's line endings. No notes return the
    text unchanged. Throws when the version has no Bumped line under `### Changed`, since the
    Factory always writes one per Bundled analyzer.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Changelog,

        [Parameter(Mandatory)]
        [ValidatePattern('^v\d+\.\d+\.\d+$')]
        [string] $Version,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Note
    )

    $notes = @($Note | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($notes.Count -eq 0) {
        return $Changelog
    }

    $newline = if ($Changelog.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]](($Changelog -replace "`r`n", "`n") -split "`n"))

    $heading = "## [$Version]"
    $start = $lines.FindIndex([Predicate[string]] { param($line) $line.TrimEnd() -eq $heading })
    $insertAt = -1
    if ($start -ge 0) {
        $inChanged = $false
        for ($index = $start + 1; $index -lt $lines.Count -and -not $lines[$index].StartsWith('## '); $index++) {
            $line = $lines[$index]
            if ($line.StartsWith('### ')) {
                $inChanged = $line.TrimEnd() -eq '### Changed'
            }
            elseif ($inChanged -and $line.StartsWith('- Bumped ')) {
                $insertAt = $index + 1
                while ($insertAt -lt $lines.Count -and $lines[$insertAt] -match '^\s+\S') {
                    $insertAt++
                }
            }
        }
    }
    if ($insertAt -lt 0) {
        throw "The changelog has no 'Bumped' line under '### Changed' for $Version to add release notes after."
    }

    $formatted = [string[]](($notes | ForEach-Object { Format-ChangelogBullet $_ }) -join "`n" -split "`n")
    $lines.InsertRange($insertAt, $formatted)
    $lines -join $newline
}

function Get-ReleaseNoteSource {
    <#
    .SYNOPSIS
    Looks up where a bumped Bundled analyzer publishes its release notes.

    .DESCRIPTION
    -Map is scripts/Factory/release-notes-sources.json, parsed: analyzer id -> URL list, where
    `{from}` and `{to}` stand for the bump's versions. -Analyzer is one factory-state bump (name,
    from, to). Returns Name, From, To, Url (filled in) and Domain (the URLs' hosts, once each, in
    order): Claude may fetch only those domains. Throws for an analyzer the map does not know.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object] $Map,

        [Parameter(Mandatory)]
        [object] $Analyzer
    )

    $entry = $Map.PSObject.Properties | Where-Object { $_.Name -ieq $Analyzer.name } | Select-Object -First 1
    if (-not $entry -or @($entry.Value).Count -eq 0) {
        throw "The release-notes map has no URLs for $($Analyzer.name). Add it to scripts/Factory/release-notes-sources.json."
    }

    $urls = [string[]]@(foreach ($template in @($entry.Value)) {
            ([string]$template).Replace('{from}', [string]$Analyzer.from).Replace('{to}', [string]$Analyzer.to)
        })
    $domains = [string[]]@($urls | ForEach-Object { ([uri]$_).Host.ToLowerInvariant() } | Select-Object -Unique)

    [pscustomobject]@{
        Name   = [string]$Analyzer.name
        From   = [string]$Analyzer.from
        To     = [string]$Analyzer.to
        Url    = $urls
        Domain = $domains
    }
}

function New-ReleaseNotePrompt {
    <#
    .SYNOPSIS
    Fills the release-notes prompt template (scripts/Factory/prompts/release-notes.md).

    .DESCRIPTION
    -Source is a Get-ReleaseNoteSource result. -AddedRule lists the bump's Added rules from that
    analyzer, which the changelog already covers, so Claude leaves them out. -OutputFile is the
    one file Claude may write. Tokens: @@ANALYZER@@, @@FROM@@, @@TO@@, @@URLS@@ (a bullet per
    URL), @@ADDED_RULES@@ and @@OUTPUT_FILE@@. Returns LF text.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Template,

        [Parameter(Mandatory)]
        [object] $Source,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $AddedRule,

        [Parameter(Mandatory)]
        [string] $OutputFile
    )

    $added = @($AddedRule | Where-Object { $_ })
    Format-Template -Template $Template -Value @{
        ANALYZER    = $Source.Name
        FROM        = $Source.From
        TO          = $Source.To
        URLS        = (@($Source.Url | ForEach-Object { "- $_" }) -join "`n")
        ADDED_RULES = if ($added.Count -gt 0) { (@($added | ForEach-Object { "``$_``" }) -join ', ') } else { 'none' }
        OUTPUT_FILE = $OutputFile
    }
}
#endregion Release notes (#67)

# The one list of public functions. Everything else in this file is private.
Export-ModuleMember -Function @(
    'Add-ChangelogSection'
    'Add-ClaudeCoAuthor'
    'Add-ReleaseNote'
    'ConvertFrom-ClaudeResult'
    'ConvertFrom-ForcePackage'
    'ConvertFrom-GitStatus'
    'ConvertTo-TestMethodName'
    'Find-OpenFactoryWork'
    'Find-RuleDoc'
    'Find-VersionReference'
    'Get-AddedRulePlan'
    'Get-BuildError'
    'Get-BundledAnalyzerId'
    'Get-DisallowedPublishChange'
    'Get-DisallowedSetupChange'
    'Get-DisallowedTicketChange'
    'Get-FactoryReleaseTag'
    'Get-FailureNotificationAction'
    'Get-FreshnessVerdict'
    'Get-MergeAction'
    'Get-NewlyStaleRule'
    'Get-NextVersionTag'
    'Get-PrdBranch'
    'Get-PublishAction'
    'Get-ReleaseNoteSource'
    'Get-RepairDiffViolation'
    'Get-RepairEditDenyRule'
    'Get-RuleHelpLink'
    'Get-RuleTestFile'
    'Get-StaleRuleWarning'
    'Measure-RuleDoc'
    'Merge-FactoryState'
    'New-AnalyzerPr'
    'New-AnalyzerPrd'
    'New-AnalyzerSetupCommit'
    'New-BuildRepairCommit'
    'New-BuildRepairPrompt'
    'New-ChangelogSection'
    'New-FailureComment'
    'New-FailureIssue'
    'New-LightweightChange'
    'New-PublishFailureNote'
    'New-ReleaseNotePrompt'
    'New-RuleReferenceTicket'
    'New-RuleTicket'
    'New-TicketCommitMessage'
    'New-TicketFailureComment'
    'New-TicketPrompt'
    'Read-EditorConfigRule'
    'Read-EditorConfigUpdate'
    'Read-FactoryState'
    'Read-OutdatedReport'
    'Read-ReleaseNote'
    'Read-RuleTicket'
    'Select-BumpPath'
    'Select-NextTicket'
    'Update-AnalyzerVersion'
    'Update-VersionReference'
)
