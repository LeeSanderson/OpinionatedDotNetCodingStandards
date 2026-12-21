BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $script:Root = '/home/runner/work/Repo/Repo'
    # Shape of `dotnet build` console output on the runner: each error appears once in the build
    # and again in the summary, with the project in brackets.
    $script:Log = @"
  Determining projects to restore...
  All projects are up-to-date for restore.
$Root/src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs(42,17): error CA1822: Member 'Merge' does not access instance data and can be marked as static [$Root/src/Opinionated.DotNet.CodingStandards.Tooling/Opinionated.DotNet.CodingStandards.Tooling.csproj]
$Root/tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/ProjectBuilder.cs(10,5): warning CS1591: Missing XML comment [$Root/tests/Opinionated.DotNet.CodingStandards.Tests/Opinionated.DotNet.CodingStandards.Tests.csproj]
$Root/tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/ProjectBuilder.cs(88,9): error MA0200: Use 'is null' (https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0200.md) [$Root/tests/Opinionated.DotNet.CodingStandards.Tests/Opinionated.DotNet.CodingStandards.Tests.csproj]

Build FAILED.

$Root/src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs(42,17): error CA1822: Member 'Merge' does not access instance data and can be marked as static [$Root/src/Opinionated.DotNet.CodingStandards.Tooling/Opinionated.DotNet.CodingStandards.Tooling.csproj]
$Root/tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/ProjectBuilder.cs(88,9): error MA0200: Use 'is null' (https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0200.md) [$Root/tests/Opinionated.DotNet.CodingStandards.Tests/Opinionated.DotNet.CodingStandards.Tests.csproj]
    1 Warning(s)
    2 Error(s)
"@
}

Describe 'Get-BuildError' {
    It 'returns each distinct error once, repo-relative, without the project suffix' {
        $errors = @(Get-BuildError -Log $Log -Root $Root)

        $errors.RuleId | Should -Be @('CA1822', 'MA0200')
        $errors[0].Text | Should -Be "src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs(42,17): error CA1822: Member 'Merge' does not access instance data and can be marked as static"
    }

    It 'keeps errors that have no rule ID' {
        $errors = @(Get-BuildError -Log "  error : The SDK 'Foo' could not be resolved.`nBuild FAILED.")

        $errors.Count | Should -Be 1
        $errors[0].RuleId | Should -Be ''
    }

    It 'caps the number of errors' {
        $many = (1..30 | ForEach-Object { "src/A.cs($_,1): error CA1822: Mark static" }) -join "`n"

        @(Get-BuildError -Log $many -Maximum 25).Count | Should -Be 25
    }

    It 'returns nothing for a log without errors' {
        @(Get-BuildError -Log "Build succeeded.`n    0 Error(s)").Count | Should -Be 0
    }
}

Describe 'New-BuildRepairPrompt' {
    BeforeAll {
        $template = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' 'prompts' 'repair-build.md') -Raw
    }

    It 'fills the repo template with the errors and rule IDs' {
        $prompt = New-BuildRepairPrompt -Template $template -BuildError (Get-BuildError -Log $Log -Root $Root)

        $prompt | Should -BeLike "*src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs(42,17): error CA1822:*"
        $prompt | Should -BeLike '*CA1822, MA0200*'
        $prompt | Should -Not -Match '@@[A-Z_]+@@'
    }

    It 'states the no-Severity, no-suppression boundary' {
        $template | Should -Match '(?i)severity'
        $template | Should -Match '#pragma warning disable'
        $template | Should -Match 'SuppressMessage'
        $template | Should -Match '(?i)editorconfig'
        $template | Should -Match 'pkgsrc/'
    }
}

Describe 'New-BuildRepairCommit' {
    It 'names the fixed rules and credits Claude as co-author' {
        $message = New-BuildRepairCommit -BuildError (Get-BuildError -Log $Log -Root $Root)

        ($message -split "`n")[0] | Should -Be 'Repair the build after the analyzer bump'
        $message | Should -BeLike '*Rules: CA1822, MA0200*'
        ($message -split "`n")[-1] | Should -Be 'Co-Authored-By: Claude <noreply@anthropic.com>'
    }
}
