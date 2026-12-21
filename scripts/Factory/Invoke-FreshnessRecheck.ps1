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
    Get-FreshnessVerdict then decides. When a newer analyzer version adds rules, the script
    comments on the PRD with a `resume_prd` hint (not on a dry run) and fails before anything is
    committed or pushed.

    With -SkipRecheck (a force_package run, which targets a chosen version rather than the latest)
    it only reads the PRD.

    Writes to -OutputDirectory: prd-body.md, state.json (Merge-FactoryState's result) and
    folded.json (the bumps folded in), with step outputs prd_body_path, state_path and
    folded_path. GH_TOKEN reads the PRD and posts the failure comment.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [int] $Prd,

    [switch] $SkipRecheck,

    [string] $Root = '.',

    [string] $NuspecPath = 'packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec',

    # Outside the checkout, so these files are never committed.
    [string] $OutputDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-open-pr'),

    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$prdBodyPath = Join-Path $OutputDirectory 'prd-body.md'
$statePath = Join-Path $OutputDirectory 'state.json'
$foldedPath = Join-Path $OutputDirectory 'folded.json'

$prdBody = Invoke-Native gh issue view $Prd --json body --jq .body
$prdBody = ($prdBody -join "`n")
Set-Content -LiteralPath $prdBodyPath -Value $prdBody -NoNewline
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
    if (-not $DryRun) {
        $commentPath = Join-Path $OutputDirectory 'freshness-comment.md'
        Set-Content -LiteralPath $commentPath -Value "$($verdict.Message)`n`nSee [this Factory run]($(Get-RunUrl))." -NoNewline
        Invoke-Native gh issue comment $Prd --body-file $commentPath | Out-Null
    }
    Write-ActionSummary "## Freshness re-check failed`n`n$($verdict.Message)"
    Write-Host "::error title=A newer analyzer adds rules::$($verdict.Message -replace "`n", ' ')"
    exit 1
}
Write-Host $verdict.Message

# A rule made stale by a folded-in version keeps its Rule doc, but its Positive test now fails.
$docs = @(Find-RuleDoc -Root (Join-Path $Root 'tests/Opinionated.DotNet.CodingStandards.Tests'))
foreach ($rule in $newlyStale) {
    $test = $docs | Where-Object { $_.RuleId -ieq $rule.Id -and $_.MethodName } | Select-Object -First 1
    if ($test) {
        Write-Host "::warning title=Newly stale rule has a Positive test::$($rule.Id) is no longer reported by $($rule.Package), but $($test.Path) still tests it ($($test.MethodName)). Move it to UntestableRules.cs by hand."
    }
}

$merged = Merge-FactoryState -State $state -Analyzer $analyzerBumps -Other $otherBumps -NewlyStale $newlyStale
ConvertTo-Json -InputObject $merged -Depth 6 | Set-Content -LiteralPath $statePath
ConvertTo-Json -InputObject @(@($analyzerBumps) + @($otherBumps)) -Depth 4 | Set-Content -LiteralPath $foldedPath

Set-ActionOutput -Name 'prd_body_path' -Value $prdBodyPath
Set-ActionOutput -Name 'state_path' -Value $statePath
Set-ActionOutput -Name 'folded_path' -Value $foldedPath

$rows = @(@($analyzerBumps) + @($otherBumps) | ForEach-Object { "- $($_.Name) $($_.From) -> $($_.To)" })
Write-ActionSummary "## Freshness re-check`n`n$($verdict.Message)$(if ($rows) { "`n`n" + ($rows -join "`n") })"
