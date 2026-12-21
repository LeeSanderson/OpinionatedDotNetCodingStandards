BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $fixtures = Join-Path $PSScriptRoot 'fixtures'
    $updates = @(Read-EditorConfigUpdate -Text (Get-Content -LiteralPath (Join-Path $fixtures 'editorconfig' 'update-output.txt') -Raw))
}

Describe 'Get-AddedRulePlan' {
    BeforeEach {
        $repo = Join-Path $TestDrive 'repo'
        $analyzers = New-Item -ItemType Directory -Path (Join-Path $repo 'packages' 'Sample' 'pkgsrc' 'config' 'analyzers') -Force
        Copy-Item -Path (Join-Path $fixtures 'editorconfig' 'analyzers' '*') -Destination $analyzers
        Copy-Item -Path (Join-Path $fixtures 'tests-root') -Destination (Join-Path $repo 'tests' 'Sample.Tests') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $repo 'tests' 'Sample.Tests' 'SonarAnalyzerRules') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $repo 'tests' 'Sample.Tests' 'SonarAnalyzerRules' 'SonarAnalyzerRulesNewShould.cs') -Value 'public class SonarAnalyzerRulesNewShould;'
        New-Item -ItemType Directory -Path (Join-Path $repo 'tests' 'Sample.Tests' 'CodeAnalysisRules') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $repo 'tests' 'Sample.Tests' 'CodeAnalysisRules' 'CodeAnalysisRulesUsageShould.cs') -Value 'public class CodeAnalysisRulesUsageShould;'
        Set-Content -LiteralPath (Join-Path $repo 'tests' 'Sample.Tests' 'StyleCopAnalyzersShould.cs') -Value 'public class StyleCopAnalyzersShould;'

        $plan = @(Get-AddedRulePlan -Update $updates -Root $repo -AnalyzerDirectory 'packages/Sample/pkgsrc/config/analyzers' -TestProject 'tests/Sample.Tests')
    }

    AfterEach {
        Remove-Item -LiteralPath $repo -Recurse -Force
    }

    It 'lists every Added rule in generator order' {
        ($plan | ForEach-Object { $_.RuleId }) | Should -Be @('MA0249', 'MA0250', 'CA2027', 'S9500', 'SA1700')
    }

    It 'skips the ticket for a rule that already has a Rule doc' {
        $existing = $plan | Where-Object RuleId -EQ 'MA0250'

        $existing.HasRuleDoc | Should -BeTrue
        $existing.TargetFile | Should -BeNullOrEmpty
        @($plan | Where-Object { -not $_.HasRuleDoc }).Count | Should -Be 4
    }

    It 'carries everything a Ticket needs for a rule' {
        $rule = $plan | Where-Object RuleId -EQ 'MA0249'

        $rule.Package | Should -Be 'Meziantou.Analyzer'
        $rule.EditorConfig | Should -Be 'Analyzer.Meziantou.Analyzer.editorconfig'
        $rule.Title | Should -Be "Use 'TimeProvider' instead of 'DateTime.UtcNow'"
        $rule.HelpLink | Should -Be 'https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0249.md'
        $rule.Severity | Should -Be 'warning'
        $rule.TargetFile | Should -Be 'tests/Sample.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'
        $rule.IsNewFile | Should -BeFalse
        $rule.MethodName | Should -Be 'UseTimeProviderInsteadOfDateTimeUtcNow'
    }

    It 'computes the Sonar help link and uses the StyleCop documentation link' {
        ($plan | Where-Object RuleId -EQ 'S9500').HelpLink | Should -Be 'https://rules.sonarsource.com/csharp/RSPEC-9500/'
        ($plan | Where-Object RuleId -EQ 'SA1700').HelpLink | Should -Be 'https://github.com/DotNetAnalyzers/StyleCopAnalyzers/blob/master/documentation/SA1700.md'
    }

    It 'names the class and namespace of a test file the Ticket must create' {
        Set-Content -LiteralPath (Join-Path $repo 'tests' 'Sample.Tests' 'CodeAnalysisRules' 'CodeAnalysisRulesUsageShould.cs') -Value (@(1..990) | ForEach-Object { '//' })

        $rule = Get-AddedRulePlan -Update $updates -Root $repo -AnalyzerDirectory 'packages/Sample/pkgsrc/config/analyzers' -TestProject 'tests/Sample.Tests' |
            Where-Object RuleId -EQ 'CA2027'

        $rule.TargetFile | Should -Be 'tests/Sample.Tests/CodeAnalysisRules/CodeAnalysisRulesNewShould.cs'
        $rule.IsNewFile | Should -BeTrue
        $rule.ClassName | Should -Be 'CodeAnalysisRulesNewShould'
        $rule.Namespace | Should -Be 'Opinionated.DotNet.CodingStandards.Tests.CodeAnalysisRules'
    }

    It 'fails when an Added rule has no block in its editorconfig' {
        $missing = @([pscustomobject]@{ EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'; Package = 'Meziantou.Analyzer'; Added = [string[]]@('MA0999'); Stale = [string[]]@() })

        { Get-AddedRulePlan -Update $missing -Root $repo -AnalyzerDirectory 'packages/Sample/pkgsrc/config/analyzers' -TestProject 'tests/Sample.Tests' } |
            Should -Throw '*MA0999*'
    }
}
