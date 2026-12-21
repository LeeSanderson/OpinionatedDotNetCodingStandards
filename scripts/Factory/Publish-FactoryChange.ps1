#Requires -Version 7
<#
.SYNOPSIS
    Commits the working tree as "Opinionated Factory", pushes a new branch, opens the PR and arms
    auto-merge with a merge commit. With -DryRun it makes no GitHub writes and saves the diff.

.DESCRIPTION
    Every GitHub write here uses FACTORY_TOKEN (pushed via Invoke-WithFactoryGitCredential, and
    GH_TOKEN for `gh`), so that CI runs on the PR. It never force-pushes. By default it creates the
    branch and refuses one that already exists on the remote.

    With -ExistingBranch (an Analyzer bump, whose branch prepare pushed and implement extended) it
    instead requires the branch to exist on the remote and to be checked out, commits on top of it
    and pushes fast-forward only: if the remote branch moved meanwhile, the push is rejected.

    Step outputs: pr_number and pr_url (empty on a dry run). pr_number is written as soon as the PR
    exists, so the failure notifier can still find the PR if arming auto-merge fails.

    Before committing it checks the staged files against Get-DisallowedPublishChange: version
    references, the Package's .nuspec, the analyzer editorconfigs and CHANGELOG.md only. Anything
    else (for example a file a Claude step wrote) stops the run before any GitHub write.

    Dry run: writes changes.diff, commit-message.txt and pr-body.md to -ArtifactDirectory.

    -Local is for a maintainer running /update-nuget-packages: git and `gh` use the caller's own
    credentials and login instead of FACTORY_TOKEN, and the commit uses the caller's git identity.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $Branch,

    [Parameter(Mandatory)]
    [string] $Title,

    [Parameter(Mandatory)]
    [string] $CommitMessagePath,

    [Parameter(Mandatory)]
    [string] $BodyPath,

    [string] $Base = 'main',

    [string] $AuthorName = 'Opinionated Factory',

    [string] $AuthorEmail = 'opinionated-factory@users.noreply.github.com',

    [string] $ArtifactDirectory = (Join-Path ([System.IO.Path]::GetTempPath()) 'factory-artifacts'),

    # Commit on top of a branch that already exists on the remote instead of creating it.
    [switch] $ExistingBranch,

    # Use the caller's own git credentials, gh login and git identity (a local run).
    [switch] $Local,

    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force
if (-not $Local) {
    Enable-FactoryGitIsolation
}

Set-ActionOutput -Name 'pr_number' -Value ''
Set-ActionOutput -Name 'pr_url' -Value ''

# The commit message, PR body and artifacts live outside the checkout (see the parameter defaults),
# so everything changed in the working tree belongs to the bump.
Invoke-Native git add --all | Out-Null
$staged = @(Invoke-Native git diff --cached --name-only)
if ($staged.Count -eq 0) {
    throw 'There is nothing to commit: the bump changed no files.'
}
$disallowed = @(Get-DisallowedPublishChange -Path $staged)
if ($disallowed.Count -gt 0) {
    throw "Refusing to commit files outside the open-pr allow-list (version references, analyzer editorconfigs, CHANGELOG.md): $($disallowed -join ', ')."
}

if ($DryRun) {
    New-Item -ItemType Directory -Path $ArtifactDirectory -Force | Out-Null
    Invoke-Native git diff --cached | Set-Content -LiteralPath (Join-Path $ArtifactDirectory 'changes.diff')
    Copy-Item -LiteralPath $CommitMessagePath -Destination (Join-Path $ArtifactDirectory 'commit-message.txt')
    Copy-Item -LiteralPath $BodyPath -Destination (Join-Path $ArtifactDirectory 'pr-body.md')
    Write-Host "::notice title=Dry run::Would push '$Branch' and open the PR '$Title'. The diff is in the '$ArtifactDirectory' artifact."
    $fileList = ($staged | ForEach-Object { '- `' + $_ + '`' }) -join "`n"
    Write-ActionSummary "## Dry run`n`nWould push ``$Branch`` and open **$Title**. Changed files:`n`n$fileList"
    exit 0
}

$remoteBranch = git ls-remote --heads origin $Branch
if ($LASTEXITCODE -ne 0) {
    throw "Could not check whether '$Branch' exists on the remote."
}
if ($ExistingBranch) {
    if (-not $remoteBranch) {
        throw "The branch '$Branch' does not exist on the remote; there is nothing to open the PR from."
    }
    $current = (Invoke-Native git rev-parse --abbrev-ref HEAD | Select-Object -Last 1).Trim()
    if ($current -ne $Branch) {
        throw "The checkout is on '$current', not '$Branch'. Check out the Analyzer bump branch before publishing."
    }
}
elseif ($remoteBranch) {
    throw "The branch '$Branch' already exists on the remote. The Factory never reuses or force-pushes a branch; delete it or finish it by hand."
}
else {
    Invoke-Native git switch --create $Branch | Out-Null
}

if ($Local) {
    Invoke-FactoryCommit -MessagePath $CommitMessagePath -Local
}
else {
    Invoke-FactoryCommit -MessagePath $CommitMessagePath -AuthorName $AuthorName -AuthorEmail $AuthorEmail
}
Invoke-WithFactoryGitCredential -Local:$Local {
    Invoke-Native git push origin "HEAD:refs/heads/$Branch" | Out-Null
}

if (-not $Local) {
    $env:GH_TOKEN = $env:FACTORY_TOKEN
}
$url = (Invoke-Native gh pr create --base $Base --head $Branch --title $Title --body-file $BodyPath | Select-Object -Last 1).Trim()
$number = (Invoke-Native gh pr view $url --json number --jq .number).Trim()
Set-ActionOutput -Name 'pr_number' -Value $number
Set-ActionOutput -Name 'pr_url' -Value $url

Invoke-Native gh pr merge $number --auto --merge | Out-Null

Write-ActionSummary "## Pull request`n`nOpened [#$number]($url) from ``$Branch`` and armed auto-merge (merge commit)."
