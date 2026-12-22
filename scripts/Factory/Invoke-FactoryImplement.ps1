#Requires -Version 7
<#
.SYNOPSIS
    The Factory's implement loop: works through an Analyzer bump PRD's open Tickets one at a time,
    in this checkout. Claude writes each rule's Positive test or Untestable declaration; this
    script checks the result and commits, pushes and closes the Ticket, or resets the tree and
    comments on it.

.DESCRIPTION
    Each pass picks the lowest-numbered open Ticket with no open blockers (Select-NextTicket).

    A rule Ticket (one with factory-rule metadata) runs `claude -p` with the implement-ticket
    prompt (prompts/implement-ticket.md) in the sandbox (Sandbox.ps1), then these checks, in order:
      1. Ticket allow-list: only the target test file and UntestableRules.cs changed.
      2. Rule doc: exactly one [RuleDoc] for the rule ID.
      3. Build: `dotnet build` of the solution is green.
      4. Test: `dotnet test --no-build -- --filter-method "*<Method>*"` passes, with the method read
         from the Rule doc. An Untestable rule skips this check.
    Build and tests run in the sandbox too, because they run code Claude wrote.

    The `Update rule reference` Ticket needs no Claude: the script regenerates
    docs/rule-reference.md, runs RuleDocCoverageShould and commits the file.

    On success the script commits as Opinionated Factory, `(#<Ticket>)` in the subject (with a
    Claude co-author line when Claude edited files), pushes with FACTORY_TOKEN and closes the
    Ticket with a comment naming the commit. On failure it resets the tree, comments on the Ticket
    with the failed check and Claude's summary, and moves on.

    It stops taking new Tickets after -StopAfterMinutes, and fails when any Ticket is still open,
    saying how to resume (dispatch with resume_prd). The defaults keep the worst case inside the
    job's 355 minutes: 240 + one Ticket (50 Claude + 20 build + 30 test) + setup and upload.

    Modes:
      -Prd N            Tickets come from the PRD's sub-issues on GitHub; the PRD's branch is
                        fetched and checked out. With -DryRun the script implements one Ticket and
                        makes no GitHub writes (GH_TOKEN may then be a read-only token).
      -TicketDirectory  Dry run of a new Analyzer bump, which has no PRD: the Tickets are prepare's
                        dry-run bodies (ticket-<RuleId>.md), and -SetupDiffPath (its changes.diff)
                        is applied and committed locally first. Implements one Ticket.
      -Prd N -Local     A maintainer's run (/update-nuget-packages), where the caller is the Claude
                        step: no claude -p, no sandbox user, no FACTORY_TOKEN; gh, git and the git
                        identity are the caller's own. Each call checks out the PRD branch if
                        needed, then takes the next Ticket:
                        - a rule Ticket and a clean tree: writes the Ticket body to
                          -ArtifactDirectory/ticket-<n>.md, sets the `ticket` output and stops, so
                          the caller can write the test;
                        - a rule Ticket and a changed tree: runs the checks on the caller's
                          changes. Pass: commit, push, close, and go on. Fail: print the failed
                          check, keep the tree as it is, exit 1;
                        - the `Update rule reference` Ticket: does it, as in the Factory.
                        -Skip lists Tickets to leave open this call.

    Step outputs: prd_number, branch, open_tickets. Everything the run did (prompts, Claude's JSON,
    build and test logs, checks.json and the diff of each Ticket, results.json) is written to
    -ArtifactDirectory.
