#Requires -Version 7
<#
.SYNOPSIS
    The Factory's await-merge step: watches a PR's checks until auto-merge lands, and confirms the
    PR is MERGED.

.DESCRIPTION
    Polls `gh pr view` and lets Get-MergeAction decide. When the PR is BEHIND main it runs
    `gh pr update-branch` once; a second BEHIND fails the run. A failed check, a closed PR, a
    conflict or the timeout also fails the run. It never retries a check, force-merges or changes
    branch protection. GH_TOKEN must be FACTORY_TOKEN, so that the branch update triggers CI.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [int] $PullRequest,

    [int] $TimeoutMinutes = 180,

    [int] $PollSeconds = 60
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$deadline = [datetime]::UtcNow.AddMinutes($TimeoutMinutes)
$branchUpdated = $false
$lastReason = ''

while ($true) {
    $view = Invoke-Native gh pr view $PullRequest --json 'state,mergeStateStatus,statusCheckRollup' | ConvertFrom-Json
    $decision = Get-MergeAction -PullRequest $view -BranchUpdated:$branchUpdated

    if ($decision.Reason -ne $lastReason) {
        Write-Host "PR #${PullRequest}: $($decision.Reason)"
        $lastReason = $decision.Reason
    }

    switch ($decision.Action) {
        'Merged' {
            Write-ActionSummary "## Merged`n`nPR #$PullRequest is merged."
            exit 0
        }
        'Fail' {
            throw "PR #${PullRequest}: $($decision.Reason)"
        }
        'UpdateBranch' {
            Invoke-Native gh pr update-branch $PullRequest | Out-Null
            $branchUpdated = $true
        }
    }

    if ([datetime]::UtcNow -ge $deadline) {
        throw "PR #$PullRequest did not merge within $TimeoutMinutes minutes. Last state: $($decision.Reason)"
    }
    Start-Sleep -Seconds $PollSeconds
}
