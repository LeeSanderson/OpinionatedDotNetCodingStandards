#Requires -Version 7
<#
.SYNOPSIS
    The Factory's Lightweight bump: moves each package's single version reference to its latest
    version and prepares the branch name, commit message and PR body.

.DESCRIPTION
    Stops, before changing anything else, when a package has no version reference or more than
    one. Writes commit-message.txt and pr-body.md into -OutputDirectory and these step outputs:
      branch, title, commit_message_path, body_path
    Changes only the working tree; Publish-FactoryChange.ps1 commits, pushes and opens the PR.
#>
[CmdletBinding()]
param(
    # JSON array of { Name, Current, Latest }: detect's `others` output.
    [Parameter(Mandatory)]
    [string] $PackagesJson,

    [string] $Root = '.',

    # Outside the checkout, so these files are never committed.
    [string] $OutputDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-output')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$packages = @($PackagesJson | ConvertFrom-Json)
if ($packages.Count -eq 0) {
    throw 'The Lightweight bump was given no packages.'
}

# Check every package first, so that one bad package stops the bump before any file changes.
foreach ($package in $packages) {
    $count = @(Find-VersionReference -Name $package.Name -Root $Root).Count
    if ($count -ne 1) {
        throw "Package '$($package.Name)' has $count version references; the Lightweight bump needs exactly one. Fix the references by hand."
    }
}

$bumps = @(foreach ($package in $packages) {
        Update-VersionReference -Name $package.Name -Version $package.Latest -Root $Root
    })

$change = New-LightweightChange -Bump $bumps -Date ([datetime]::UtcNow) -RunUrl (Get-RunUrl)

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$messagePath = Join-Path $OutputDirectory 'commit-message.txt'
$bodyPath = Join-Path $OutputDirectory 'pr-body.md'
Set-Content -LiteralPath $messagePath -Value $change.CommitMessage -NoNewline
Set-Content -LiteralPath $bodyPath -Value $change.Body -NoNewline

Set-ActionOutput -Name 'branch' -Value $change.Branch
Set-ActionOutput -Name 'title' -Value $change.Title
Set-ActionOutput -Name 'commit_message_path' -Value $messagePath
Set-ActionOutput -Name 'body_path' -Value $bodyPath

Write-ActionSummary "## Lightweight bump`n`n$($change.Body)"
