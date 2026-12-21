#Requires -Version 7
<#
.SYNOPSIS
    Release notes, part 1: for each bumped Bundled analyzer, runs `claude -p` with the
    release-notes prompt template so Claude writes `### Changed` bullets about existing Rules.

.DESCRIPTION
    Best effort (ADR 0001): a failure, timeout or empty result for one analyzer is logged as a
    warning and the script goes on with the next. Add-ReleaseNotes.ps1 merges whatever files exist.

    For each analyzer in the factory-state's `analyzers` list, the script looks up its upstream
    release-notes URLs in release-notes-sources.json and runs Claude in a new, empty directory
    -OutputDirectory/<analyzer>/, outside the checkout. Claude gets only WebFetch on the mapped
    domains and may write only release-notes.md in that directory. It never sees a write token:
    the step must receive only CLAUDE_CODE_OAUTH_TOKEN, and the script refuses to run when a
    GitHub token is in its environment. Claude runs through Invoke-FactoryClaude (Sandbox.ps1), as
    the sandbox user when Initialize-FactorySandbox.ps1 has run.

    Each analyzer directory keeps prompt.md, claude-result.json and, when Claude found notes,
    release-notes.md.

#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $StatePath,

    [Parameter(Mandatory)]
    [string] $OutputDirectory,

    [string] $Model = $env:FACTORY_MODEL_RELEASE_NOTES,

    [int] $MaxTurns = 25,

    # Per analyzer; the workflow step has its own, longer timeout.
    [int] $TimeoutMinutes = 8,

    [string] $MapPath = (Join-Path $PSScriptRoot 'release-notes-sources.json'),

    [string] $TemplatePath = (Join-Path $PSScriptRoot 'prompts' 'release-notes.md')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
. (Join-Path $PSScriptRoot 'Sandbox.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

foreach ($name in 'FACTORY_TOKEN', 'GH_TOKEN', 'GITHUB_TOKEN') {
    if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) {
        throw "$name is set. A Claude step must receive only CLAUDE_CODE_OAUTH_TOKEN (ADR 0001)."
    }
}
if ([string]::IsNullOrWhiteSpace($env:CLAUDE_CODE_OAUTH_TOKEN)) {
    throw 'CLAUDE_CODE_OAUTH_TOKEN is not set. Release notes run Claude Code with it.'
}
if ([string]::IsNullOrWhiteSpace($Model)) {
    throw 'No model: set FACTORY_MODEL_RELEASE_NOTES or pass -Model.'
}
$state = Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
$map = Get-Content -LiteralPath $MapPath -Raw | ConvertFrom-Json
$template = Get-Content -LiteralPath $TemplatePath -Raw
$outputFile = 'release-notes.md'

# Claude runs as the sandbox user (Initialize-FactorySandbox.ps1), which can traverse the folders
# above -Directory and write only -Directory itself.
function Grant-SandboxDirectory {
    param([string] $Directory)

    $user = $env:FACTORY_SANDBOX_USER
    if ([string]::IsNullOrWhiteSpace($user)) {
        return
    }
    $parent = Split-Path -Parent $Directory
    while ($parent -and $parent -ne '/') {
        & sudo setfacl --modify "u:${user}:x" $parent
        if ($LASTEXITCODE -ne 0) { throw "setfacl on '$parent' failed with exit code $LASTEXITCODE." }
        $parent = Split-Path -Parent $parent
    }
    & sudo setfacl --modify "u:${user}:rwx" $Directory
    if ($LASTEXITCODE -ne 0) { throw "setfacl on '$Directory' failed with exit code $LASTEXITCODE." }
}
$summary = [System.Collections.Generic.List[string]]::new()
$summary.Add('## Release notes (Claude)')
$summary.Add('')
foreach ($bump in @($state.analyzers) | Sort-Object -Property name) {
    try {
        $source = Get-ReleaseNoteSource -Map $map -Analyzer $bump
        $added = [string[]]@(@($state.PSObject.Properties['added'] | ForEach-Object Value) | Where-Object { $_ -and $_.package -ieq $source.Name } | ForEach-Object { $_.id })

        $directory = Join-Path $OutputDirectory $source.Name
        if (Test-Path -LiteralPath $directory) {
            throw "'$directory' already exists; Claude must start in an empty directory."
        }
        New-Item -ItemType Directory -Path $directory | Out-Null
        $prompt = New-ReleaseNotePrompt -Template $template -Source $source -AddedRule $added -OutputFile $outputFile
        Set-Content -LiteralPath (Join-Path $directory 'prompt.md') -Value $prompt -NoNewline

        Grant-SandboxDirectory -Directory (Resolve-Path -LiteralPath $directory).ProviderPath

        Write-Host "Running Claude Code ($Model) for $($source.Name) $($source.From) -> $($source.To); WebFetch on $($source.Domain -join ', ')."
        Push-Location -LiteralPath $directory
        try {
            # Only these built-in tools exist: no Bash, Glob, Grep or WebSearch. Edit rules cover Write.
            $result = Invoke-FactoryClaude -Prompt $prompt -Model $Model -MaxTurns $MaxTurns `
                -Tool 'Read', 'Write', 'Edit', 'WebFetch' `
                -AllowedTool (@($source.Domain | ForEach-Object { "WebFetch(domain:$_)" }) + "Edit(./$outputFile)") `
                -DisallowedTool 'Bash', 'WebSearch', 'mcp__*' `
                -TimeoutMinutes $TimeoutMinutes `
                -ResultPath (Join-Path $directory 'claude-result.json')
        }
        finally {
            Pop-Location
        }
        if (-not $result.Completed) {
            throw "Claude Code did not finish ($($result.Subtype)): $($result.Summary)"
        }

        $count = @(Read-ReleaseNote -Path (Join-Path $directory $outputFile)).Count
        Write-Host "$($source.Name): $count notes in $($result.Turns) turns; $(@($result.DeniedTools).Count) tool calls denied."
        $summary.Add("- $($source.Name) $($source.From) -> $($source.To): $count notes ($($result.Turns) turns, $(@($result.DeniedTools).Count) denied tool calls).")
    }
    catch {
        Write-Host "::warning title=Release notes skipped::$($bump.name): $($_.Exception.Message) The changelog keeps its generated lines; release notes never block a Release."
        $summary.Add("- $($bump.name): skipped. $($_.Exception.Message)")
    }
}

Write-ActionSummary ($summary -join "`n")
