#Requires -Version 7
# Runs untrusted work for the Factory: Claude Code, and the build and tests of code Claude wrote.
# Shared by every Claude step (Tickets #63, build repair #66, release notes #67). Dot-source this
# file after Actions.ps1. tests/Sandbox.Tests.ps1 checks the setfacl arguments; the rest is checked
# by live runs, and ConvertFrom-ClaudeResult in Factory.psm1 is unit tested.
#
# ADR 0001: a Claude step must never see FACTORY_TOKEN or a git credential. A job that loops
# over Tickets has to hold FACTORY_TOKEN in the same step as Claude, a later step of the prepare
# job pushes with it, and a process can read the environment of any process of its own user. So on
# the runner, Initialize-FactorySandbox.ps1 creates a separate user (FACTORY_SANDBOX_USER) and
# every untrusted command runs as that user through sudo, with an environment built from scratch.
# That user can write only what it is granted (the checkout without .git, or one temp folder), and
# it cannot read the runner user's processes, $GITHUB_ENV or ~/.gitconfig. Without
# FACTORY_SANDBOX_USER (a local run), the command runs as the current user with the secret
# variables removed from its environment only.

Set-StrictMode -Version Latest

# Never passed to untrusted work. Every GIT_CONFIG_* variable is removed too (Get-FactorySecretVariable):
# Invoke-WithFactoryGitCredential carries FACTORY_TOKEN in one of them.
$script:FactorySecretVariables = @(
    'FACTORY_TOKEN', 'GH_TOKEN', 'GITHUB_TOKEN', 'CLAUDE_CODE_OAUTH_TOKEN', 'ANTHROPIC_API_KEY',
    'ACTIONS_RUNTIME_TOKEN', 'ACTIONS_ID_TOKEN_REQUEST_TOKEN', 'ACTIONS_ID_TOKEN_REQUEST_URL',
    'GIT_CONFIG_COUNT', 'GIT_CONFIG_GLOBAL', 'GIT_CONFIG_NOSYSTEM', 'GIT_ASKPASS', 'SSH_AUTH_SOCK'
)

function Get-FactorySecretVariable {
    @($script:FactorySecretVariables) + @(Get-ChildItem env: | Where-Object Name -Match '^GIT_CONFIG_(KEY|VALUE)_\d+$' | ForEach-Object Name) |
        Select-Object -Unique
}

# A Claude step's own environment must hold no GitHub token: only CLAUDE_CODE_OAUTH_TOKEN (ADR 0001).
function Assert-ClaudeStepEnvironment {
    foreach ($name in 'FACTORY_TOKEN', 'GH_TOKEN', 'GITHUB_TOKEN') {
        if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) {
            throw "$name is set. A Claude step must receive only CLAUDE_CODE_OAUTH_TOKEN (ADR 0001)."
        }
    }
}

# Lets the sandbox user traverse (not list) every folder above -Path, then applies the setfacl
# entries in -Acl to -Path (with -Recurse, to everything under it).
function Grant-FactorySandboxAccess {
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Acl,
        [string] $User = $env:FACTORY_SANDBOX_USER,
        [switch] $Recurse
    )

    if ([string]::IsNullOrWhiteSpace($User)) {
        throw 'No sandbox user: run Initialize-FactorySandbox.ps1 first.'
    }
    $parent = Split-Path -Parent $Path
    while ($parent -and $parent -ne '/') {
        # Only a parent with no entry for the user yet gets traverse-only access. --modify replaces
        # an existing entry, so without this check the .git grant would cut the checkout root,
        # granted rwX just before, down to x, and listing the checkout would fail.
        $entries = @(Invoke-Native sudo getfacl --omit-header --absolute-names $parent)
        if (-not ($entries -match "^user:$([regex]::Escape($User)):")) {
            Invoke-Native sudo setfacl --modify "u:${User}:x" $parent | Out-Null
        }
        $parent = Split-Path -Parent $parent
    }
    # @(...) around the if: the if alone returns the bare string '--recursive', and splatting a
    # string passes it one character at a time.
    $recursive = @(if ($Recurse) { '--recursive' })
    Invoke-Native sudo setfacl @recursive --modify $Acl $Path | Out-Null
}

# Kills every process the sandbox user still runs (build servers, anything Claude or its build
# left behind), so nothing it started can change the checkout after the checks have looked at it.
function Stop-FactorySandboxProcess {
    $user = $env:FACTORY_SANDBOX_USER
    if ([string]::IsNullOrWhiteSpace($user)) {
        return
    }
    & sudo -n pkill -KILL -u $user
    # pkill exits 1 when no process matched.
    if ($LASTEXITCODE -gt 1) {
        throw "'sudo pkill -u $user' failed with exit code $LASTEXITCODE."
    }
    $global:LASTEXITCODE = 0
}

# Non-secret settings the sandboxed command keeps.
$script:FactorySandboxPassThrough = @(
    'DOTNET_ROOT', 'DOTNET_NOLOGO', 'DOTNET_CLI_TELEMETRY_OPTOUT', 'DOTNET_SKIP_FIRST_TIME_EXPERIENCE',
    'CI', 'GITHUB_ACTIONS', 'TERM', 'LANG'
)

# Set by sudo -H for the sandbox user, so never removed. PATH is set explicitly instead.
$script:FactorySandboxIdentity = @('HOME', 'USER', 'LOGNAME', 'SHELL', 'MAIL', 'PATH')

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
    $secrets = @(Get-FactorySecretVariable)
    $names = $secrets + @($Environment.Keys)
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
        # The runner's sudo keeps the caller's environment, so env -u drops every variable of this
        # process (by name; values never reach a command line) except the ones kept on purpose and
        # those sudo sets for the sandbox user. Without this, XDG_RUNTIME_DIR sends dotnet to the
        # runner user's /run/user folder. PATH is set here because sudo's secure_path would
        # otherwise replace it.
        $keep = @($preserve) + @($script:FactorySandboxIdentity)
        $remove = @($secrets) + @(Get-ChildItem env: | ForEach-Object Name) |
            Where-Object { $keep -notcontains $_ } | Select-Object -Unique
        $command += @('--', '/usr/bin/env') + @($remove | ForEach-Object { '-u'; $_ }) + "PATH=$env:PATH"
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
