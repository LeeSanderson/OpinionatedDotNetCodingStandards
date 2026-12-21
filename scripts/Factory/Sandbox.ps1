#Requires -Version 7
# Runs untrusted work for the Factory: Claude Code, and the build and tests of code Claude wrote.
# Shared by every Claude step (Tickets #63, build repair #66, release notes #67). Dot-source this
# file after Actions.ps1. Nothing here is unit tested; ConvertFrom-ClaudeResult in Factory.psm1 is.
#
# ADR 0001: a Claude step must never see FACTORY_TOKEN or a git credential. A job that loops
# over Tickets has to hold FACTORY_TOKEN in the same step as Claude, and a child process can read
# its parent's /proc/<pid>/environ. So on the runner, Initialize-FactorySandbox.ps1 creates a
# separate user (FACTORY_SANDBOX_USER) and every untrusted command runs as that user through
# sudo, with an environment built from scratch. That user can write the checkout but not .git,
# and it cannot read the runner user's processes. Without FACTORY_SANDBOX_USER (a local run), the
# command runs as the current user with the secret variables removed from its environment only.

Set-StrictMode -Version Latest

# Never passed to untrusted work. GIT_CONFIG_* carries FACTORY_TOKEN inside
# Invoke-WithFactoryGitCredential.
$script:FactorySecretVariables = @(
    'FACTORY_TOKEN', 'GH_TOKEN', 'GITHUB_TOKEN', 'CLAUDE_CODE_OAUTH_TOKEN', 'ANTHROPIC_API_KEY',
    'ACTIONS_RUNTIME_TOKEN', 'ACTIONS_ID_TOKEN_REQUEST_TOKEN', 'ACTIONS_ID_TOKEN_REQUEST_URL',
    'GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0', 'GIT_ASKPASS', 'SSH_AUTH_SOCK'
)

# Non-secret settings the sandboxed command keeps.
$script:FactorySandboxPassThrough = @(
    'DOTNET_ROOT', 'DOTNET_NOLOGO', 'DOTNET_CLI_TELEMETRY_OPTOUT', 'DOTNET_SKIP_FIRST_TIME_EXPERIENCE',
    'CI', 'GITHUB_ACTIONS', 'TERM', 'LANG'
)

# Runs a command as the sandbox user and writes its standard output to the pipeline (standard
# error goes to the log). $LASTEXITCODE holds its exit code; 124 means -TimeoutMinutes ran out.
# -Environment adds variables (e.g. CLAUDE_CODE_OAUTH_TOKEN for Claude); they are passed through
# sudo's environment, never on a command line.
function Invoke-FactorySandbox {
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string[]] $ArgumentList = @(),
        [hashtable] $Environment = @{},
        [AllowEmptyString()] [string] $InputText,
        [int] $TimeoutMinutes = 0
    )

    $user = $env:FACTORY_SANDBOX_USER
    $saved = @{}
    $names = @($script:FactorySecretVariables) + @($Environment.Keys)
    foreach ($name in $names | Select-Object -Unique) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $null)
    }
    foreach ($name in $Environment.Keys) {
        [Environment]::SetEnvironmentVariable($name, [string]$Environment[$name])
    }

    try {
        if ([string]::IsNullOrWhiteSpace($user)) {
            Write-Host "::warning title=No sandbox user::FACTORY_SANDBOX_USER is not set, so '$FilePath' runs as the current user with only the secret variables removed. Run Initialize-FactorySandbox.ps1 first on a runner."
            if ($PSBoundParameters.ContainsKey('InputText')) { $InputText | & $FilePath @ArgumentList } else { & $FilePath @ArgumentList }
            return
        }

        $preserve = @($Environment.Keys) + @($script:FactorySandboxPassThrough | Where-Object { [Environment]::GetEnvironmentVariable($_) })
        $command = @('-n', '-H', '-u', $user)
        if ($preserve.Count -gt 0) {
            $command += "--preserve-env=$($preserve -join ',')"
        }
        # env -u drops the secrets even if sudoers keeps the caller's environment; PATH is set
        # here because sudo's secure_path would otherwise replace it.
        $command += @('--', '/usr/bin/env') + @($script:FactorySecretVariables | Where-Object { -not $Environment.ContainsKey($_) } | ForEach-Object { '-u'; $_ }) + "PATH=$env:PATH"
        if ($TimeoutMinutes -gt 0) {
            $command += @('timeout', '--kill-after=60', "$($TimeoutMinutes)m")
        }
        $command += @($FilePath) + $ArgumentList

        if ($PSBoundParameters.ContainsKey('InputText')) { $InputText | & sudo @command } else { & sudo @command }
    }
    finally {
        foreach ($name in $saved.Keys) {
            [Environment]::SetEnvironmentVariable($name, $saved[$name])
        }
    }
}

