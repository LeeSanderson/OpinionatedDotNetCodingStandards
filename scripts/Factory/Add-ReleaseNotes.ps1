#Requires -Version 7
<#
.SYNOPSIS
    Release notes, part 2: merges the bullets Claude wrote into the changelog, the PR body and the
    commit message.

.DESCRIPTION
    Reads -NotesDirectory/<analyzer>/release-notes.md (Invoke-ClaudeReleaseNotes.ps1), analyzers by
    name. When there are no bullets (Claude failed, timed out or found nothing), nothing changes
    and the script says so. Otherwise it puts the bullets after the "Bumped X from a to b." lines
    of -Version's `### Changed` in CHANGELOG.md and in the changelog section file, replaces the
    section in the PR body, and adds the Claude co-author trailer to the commit message.

    Every new text is computed before any file is written, so a failure leaves all four files as
    New-AnalyzerChangelog.ps1 wrote them. Publish-FactoryChange.ps1 commits and pushes.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $NotesDirectory,

    [Parameter(Mandatory)]
    [string] $Version,

    [Parameter(Mandatory)]
    [string] $SectionPath,

    [Parameter(Mandatory)]
    [string] $BodyPath,

    [Parameter(Mandatory)]
    [string] $CommitMessagePath,

    [string] $Root = '.'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

$notes = @(
    if (Test-Path -LiteralPath $NotesDirectory -PathType Container) {
        foreach ($directory in Get-ChildItem -LiteralPath $NotesDirectory -Directory | Sort-Object -Property Name) {
            Read-ReleaseNote -Path (Join-Path $directory.FullName 'release-notes.md')
        }
    }
)
if ($notes.Count -eq 0) {
    Write-Host '::notice title=No release notes::Claude wrote no release-note bullets. The changelog keeps its generated lines only.'
    Write-ActionSummary '## Release notes merged'
    Write-ActionSummary "`nNone: the changelog keeps its generated lines only."
    return
}

$changelogPath = (Resolve-Path -LiteralPath (Join-Path $Root 'CHANGELOG.md')).ProviderPath
$bytes = [System.IO.File]::ReadAllBytes($changelogPath)
$hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF

$oldSection = (Get-Content -LiteralPath $SectionPath -Raw) -replace "`r`n", "`n"
$newSection = Add-ReleaseNote -Changelog $oldSection -Version $Version -Note $notes
$changelog = Add-ReleaseNote -Changelog ([System.IO.File]::ReadAllText($changelogPath)) -Version $Version -Note $notes

$body = (Get-Content -LiteralPath $BodyPath -Raw) -replace "`r`n", "`n"
$embedded = $oldSection.TrimEnd()
if (-not $body.Contains($embedded)) {
    throw "The PR body '$BodyPath' does not contain the changelog section from '$SectionPath'."
}
$body = $body.Replace($embedded, $newSection.TrimEnd())

$message = Add-ClaudeCoAuthor -Message (Get-Content -LiteralPath $CommitMessagePath -Raw)

[System.IO.File]::WriteAllText($changelogPath, $changelog, [System.Text.UTF8Encoding]::new($hasBom))
Set-Content -LiteralPath $SectionPath -Value $newSection -NoNewline
Set-Content -LiteralPath $BodyPath -Value $body -NoNewline
Set-Content -LiteralPath $CommitMessagePath -Value $message -NoNewline

Write-Host "Added $($notes.Count) release-note bullets to $Version."
Write-ActionSummary "## Release notes merged`n`n$($notes.Count) bullets added to $Version.`n`n$newSection"
