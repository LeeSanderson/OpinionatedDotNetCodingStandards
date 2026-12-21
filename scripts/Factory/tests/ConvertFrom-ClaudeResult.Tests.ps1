BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    function Read-Fixture([string] $Name) {
        Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'claude' $Name) -Raw
    }
}

Describe 'ConvertFrom-ClaudeResult' {
    It 'reads a finished run''s summary, turns and cost' {
        $result = ConvertFrom-ClaudeResult -Text (Read-Fixture 'success.json') -ExitCode 0

        $result.Completed | Should -BeTrue
        $result.Subtype | Should -Be 'success'
        $result.Summary | Should -Match '^RESULT: TESTED DoNotUseConfigureAwaitFalseInAnASPNETCoreApp'
        $result.Turns | Should -Be 23
        $result.CostUsd | Should -Be 1.8342
    }

    It 'reports a run that hit the turn limit as not completed, with the tools it was denied' {
        $result = ConvertFrom-ClaudeResult -Text (Read-Fixture 'max-turns.json') -ExitCode 1

        $result.Completed | Should -BeFalse
        $result.Subtype | Should -Be 'error_max_turns'
        $result.Summary | Should -Match 'turn limit'
        $result.DeniedTools | Should -Be @('Bash: git status')
    }

    It 'reports an error result as not completed even when its subtype is success' {
        $result = ConvertFrom-ClaudeResult -Text (Read-Fixture 'auth-error.json') -ExitCode 1

        $result.Completed | Should -BeFalse
        $result.Summary | Should -Match 'Invalid API key'
    }

    It 'keeps the end of the output when it is not JSON' {
        $result = ConvertFrom-ClaudeResult -Text "npm warn something`nsegmentation fault" -ExitCode 139

        $result.Completed | Should -BeFalse
        $result.Subtype | Should -Be 'no_result'
        $result.Summary | Should -Match 'exit code 139'
        $result.Summary | Should -Match 'segmentation fault'
    }

    It 'reports a run killed by the per-Ticket time limit' {
        $result = ConvertFrom-ClaudeResult -Text '' -ExitCode 124

        $result.Completed | Should -BeFalse
        $result.Summary | Should -Match 'time limit'
    }
}

Describe 'ConvertFrom-GitStatus' {
    It 'lists modified, untracked, renamed and deleted paths from `git status --porcelain -z`' {
        $text = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures' 'git' 'status-z.bin'))

        ConvertFrom-GitStatus -Text $text | Should -Be @(
            'tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs'
            'tests/Opinionated.DotNet.CodingStandards.Tests/SonarAnalyzerRules/SonarAnalyzerRulesNew2Should.cs'
            'docs/new name.md'
            'docs/old.md'
            'Directory.Build.props'
        )
    }

    It 'returns nothing for a clean tree' {
        ConvertFrom-GitStatus -Text '' | Should -BeNullOrEmpty
    }
}
