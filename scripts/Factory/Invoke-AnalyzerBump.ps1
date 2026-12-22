#Requires -Version 7
<#
.SYNOPSIS
    The Factory's Analyzer bump, working tree only: moves every Bundled analyzer (props and nuspec
    together) and every other outdated package to its target version, regenerates the analyzer
    editorconfigs and runs the dependency sync check.

.DESCRIPTION
    Before bumping it runs the editorconfig generator in --check mode to record which rules are
    already stale, so that only rules made stale by this bump are reported as newly stale.

    Stops, before changing any file, when a package that isn't a Bundled analyzer has no version
    reference or more than one. Update-AnalyzerVersion stops when an analyzer's props and nuspec
    versions already disagree.

    Writes bump.json into -OutputDirectory (read by Publish-AnalyzerPrd.ps1):
      { analyzers: [{Name,Path,From,To}], others: [...], updates: [{EditorConfig,Package,Added,Stale}],
        newlyStale: [{Id,Package,EditorConfig}] }
    plus the generator's console output (editorconfigs-before.txt, editorconfigs-after.txt), and
    the step output bump_path. Commits nothing.
#>
[CmdletBinding()]
param(
    # JSON array of { Name, Current, Latest }: detect's `analyzers` output.
    [Parameter(Mandatory)]
    [string] $AnalyzersJson,

    # JSON array of { Name, Current, Latest }: detect's `others` output.
    [string] $OthersJson = '[]',

    [string] $Root = '.',

    [string] $NuspecPath = 'packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec',

    # Outside the checkout, so these files are never committed.
    [string] $OutputDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-prepare')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$analyzers = @($AnalyzersJson | ConvertFrom-Json)
$others = @($OthersJson | ConvertFrom-Json)
if ($analyzers.Count -eq 0) {
    throw 'The Analyzer bump was given no Bundled analyzers.'
}

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
Push-Location $Root
try {
    # The generator restores the test project itself when its assets file is missing, but that
    # path hung in a non-interactive run, so restore first.
    Invoke-Native dotnet restore Opinionated.DotNet.CodingStandards.slnx | Out-Host

    # Baseline. --check exits 1 when a file would change, which is expected to be rare but is not
    # an error here; Read-EditorConfigUpdate throws if the generator printed no blocks at all.
    Write-Host 'Recording the stale rules before the bump...'
    $before = & dotnet ./scripts/UpdateAnalyzerEditorConfigs.cs --check 2>&1 | ForEach-Object { "$_" }
    $before | Set-Content -LiteralPath (Join-Path $OutputDirectory 'editorconfigs-before.txt')
    $beforeUpdates = @(Read-EditorConfigUpdate -Text ($before -join "`n"))

    # Check every other package first, so that one bad package stops the bump before any file changes.
    foreach ($package in $others) {
        $count = @(Find-VersionReference -Name $package.Name -Root '.').Count
        if ($count -ne 1) {
            throw "Package '$($package.Name)' has $count version references; the Factory needs exactly one. Fix the references by hand."
        }
    }

    $analyzerBumps = @(foreach ($package in $analyzers) {
            Update-AnalyzerVersion -Name $package.Name -Version $package.Latest -Root '.' -NuspecPath $NuspecPath
        })
    $otherBumps = @(foreach ($package in $others) {
            Update-VersionReference -Name $package.Name -Version $package.Latest -Root '.'
        })

    Invoke-Native dotnet restore Opinionated.DotNet.CodingStandards.slnx | Out-Host

    Write-Host 'Regenerating the analyzer editorconfigs...'
    $after = & dotnet ./scripts/UpdateAnalyzerEditorConfigs.cs 2>&1 | ForEach-Object { "$_" }
    $exitCode = $LASTEXITCODE
    $after | Set-Content -LiteralPath (Join-Path $OutputDirectory 'editorconfigs-after.txt')
    $after | Out-Host
    if ($exitCode -ne 0) {
        throw "UpdateAnalyzerEditorConfigs.cs failed with exit code $exitCode."
    }
    $afterUpdates = @(Read-EditorConfigUpdate -Text ($after -join "`n"))

    Invoke-Native dotnet ./scripts/CheckNugetDependenciesMatchProps.cs | Out-Host
}
finally {
    Pop-Location
}

$newlyStale = @(Get-NewlyStaleRule -Before $beforeUpdates -After $afterUpdates)
$bump = [ordered]@{
    analyzers  = $analyzerBumps
    others     = $otherBumps
    updates    = $afterUpdates
    newlyStale = $newlyStale
}
$bumpPath = Join-Path $OutputDirectory 'bump.json'
ConvertTo-Json -InputObject $bump -Depth 6 | Set-Content -LiteralPath $bumpPath
Set-ActionOutput -Name 'bump_path' -Value $bumpPath

$rows = @($analyzerBumps | ForEach-Object { "| $($_.Name) | $($_.From) | $($_.To) | Bundled analyzer |" }) +
    @($otherBumps | ForEach-Object { "| $($_.Name) | $($_.From) | $($_.To) | other |" })
$added = @($afterUpdates | ForEach-Object { $_.Added }) -join ', '
$stale = @($newlyStale | ForEach-Object { $_.Id }) -join ', '
Write-ActionSummary (@(
        '## Analyzer bump'
        ''
        '| Package | From | To | Kind |'
        '| --- | --- | --- | --- |'
    ) + $rows + @(
        ''
        "Added rules: $(if ($added) { $added } else { 'none' })"
        ''
        "Newly stale rules: $(if ($stale) { $stale } else { 'none' })"
    ) -join "`n")
