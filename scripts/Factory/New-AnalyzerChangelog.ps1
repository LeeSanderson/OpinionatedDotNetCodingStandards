#Requires -Version 7
<#
.SYNOPSIS
    Writes an Analyzer bump's changelog section into CHANGELOG.md and prepares the PR's title,
    body and commit message.

.DESCRIPTION
    The version is the next patch after the highest vX.Y.Z git tag (the checkout needs its tags).
    The section comes from the factory-state written by Invoke-FreshnessRecheck.ps1:
    - `### Added` from the Added rules, with the title and curated Severity read from the
      regenerated analyzer editorconfigs;
    - `### Changed` with one "Bumped X from a to b." line per Bundled analyzer;
    - `### Removed` from the newly Stale rules, left out when there are none.
    Packages that aren't Bundled analyzers never appear in it.

    Writes commit-message.txt, pr-body.md and changelog-section.md into -OutputDirectory, and the
    step outputs branch, title, version, commit_message_path, body_path and changelog_section_path.
    Changes only CHANGELOG.md; Publish-FactoryChange.ps1 commits and pushes.
#>
[CmdletBinding()]
param(
    # 0 for an Analyzer dry run, which has no PRD: the PR body and branch then say <PRD>.
    [int] $Prd = 0,

    [Parameter(Mandatory)]
    [string] $StatePath,

    [Parameter(Mandatory)]
    [string] $PrdBodyPath,

    [Parameter(Mandatory)]
    [string] $FoldedPath,

    [string] $Root = '.',

    [string] $AnalyzerDirectory = 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers',

    # Outside the checkout, so these files are never committed.
    [string] $OutputDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-open-pr')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$state = Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
$folded = @(Get-Content -LiteralPath $FoldedPath -Raw | ConvertFrom-Json)
$prdBody = Get-Content -LiteralPath $PrdBodyPath -Raw

Push-Location $Root
try {
    $tags = @(Invoke-Native git tag --list | Where-Object { $_ -clike 'v*' })
    $version = (Get-NextVersionTag -Tag $tags -Bump Patch).Next

    $rules = @{}
    foreach ($file in Get-ChildItem -LiteralPath $AnalyzerDirectory -Filter 'Analyzer.*.editorconfig' -File) {
        foreach ($rule in Read-EditorConfigRule -Path $file.FullName) {
            $rules[$rule.Id] = $rule
        }
    }
    $find = {
        param([string] $Id)
        if (-not $rules.ContainsKey($Id)) {
            throw "Rule $Id has no block in the analyzer editorconfigs under '$AnalyzerDirectory'."
        }
        $rules[$Id]
    }

    $added = @(foreach ($entry in @($state.added)) {
            $rule = & $find $entry.id
            [pscustomobject]@{ Id = $rule.Id; Title = $rule.Title; Severity = $rule.Severity }
        })
    $removed = @(foreach ($entry in @($state.newlyStale)) {
            $rule = & $find $entry.id
            [pscustomobject]@{ Id = $rule.Id; Title = $rule.Title; Package = $entry.package }
        })

    $section = New-ChangelogSection -Version $version -Added $added -Analyzer @($state.analyzers) -Removed $removed

    $changelogPath = (Resolve-Path -LiteralPath 'CHANGELOG.md').ProviderPath
    $bytes = [System.IO.File]::ReadAllBytes($changelogPath)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $updated = Add-ChangelogSection -Changelog ([System.IO.File]::ReadAllText($changelogPath)) -Section $section
    [System.IO.File]::WriteAllText($changelogPath, $updated, [System.Text.UTF8Encoding]::new($hasBom))
}
finally {
    Pop-Location
}

$pr = New-AnalyzerPr -Prd $Prd -PrdBody $prdBody -State $state -Version $version -Changelog $section -FoldedIn $folded -RunUrl (Get-RunUrl)

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$messagePath = Join-Path $OutputDirectory 'commit-message.txt'
$bodyPath = Join-Path $OutputDirectory 'pr-body.md'
$sectionPath = Join-Path $OutputDirectory 'changelog-section.md'
Set-Content -LiteralPath $messagePath -Value $pr.CommitMessage -NoNewline
Set-Content -LiteralPath $bodyPath -Value $pr.Body -NoNewline
Set-Content -LiteralPath $sectionPath -Value $section -NoNewline

Set-ActionOutput -Name 'branch' -Value $pr.Branch
Set-ActionOutput -Name 'title' -Value $pr.Title
Set-ActionOutput -Name 'version' -Value $version
Set-ActionOutput -Name 'commit_message_path' -Value $messagePath
Set-ActionOutput -Name 'body_path' -Value $bodyPath
Set-ActionOutput -Name 'changelog_section_path' -Value $sectionPath

Write-ActionSummary "## Changelog for $version`n`n$section"
