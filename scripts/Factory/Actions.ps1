#Requires -Version 7
# Helpers shared by the Factory's orchestration scripts: GitHub Actions outputs and summaries,
# native commands that fail loudly, and pushing with FACTORY_TOKEN. Dot-source this file. The pure
# logic lives in Factory.psm1; tests/Actions.Tests.ps1 covers the credential and commit helpers.

Set-StrictMode -Version Latest

function Set-ActionOutput {
    param(
        [Parameter(Mandatory)] [string] $Name,
        [AllowEmptyString()] [string] $Value
    )

    if ([string]::IsNullOrWhiteSpace($env:GITHUB_OUTPUT)) {
        Write-Host "output $Name=$Value"
        return
    }

    # The heredoc form accepts multi-line values.
    $delimiter = "EOF_$([guid]::NewGuid().ToString('N'))"
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "$Name<<$delimiter`n$Value`n$delimiter"
}

function Write-ActionSummary {
    param([Parameter(Mandatory)] [string] $Markdown)

    if ([string]::IsNullOrWhiteSpace($env:GITHUB_STEP_SUMMARY)) {
        Write-Host $Markdown
        return
    }

    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $Markdown
}

# Runs a native command and throws when it exits non-zero, so no script carries on after a failed
# git, gh or dotnet call. Returns the command's standard output.
function Invoke-Native {
    param(
        [Parameter(Mandatory)] [string] $Command,
        [Parameter(ValueFromRemainingArguments)] [string[]] $Arguments
    )

    $output = & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "'$Command $($Arguments -join ' ')' failed with exit code $LASTEXITCODE."
    }
    $output
}

# Runs a script block with git authenticated as FACTORY_TOKEN for github.com. The credential lives
# only in this process's environment (GIT_CONFIG_*), so it is never written to .git/config and
# checkout's persist-credentials: false still holds for every later step.
# -Local (a maintainer running /update-nuget-packages) runs the block with the caller's own git
# credentials instead, and adds none.
function Invoke-WithFactoryGitCredential {
    param(
        [Parameter(Mandatory)] [scriptblock] $ScriptBlock,
        [switch] $Local
    )

    if ($Local) {
        & $ScriptBlock
        return
    }

    if ([string]::IsNullOrWhiteSpace($env:FACTORY_TOKEN)) {
        throw 'FACTORY_TOKEN is not set. Every Factory write to GitHub uses it, so the CI and Release workflows trigger.'
    }

    $basic = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("x-access-token:$env:FACTORY_TOKEN"))
    Write-Host "::add-mask::$basic"

    $saved = @{}
    $settings = @{
        GIT_CONFIG_COUNT   = '1'
        GIT_CONFIG_KEY_0   = 'http.https://github.com/.extraheader'
        GIT_CONFIG_VALUE_0 = "AUTHORIZATION: basic $basic"
    }
    foreach ($name in $settings.Keys) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $settings[$name])
    }

    try {
        & $ScriptBlock
    }
    finally {
        foreach ($name in $saved.Keys) {
            [Environment]::SetEnvironmentVariable($name, $saved[$name])
        }
    }
}

# Commits the staged changes with the message in -MessagePath, as -AuthorName/-AuthorEmail, or with
# -Local as the git user who runs it. Calls git directly: through Invoke-Native, git's `-c` would
# bind to its -Command parameter.
function Invoke-FactoryCommit {
    param(
        [Parameter(Mandatory)] [string] $MessagePath,
        [Parameter(Mandatory)] [string] $AuthorName,
        [Parameter(Mandatory)] [string] $AuthorEmail,
        [switch] $Local
    )

    $identity = if ($Local) { @() } else { @('-c', "user.name=$AuthorName", '-c', "user.email=$AuthorEmail") }
    $output = & git @identity commit --file $MessagePath 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "'git commit' failed with exit code ${LASTEXITCODE}: $($output -join ' ')"
    }
}

function Get-RunUrl {
    if ($env:GITHUB_RUN_ID) {
        return "$env:GITHUB_SERVER_URL/$env:GITHUB_REPOSITORY/actions/runs/$env:GITHUB_RUN_ID"
    }
    ''
}
