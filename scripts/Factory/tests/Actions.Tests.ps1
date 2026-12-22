# One top-level BeforeAll only: Pester 5 (the CI Windows image) keeps just the last one.
BeforeAll {
    . (Join-Path $PSScriptRoot '..' 'Actions.ps1')

    # Saves and restores every variable that steers git, so a test that isolates git config
    # never leaks into the next one.
    function Save-GitEnvironment {
        $names = @('FACTORY_TOKEN', 'GIT_CONFIG_GLOBAL', 'GIT_CONFIG_NOSYSTEM') +
            @(Get-ChildItem env: | Where-Object Name -Match '^GIT_CONFIG_(COUNT|KEY_\d+|VALUE_\d+)$' | ForEach-Object Name)
        $saved = @{}
        foreach ($name in $names | Select-Object -Unique) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
        $saved
    }

    function Restore-GitEnvironment([hashtable] $Saved) {
        foreach ($name in @(Get-ChildItem env: | Where-Object Name -Match '^GIT_CONFIG_(COUNT|KEY_\d+|VALUE_\d+)$' | ForEach-Object Name)) {
            if (-not $Saved.ContainsKey($name)) { [Environment]::SetEnvironmentVariable($name, $null) }
        }
        foreach ($name in $Saved.Keys) { [Environment]::SetEnvironmentVariable($name, $Saved[$name]) }
    }

    function New-TestRepository {
        $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $path | Out-Null
        Push-Location $path
        git init --quiet
        git config user.name 'Local Maintainer'
        git config user.email 'maintainer@example.com'
        git config commit.gpgsign false
        $path
    }

    # A repo hook that fails the commit and leaves a marker file, so a test can tell it ran.
    function Add-FailingHook([string] $Name) {
        $hook = Join-Path '.git' 'hooks' $Name
        Set-Content -LiteralPath $hook -Value "#!/bin/sh`necho ran > hook-ran.txt`nexit 1`n" -NoNewline
        if (-not $IsWindows) { chmod +x $hook }
    }
}

Describe 'Invoke-Native' {
    It 'passes git options such as -c to the command, not to PowerShell' {
        Invoke-Native git -c core.factorytest=passed config --get core.factorytest | Should -Be 'passed'
    }

    It 'passes a quoted end-of-options marker through to the command' {
        $paths = @('--pathspec-from-file=x', 'b')

        Invoke-Native git rev-parse --sq-quote add '--' @paths | Should -Be " 'add' '--' '--pathspec-from-file=x' 'b'"
    }

    It 'throws, naming the command, when it exits non-zero' {
        { Invoke-Native git rev-parse --verify refs/heads/factory-test-missing } | Should -Throw "*'git rev-parse --verify refs/heads/factory-test-missing' failed with exit code*"
    }
}

Describe 'Factory scripts' {
    # PowerShell drops an unquoted `--` before any function sees it, so `Invoke-Native git add --
    # @paths` would let a path such as --pathspec-from-file=... become an option.
    It 'never pass a bare -- to a PowerShell function' {
        $functions = 'Invoke-Native', 'Invoke-FactorySandbox', 'Invoke-WithFactoryGitCredential', 'Invoke-FactoryCommit'
        $scripts = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..') -Filter '*.ps1' -File
        $offenders = foreach ($script in $scripts) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$null)
            $calls = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)
            foreach ($call in $calls) {
                if ($functions -contains $call.GetCommandName() -and ($call.CommandElements | Where-Object { $_.Extent.Text -eq '--' -and $_ -is [System.Management.Automation.Language.CommandParameterAst] })) {
                    "$($script.Name):$($call.Extent.StartLineNumber)"
                }
            }
        }

        @($offenders) | Should -BeNullOrEmpty
    }

    # On Linux, PowerShell expands a * in any argument that reaches a native command through a
    # variable or splat, which every wrapper does, so 'v*' or '*' turns into the matching file names.
    It 'never pass a * to a native-command wrapper' {
        $functions = 'Invoke-Native', 'Invoke-FactorySandbox', 'Invoke-WithFactoryGitCredential', 'Invoke-FactoryCommit'
        $scripts = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..') -File | Where-Object Extension -In '.ps1', '.psm1'
        $offenders = foreach ($script in $scripts) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$null)
            $calls = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)
            foreach ($call in $calls) {
                $strings = $call.CommandElements | Where-Object {
                    $_ -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                    $_ -is [System.Management.Automation.Language.ExpandableStringExpressionAst]
                }
                if ($functions -contains $call.GetCommandName() -and ($strings | Where-Object { $_.Value.Contains('*') })) {
                    "$($script.Name):$($call.Extent.StartLineNumber)"
                }
            }
        }

        @($offenders) | Should -BeNullOrEmpty
    }

    It 'have one native-command wrapper, Invoke-Native' {
        $scripts = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..') -Filter '*.ps1' -File
        $wrappers = foreach ($script in $scripts) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$null)
            $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -match '^Invoke-(Git|Sudo)$' }, $true) |
                ForEach-Object { "$($script.Name):$($_.Name)" }
        }

        @($wrappers) | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-WithFactoryGitCredential' {
    # A fresh repo, so the checks below can't read a credential that actions/checkout saved in
    # the CI checkout's .git/config.
    BeforeEach {
        $saved = Save-GitEnvironment
        $env:FACTORY_TOKEN = $null
        New-TestRepository | Out-Null
    }

    AfterEach {
        Pop-Location
        Restore-GitEnvironment $saved
    }

    It 'refuses to run without FACTORY_TOKEN' {
        { Invoke-WithFactoryGitCredential { 'pushed' } } | Should -Throw '*FACTORY_TOKEN*'
    }

    It 'runs a local push with the caller''s own git credentials and adds none' {
        $result = Invoke-WithFactoryGitCredential -Local { "$env:GIT_CONFIG_COUNT|pushed" }

        $result | Should -Be '|pushed'
    }

    It 'adds the credential after the Factory''s git isolation and removes it afterwards' {
        $env:FACTORY_TOKEN = 'factory-test-token'
        Enable-FactoryGitIsolation

        $inside = Invoke-WithFactoryGitCredential {
            [pscustomobject]@{
                HooksPath = (git config --get core.hooksPath)
                Header    = (git config --get 'http.https://github.com/.extraheader')
            }
        }

        $inside.HooksPath | Should -Be '/dev/null'
        $inside.Header | Should -BeLike 'AUTHORIZATION: basic *'
        git config --get 'http.https://github.com/.extraheader' | Should -BeNullOrEmpty
        git config --get core.hooksPath | Should -Be '/dev/null'
    }
}

