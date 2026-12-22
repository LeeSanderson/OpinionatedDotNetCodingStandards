#Requires -Version 7
<#
.SYNOPSIS
    Reports a failed Factory run: comments on its PRD or PR with the failing job and step and a
    link to the run, or opens a tracking issue when there is neither, and assigns the repo owner.

.DESCRIPTION
    -JobsPath is the saved response of `gh api repos/{owner}/{repo}/actions/runs/{run_id}/jobs`.
    When the run failed before any PRD or PR existed (-Number empty: detect, the bump, the outdated
    gate or build repair), the script opens an issue naming the failing step, with a link to the
    run, so the failure still reaches a human. GH_TOKEN must be FACTORY_TOKEN. notify-failure
    never runs on a dry run; -DryRun only writes the summary.
#>
[CmdletBinding()]
param(
    [string] $Number,

    [Parameter(Mandatory)]
    [string] $JobsPath,

    [Parameter(Mandatory)]
    [string] $Assignee,

    # Extra paragraph from the failing job, e.g. await-publish's note that the tag already exists,
    # or the freshness re-check's verdict.
    [string] $Note,

    [switch] $DryRun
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

$bodyPath = Join-Path ([System.IO.Path]::GetTempPath()) "factory-failure-$([guid]::NewGuid().ToString('N')).md"
switch (Get-FailureNotificationAction -Number $Number -DryRun:$DryRun) {
    'None' {
        Write-Host 'Dry run: no comment or issue.'
    }
    'OpenIssue' {
        $issue = New-FailureIssue -Job $jobs -RunUrl (Get-RunUrl) -Note $Note
        Set-Content -LiteralPath $bodyPath -Value $issue.Body -NoNewline
        $url = (Invoke-Native gh issue create --title $issue.Title --body-file $bodyPath --assignee $Assignee | Select-Object -Last 1).Trim()
        Write-Host "::error::The Factory failed before it opened a PRD or PR; opened $url and assigned $Assignee."
    }
    'Comment' {
        # `gh issue` commands accept PR numbers too, so this works for a PRD and for a PR.
        Set-Content -LiteralPath $bodyPath -Value $comment -NoNewline
        Invoke-Native gh issue comment $Number --body-file $bodyPath | Out-Null
        Invoke-Native gh issue edit $Number --add-assignee $Assignee | Out-Null
        Write-Host "Commented on #$Number and assigned $Assignee."
    }
}
