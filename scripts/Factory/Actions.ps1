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
# git, gh, sudo or dotnet call. Returns the command's standard output.
#
# A simple function on purpose: every argument, including git's -c and sudo's -u, reaches the
# command untouched. PowerShell itself drops an unquoted `--` from any function call, so write it
# quoted ('--') when paths follow; tests/Actions.Tests.ps1 fails on a bare one.
function Invoke-Native {
    $command, $arguments = $args
    $arguments = @($arguments | Where-Object { $null -ne $_ })
    $output = & $command @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "'$command $($arguments -join ' ')' failed with exit code $LASTEXITCODE."
    }
    $output
}

$script:FactoryAuthorName = 'Opinionated Factory'
$script:FactoryAuthorEmail = 'opinionated-factory@users.noreply.github.com'

# Appends one setting to the process-only GIT_CONFIG_COUNT/KEY_n/VALUE_n list, which every git
# call in this process (and its children) reads after every config file.
function Add-GitConfigEnvironment {
    param([string] $Key, [string] $Value)

    $count = [int]("0$env:GIT_CONFIG_COUNT")
    [Environment]::SetEnvironmentVariable("GIT_CONFIG_KEY_$count", $Key)
    [Environment]::SetEnvironmentVariable("GIT_CONFIG_VALUE_$count", $Value)
    $env:GIT_CONFIG_COUNT = "$($count + 1)"
}

# For the rest of this process, git ignores the global and system config and runs no hooks. Call
# it at the start of every script that commits or pushes for the Factory: untrusted code (Claude's,
# or the build and tests of it) ran on this runner earlier, and a planted hook or ~/.gitconfig
# entry would otherwise run in a step that holds FACTORY_TOKEN. Local runs skip it.
function Enable-FactoryGitIsolation {
    $env:GIT_CONFIG_GLOBAL = '/dev/null'
    $env:GIT_CONFIG_NOSYSTEM = '1'
    Add-GitConfigEnvironment -Key 'core.hooksPath' -Value '/dev/null'
}

# Runs a script block with git authenticated as FACTORY_TOKEN for github.com. The credential lives
# only in this process's environment (GIT_CONFIG_*, after any isolation settings), so it is never
# written to .git/config and checkout's persist-credentials: false still holds for every later step.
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

    $savedCount = $env:GIT_CONFIG_COUNT
    $index = [int]("0$savedCount")
    Add-GitConfigEnvironment -Key 'http.https://github.com/.extraheader' -Value "AUTHORIZATION: basic $basic"
    try {
        & $ScriptBlock
    }
    finally {
        [Environment]::SetEnvironmentVariable("GIT_CONFIG_KEY_$index", $null)
        [Environment]::SetEnvironmentVariable("GIT_CONFIG_VALUE_$index", $null)
        $env:GIT_CONFIG_COUNT = $savedCount
    }
}

# Commits the staged changes with the message in -MessagePath as Opinionated Factory (or
# -AuthorName/-AuthorEmail), never running the repo's hooks. -Local commits as the git user who
# runs it, with their own hooks.
function Invoke-FactoryCommit {
    param(
        [Parameter(Mandatory)] [string] $MessagePath,
        [string] $AuthorName = $script:FactoryAuthorName,
        [string] $AuthorEmail = $script:FactoryAuthorEmail,
        [switch] $Local
    )

    $options = if ($Local) { @() } else { @('-c', "user.name=$AuthorName", '-c', "user.email=$AuthorEmail", '-c', 'core.hooksPath=/dev/null') }
    Invoke-Native git @options commit --quiet --file $MessagePath | Out-Null
}

# The diff a dry run hands to later jobs: everything since -Base (the commit the job checked out),
# so a build repair commit is included as well as the staged bump.
function Get-SetupDiff {
    param([Parameter(Mandatory)] [string] $Base)

    (@(Invoke-Native git diff --cached --no-color --no-ext-diff --no-textconv --binary $Base) -join "`n") + "`n"
}

# Recreates a dry run's setup changes (Get-SetupDiff's output) as one local commit. The commit
# never leaves the runner.
function Import-SetupDiff {
    param([Parameter(Mandatory)] [string] $Path)

    Invoke-Native git apply --whitespace=nowarn $Path | Out-Null
    Invoke-Native git add --all | Out-Null
    Invoke-Native git -c "user.name=$script:FactoryAuthorName" -c "user.email=$script:FactoryAuthorEmail" -c core.hooksPath=/dev/null `
        commit --quiet --message 'Dry run: prepare''s setup changes' | Out-Null
}

function Get-RunUrl {
    if ($env:GITHUB_RUN_ID) {
        return "$env:GITHUB_SERVER_URL/$env:GITHUB_REPOSITORY/actions/runs/$env:GITHUB_RUN_ID"
    }
    ''
}