#>
[CmdletBinding()]
param(
    [int] $Prd = 0,

    [string] $TicketDirectory = '',

    [string] $SetupDiffPath = '',

    [string] $Root = '.',

    [string] $Model = $env:FACTORY_MODEL_TICKET,

    [int] $MaxTurns = 80,

    [int] $TicketTimeoutMinutes = 50,

    [int] $StopAfterMinutes = 240,

    [int] $BuildTimeoutMinutes = 20,

    [int] $TestTimeoutMinutes = 30,

    [string] $PromptPath = (Join-Path $PSScriptRoot 'prompts' 'implement-ticket.md'),

    [string] $AuthorName = 'Opinionated Factory',

    [string] $AuthorEmail = 'opinionated-factory@users.noreply.github.com',

    [string] $ArtifactDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-implement'),

    # A maintainer's run: the caller writes each test (see .DESCRIPTION).
    [switch] $Local,

    # Tickets to leave open this run (Local).
    [int[]] $Skip = @(),

    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
. (Join-Path $PSScriptRoot 'Sandbox.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$clock = [System.Diagnostics.Stopwatch]::StartNew()
$fromGitHub = $Prd -gt 0
if ($fromGitHub -eq [bool]$TicketDirectory) {
    throw 'Pass either -Prd or -TicketDirectory.'
}
if (-not $fromGitHub -and -not $DryRun) {
    throw '-TicketDirectory is for dry runs only.'
}
if ($Local -and (-not $fromGitHub -or $DryRun)) {
    throw '-Local works on a PRD (-Prd) and makes real commits; it takes no -DryRun.'
}
if (-not $Local -and [string]::IsNullOrWhiteSpace($Model)) {
    throw 'No model: pass -Model or set FACTORY_MODEL_TICKET.'
}
if (-not $Local) {
    # Claude's code was built and tested on this runner; no hook or global git config may run.
    Enable-FactoryGitIsolation
}

Set-ActionOutput -Name 'prd_number' -Value $(if ($fromGitHub) { "$Prd" } else { '' })
Set-ActionOutput -Name 'branch' -Value ''
Set-ActionOutput -Name 'open_tickets' -Value ''
Set-ActionOutput -Name 'ticket' -Value ''

$template = Get-Content -LiteralPath $PromptPath -Raw
$testRoot = 'tests/Opinionated.DotNet.CodingStandards.Tests'
$solution = 'Opinionated.DotNet.CodingStandards.slnx'
New-Item -ItemType Directory -Path $ArtifactDirectory -Force | Out-Null
$ArtifactDirectory = (Resolve-Path -LiteralPath $ArtifactDirectory).ProviderPath

# Claude's reach for a Ticket: file tools, build and test, and docs on four hosts.
$ticketTools = @('Read', 'Edit', 'Write', 'Glob', 'Grep', 'Bash', 'WebFetch')
$ticketAllowedTools = @(
    'Read', 'Edit', 'Write', 'Glob', 'Grep'
    'Bash(dotnet build *)', 'Bash(dotnet test *)'
    'WebFetch(domain:github.com)', 'WebFetch(domain:raw.githubusercontent.com)'
    'WebFetch(domain:learn.microsoft.com)', 'WebFetch(domain:rules.sonarsource.com)'
)

function Get-ChangedPath {
    $status = @(Invoke-Native git status --porcelain=v1 -z --untracked-files=all) -join "`n"
    @(ConvertFrom-GitStatus -Text $status)
}

function Reset-WorkingTree {
    Invoke-Native git reset --hard --quiet HEAD | Out-Null
    Invoke-Native git clean -fd --quiet | Out-Null
}

# Runs dotnet in the sandbox, teeing its output to a log. Returns $true when it exits 0.
# -Local runs it as the caller, who wrote the code.
function Invoke-SandboxDotnet {
    param([string[]] $Arguments, [string] $LogPath, [int] $TimeoutMinutes)

    Write-Host "dotnet $($Arguments -join ' ')"
    if ($Local) {
        & dotnet @Arguments 2>&1 | Tee-Object -FilePath $LogPath | Write-Host
        return $LASTEXITCODE -eq 0
    }
    Invoke-FactorySandbox -FilePath 'dotnet' -ArgumentList $Arguments -TimeoutMinutes $TimeoutMinutes 2>&1 |
        Tee-Object -FilePath $LogPath | Write-Host
    $passed = $LASTEXITCODE -eq 0
    Stop-FactorySandboxProcess
    $passed
}

function Get-LogTail {
    param([string] $Path)
    $lines = @(Get-Content -LiteralPath $Path -Tail 40 -ErrorAction SilentlyContinue | Where-Object { $_ -match '\berror\b|failed|Failed' } | Select-Object -Last 15)
    if ($lines.Count -eq 0) { $lines = @(Get-Content -LiteralPath $Path -Tail 15 -ErrorAction SilentlyContinue) }
    "``````text`n$($lines -join "`n")`n``````"
}

function Save-Diff {
    param([string] $Directory)
    # Intent-to-add makes new files show in the diff without staging their content.
    $untracked = @(Invoke-Native git ls-files --others --exclude-standard)
    if ($untracked.Count -gt 0) { Invoke-Native git add --intent-to-add '--' @untracked | Out-Null }
    Invoke-Native git diff | Set-Content -LiteralPath (Join-Path $Directory 'changes.diff')
    if ($untracked.Count -gt 0) { Invoke-Native git reset --quiet '--' @untracked | Out-Null }
}

function Publish-TicketCommit {
    param([int] $Number, [string] $Message, [object] $Rule)

    Invoke-Native git add --all | Out-Null
    $staged = @(Invoke-Native git diff --cached --name-only)
    if ($Rule) {
        # The build and tests ran after the allow-list check; check what is really committed.
        $disallowed = @(Get-DisallowedTicketChange -Path $staged -Rule $Rule)
        if ($disallowed.Count -gt 0) {
            throw "Refusing to commit files outside Ticket #$Number's allow-list: $($disallowed -join ', ')."
        }
    }

    $messageFile = Join-Path $ArtifactDirectory "commit-message-$Number.txt"
    Set-Content -LiteralPath $messageFile -Value $Message -NoNewline
    if ($Local) {
        Invoke-FactoryCommit -MessagePath $messageFile -Local
    }
    else {
        Invoke-FactoryCommit -MessagePath $messageFile -AuthorName $AuthorName -AuthorEmail $AuthorEmail
    }
    $sha = (Invoke-Native git rev-parse HEAD).Trim()
    Invoke-WithFactoryGitCredential -Local:$Local {
        Invoke-Native git push --quiet origin "HEAD:refs/heads/$script:branch" | Out-Null
    }
    $sha
}

# --- Tickets ---------------------------------------------------------------------------------

$repository = ''
if ($fromGitHub) {
    if (-not $Local) {
        if (-not $DryRun) {
            $env:GH_TOKEN = $env:FACTORY_TOKEN
        }
        if ([string]::IsNullOrWhiteSpace($env:GH_TOKEN)) {
            throw 'No GitHub token: a real run uses FACTORY_TOKEN; a dry run needs GH_TOKEN to read the Tickets.'
        }
    }
    $repository = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { (Invoke-Native gh repo view --json nameWithOwner --jq .nameWithOwner).Trim() }

    $prdTitle = (Invoke-Native gh api "repos/$repository/issues/$Prd" --jq .title).Trim()
    $script:branch = Get-PrdBranch -Number $Prd -Title $prdTitle
    Write-Host "Implementing the Tickets of PRD #$Prd ($prdTitle) on $script:branch."

    $current = (Invoke-Native git rev-parse --abbrev-ref HEAD).Trim()
    if ($Local) {
        # Never discard the caller's work: switch only from a clean tree.
        if ($current -ne $script:branch) {
            if (@(Get-ChangedPath).Count -gt 0) {
                throw "The checkout is on '$current' with uncommitted changes. Commit or stash them, then run again; the Tickets are done on '$($script:branch)'."
            }
            Invoke-Native git fetch --quiet origin "+refs/heads/$($script:branch):refs/remotes/origin/$($script:branch)" | Out-Null
            Invoke-Native git switch --quiet $script:branch | Out-Null
        }
    }
    else {
        $fetch = { Invoke-Native git fetch --quiet --depth=1 origin "+refs/heads/$($script:branch):refs/remotes/origin/$($script:branch)" | Out-Null }
        if ($env:FACTORY_TOKEN) { Invoke-WithFactoryGitCredential $fetch } else { & $fetch }
        Invoke-Native git switch --quiet --force-create $script:branch "origin/$script:branch" | Out-Null
    }
    Set-ActionOutput -Name 'branch' -Value $script:branch

    $getTickets = {
        $pages = Invoke-Native gh api --paginate --slurp "repos/$repository/issues/$Prd/sub_issues?per_page=100" | ConvertFrom-Json
        foreach ($ticket in @($pages | ForEach-Object { $_ })) {
            $blockers = @()
            if ($ticket.state -ieq 'open') {
                $blockers = @(Invoke-Native gh api "repos/$repository/issues/$($ticket.number)/dependencies/blocked_by?per_page=100" | ConvertFrom-Json)
            }
            [pscustomobject]@{ number = [int]$ticket.number; title = $ticket.title; state = $ticket.state; body = [string]$ticket.body; blocked_by = $blockers }
        }
    }
}
else {
    $script:branch = ''
    if ($SetupDiffPath) {
        # Recreate prepare's bump (and any build repair) locally; the commit never leaves this runner.
        Import-SetupDiff -Path $SetupDiffPath
    }
    $files = @(Get-ChildItem -LiteralPath $TicketDirectory -Filter 'ticket-*.md' | Where-Object Name -NE 'ticket-update-rule-reference.md' | Sort-Object Name)
    $directoryTickets = @(for ($i = 0; $i -lt $files.Count; $i++) {
            $body = Get-Content -LiteralPath $files[$i].FullName -Raw
            [pscustomobject]@{ number = $i + 1; title = "Test $((Read-RuleTicket -Body $body).ruleId)"; state = 'open'; body = $body; blocked_by = @() }
        })
    $getTickets = { $directoryTickets }
}

# --- Checks ----------------------------------------------------------------------------------

# Runs Claude on a rule Ticket, then the checks. -Local skips Claude: the caller already wrote the
# change.
function Invoke-RuleTicket {
    param([object] $Ticket, [string] $Directory)

    $rule = Read-RuleTicket -Body $Ticket.body
    $claude = $null
    if (-not $Local) {
        $prompt = New-TicketPrompt -Template $template -Number $Ticket.number -Body $Ticket.body
        Set-Content -LiteralPath (Join-Path $Directory 'prompt.md') -Value $prompt

        $claude = Invoke-FactoryClaude -Prompt $prompt -Model $Model -MaxTurns $MaxTurns -Tool $ticketTools -AllowedTool $ticketAllowedTools `
            -TimeoutMinutes $TicketTimeoutMinutes -ResultPath (Join-Path $Directory 'claude-result.json')
        Stop-FactorySandboxProcess
    }

    # Claude's own report never decides: every Ticket goes through the checks.
    $checks = [System.Collections.Generic.List[object]]::new()
    $fail = { param($Name, $Detail) $checks.Add([pscustomobject]@{ Name = $Name; Passed = $false; Detail = $Detail }) }
    $pass = { param($Name, $Detail) $checks.Add([pscustomobject]@{ Name = $Name; Passed = $true; Detail = $Detail }) }

    $changed = @(Get-ChangedPath)
    $disallowed = @(Get-DisallowedTicketChange -Path $changed -Rule $rule)
    $doc = $null
    if ($changed.Count -eq 0) {
        & $fail 'Ticket allow-list' 'Claude changed no files.'
    }
    elseif ($disallowed.Count -gt 0) {
        $list = ($disallowed | ForEach-Object { '`' + $_ + '`' }) -join ', '
        & $fail 'Ticket allow-list' "Files outside the Ticket allow-list changed: $list. Only ``$($rule.targetFile)`` and ``tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs`` may change."
    }
    else {
        & $pass 'Ticket allow-list' ($changed -join ', ')
        $doc = Measure-RuleDoc -Root $testRoot -RuleId $rule.ruleId
        if (-not $doc.Passed) {
            & $fail 'Rule doc' "Expected exactly one ``[RuleDoc(`"$($rule.ruleId)`"`` but found $($doc.Count)."
        }
        else {
            & $pass 'Rule doc' $(if ($doc.Untestable) { "Untestable, in $($doc.Path)" } else { "$($doc.MethodName) in $($doc.Path)" })
            # Build from scratch, so nothing Claude left in ignored build output is reused. A local
            # run keeps the maintainer's ignored files (IDE settings and the like).
            if (-not $Local) {
                Invoke-Native git clean -fdX --quiet | Out-Null
            }
            $buildLog = Join-Path $Directory 'build.log'
            if (-not (Invoke-SandboxDotnet -Arguments @('build', $solution) -LogPath $buildLog -TimeoutMinutes $BuildTimeoutMinutes)) {
                & $fail 'Build' "``dotnet build`` failed:`n`n$(Get-LogTail $buildLog)"
            }
            else {
                & $pass 'Build' 'dotnet build is green.'
                if ($doc.Untestable) {
                    & $pass 'Test' 'Skipped: the rule is declared untestable.'
                }
                else {
                    $testLog = Join-Path $Directory 'test.log'
                    if (-not (Invoke-SandboxDotnet -Arguments @('test', '--no-build', '--', '--filter-method', "*$($doc.MethodName)*") -LogPath $testLog -TimeoutMinutes $TestTimeoutMinutes)) {
                        & $fail 'Test' "``dotnet test --no-build -- --filter-method `"*$($doc.MethodName)*`"`` failed:`n`n$(Get-LogTail $testLog)"
                    }
                    else {
                        & $pass 'Test' "$($doc.MethodName) passed."
                    }
                }
            }
        }
    }

    $passed = -not ($checks | Where-Object { -not $_.Passed })
    $untestable = [bool]($doc -and $doc.Untestable)
    [pscustomobject]@{
        Ticket     = $Ticket.number
        RuleId     = $rule.ruleId
        Passed     = $passed
        Untestable = $untestable
        Checks     = @($checks)
        Claude     = $claude
        Rule       = $rule
        Message    = New-TicketCommitMessage -Rule $rule -Number $Ticket.number -Untestable:$untestable
    }
}

function Invoke-RuleReferenceTicket {
    param([object] $Ticket, [string] $Directory)

    $checks = [System.Collections.Generic.List[object]]::new()
    $buildLog = Join-Path $Directory 'build.log'
    $generateLog = Join-Path $Directory 'generate.log'
    $testLog = Join-Path $Directory 'test.log'

    if (-not (Invoke-SandboxDotnet -Arguments @('build', $solution) -LogPath $buildLog -TimeoutMinutes $BuildTimeoutMinutes)) {
        $checks.Add([pscustomobject]@{ Name = 'Build'; Passed = $false; Detail = "``dotnet build`` failed:`n`n$(Get-LogTail $buildLog)" })
    }
    elseif (-not (Invoke-SandboxDotnet -Arguments @('test', '--no-build', '--', '--filter-class', '*RuleDocCoverageShould*') -LogPath $testLog -TimeoutMinutes $TestTimeoutMinutes)) {
        $checks.Add([pscustomobject]@{ Name = 'Rule coverage'; Passed = $false; Detail = "``RuleDocCoverageShould`` failed:`n`n$(Get-LogTail $testLog)" })
    }
    elseif (-not (Invoke-SandboxDotnet -Arguments @('scripts/GenerateRuleReference.cs') -LogPath $generateLog -TimeoutMinutes $BuildTimeoutMinutes)) {
        $checks.Add([pscustomobject]@{ Name = 'Generate'; Passed = $false; Detail = "``dotnet scripts/GenerateRuleReference.cs`` failed:`n`n$(Get-LogTail $generateLog)" })
    }
    else {
        $other = @(Get-ChangedPath | Where-Object { $_ -cne 'docs/rule-reference.md' })
        if ($other.Count -gt 0) {
            $checks.Add([pscustomobject]@{ Name = 'Allow-list'; Passed = $false; Detail = "Regenerating the Rule reference changed other files: $($other -join ', ')." })
        }
        else {
            $checks.Add([pscustomobject]@{ Name = 'Rule reference'; Passed = $true; Detail = 'Coverage passes and docs/rule-reference.md is regenerated.' })
        }
    }

    [pscustomobject]@{
        Ticket     = $Ticket.number
        RuleId     = ''
        Passed     = -not ($checks | Where-Object { -not $_.Passed })
        Untestable = $false
        Checks     = @($checks)
        Claude     = $null
        Rule       = $null
        Message    = New-TicketCommitMessage -Number $Ticket.number -RuleReference
    }
}

# --- Loop ------------------------------------------------------------------------------------

$tried = [System.Collections.Generic.List[int]]::new([int[]]@($Skip))
$handedOver = $null
$results = [System.Collections.Generic.List[object]]::new()
$stoppedForTime = $false

while ($true) {
    if ($clock.Elapsed.TotalMinutes -ge $StopAfterMinutes) {
        $stoppedForTime = $true
        break
    }

    $next = Select-NextTicket -Ticket @(& $getTickets) -Exclude $tried.ToArray()
    if (-not $next) {
        break
    }
    $number = [int]$next.number
    $tried.Add($number)
    $directory = New-Item -ItemType Directory -Path (Join-Path $ArtifactDirectory "ticket-$number") -Force
    Write-Host "::group::Ticket #$number $($next.title)"

    try {
        $isRuleTicket = $true
        try { Read-RuleTicket -Body $next.body | Out-Null } catch { $isRuleTicket = $false }

        if ($isRuleTicket -and $Local -and @(Get-ChangedPath).Count -eq 0) {
            # The caller is the Claude step: hand the Ticket over and stop.
            $bodyPath = Join-Path $ArtifactDirectory "ticket-$number.md"
            Set-Content -LiteralPath $bodyPath -Value $next.body
            Set-ActionOutput -Name 'ticket' -Value "$number"
            Write-Host "Next: Ticket #$number $($next.title). Its body is in $bodyPath. Write the test (or the Untestable declaration), then run this script again to check, commit, push and close it."
            $handedOver = $number
            break
        }
        if ($isRuleTicket) {
            $outcome = Invoke-RuleTicket -Ticket $next -Directory $directory.FullName
        }
        elseif ($next.title -ceq 'Update rule reference') {
            $outcome = Invoke-RuleReferenceTicket -Ticket $next -Directory $directory.FullName
        }
        else {
            Write-Host "::warning title=Unknown Ticket::#$number '$($next.title)' was not written by the Factory; leaving it open."
            continue
        }

        Save-Diff -Directory $directory.FullName
        $record = [ordered]@{
            ticket     = $number
            title      = $next.title
            ruleId     = $outcome.RuleId
            passed     = $outcome.Passed
            untestable = $outcome.Untestable
            checks     = $outcome.Checks
            claude     = if ($outcome.Claude) { $outcome.Claude | Select-Object Completed, Subtype, Turns, CostUsd, DeniedTools } else { $null }
            commit     = ''
        }

        if ($outcome.Passed) {
            if ($DryRun) {
                Write-Host "::notice title=Dry run::Ticket #$number passed every check; a real run would commit and close it."
            }
            elseif (@(Get-ChangedPath).Count -eq 0) {
                Invoke-Native gh issue close $number --repo $repository --comment 'Nothing to change: the Factory found this already done.' | Out-Null
            }
            else {
                $sha = Publish-TicketCommit -Number $number -Message $outcome.Message -Rule $outcome.Rule
                $record.commit = $sha
                Invoke-Native gh issue close $number --repo $repository --comment "Done in $sha on ``$script:branch``; the Factory's checks passed." | Out-Null
                Write-Host "Closed #$number with $sha."
            }
        }
        elseif ($Local) {
            # Keep the caller's work so they can fix it and run again.
            $record | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $directory.FullName 'checks.json')
            $failed = $outcome.Checks | Where-Object { -not $_.Passed } | Select-Object -First 1
            Write-Host "Ticket #$number failed the $($failed.Name) check. The tree is kept; fix it and run again, or pass -Skip $number to leave the Ticket open.`n`n$($failed.Detail)"
            exit 1
        }
        else {
            $failed = $outcome.Checks | Where-Object { -not $_.Passed } | Select-Object -First 1
            Write-Host "::warning title=Ticket #$number failed::The $($failed.Name) check failed. The tree is reset and the Ticket stays open."
            Reset-WorkingTree
            if (-not $DryRun) {
                $summary = if ($outcome.Claude) { $outcome.Claude.Summary } else { '' }
                $commentFile = Join-Path $directory.FullName 'failure-comment.md'
                Set-Content -LiteralPath $commentFile -Value (New-TicketFailureComment -Check $failed.Name -Detail $failed.Detail -Summary $summary -RunUrl (Get-RunUrl))
                Invoke-Native gh issue comment $number --repo $repository --body-file $commentFile | Out-Null
            }
        }

        $record | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $directory.FullName 'checks.json')
        $results.Add([pscustomobject]$record)
    }
    finally {
        Write-Host '::endgroup::'
    }

    if ($DryRun) {
        break
    }
}

# --- Report ----------------------------------------------------------------------------------

$results | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $ArtifactDirectory 'results.json')
$rows = @($results | ForEach-Object {
        $failed = $_.checks | Where-Object { -not $_.Passed } | Select-Object -First 1
        $state = if ($_.passed) { if ($_.commit) { "closed by $($_.commit.Substring(0, 7))" } else { 'passed' } } else { "failed: $($failed.Name)" }
        "| #$($_.ticket) | $($_.title) | $state |"
    })
$table = if ($rows.Count -gt 0) { "| Ticket | Title | Result |`n|---|---|---|`n$($rows -join "`n")" } else { '_No Ticket was started._' }

if ($null -ne $handedOver) {
    exit 0
}

$open = @()
if ($fromGitHub -and -not $DryRun) {
    $open = @(& $getTickets | Where-Object { $_.state -ieq 'open' } | ForEach-Object { [int]$_.number })
}
Set-ActionOutput -Name 'open_tickets' -Value (($open | ForEach-Object { "#$_" }) -join ' ')

$heading = if ($DryRun) { '## Implement (dry run)' } else { "## Implement PRD #$Prd" }
$timeNote = if ($stoppedForTime) { "`n`nStopped taking new Tickets after $([int]$clock.Elapsed.TotalMinutes) minutes." } else { '' }
Write-ActionSummary "$heading`n`n$table$timeNote"

if ($open.Count -gt 0) {
    $why = if ($stoppedForTime) { 'The run stopped taking new Tickets near the time limit.' } else { 'Some Tickets failed their checks or are blocked by one that did.' }
    $resume = if ($Local) { 'then run this script again without -Skip' } else { "then dispatch the Factory with resume_prd=$Prd to continue on $script:branch" }
    Write-Host "::error title=Tickets still open::$why Still open: $(($open | ForEach-Object { "#$_" }) -join ', '). Fix any failed Ticket by hand if needed (see its comment), $resume."
    exit 1
}
if ($DryRun -and ($results | Where-Object { -not $_.passed })) {
    Write-Host '::error title=Dry run Ticket failed::The Ticket failed its checks; see checks.json in the factory-implement artifact.'
    exit 1
}
if ($DryRun -and $results.Count -eq 0) {
    Write-Host '::notice title=Dry run::There was no rule Ticket to implement.'
}
