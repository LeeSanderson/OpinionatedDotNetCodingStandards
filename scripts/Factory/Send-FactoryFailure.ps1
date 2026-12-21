#Requires -Version 7
<#
.SYNOPSIS
    Reports a failed Factory run on its PRD or PR: comments with the failing job and step and a
    link to the run, and assigns the repo owner.

.DESCRIPTION
    -JobsPath is the saved response of `gh api repos/{owner}/{repo}/actions/runs/{run_id}/jobs`.
    When the run failed before any PRD or PR existed (-Number empty), there is nothing to comment
    on: the script writes the failure to the run summary and the red run is the notification.
    GH_TOKEN must be FACTORY_TOKEN.
#>
[CmdletBinding()]
param(
    [string] $Number,

    [Parameter(Mandatory)]
    [string] $JobsPath,

    [Parameter(Mandatory)]
    [string] $Assignee,

    # Extra paragraph from the failing job, e.g. await-publish's note that the tag already exists.
    [string] $Note
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$jobs = @((Get-Content -LiteralPath $JobsPath -Raw | ConvertFrom-Json).jobs)
$comment = New-FailureComment -Job $jobs -RunUrl (Get-RunUrl)
if (-not [string]::IsNullOrWhiteSpace($Note)) {
    $comment += "`n`n$Note"
}
Write-ActionSummary "## Factory failure`n`n$comment"

if ([string]::IsNullOrWhiteSpace($Number)) {
    Write-Host '::error::The Factory failed before it opened a PRD or PR, so there is nothing to comment on.'
    exit 0
}

$commentPath = Join-Path ([System.IO.Path]::GetTempPath()) "factory-failure-$Number.md"
Set-Content -LiteralPath $commentPath -Value $comment -NoNewline

# `gh issue` commands accept PR numbers too, so this works for a PRD and for a PR.
Invoke-Native gh issue comment $Number --body-file $commentPath | Out-Null
Invoke-Native gh issue edit $Number --add-assignee $Assignee | Out-Null
Write-Host "Commented on #$Number and assigned $Assignee."
