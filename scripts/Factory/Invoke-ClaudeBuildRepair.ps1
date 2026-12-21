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

    Claude runs through Invoke-FactoryClaude (Sandbox.ps1) as the sandbox user that
    Initialize-FactorySandbox.ps1 created, like every other Claude step (ADR 0001): it can write
    the checkout but not .git, and it cannot see this job's processes, $GITHUB_ENV or the runner
    user's git config. It gets only file tools and `dotnet build`, which also runs as the sandbox
    user. The step must receive only CLAUDE_CODE_OAUTH_TOKEN; the script refuses to run when a
    GitHub token is in its environment. Claude's own report is not trusted: Confirm-BuildRepair.ps1
    and a sandboxed rebuild decide whether the repair stands.

    Writes repair-prompt.md and claude-result.json to -OutputDirectory.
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

    [int] $MaxTurns = 60,

    [int] $TimeoutMinutes = 35
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
. (Join-Path $PSScriptRoot 'Sandbox.ps1')
. (Join-Path $PSScriptRoot 'BuildRepair.ps1')
Import-Module (Join-Path $PSScriptRoot 'Factory.psm1') -Force

Assert-ClaudeStepEnvironment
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
    $prompt = New-BuildRepairPrompt -Template $template -BuildError $errors
    Set-Content -LiteralPath (Join-Path $OutputDirectory 'repair-prompt.md') -Value $prompt -NoNewline

    # Soft limits for the CLI; the sandbox, the script's diff check and the rebuild are the
    # authority. Edit rules cover Write.
    Write-Host "Running Claude Code ($Model, at most $MaxTurns turns)."
    $result = Invoke-FactoryClaude -Prompt $prompt -Model $Model -MaxTurns $MaxTurns `
        -Tool 'Read', 'Edit', 'Write', 'Glob', 'Grep', 'Bash' `
        -AllowedTool 'Read', 'Edit', 'Write', 'Glob', 'Grep', 'Bash(dotnet build *)' `
        -DisallowedTool (@('Bash(git *)', 'Bash(gh *)', 'WebFetch', 'WebSearch', 'mcp__*') + @(Get-RepairEditDenyRule)) `
        -TimeoutMinutes $TimeoutMinutes `
        -ResultPath (Join-Path $OutputDirectory 'claude-result.json')
    Stop-FactorySandboxProcess

    Write-ActionSummary "## Build repair (Claude)`n`nTurns: $($result.Turns). Result: $($result.Subtype).`n`n$($result.Summary)"
    if (-not $result.Completed) {
        throw "Claude Code did not finish the repair ($($result.Subtype)): $($result.Summary)"
    }
    Write-Host $result.Summary
}
finally {
    Pop-Location
}
