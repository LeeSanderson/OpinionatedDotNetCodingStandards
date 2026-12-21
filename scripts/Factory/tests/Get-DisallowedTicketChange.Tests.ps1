BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    # MA0251's Ticket targets tests/.../MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs.
    $rule = Read-RuleTicket -Body (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'bodies' 'rule-ticket.md') -Raw)
}

Describe 'Get-DisallowedTicketChange' {
    It 'allows the target test file and the untestable rules catalog' {
        $changed = @(
            'tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'
            'tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs'
        )

        Get-DisallowedTicketChange -Path $changed -Rule $rule | Should -BeNullOrEmpty
    }

    It 'accepts Windows separators' {
        Get-DisallowedTicketChange -Path 'tests\Opinionated.DotNet.CodingStandards.Tests\UntestableRules.cs' -Rule $rule | Should -BeNullOrEmpty
    }

    It 'rejects <Path>' -ForEach @(
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersExtendedShould.cs' }
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/ProjectBuilder.cs' }
        @{ Path = 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers/Analyzer.Meziantou.Analyzer.editorconfig' }
        @{ Path = 'docs/rule-reference.md' }
        @{ Path = 'Directory.Build.props' }
        @{ Path = '.editorconfig' }
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/meziantouanalyzers/MeziantouAnalyzersCoreShould.cs' }
    ) {
        Get-DisallowedTicketChange -Path @('tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs', $Path) -Rule $rule | Should -Be $Path
    }

    It 'allows a new split file when the Ticket asks for one' {
        $split = [pscustomobject]@{ ruleId = 'S9500'; targetFile = 'tests/Opinionated.DotNet.CodingStandards.Tests/SonarAnalyzerRules/SonarAnalyzerRulesNew2Should.cs'; isNewFile = $true }

        Get-DisallowedTicketChange -Path 'tests/Opinionated.DotNet.CodingStandards.Tests/SonarAnalyzerRules/SonarAnalyzerRulesNew2Should.cs' -Rule $split | Should -BeNullOrEmpty
    }
}
