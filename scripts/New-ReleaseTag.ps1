#Requires -Version 7
[CmdletBinding()]
param(
    [switch] $Major,
    [switch] $Minor,
    [switch] $Patch,
    [switch] $Force,
    # Skip only the full test suite. Dependency sync, rule reference, import casing and the
    # changelog heading checks still run.
    [switch] $SkipTests,
    # Run every check, then stop before tagging. The Factory runs this in a job without
    # FACTORY_TOKEN, because the checks build and run repo code (the Rule reference check loads the
    # test assembly).
    [switch] $ChecksOnly,
    # Skip the dependency sync, Rule reference and import casing checks: the Factory ran them
    # with -ChecksOnly in a separate job, on -ExpectedCommit. The changelog heading is still checked.
    [switch] $SkipChecks,
    # Fail unless main is at this commit after the pull, so the tag goes on the commit that was checked.
    [string] $ExpectedCommit
)

$ErrorActionPreference = 'Stop'

# @(...) around the pipeline: one match comes back as a bare switch, which has no Count under the
# strict mode the Factory runs this script in.
$selected = @(@($Major, $Minor, $Patch) | Where-Object { $_ })
if ($selected.Count -eq 0) {
    Write-Error "Specify exactly one of -Major, -Minor, or -Patch."
    exit 1
}
if ($selected.Count -gt 1) {
    Write-Error "-Major, -Minor, and -Patch are mutually exclusive. Specify exactly one."
    exit 1
}

$branch = git rev-parse --abbrev-ref HEAD
if ($branch -ne 'main') {
    Write-Error "Must be on 'main' to create a release tag. Current branch: $branch"
    exit 1
}

Write-Host "Pulling latest changes..."
git pull
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if ($ExpectedCommit) {
    $head = (git rev-parse HEAD).Trim()
    if ($head -ne $ExpectedCommit) {
        Write-Error "main is at $head, not the checked commit $ExpectedCommit. Something merged after the checks ran; release by hand."
        exit 1
    }
}

if ($SkipChecks) {
    Write-Host "Skipping dependency sync, rule reference and import casing checks (-SkipChecks)."
} else {
    Write-Host "Checking NuGet dependency sync..."
    dotnet ./scripts/CheckNugetDependenciesMatchProps.cs
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "Checking rule reference..."
    dotnet ./scripts/GenerateRuleReference.cs --check
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "Checking MSBuild import path casing..."
    dotnet ./scripts/CheckImportPathCasing.cs
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Import-Module (Join-Path $PSScriptRoot 'Factory' 'Factory.psm1') -Force

$bump = if ($Major) { 'Major' } elseif ($Minor) { 'Minor' } else { 'Patch' }
$tags = git tag -l 'v*'
$release = Get-NextVersionTag -Tag $tags -Bump $bump
$highest = $release.Previous
$newTag = $release.Next
Write-Host "New tag: $newTag (previous: $highest)"

if (-not $Force) {
    $changelog = Get-Content -Path 'CHANGELOG.md' -Raw -ErrorAction SilentlyContinue
    if (-not $changelog) {
        Write-Error "CHANGELOG.md not found. Use -Force to skip the changelog check."
        exit 1
    }
    if ($changelog -notmatch "(?im)^##\s*\[$([regex]::Escape($newTag))\]") {
        Write-Error "CHANGELOG.md has no heading matching '## [$newTag]'. Add a changelog entry or use -Force to skip."
        exit 1
    }
}

if ($SkipTests) {
    # The Factory tags a tree that CI already tested on the merged PR, so it skips the
    # 40-minute suite. Every other check above still runs.
    Write-Host "Skipping full test suite (-SkipTests)."
} else {
    Write-Host "Running full test suite..."
    # Every test packs and builds a throwaway project, so peak memory grows with the number of tests
    # running at once. The default (one per CPU thread) can exhaust memory on a developer machine.
    # --max-threads goes after the bare '--' because the test project runs on Microsoft.Testing.Platform.
    dotnet test -- --max-threads 3
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

if ($ChecksOnly) {
    Write-Host "Every check passed for $newTag (-ChecksOnly); no tag created."
    exit 0
}

git tag $newTag
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

git push origin $newTag
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "Released $newTag"
