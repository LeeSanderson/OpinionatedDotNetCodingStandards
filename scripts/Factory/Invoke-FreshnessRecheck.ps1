#Requires -Version 7
<#
.SYNOPSIS
    The open-pr job's freshness re-check for an Analyzer bump: reads the PRD's factory-state, runs
    the outdated gate again and folds in whatever was published during the run, unless a newer
    Bundled analyzer version adds rules.

.DESCRIPTION
    Run on the Analyzer bump branch, after the implement job. It bumps, in the working tree only:
    - every newer package that isn't a Bundled analyzer (its single version reference);
    - every newer Bundled analyzer (props and nuspec together, through Invoke-AnalyzerBump.ps1,
      which regenerates the editorconfigs and runs the dependency sync check).
    Get-FreshnessVerdict then decides. When a newer analyzer version adds rules, the script fails
    before anything is committed or pushed, and writes the verdict (with the recovery steps) to the
    failure_note output. notify-failure adds that note to its one comment on the PRD.

    With -SkipRecheck (a force_package run, which targets a chosen version rather than the latest)
    it only reads the PRD.

    Writes to -OutputDirectory: prd-body.md, state.json (Merge-FactoryState's result) and
    folded.json (the bumps folded in), with step outputs prd_body_path, state_path and
    folded_path. GH_TOKEN reads the PRD; this step needs no write token.

    -PrdBodyPath instead of -Prd is an Analyzer dry run, which has no PRD: the body comes from
    prepare's dry-run artifact (prd-body.md), and -SetupDiffPath (its changes.diff) is committed
    locally first, so the re-check and the changelog see the bump.
#>
[CmdletBinding()]
param(
    [int] $Prd = 0,

    # Analyzer dry run: prepare's prd-body.md and changes.diff instead of a PRD.
    [string] $PrdBodyPath = '',

    [string] $SetupDiffPath = '',

    [switch] $SkipRecheck,

    [string] $Root = '.',

    [string] $NuspecPath = 'packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec',

    # Outside the checkout, so these files are never committed.
    [string] $OutputDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-open-pr')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

if (($Prd -gt 0) -eq [bool]$PrdBodyPath) {
    throw 'Pass either -Prd or -PrdBodyPath.'
}

Set-ActionOutput -Name 'failure_note' -Value ''
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$prdBodyOutput = Join-Path $OutputDirectory 'prd-body.md'
$statePath = Join-Path $OutputDirectory 'state.json'
$foldedPath = Join-Path $OutputDirectory 'folded.json'

if ($PrdBodyPath) {
    $prdBody = Get-Content -LiteralPath $PrdBodyPath -Raw
    if ($SetupDiffPath) {
        Push-Location $Root
        try { Import-SetupDiff -Path $SetupDiffPath } finally { Pop-Location }
    }
}
else {
    $prdBody = (@(Invoke-Native gh issue view $Prd --json body --jq .body) -join "`n")
}
Set-Content -LiteralPath $prdBodyOutput -Value $prdBody -NoNewline
$state = Read-FactoryState -Body $prdBody

$analyzerBumps = @()
$otherBumps = @()
$updates = @()
$newlyStale = @()

if (-not $SkipRecheck) {
    Push-Location $Root
    try {
        Invoke-Native dotnet restore Opinionated.DotNet.CodingStandards.slnx | Out-Host
        $reportPath = Join-Path $OutputDirectory 'outdated-report.json'
        $toolOutputPath = Join-Path $OutputDirectory 'outdated-tool-output.txt'
        Remove-Item -LiteralPath $reportPath -Force -ErrorAction SilentlyContinue
        Invoke-Native dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --output $reportPath --output-format json |
            Tee-Object -FilePath $toolOutputPath | Out-Host

        $packages = @(Read-OutdatedReport -Path $reportPath -ToolOutputPath $toolOutputPath)
        $plan = Select-BumpPath -Package $packages -AnalyzerId (Get-BundledAnalyzerId -NuspecPath $NuspecPath)
        foreach ($skipped in $plan.Skipped) {
            Write-Host "::warning::Not moving Bundled analyzer $($skipped.Name) onto pre-release $($skipped.Latest)."
        }

        if (@($plan.Analyzers).Count -gt 0) {
            $bumpDirectory = Join-Path $OutputDirectory 'recheck'
            & (Join-Path $PSScriptRoot 'Invoke-AnalyzerBump.ps1') `
                -AnalyzersJson (ConvertTo-Json -InputObject @($plan.Analyzers) -Compress -Depth 3) `
                -OthersJson (ConvertTo-Json -InputObject @($plan.Others) -Compress -Depth 3) `
                -Root '.' -NuspecPath $NuspecPath -OutputDirectory $bumpDirectory
            $bump = Get-Content -LiteralPath (Join-Path $bumpDirectory 'bump.json') -Raw | ConvertFrom-Json
            $analyzerBumps = @($bump.analyzers)
            $otherBumps = @($bump.others)
            $updates = @($bump.updates)
            $newlyStale = @($bump.newlyStale)
        }
        elseif (@($plan.Others).Count -gt 0) {
            foreach ($package in $plan.Others) {
                $count = @(Find-VersionReference -Name $package.Name -Root '.').Count
                if ($count -ne 1) {
                    throw "Package '$($package.Name)' has $count version references; the Factory needs exactly one. Fix the references by hand."
                }
            }
            $otherBumps = @(foreach ($package in $plan.Others) {
                    Update-VersionReference -Name $package.Name -Version $package.Latest -Root '.'
                })
        }
    }
    finally {
        Pop-Location
    }
}

$verdict = Get-FreshnessVerdict -Analyzer $analyzerBumps -Other $otherBumps -Update $updates -Prd $Prd
if ($verdict.Action -eq 'Fail') {
    # notify-failure posts this on the PRD, in its one comment about the failed run.
    Set-Content -LiteralPath (Join-Path $OutputDirectory 'freshness-note.md') -Value $verdict.Message -NoNewline
    Set-ActionOutput -Name 'failure_note' -Value $verdict.Message
    Write-ActionSummary "## Freshness re-check failed`n`n$($verdict.Message)"
    Write-Host "::error title=A newer analyzer adds rules::$($verdict.Message -replace "`n", ' ')"
    exit 1
}
Write-Host $verdict.Message

foreach ($warning in Get-StaleRuleWarning -NewlyStale $newlyStale -RuleDoc @(Find-RuleDoc -Root (Join-Path $Root 'tests/Opinionated.DotNet.CodingStandards.Tests'))) {
    Write-Host "::warning title=Newly stale rule has a Positive test::$warning"
}

$merged = Merge-FactoryState -State $state -Analyzer $analyzerBumps -Other $otherBumps -NewlyStale $newlyStale
ConvertTo-Json -InputObject $merged -Depth 6 | Set-Content -LiteralPath $statePath
ConvertTo-Json -InputObject @(@($analyzerBumps) + @($otherBumps)) -Depth 4 | Set-Content -LiteralPath $foldedPath

Set-ActionOutput -Name 'prd_body_path' -Value $prdBodyOutput
Set-ActionOutput -Name 'state_path' -Value $statePath
Set-ActionOutput -Name 'folded_path' -Value $foldedPath

$rows = @(@($analyzerBumps) + @($otherBumps) | ForEach-Object { "- $($_.Name) $($_.From) -> $($_.To)" })
Write-ActionSummary "## Freshness re-check`n`n$($verdict.Message)$(if ($rows) { "`n`n" + ($rows -join "`n") })"
