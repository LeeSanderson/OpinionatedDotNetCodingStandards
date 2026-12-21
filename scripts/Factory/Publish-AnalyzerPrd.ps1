#Requires -Version 7
<#
.SYNOPSIS
    Sets up an Analyzer bump on GitHub: creates the PRD, one Ticket per Added rule that has no Rule
    doc, and the `Update rule reference` Ticket blocked by every per-rule Ticket; then commits the
    bump to feat/<PRD>-update-packages-YYYY-MM-DD as "Opinionated Factory" and pushes it.
    With -DryRun it makes no GitHub writes and saves every body and the diff instead.

.DESCRIPTION
    Reads bump.json from Invoke-AnalyzerBump.ps1. Every Ticket is a sub-issue of the PRD, labelled
    ready-for-agent. Sub-issue and blocked-by edges use the REST API through `gh api`, which works
    on any gh version. Every GitHub write uses FACTORY_TOKEN.

    The PRD body carries a hidden factory-state comment (Read-FactoryState) and each per-rule
    Ticket a factory-rule comment (Read-RuleTicket), so later jobs and resumed runs read their
    inputs from GitHub rather than from this job.

    Step outputs: prd_number (written as soon as the PRD exists, so the failure notifier can find
    it), branch, ticket_count (per-rule Tickets). prd_number and branch are empty on a dry run.

    Dry run: writes prd-body.md, ticket-<RuleId>.md, ticket-update-rule-reference.md,
    commit-message.txt, changes.diff and bump.json to -ArtifactDirectory. changes.diff runs from
    -DiffBase (the commit the job checked out), so it holds a build repair commit as well as the
    staged bump; the implement and open-pr dry runs replay it with Import-SetupDiff.

    -Local is for a maintainer running /update-nuget-packages: git and `gh` use the caller's own
    credentials and login instead of FACTORY_TOKEN, and the commit uses the caller's git identity.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $BumpPath,

    [string] $Root = '.',

    [string] $AuthorName = 'Opinionated Factory',

    [string] $AuthorEmail = 'opinionated-factory@users.noreply.github.com',

    [string] $ArtifactDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-artifacts'),

    # Dry run: the commit changes.diff starts from (the workflow passes github.sha).
    [string] $DiffBase = 'HEAD',

    # Use the caller's own git credentials, gh login and git identity (a local run).
    [switch] $Local,

    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

Set-ActionOutput -Name 'prd_number' -Value ''
Set-ActionOutput -Name 'branch' -Value ''

$bump = Get-Content -LiteralPath $BumpPath -Raw | ConvertFrom-Json
$analyzers = @($bump.analyzers)
$others = @($bump.others)
$newlyStale = @($bump.newlyStale)
$date = [datetime]::UtcNow

