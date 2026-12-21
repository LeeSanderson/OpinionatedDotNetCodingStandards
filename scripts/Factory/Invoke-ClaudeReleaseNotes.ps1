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
    GitHub token is in its environment.

    Each analyzer directory keeps prompt.md, claude-result.json and, when Claude found notes,
    release-notes.md.

    Kept self-contained on purpose: the Claude invocation here may later share a runner with the
    Ticket loop (#63) and build repair (#66).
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
$claude = (Get-Command claude -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source

$state = Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
$map = Get-Content -LiteralPath $MapPath -Raw | ConvertFrom-Json
$template = Get-Content -LiteralPath $TemplatePath -Raw
$outputFile = 'release-notes.md'

# Runs Claude in -Directory with the prompt on stdin; kills it after $TimeoutMinutes. Returns the
# parsed JSON result, or throws with the reason.
function Invoke-ClaudeInDirectory {
    param([string] $Directory, [string] $Prompt, [string[]] $Domain)

    $info = [System.Diagnostics.ProcessStartInfo]::new($claude)
    $info.WorkingDirectory = $Directory
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.UseShellExecute = $false
    $arguments = @(
        '-p'
        '--model', $Model
        '--max-turns', "$MaxTurns"
        '--permission-mode', 'dontAsk'
        # Only these built-in tools exist: no Bash, Glob, Grep or WebSearch.
        '--tools', 'Read,Write,Edit,WebFetch'
        '--allowedTools') + @($Domain | ForEach-Object { "WebFetch(domain:$_)" }) + @("Edit(./$outputFile)") + @(
        '--disallowedTools', 'Bash', 'WebSearch', 'mcp__*'
        '--output-format', 'json'
        '--no-session-persistence'
        '--disable-slash-commands'
    )
    foreach ($argument in $arguments) { $info.ArgumentList.Add($argument) }

    $process = [System.Diagnostics.Process]::Start($info)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    $process.StandardInput.Write($Prompt)
    $process.StandardInput.Close()

    if (-not $process.WaitForExit([int]([timespan]::FromMinutes($TimeoutMinutes).TotalMilliseconds))) {
        $process.Kill($true)
        throw "Claude Code did not finish within $TimeoutMinutes minutes."
    }
    $process.WaitForExit()

    $output = $stdout.Result
    Set-Content -LiteralPath (Join-Path $Directory 'claude-result.json') -Value $output
    if ($stderr.Result) {
        Set-Content -LiteralPath (Join-Path $Directory 'claude-stderr.txt') -Value $stderr.Result
    }

    $result = $null
    try { $result = $output | ConvertFrom-Json } catch { $result = $null }
    if ($null -eq $result) {
        throw "Claude Code exited with code $($process.ExitCode) and printed no JSON result."
    }
    if ($process.ExitCode -ne 0 -or $result.is_error -or $result.subtype -ne 'success') {
        throw "Claude Code did not finish (exit $($process.ExitCode), subtype '$($result.subtype)', is_error $($result.is_error)): $($result.result)"
    }
    $result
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

        Write-Host "Running Claude Code ($Model) for $($source.Name) $($source.From) -> $($source.To); WebFetch on $($source.Domain -join ', ')."
        $result = Invoke-ClaudeInDirectory -Directory $directory -Prompt $prompt -Domain $source.Domain

        $count = @(Read-ReleaseNote -Path (Join-Path $directory $outputFile)).Count
        $denials = @($result.PSObject.Properties['permission_denials'] | ForEach-Object Value | Where-Object { $_ }).Count
        Write-Host "$($source.Name): $count notes in $($result.num_turns) turns; $denials tool calls denied."
        $summary.Add("- $($source.Name) $($source.From) -> $($source.To): $count notes ($($result.num_turns) turns, $denials denied tool calls).")
    }
    catch {
        Write-Host "::warning title=Release notes skipped::$($bump.name): $($_.Exception.Message) The changelog keeps its generated lines; release notes never block a Release."
        $summary.Add("- $($bump.name): skipped. $($_.Exception.Message)")
    }
}

Write-ActionSummary ($summary -join "`n")
