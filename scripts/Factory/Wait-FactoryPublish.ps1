#Requires -Version 7
<#
.SYNOPSIS
    The Factory's await-publish step: watches the release.yml run for a tag until it publishes.

.DESCRIPTION
    Polls `gh run list --workflow release.yml` and lets Get-PublishAction decide. Succeeds only
    when the newest release.yml run for -Tag succeeds. When that run fails, or when it does not
    finish within -TimeoutMinutes, it writes the `failure_note` output (the tag already exists,
    plus the failing release.yml job and step) for notify-failure's PRD comment and fails. It never
    re-runs release.yml. GH_TOKEN needs only `actions: read`.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $Tag,

    [int] $TimeoutMinutes = 90,

    [int] $PollSeconds = 30
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$deadline = [datetime]::UtcNow.AddMinutes($TimeoutMinutes)
$lastReason = ''

while ($true) {
    $runs = @(Invoke-Native gh run list --workflow release.yml --event push --branch $Tag --limit 20 --json 'databaseId,status,conclusion,headBranch,url' | ConvertFrom-Json)
    $decision = Get-PublishAction -Run $runs -Tag $Tag

    if ($decision.Reason -ne $lastReason) {
        Write-Host $decision.Reason
        $lastReason = $decision.Reason
    }

    switch ($decision.Action) {
        'Published' {
            Write-ActionSummary "## Published`n`n[release.yml]($($decision.Url)) published ``$Tag`` to NuGet.org."
            exit 0
        }
        'Fail' {
            $jobs = @((Invoke-Native gh run view $decision.RunId --json jobs | ConvertFrom-Json).jobs)
            $note = New-PublishFailureNote -Tag $Tag -Reason $decision.Reason -RunUrl $decision.Url -Job $jobs
            Set-ActionOutput -Name failure_note -Value $note
            Write-ActionSummary "## Publish failed`n`n$note"
            throw $decision.Reason
        }
    }

    if ([datetime]::UtcNow -ge $deadline) {
        $reason = "release.yml did not finish for $Tag within $TimeoutMinutes minutes. Last state: $($decision.Reason)"
        $note = New-PublishFailureNote -Tag $Tag -Reason $reason -RunUrl "$($decision.Url)"
        Set-ActionOutput -Name failure_note -Value $note
        Write-ActionSummary "## Publish timed out`n`n$note"
        throw $reason
    }
    Start-Sleep -Seconds $PollSeconds
}
