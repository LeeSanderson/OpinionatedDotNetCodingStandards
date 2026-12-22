#Requires -Version 7
<#
.SYNOPSIS
    The Factory's release: checks main with the release-tag script, then tags the patch Release.

.DESCRIPTION
    Runs after the Analyzer bump PR merged, on a checkout of main with full history and tags, in
    two jobs:

    -CheckOnly (job release-check, no FACTORY_TOKEN): checks that the next patch tag is -Version
    (the version open-pr wrote the changelog section for), then runs every release-tag check with
    scripts/New-ReleaseTag.ps1 -Patch -SkipTests -ChecksOnly: dependency sync, Rule reference,
    import casing and the changelog heading. These checks build and run repo code that Claude
    helped write (the Rule reference check loads the test assembly), so they run where no write
    token exists, on a runner the tagging job never shares. Writes the `commit` output (main's
    HEAD that passed).

    Default (job release, FACTORY_TOKEN): with -CheckedCommit from the check job, runs
    New-ReleaseTag.ps1 -Patch -SkipTests -SkipChecks -ExpectedCommit with git authenticated as
    FACTORY_TOKEN, so the tag push triggers release.yml. It runs no repo code beyond the
    release-tag script; it re-checks the changelog heading and fails when main moved after the
    checks. Writes the `tag` output.

    The Factory never passes -Force and never retries.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $Version,

    [switch] $CheckOnly,

    [string] $CheckedCommit = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$tag = Get-FactoryReleaseTag -Tag @(Invoke-Native git tag --list | Where-Object { $_ -clike 'v*' }) -Version $Version
$releaseTagScript = Join-Path $PSScriptRoot '..' 'New-ReleaseTag.ps1'

if ($CheckOnly) {
    if (-not [string]::IsNullOrEmpty($env:FACTORY_TOKEN)) {
        throw 'FACTORY_TOKEN is set. The release checks run repo code and must run without a write token (ADR 0001).'
    }
    Write-Host "Checking main for $tag."
    & $releaseTagScript -Patch -SkipTests -ChecksOnly
    if ($LASTEXITCODE -ne 0) {
        throw "New-ReleaseTag.ps1 -ChecksOnly failed with exit code $LASTEXITCODE. No -Force is passed; fix the failed check by hand."
    }
    $commit = (Invoke-Native git rev-parse HEAD).Trim()
    Set-ActionOutput -Name commit -Value $commit
    Write-ActionSummary "## Release checks`n`nEvery release-tag check passed for ``$tag`` on $commit."
    return
}

if ([string]::IsNullOrWhiteSpace($CheckedCommit)) {
    throw 'Pass -CheckedCommit: the commit the release checks passed on (release-check''s commit output).'
}
Enable-FactoryGitIsolation
Write-Host "Tagging $tag on $CheckedCommit."
Invoke-WithFactoryGitCredential {
    & $releaseTagScript -Patch -SkipTests -SkipChecks -ExpectedCommit $CheckedCommit
    if ($LASTEXITCODE -ne 0) {
        throw "New-ReleaseTag.ps1 failed with exit code $LASTEXITCODE. No -Force is passed; fix the failed check by hand."
    }
}

Set-ActionOutput -Name tag -Value $tag
Write-ActionSummary "## Tagged`n`nPushed ``$tag``; release.yml publishes it."