# Runs `claude -p` in the sandbox with only CLAUDE_CODE_OAUTH_TOKEN, and returns
# ConvertFrom-ClaudeResult's object. Saves the raw JSON to -ResultPath when given.
# -AllowedTool lists permission rules (e.g. 'Bash(dotnet build *)', 'WebFetch(domain:github.com)');
# in dontAsk mode everything else that needs approval is denied. -Tool restricts the built-in tool
# set; Glob and Grep must be named on Linux.
function Invoke-FactoryClaude {
    param(
        [Parameter(Mandatory)] [string] $Prompt,
        [Parameter(Mandatory)] [string] $Model,
        [Parameter(Mandatory)] [int] $MaxTurns,
        [Parameter(Mandatory)] [string[]] $Tool,
        [Parameter(Mandatory)] [string[]] $AllowedTool,
        [string[]] $DisallowedTool = @('Bash(git *)', 'Bash(gh *)', 'WebSearch'),
        [int] $TimeoutMinutes = 60,
        [string] $ResultPath
    )

    if ([string]::IsNullOrWhiteSpace($env:CLAUDE_CODE_OAUTH_TOKEN)) {
        throw 'CLAUDE_CODE_OAUTH_TOKEN is not set. Claude steps authenticate with it.'
    }

    # Never --bare: it ignores CLAUDE_CODE_OAUTH_TOKEN and skips CLAUDE.md/AGENTS.md.
    $arguments = @(
        '-p'
        '--model', $Model
        '--max-turns', "$MaxTurns"
        '--permission-mode', 'dontAsk'
        '--tools', ($Tool -join ',')
        '--allowedTools') + $AllowedTool + @(
        '--disallowedTools') + $DisallowedTool + @(
        '--strict-mcp-config'
        '--disable-slash-commands'
        '--no-session-persistence'
        '--output-format', 'json'
    )

    $environment = @{
        CLAUDE_CODE_OAUTH_TOKEN = $env:CLAUDE_CODE_OAUTH_TOKEN
        DISABLE_AUTOUPDATER     = '1'
        # Filtered integration tests pack and build a real project; keep them in the foreground.
        BASH_DEFAULT_TIMEOUT_MS = '1200000'
        BASH_MAX_TIMEOUT_MS     = '1800000'
    }

    $output = @(Invoke-FactorySandbox -FilePath 'claude' -ArgumentList $arguments -Environment $environment -InputText $Prompt -TimeoutMinutes $TimeoutMinutes)
    $exitCode = $LASTEXITCODE
    $text = $output -join "`n"
    if ($ResultPath) {
        Set-Content -LiteralPath $ResultPath -Value $text
    }

    $result = ConvertFrom-ClaudeResult -Text $text -ExitCode $exitCode
    Write-Host "Claude: $($result.Subtype), $($result.Turns) turns, about `$$($result.CostUsd) (exit code $exitCode)."
    foreach ($denied in $result.DeniedTools) {
        Write-Host "  denied: $denied"
    }
    $result
}
