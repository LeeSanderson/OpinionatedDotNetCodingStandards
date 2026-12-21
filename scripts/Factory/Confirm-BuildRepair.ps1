#Requires -Version 7
<#
.SYNOPSIS
    Build repair, part 2: checks Claude's changes against the build-repair allow-list and, with
    -Commit after a green rebuild, commits them.

.DESCRIPTION
    Run this from the copy Invoke-ClaudeBuildRepair.ps1 saved in -StateDirectory, not from the
    checkout Claude edited. Run it from the repo root.

    Check (default):
    - HEAD, the staged bump and the git metadata must be as they were before Claude ran;
    - the diff from the staged bump to the working tree (Claude's changes only, new files
      included) must be non-empty and pass Get-RepairDiffViolation: C# source under src/, tests/
      and scripts/ only, no Payload, editorconfig, MSBuild or Factory script change, no inline
      suppression or file-based app directive, no deleted, binary or linked file;
    - it then removes every git-ignored file (bin/, obj/, *.user, ...), so the rebuild sees only
      what the diff showed.
    It writes repair.diff to -OutputDirectory and fails with every violation listed.

    -Commit: runs the same check again, then commits only Claude's files on the current HEAD as
    -AuthorName, with a Claude co-author line. The staged bump stays staged for
    Publish-AnalyzerPrd.ps1's setup commit, which goes on top.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $StateDirectory,

    [Parameter(Mandatory)]
    [string] $OutputDirectory,

    [switch] $Commit,

    [string] $AuthorName = 'Opinionated Factory',

    [string] $AuthorEmail = 'opinionated-factory@users.noreply.github.com'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
. (Join-Path $PSScriptRoot 'Sandbox.ps1')
. (Join-Path $PSScriptRoot 'BuildRepair.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force
Enable-FactoryGitIsolation

# Nothing the sandbox user started (Claude, its builds, the sandboxed rebuild) may change the
# checkout after this check has looked at it.
Stop-FactorySandboxProcess

$state = Get-Content -LiteralPath (Join-Path $StateDirectory 'state.json') -Raw | ConvertFrom-Json
$claudeSummary = ''
$resultPath = Join-Path $OutputDirectory 'claude-result.json'
if (Test-Path -LiteralPath $resultPath) {
    try { $claudeSummary = "$((Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json).result)" } catch { $claudeSummary = '' }
}

$problems = [System.Collections.Generic.List[string]]::new()
if ((Invoke-Native git rev-parse HEAD).Trim() -ne $state.head) {
    $problems.Add('HEAD moved while Claude ran.')
}
if ((Invoke-Native git write-tree).Trim() -ne $state.bumpTree) {
    $problems.Add('The staged bump changed while Claude ran.')
}
if ((Get-GitMetadataHash) -ne $state.gitMetadata) {
    $problems.Add('The git metadata (.git/config, hooks or info) changed while Claude ran.')
}

$repairTree = Get-WorkingTree
$diff = Get-RepairDiff -From $state.bumpTree -To $repairTree
if (-not $Commit) {
    Set-Content -LiteralPath (Join-Path $OutputDirectory 'repair.diff') -Value $diff -NoNewline
}
if ([string]::IsNullOrWhiteSpace($diff)) {
    $problems.Add('Claude changed no file.')
}
foreach ($violation in @(Get-RepairDiffViolation -Diff $diff)) {
    $problems.Add("$($violation.Path): $($violation.Reason)")
}

if ($problems.Count -gt 0) {
    foreach ($problem in $problems) {
        Write-Host "::error title=Build repair rejected::$problem"
    }
    Write-ActionSummary "## Build repair rejected`n`n$(($problems | ForEach-Object { "- $_" }) -join "`n")`n`nClaude's summary:`n`n$claudeSummary`n`nA fix that needs a Severity change or a suppression is a human decision."
    throw "Build repair broke the allow-list or changed nothing: $($problems -join ' ')"
}

$paths = @(Get-RepairPath -From $state.bumpTree -To $repairTree)
if (-not $Commit) {
    Invoke-Native git clean -ffdX | Out-Null
    Write-Host "Claude's repair passes the allow-list ($($paths.Count) files): $($paths -join ', ')."
    return
}

$messageFile = [System.IO.Path]::GetTempFileName()
try {
    New-BuildRepairCommit -BuildError @($state.errors) | Set-Content -LiteralPath $messageFile -NoNewline
    Invoke-Native git add '--' @paths | Out-Null
    Invoke-Native git -c "user.name=$AuthorName" -c "user.email=$AuthorEmail" commit --quiet --file $messageFile --only '--' @paths | Out-Null
}
finally {
    Remove-Item -LiteralPath $messageFile -Force -ErrorAction SilentlyContinue
}
$sha = (Invoke-Native git rev-parse --short HEAD).Trim()
Write-Host "Committed the build repair as $sha ($($paths.Count) files)."
$fileList = @($paths | ForEach-Object { '- `{0}`' -f $_ }) -join "`n"
Write-ActionSummary "## Build repair committed`n`n$sha changes $($paths.Count) files:`n`n$fileList"
