#Requires -Version 7
<#
.SYNOPSIS
    The Factory's release step: tags the patch Release on main with the release-tag script.

.DESCRIPTION
    Runs after the Analyzer bump PR merged, on a checkout of main with full history and tags. It
    checks that the next patch tag is -Version (the version open-pr wrote the changelog section
    for), then runs scripts/New-ReleaseTag.ps1 -Patch -SkipTests with git authenticated as
    FACTORY_TOKEN, so the tag push triggers release.yml. Every other release-tag check still runs
    (dependency sync, Rule reference, import casing, changelog heading); a failed check fails the
    step before any tag is created. The Factory never passes -Force and never retries.
    Writes the `tag` output.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $Version
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$tag = Get-FactoryReleaseTag -Tag @(Invoke-Native git tag --list 'v*') -Version $Version
Write-Host "Tagging $tag."

$releaseTagScript = Join-Path $PSScriptRoot '..' 'New-ReleaseTag.ps1'
Invoke-WithFactoryGitCredential {
    & $releaseTagScript -Patch -SkipTests
    if ($LASTEXITCODE -ne 0) {
        throw "New-ReleaseTag.ps1 failed with exit code $LASTEXITCODE. No -Force is passed; fix the failed check by hand."
    }
}

Set-ActionOutput -Name tag -Value $tag
Write-ActionSummary "## Tagged`n`nPushed ``$tag``; release.yml publishes it."
