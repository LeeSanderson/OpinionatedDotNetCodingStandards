#Requires -Version 7
<#
.SYNOPSIS
    Build repair, part 1: runs `claude -p` with the repair-build prompt template and the errors
    from a failed build, so Claude fixes the repo's own code (Dogfooding).

.DESCRIPTION
    Before Claude runs, the script:
    - stages the bump (`git add --all`) and records the staged tree, HEAD and a hash of the git
      metadata (.git/config, hooks, info) in -StateDirectory, so Confirm-BuildRepair.ps1 can diff
      exactly Claude's changes and see whether Claude touched git itself;
    - copies scripts/Factory to -StateDirectory/Factory. The checks and the commit run from that
      copy, never from the checkout Claude has just edited.

    Claude gets only file tools and `dotnet build` (ADR 0001). It never sees a write token: this
    step must receive only CLAUDE_CODE_OAUTH_TOKEN, and the script refuses to run when a GitHub
    token is in its environment. Claude's own report is not trusted; Confirm-BuildRepair.ps1 and
    a rebuild decide whether the repair stands.

    Writes repair-prompt.md and claude-result.json to -OutputDirectory.

    Kept self-contained on purpose: the Claude invocation here may later share an installer and
    runner with the Ticket loop (#63).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $BuildLogPath,

    [Parameter(Mandatory)]
    [string] $OutputDirectory,

    [Parameter(Mandatory)]
    [string] $StateDirectory,

    [string] $Model = $env:FACTORY_MODEL_TICKET,

    [int] $MaxTurns = 60
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
. (Join-Path $PSScriptRoot 'BuildRepair.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

foreach ($name in 'FACTORY_TOKEN', 'GH_TOKEN', 'GITHUB_TOKEN') {
    if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) {
        throw "$name is set. A Claude step must receive only CLAUDE_CODE_OAUTH_TOKEN (ADR 0001)."
    }
}
if ([string]::IsNullOrWhiteSpace($env:CLAUDE_CODE_OAUTH_TOKEN)) {
    throw 'CLAUDE_CODE_OAUTH_TOKEN is not set. Build repair runs Claude Code with it.'
}
if ([string]::IsNullOrWhiteSpace($Model)) {
    throw 'No model: set FACTORY_MODEL_TICKET or pass -Model.'
}

$root = (Invoke-Native git rev-parse --show-toplevel).Trim()
$errors = @(Get-BuildError -Log (Get-Content -LiteralPath $BuildLogPath -Raw) -Root $root)
if ($errors.Count -eq 0) {
    throw "The build failed without a compiler error in $BuildLogPath (for example, a restore failure). Build repair fixes only Rule diagnostics, so a human must look."
}
Write-Host "The build has $($errors.Count) distinct errors: $((@($errors | Where-Object RuleId | ForEach-Object RuleId | Sort-Object -Unique)) -join ', ')."

# Record the state Claude starts from, and keep a copy of the Factory scripts it cannot change.
New-Item -ItemType Directory -Path $StateDirectory, $OutputDirectory -Force | Out-Null
Push-Location $root
try {
    Invoke-Native git add --all | Out-Null
    $state = [ordered]@{
        head        = (Invoke-Native git rev-parse HEAD).Trim()
        bumpTree    = (Invoke-Native git write-tree).Trim()
        gitMetadata = Get-GitMetadataHash
        errors      = $errors
    }
    $state | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $StateDirectory 'state.json')
    Copy-Item -LiteralPath $PSScriptRoot -Destination (Join-Path $StateDirectory 'Factory') -Recurse -Force

    $template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'prompts' 'repair-build.md') -Raw
    $promptPath = Join-Path $OutputDirectory 'repair-prompt.md'
    New-BuildRepairPrompt -Template $template -BuildError $errors | Set-Content -LiteralPath $promptPath -NoNewline

    # Soft limits for the CLI; the script's diff check is the authority. Edit rules cover Write.
    $tools = 'Read,Edit,Write,Glob,Grep,Bash'
    $allowed = @('Read', 'Edit', 'Write', 'Glob', 'Grep', 'Bash(dotnet build *)')
    $denied = @(
        'Bash(git *)', 'Bash(gh *)', 'WebFetch', 'WebSearch', 'mcp__*'
        'Edit(.git/**)', 'Edit(.github/**)', 'Edit(.claude/**)', 'Edit(packages/**)', 'Edit(scripts/Factory/**)'
        'Edit(**/*.editorconfig)', 'Edit(**/.editorconfig)', 'Edit(**/*.globalconfig)', 'Edit(**/.globalconfig)', 'Edit(**/*.ruleset)'
        'Edit(**/GlobalSuppressions*)', 'Edit(**/BannedSymbols*)'
        'Edit(**/*.csproj)', 'Edit(**/*.props)', 'Edit(**/*.targets)', 'Edit(**/*.rsp)', 'Edit(**/*.user)'
        'Edit(**/global.json)', 'Edit(**/nuget.config)', 'Edit(**/NuGet.config)', 'Edit(**/NuGet.Config)'
    )
    $arguments = @(
        '-p'
        '--model', $Model
        '--max-turns', "$MaxTurns"
        '--permission-mode', 'dontAsk'
        '--tools', $tools
        '--allowedTools') + $allowed + @('--disallowedTools') + $denied + @(
        '--output-format', 'json'
        '--no-session-persistence'
        '--disable-slash-commands'
    )

    Write-Host "Running Claude Code ($Model, at most $MaxTurns turns)."
    $output = Get-Content -LiteralPath $promptPath -Raw | & claude @arguments
    $exitCode = $LASTEXITCODE
    $resultPath = Join-Path $OutputDirectory 'claude-result.json'
    $output | Set-Content -LiteralPath $resultPath

    $result = $null
    try { $result = ($output -join "`n") | ConvertFrom-Json } catch { $result = $null }
    if ($null -eq $result) {
        throw "Claude Code exited with code $exitCode and printed no JSON result. See $resultPath."
    }

    $summary = "$($result.result)"
    Write-ActionSummary "## Build repair (Claude)`n`nTurns: $($result.num_turns). Result: $($result.subtype).`n`n$summary"
    if ($exitCode -ne 0 -or $result.is_error -or $result.subtype -ne 'success') {
        throw "Claude Code did not finish the repair (exit $exitCode, subtype '$($result.subtype)', is_error $($result.is_error)): $summary"
    }
    Write-Host $summary
}
finally {
    Pop-Location
}
