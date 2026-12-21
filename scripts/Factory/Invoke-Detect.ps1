#Requires -Version 7
<#
.SYNOPSIS
    The Factory's detect step: decides whether there is a bump to make and which path it takes.

.DESCRIPTION
    Exits with a notice (not a failure) and path 'none' while an earlier Factory PRD or PR is still
    open. Otherwise it reads the dotnet-outdated JSON report (or, with -ForcePackage, pretends that
    one package's given version is the target), sorts the packages into Bundled analyzers and other
    packages, and writes these step outputs:
      path       'analyzer', 'lightweight' or 'none'
      analyzers  JSON array of { Name, Current, Latest } for the Bundled analyzers to bump
      others     JSON array of { Name, Current, Latest } for every other package to bump

    Read-only: it lists issues and PRs with `gh` (GH_TOKEN can be the workflow's GITHUB_TOKEN).
#>
[CmdletBinding()]
param(
    [string] $ReportPath = 'outdated-report.json',

    [string] $ToolOutputPath = 'outdated-tool-output.txt',

    # Name@version. Replaces the outdated report with this one package.
    [string] $ForcePackage,

    [string] $NuspecPath = 'packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec',

    [string] $Root = '.'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

function Write-Path {
    param([string] $Path, [object[]] $Analyzers = @(), [object[]] $Others = @())

    Set-ActionOutput -Name 'path' -Value $Path
    Set-ActionOutput -Name 'analyzers' -Value (ConvertTo-Json -InputObject @($Analyzers) -Compress -Depth 3)
    Set-ActionOutput -Name 'others' -Value (ConvertTo-Json -InputObject @($Others) -Compress -Depth 3)
}

$issues = Invoke-Native gh issue list --state open --label prd --json 'number,title,labels' --limit 200 | ConvertFrom-Json
$pullRequests = Invoke-Native gh pr list --state open --json 'number,title,headRefName' --limit 200 | ConvertFrom-Json
$openWork = @(Find-OpenFactoryWork -Issue @($issues) -PullRequest @($pullRequests))
if ($openWork.Count -gt 0) {
    $list = ($openWork | ForEach-Object { "$($_.Kind) #$($_.Number) ($($_.Title))" }) -join ', '
    Write-Host "::notice title=Factory skipped::An earlier Factory run is still open: $list. Finish or close it before the Factory starts another."
    Write-ActionSummary "## Factory skipped`n`nAn earlier Factory run is still open: $list."
    Write-Path -Path 'none'
    exit 0
}

if ($ForcePackage) {
    $forced = ConvertFrom-ForcePackage -Value $ForcePackage
    $references = @(Find-VersionReference -Name $forced.Name -Root $Root)
    if ($references.Count -eq 0) {
        throw "force_package '$($forced.Name)' has no version reference in this repo."
    }
    $packages = @([pscustomobject]@{ Name = $forced.Name; Current = $references[0].Version; Latest = $forced.Version })
    Write-Host "force_package: treating $($forced.Name) $($references[0].Version) -> $($forced.Version) as the only outdated package."
}
else {
    $packages = @(Read-OutdatedReport -Path $ReportPath -ToolOutputPath $ToolOutputPath)
}

$plan = Select-BumpPath -Package $packages -AnalyzerId (Get-BundledAnalyzerId -NuspecPath $NuspecPath)

foreach ($skipped in $plan.Skipped) {
    Write-Host "::warning::Not moving Bundled analyzer $($skipped.Name) onto pre-release $($skipped.Latest)."
}

$rows = @($plan.Analyzers | ForEach-Object { "| $($_.Name) | $($_.Current) | $($_.Latest) | Bundled analyzer |" }) +
    @($plan.Others | ForEach-Object { "| $($_.Name) | $($_.Current) | $($_.Latest) | other |" })
$table = if ($rows.Count -gt 0) { (@('| Package | Current | Latest | Kind |', '| --- | --- | --- | --- |') + $rows) -join "`n" } else { 'Nothing is outdated.' }
Write-ActionSummary "## Factory detect: $($plan.Path) path`n`n$table"

Write-Path -Path $plan.Path.ToLowerInvariant() -Analyzers $plan.Analyzers -Others $plan.Others
