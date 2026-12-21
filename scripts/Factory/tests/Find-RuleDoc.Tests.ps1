BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Find-RuleDoc' {
    BeforeEach {
        $root = Join-Path $TestDrive 'tests'
        Copy-Item -Path (Join-Path $PSScriptRoot 'fixtures' 'tests-root') -Destination $root -Recurse -Force

        # Build output is gitignored, so the copy that must be skipped is written here.
        $obj = New-Item -ItemType Directory -Path (Join-Path $root 'obj' 'Debug') -Force
        Set-Content -LiteralPath (Join-Path $obj 'Generated.cs') -Value '[RuleDoc("MA0250", "copy")] public static class Copy;'
    }

    AfterEach {
        Remove-Item -LiteralPath $root -Recurse -Force
    }

    It 'finds method-level Rule docs with the test method they document' {
        $doc = @(Find-RuleDoc -Root $root | Where-Object RuleId -EQ 'MA0250')

        $doc.Count | Should -Be 1
        $doc[0].Path | Should -Be 'MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'
        $doc[0].MethodName | Should -Be 'DoNotUseConfigureAwaitFalseInAnAspNetCoreApp'
    }

    It 'reads a Rule doc whose rule ID is on the next line' {
        (Find-RuleDoc -Root $root | Where-Object RuleId -EQ 'MA0001').MethodName | Should -Be 'RequireStringComparison'
    }

    It 'finds class-level Rule docs with no method name' {
        $docs = @(Find-RuleDoc -Root $root | Where-Object Path -EQ 'UntestableRules.cs')

        ($docs | ForEach-Object { $_.RuleId }) | Should -Be @('S4792', 'CA2218')
        $docs | ForEach-Object { $_.MethodName | Should -BeNullOrEmpty }
    }

    It 'does not count a rule ID that only appears in an assertion' {
        @(Find-RuleDoc -Root $root | Where-Object RuleId -EQ 'MA0249').Count | Should -Be 0
    }
}

Describe 'Get-RuleTestFile' {
    BeforeAll {
        function New-TestFile {
            param([string] $RelativePath, [int] $Lines)

            $path = Join-Path $root $RelativePath
            New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
            Set-Content -LiteralPath $path -Value (@(1..$Lines | ForEach-Object { "// line $_" }))
        }
    }

    BeforeEach {
        $root = Join-Path $TestDrive 'layout'
        New-TestFile 'CodeAnalysisRules/CodeAnalysisRulesDesignShould.cs' 720
        New-TestFile 'CodeAnalysisRules/CodeAnalysisRulesUsageShould.cs' 1067
        New-TestFile 'CodeAnalysisRules/CodeAnalysisRulesReliabilityShould.cs' 556
        New-TestFile 'SonarAnalyzerRules/SonarAnalyzerRulesNewShould.cs' 965
        New-TestFile 'SonarAnalyzerRules/SonarAnalyzerRulesBugsShould.cs' 961
        New-TestFile 'MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs' 713
        New-TestFile 'MeziantouAnalyzers/MeziantouAnalyzers3Should.cs' 874
        New-TestFile 'CodingStandards/CodingStandardsStyleShould.cs' 1240
        New-TestFile 'CodingStandards/CodingStandardsModernSyntaxShould.cs' 710
        New-TestFile 'StyleCopAnalyzersShould.cs' 172
        New-TestFile 'NoCommentsAnalyzersShould.cs' 143
        New-TestFile 'BannedApiAnalyzersShould.cs' 975
        New-TestFile 'CodingStandardsTestBase.cs' 50
    }

    AfterEach {
        Remove-Item -LiteralPath $root -Recurse -Force
    }

    It 'puts a <RuleId> test in the smallest file of its family with room for it' -ForEach @(
        @{ RuleId = 'CA2027'; Expected = 'CodeAnalysisRules/CodeAnalysisRulesReliabilityShould.cs' }
        @{ RuleId = 'MA0249'; Expected = 'MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs' }
        @{ RuleId = 'IDE0300'; Expected = 'CodingStandards/CodingStandardsModernSyntaxShould.cs' }
        @{ RuleId = 'SA1700'; Expected = 'StyleCopAnalyzersShould.cs' }
        @{ RuleId = 'SX1310'; Expected = 'StyleCopAnalyzersShould.cs' }
        @{ RuleId = 'NOC0005'; Expected = 'NoCommentsAnalyzersShould.cs' }
    ) {
        $target = Get-RuleTestFile -RuleId $RuleId -Root $root

        $target.Path | Should -Be $Expected
        $target.IsNew | Should -BeFalse
    }

    It 'splits into a new file when every file of the family is near 1000 lines' {
        $target = Get-RuleTestFile -RuleId 'S9500' -Root $root

        $target.Path | Should -Be 'SonarAnalyzerRules/SonarAnalyzerRulesNew2Should.cs'
        $target.IsNew | Should -BeTrue
        $target.ClassName | Should -Be 'SonarAnalyzerRulesNew2Should'
        $target.Namespace | Should -Be 'Opinionated.DotNet.CodingStandards.Tests.SonarAnalyzerRules'
    }

    It 'splits a top-level family next to its file' {
        $target = Get-RuleTestFile -RuleId 'RS0036' -Root $root

        $target.Path | Should -Be 'BannedApiAnalyzersNewShould.cs'
        $target.Namespace | Should -Be 'Opinionated.DotNet.CodingStandards.Tests'
    }

    It 'counts the tests already planned in this run against the 1000-line limit' {
        $targets = @(Get-RuleTestFile -RuleId 'MA0249', 'MA0250', 'MA0251', 'MA0252', 'MA0253', 'MA0254', 'MA0255', 'MA0256', 'MA0257', 'MA0258', 'MA0259' -Root $root)

        # Core (713) and 3 (874) take tests at 40 lines each until both are full, then a split file.
        ($targets | Where-Object Path -EQ 'MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs').Count | Should -Be 7
        ($targets | Where-Object Path -EQ 'MeziantouAnalyzers/MeziantouAnalyzers3Should.cs').Count | Should -Be 3
        $targets[-1].Path | Should -Be 'MeziantouAnalyzers/MeziantouAnalyzersNewShould.cs'
        $targets[-1].IsNew | Should -BeTrue
    }

    It 'fails for a rule ID prefix with no known test family' {
        { Get-RuleTestFile -RuleId 'XY0001' -Root $root } | Should -Throw "*XY0001*"
    }
}