Describe 'Enable-FactoryGitIsolation' {
    BeforeEach {
        $saved = Save-GitEnvironment
        New-TestRepository | Out-Null
        Set-Content -LiteralPath 'Directory.Packages.props' -Value '<Project />'
        git add --all
        Add-FailingHook 'pre-commit'
    }

    AfterEach {
        Pop-Location
        Restore-GitEnvironment $saved
    }

    It 'keeps the repo''s hooks from running' {
        Enable-FactoryGitIsolation
        git -c user.name=F -c user.email=f@example.com commit --quiet --message 'Bump' | Out-Null

        $LASTEXITCODE | Should -Be 0
        Test-Path -LiteralPath 'hook-ran.txt' | Should -BeFalse
    }

    It 'ignores the user''s global git config' {
        $global = Join-Path $TestDrive 'global.gitconfig'
        Set-Content -LiteralPath $global -Value "[core]`n`tfactorytest = planted`n"
        $env:GIT_CONFIG_GLOBAL = $global
        git config --get core.factorytest | Should -Be 'planted'

        Enable-FactoryGitIsolation

        git config --get core.factorytest | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-FactoryCommit' {
    BeforeEach {
        $saved = Save-GitEnvironment
        New-TestRepository | Out-Null
        Set-Content -LiteralPath 'Directory.Packages.props' -Value '<Project />'
        git add --all
        $messagePath = Join-Path $TestDrive 'commit-message.txt'
        Set-Content -LiteralPath $messagePath -Value 'Bump analyzer packages for PRD #140' -NoNewline
    }

    AfterEach {
        Pop-Location
        Restore-GitEnvironment $saved
    }

    It 'commits as the Factory author by default' {
        Invoke-FactoryCommit -MessagePath $messagePath

        git log -1 --format='%an <%ae>|%s' | Should -Be 'Opinionated Factory <opinionated-factory@users.noreply.github.com>|Bump analyzer packages for PRD #140'
    }

    It 'commits as another author when asked' {
        Invoke-FactoryCommit -MessagePath $messagePath -AuthorName 'Other Bot' -AuthorEmail 'other@example.com'

        git log -1 --format='%an <%ae>' | Should -Be 'Other Bot <other@example.com>'
    }

    It 'commits a local run as the git user who runs it, without author parameters' {
        Invoke-FactoryCommit -MessagePath $messagePath -Local

        git log -1 --format='%an <%ae>' | Should -Be 'Local Maintainer <maintainer@example.com>'
    }

    It 'never runs the repo''s hooks for a Factory commit' {
        Add-FailingHook 'pre-commit'

        Invoke-FactoryCommit -MessagePath $messagePath

        Test-Path -LiteralPath 'hook-ran.txt' | Should -BeFalse
    }

    It 'fails when git cannot commit' {
        git reset --quiet

        { Invoke-FactoryCommit -MessagePath $messagePath } | Should -Throw '*commit*failed*'
    }
}

Describe 'Get-SetupDiff' {
    BeforeEach {
        $saved = Save-GitEnvironment
        New-TestRepository | Out-Null
        New-Item -ItemType Directory -Path 'src' | Out-Null
        Set-Content -LiteralPath 'Directory.Packages.props' -Value '<Project Version="1" />'
        Set-Content -LiteralPath 'src/Code.cs' -Value 'class Code { }'
        git add --all
        git commit --quiet --message 'Base'
        $base = (git rev-parse HEAD).Trim()

        # Build repair commits Claude's fix on top of the checked-out commit...
        Set-Content -LiteralPath 'src/Code.cs' -Value 'static class Code { }'
        Set-Content -LiteralPath 'src/New.cs' -Value 'class New { }'
        git add --all
        git commit --quiet --message 'Repair'
        # ...and the bump stays staged for the setup commit.
        Set-Content -LiteralPath 'Directory.Packages.props' -Value '<Project Version="2" />'
        git add --all
    }

    AfterEach {
        Pop-Location
        Restore-GitEnvironment $saved
    }

    It 'holds the build repair commit and the staged bump, so a dry run can replay both' {
        $diff = Get-SetupDiff -Base $base

        $diff | Should -Match 'diff --git a/Directory.Packages.props b/Directory.Packages.props'
        $diff | Should -Match '\+static class Code'
        $diff | Should -Match 'diff --git a/src/New.cs b/src/New.cs'
    }

    It 'applies cleanly on the base commit' {
        $diffPath = Join-Path $TestDrive 'setup.diff'
        Set-Content -LiteralPath $diffPath -Value (Get-SetupDiff -Base $base) -NoNewline
        git reset --quiet --hard $base

        git apply --check $diffPath
        $LASTEXITCODE | Should -Be 0
    }
}