Push-Location $Root
try {
    $plan = @(Get-AddedRulePlan -Update @($bump.updates) -Root '.')
    $tickets = @($plan | Where-Object { -not $_.HasRuleDoc })
    Set-ActionOutput -Name 'ticket_count' -Value "$($tickets.Count)"

    # A newly stale rule with a Positive test keeps its Rule doc, but the test now fails because
    # the analyzer no longer reports it. No Ticket covers that; flag it for the maintainer.
    $docs = @(Find-RuleDoc -Root 'tests/Opinionated.DotNet.CodingStandards.Tests')
    foreach ($rule in $newlyStale) {
        $test = $docs | Where-Object { $_.RuleId -ieq $rule.Id -and $_.MethodName } | Select-Object -First 1
        if ($test) {
            Write-Host "::warning title=Newly stale rule has a Positive test::$($rule.Id) is no longer reported by $($rule.Package), but $($test.Path) still tests it ($($test.MethodName)). Move it to UntestableRules.cs by hand."
        }
    }

    $prd = New-AnalyzerPrd -Analyzer $analyzers -Other $others -Rule $plan -NewlyStale $newlyStale -Date $date -RunUrl (Get-RunUrl)

    Invoke-Native git add --all | Out-Null
    $staged = @(Invoke-Native git diff --cached --name-only)
    if ($staged.Count -eq 0) {
        throw 'There is nothing to commit: the bump changed no files.'
    }
    $disallowed = @(Get-DisallowedSetupChange -Path $staged)
    if ($disallowed.Count -gt 0) {
        throw "The setup commit would include files the bump must not change: $($disallowed -join ', ')."
    }

    if ($DryRun) {
        New-Item -ItemType Directory -Path $ArtifactDirectory -Force | Out-Null
        $write = { param($Name, $Text) Set-Content -LiteralPath (Join-Path $ArtifactDirectory $Name) -Value $Text -NoNewline }

        & $write 'prd-body.md' $prd.Body
        foreach ($rule in $tickets) {
            & $write "ticket-$($rule.RuleId).md" (New-RuleTicket -Rule $rule -Prd '#<PRD>').Body
        }
        $blockers = @($tickets | ForEach-Object { "#<Test $($_.RuleId)>" })
        & $write 'ticket-update-rule-reference.md' (New-RuleReferenceTicket -Prd '#<PRD>' -Blocker $blockers).Body
        $commit = New-AnalyzerSetupCommit -Prd '<PRD>' -Analyzer $analyzers -Other $others -Date $date
        & $write 'commit-message.txt' $commit.CommitMessage
        & $write 'changes.diff' (Get-SetupDiff -Base $DiffBase)
        Copy-Item -LiteralPath $BumpPath -Destination (Join-Path $ArtifactDirectory 'bump.json')

        $ticketList = (@($tickets | ForEach-Object { "- Test $($_.RuleId) ($($_.Title)) -> ``$($_.TargetFile)``" }) + '- Update rule reference') -join "`n"
        Write-Host "::notice title=Dry run::Would create the PRD '$($prd.Title)', $($tickets.Count + 1) Tickets and push '$($commit.Branch)'. The bodies and diff are in the dry-run artifact."
        Write-ActionSummary "## Dry run`n`nWould create the PRD **$($prd.Title)** with these Tickets:`n`n$ticketList`n`nand push ``$($commit.Branch)``."
        return
    }

    if (-not $Local) {
        $env:GH_TOKEN = $env:FACTORY_TOKEN
        if ([string]::IsNullOrWhiteSpace($env:GH_TOKEN)) {
            throw 'FACTORY_TOKEN is not set. Every Factory write to GitHub uses it.'
        }
    }
    $repository = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { (Invoke-Native gh repo view --json nameWithOwner --jq .nameWithOwner).Trim() }

    $bodyFile = [System.IO.Path]::GetTempFileName()
    try {
        $newIssue = {
            param([string] $Title, [string] $Body, [string] $Label)
            Set-Content -LiteralPath $bodyFile -Value $Body -NoNewline
            $url = (Invoke-Native gh issue create --title $Title --label $Label --body-file $bodyFile | Select-Object -Last 1).Trim()
            [int]($url -split '/')[-1]
        }
        $issueId = {
            param([int] $Number)
            (Invoke-Native gh api "repos/$repository/issues/$Number" --jq .id).Trim()
        }
        $addSubIssue = {
            param([int] $Number)
            Invoke-Native gh api --method POST "repos/$repository/issues/$prdNumber/sub_issues" -F "sub_issue_id=$(& $issueId $Number)" | Out-Null
        }

        $prdNumber = & $newIssue $prd.Title $prd.Body 'prd'
        Set-ActionOutput -Name 'prd_number' -Value "$prdNumber"
        Write-Host "Created PRD #$prdNumber."

        $ticketNumbers = @(foreach ($rule in $tickets) {
                $ticket = New-RuleTicket -Rule $rule -Prd "#$prdNumber"
                $number = & $newIssue $ticket.Title $ticket.Body 'ready-for-agent'
                & $addSubIssue $number
                Write-Host "Created #$number $($ticket.Title)."
                $number
            })

        $reference = New-RuleReferenceTicket -Prd "#$prdNumber" -Blocker @($ticketNumbers | ForEach-Object { "#$_" })
        $referenceNumber = & $newIssue $reference.Title $reference.Body 'ready-for-agent'
        & $addSubIssue $referenceNumber
        foreach ($number in $ticketNumbers) {
            Invoke-Native gh api --method POST "repos/$repository/issues/$referenceNumber/dependencies/blocked_by" -F "issue_id=$(& $issueId $number)" | Out-Null
        }
        Write-Host "Created #$referenceNumber $($reference.Title), blocked by $($ticketNumbers.Count) Tickets."
    }
    finally {
        Remove-Item -LiteralPath $bodyFile -Force -ErrorAction SilentlyContinue
    }

    $commit = New-AnalyzerSetupCommit -Prd "$prdNumber" -Analyzer $analyzers -Other $others -Date $date
    $remoteBranch = git ls-remote --heads origin $commit.Branch
    if ($LASTEXITCODE -ne 0) {
        throw "Could not check whether '$($commit.Branch)' exists on the remote."
    }
    if ($remoteBranch) {
        throw "The branch '$($commit.Branch)' already exists on the remote. The Factory never reuses or force-pushes a branch."
    }

    $messageFile = [System.IO.Path]::GetTempFileName()
    try {
        Set-Content -LiteralPath $messageFile -Value $commit.CommitMessage -NoNewline
        Invoke-Native git switch --create $commit.Branch | Out-Null
        Invoke-FactoryCommit -MessagePath $messageFile -AuthorName $AuthorName -AuthorEmail $AuthorEmail -Local:$Local
    }
    finally {
        Remove-Item -LiteralPath $messageFile -Force -ErrorAction SilentlyContinue
    }
    Invoke-WithFactoryGitCredential -Local:$Local {
        Invoke-Native git push origin "HEAD:refs/heads/$($commit.Branch)" | Out-Null
    }
    Set-ActionOutput -Name 'branch' -Value $commit.Branch

    $prdLink = "https://github.com/$repository/issues/$prdNumber"
    Write-ActionSummary "## Analyzer bump set up`n`nCreated the PRD [#$prdNumber]($prdLink) with $($ticketNumbers.Count) rule Tickets and the ``Update rule reference`` Ticket #$referenceNumber, and pushed ``$($commit.Branch)``."
}
finally {
    Pop-Location
}
