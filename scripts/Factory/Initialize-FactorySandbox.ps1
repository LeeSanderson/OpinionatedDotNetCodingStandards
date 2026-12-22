#Requires -Version 7
<#
.SYNOPSIS
    Prepares a Linux runner for untrusted Factory work: creates the sandbox user, lets it write the
    checkout (but not .git), and installs the pinned Claude Code CLI where it can run it.

.DESCRIPTION
    Shared by every job with a Claude step: prepare (build repair #66), implement (#63) and
    open-pr (release notes #67). Run it after checkout and setup-dotnet, before any step that calls
    Invoke-FactorySandbox or Invoke-FactoryClaude (Sandbox.ps1). It writes FACTORY_SANDBOX_USER to
    GITHUB_ENV and the CLI's folder to GITHUB_PATH.

    The sandbox user exists so that Claude, and the code it writes, never run as the user whose
    processes hold FACTORY_TOKEN: a process can read the environment of any process of its own
    user. See ADR 0001 and Sandbox.ps1.

    -SkipWorkspace gives the sandbox no access to the checkout at all. Use it when Claude works
    only in a folder the step grants it (release notes), so a prompt injection cannot change files
    the job later commits.

    Ubuntu only (GitHub-hosted runners have passwordless sudo). Needs no secret.
#>
[CmdletBinding()]
param(
    [string] $User = 'factory-sandbox',

    [string] $Workspace = $env:GITHUB_WORKSPACE,

    # Exact version, never 'latest' (e.g. 2.1.352). Empty skips the install (a job whose untrusted
    # work is only builds and tests).
    [string] $ClaudeCodeVersion = '',

    [string] $ClaudeCodePrefix = '/opt/factory-claude',

    [switch] $SkipWorkspace
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Actions.ps1')
. (Join-Path $PSScriptRoot 'Sandbox.ps1')

if (-not $IsLinux) {
    throw 'Initialize-FactorySandbox.ps1 runs on the Linux runner only.'
}
if ([string]::IsNullOrWhiteSpace($Workspace)) {
    throw 'No workspace: pass -Workspace or run in GitHub Actions.'
}
$Workspace = (Resolve-Path -LiteralPath $Workspace).ProviderPath
$runner = (Invoke-Native id -un).Trim()

if (-not (Get-Command setfacl -ErrorAction SilentlyContinue)) {
    Invoke-Native sudo apt-get install --yes --no-install-recommends acl | Out-Null
}

& id -u $User *> $null
if ($LASTEXITCODE -ne 0) {
    Invoke-Native sudo useradd --create-home --shell /usr/sbin/nologin $User | Out-Null
}

if (-not $SkipWorkspace) {
    # Read and write the checkout, and let both users keep full access to whatever the other one
    # creates later (default ACLs). .git stays read-only for the sandbox: hooks and config there run
    # as the runner user, which holds FACTORY_TOKEN.
    Grant-FactorySandboxAccess -User $User -Path $Workspace -Recurse -Acl "u:${User}:rwX,d:u:${User}:rwX,u:${runner}:rwX,d:u:${runner}:rwX"
    Grant-FactorySandboxAccess -User $User -Path (Join-Path $Workspace '.git') -Recurse -Acl "u:${User}:rX,d:u:${User}:rX"

    # Build output under the checkout is the sandbox's business; Microsoft.Build.Tasks.Git would
    # otherwise refuse a repository owned by another user. Called directly, not through
    # Invoke-Native: on Linux PowerShell expands a * passed through a variable to the file names
    # here, and only a quoted literal in the call itself reaches git unchanged.
    & sudo -n -H -u $User git config --global --add safe.directory '*' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not add safe.directory '*' for $User (git exit code $LASTEXITCODE)."
    }
}

if ($env:DOTNET_ROOT -and (Test-Path -LiteralPath $env:DOTNET_ROOT) -and $env:DOTNET_ROOT.StartsWith($HOME)) {
    Grant-FactorySandboxAccess -User $User -Path $env:DOTNET_ROOT -Recurse -Acl "u:${User}:rX"
}

if ($ClaudeCodeVersion) {
    if ($ClaudeCodeVersion -notmatch '^\d+\.\d+\.\d+$') {
        throw "Pin an exact Claude Code version, not '$ClaudeCodeVersion'."
    }
    Invoke-Native sudo install --directory --owner $runner $ClaudeCodePrefix | Out-Null
    Invoke-Native npm install --global --prefix $ClaudeCodePrefix --include=optional "@anthropic-ai/claude-code@$ClaudeCodeVersion" | Out-Null
    $bin = Join-Path $ClaudeCodePrefix 'bin'
    $installed = (Invoke-Native sudo -n -H -u $User /usr/bin/env "PATH=${bin}:$env:PATH" DISABLE_AUTOUPDATER=1 claude --version | Select-Object -First 1).Trim()
    if (-not $installed.StartsWith($ClaudeCodeVersion)) {
        throw "Expected Claude Code $ClaudeCodeVersion, but the sandbox user runs '$installed'."
    }
    Write-Host "Claude Code $installed is installed in $bin."
    if ($env:GITHUB_PATH) {
        Add-Content -LiteralPath $env:GITHUB_PATH -Value $bin
    }
}

if ($env:GITHUB_ENV) {
    Add-Content -LiteralPath $env:GITHUB_ENV -Value "FACTORY_SANDBOX_USER=$User"
}
$reach = if ($SkipWorkspace) { 'which has no access to the checkout' } else { "which can write $Workspace but not its .git folder" }
Write-Host "Untrusted Factory work runs as '$User', $reach."
