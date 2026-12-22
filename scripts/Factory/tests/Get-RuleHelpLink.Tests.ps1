BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Get-RuleHelpLink' {
    It 'uses the editorconfig help link for <RuleId>' -ForEach @(
        @{ RuleId = 'CA2027'; Link = 'https://learn.microsoft.com/dotnet/fundamentals/code-analysis/quality-rules/ca2027' }
        @{ RuleId = 'MA0249'; Link = 'https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0249.md' }
        @{ RuleId = 'IDE0004'; Link = 'https://learn.microsoft.com/dotnet/fundamentals/code-analysis/style-rules/ide0004' }
        @{ RuleId = 'NOC0005'; Link = 'https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0005.md' }
    ) {
        Get-RuleHelpLink -RuleId $RuleId -EditorConfigHelpLink $Link | Should -Be $Link
    }

    It 'computes the RSPEC link for Sonar rules, which have none in the editorconfig' {
        Get-RuleHelpLink -RuleId 'S9500' | Should -Be 'https://rules.sonarsource.com/csharp/RSPEC-9500/'
    }

    It 'uses the documentation link the repo uses for StyleCop, not the editorconfig one' {
        Get-RuleHelpLink -RuleId 'SA1700' -EditorConfigHelpLink 'https://dotnetanalyzers.github.io/StyleCopAnalyzers/SA1700.html' |
            Should -Be 'https://github.com/DotNetAnalyzers/StyleCopAnalyzers/blob/master/documentation/SA1700.md'
    }

    It 'computes a link for <RuleId> when the editorconfig has none' -ForEach @(
        @{ RuleId = 'CA2027'; Expected = 'https://learn.microsoft.com/dotnet/fundamentals/code-analysis/quality-rules/ca2027' }
        @{ RuleId = 'IDE0300'; Expected = 'https://learn.microsoft.com/dotnet/fundamentals/code-analysis/style-rules/ide0300' }
        @{ RuleId = 'MA0250'; Expected = 'https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0250.md' }
        @{ RuleId = 'NOC0005'; Expected = 'https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0005.md' }
        @{ RuleId = 'RS0036'; Expected = 'https://github.com/dotnet/roslyn/blob/main/src/RoslynAnalyzers/Microsoft.CodeAnalysis.BannedApiAnalyzers/BannedApiAnalyzers.Help.md' }
    ) {
        Get-RuleHelpLink -RuleId $RuleId | Should -Be $Expected
    }

    It 'returns nothing for an unknown prefix with no editorconfig link' {
        Get-RuleHelpLink -RuleId 'XY0001' | Should -BeNullOrEmpty
    }
}

Describe 'ConvertTo-TestMethodName' {
    It 'turns "<Title>" into <Expected>' -ForEach @(
        @{ Title = 'Do not use string.Empty'; Expected = 'DoNotUseStringEmpty' }
        @{ Title = '"Contains" should be used instead of "Any" for simple equality checks'; Expected = 'ContainsShouldBeUsedInsteadOfAnyForSimpleEqualityChecks' }
        @{ Title = "Use 'TimeProvider' instead of 'DateTime.UtcNow'"; Expected = 'UseTimeProviderInsteadOfDateTimeUtcNow' }
        @{ Title = 'IEqualityComparer<string> or IComparer<string> is missing'; Expected = 'IEqualityComparerStringOrIComparerStringIsMissing' }
        @{ Title = 'Do not use regions in 3rd-party code'; Expected = 'DoNotUseRegionsIn3rdPartyCode' }
    ) {
        ConvertTo-TestMethodName -Title $Title -RuleId 'XX0001' | Should -Be $Expected
    }

    It 'prefixes the rule ID when the title starts with a digit' {
        ConvertTo-TestMethodName -Title '3rd-party code must not use regions' -RuleId 'SA1700' |
            Should -Be 'SA1700_3rdPartyCodeMustNotUseRegions'
    }

    It 'falls back to the rule ID when the title has no letters or digits' {
        ConvertTo-TestMethodName -Title '' -RuleId 'S9500' | Should -Be 'ReportS9500'
    }

    It 'appends the rule ID when the name would also match an existing test method' {
        ConvertTo-TestMethodName -Title 'Use Contains' -RuleId 'S9501' -ExistingName @('UseContainsInsteadOfAny') |
            Should -Be 'UseContainsS9501'
    }

    It 'keeps the name when it only contains an existing name, since its own filter matches only itself' {
        ConvertTo-TestMethodName -Title 'Do not use string.Empty here' -RuleId 'S9502' -ExistingName @('DoNotUseStringEmpty') |
            Should -Be 'DoNotUseStringEmptyHere'
    }
}
