BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Measure-RuleDoc' {
    BeforeEach {
        $root = Join-Path $TestDrive 'tests'
        Copy-Item -Path (Join-Path $PSScriptRoot 'fixtures' 'tests-root') -Destination $root -Recurse -Force
    }

    AfterEach {
        Remove-Item -LiteralPath $root -Recurse -Force
    }

    It 'passes a rule with one Positive test and names its test method' {
        $result = Measure-RuleDoc -Root $root -RuleId 'MA0250'

        $result.Count | Should -Be 1
        $result.Passed | Should -BeTrue
        $result.Untestable | Should -BeFalse
        $result.MethodName | Should -Be 'DoNotUseConfigureAwaitFalseInAnAspNetCoreApp'
        $result.Path | Should -Be 'MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'
    }

    It 'passes a rule declared untestable, with no test method to run' {
        $result = Measure-RuleDoc -Root $root -RuleId 'CA2218'

        $result.Passed | Should -BeTrue
        $result.Untestable | Should -BeTrue
        $result.MethodName | Should -BeNullOrEmpty
        $result.Path | Should -Be 'UntestableRules.cs'
    }

    It 'fails a rule with no Rule doc, even when a test asserts on it' {
        $result = Measure-RuleDoc -Root $root -RuleId 'MA0249'

        $result.Count | Should -Be 0
        $result.Passed | Should -BeFalse
    }

    It 'fails a rule that is both tested and declared untestable' {
        $untestable = Join-Path $root 'UntestableRules.cs'
        $text = (Get-Content -LiteralPath $untestable -Raw) -replace 'public static class UntestableRules;', "[RuleDoc(`"MA0250`", `"copy`", Untestable = `"no`")]`npublic static class UntestableRules;"
        Set-Content -LiteralPath $untestable -Value $text

        $result = Measure-RuleDoc -Root $root -RuleId 'MA0250'

        $result.Count | Should -Be 2
        $result.Passed | Should -BeFalse
        $result.MethodName | Should -BeNullOrEmpty
    }
}
