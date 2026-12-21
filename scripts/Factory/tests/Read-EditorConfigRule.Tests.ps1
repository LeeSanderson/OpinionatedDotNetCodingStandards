BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $analyzers = Join-Path $PSScriptRoot 'fixtures' 'editorconfig' 'analyzers'
}

Describe 'Read-EditorConfigRule' {
    It 'reads every rule block, skipping the header comments' {
        $rules = @(Read-EditorConfigRule -Path (Join-Path $analyzers 'Analyzer.Meziantou.Analyzer.editorconfig'))

        ($rules | ForEach-Object { $_.Id }) | Should -Be @('MA0001', 'MA0165', 'MA0249', 'MA0250')
    }

    It 'reads the title, help link, upstream default and curated severity' {
        $rule = Read-EditorConfigRule -Path (Join-Path $analyzers 'Analyzer.Meziantou.Analyzer.editorconfig') |
            Where-Object Id -EQ 'MA0249'

        $rule.Title | Should -Be "Use 'TimeProvider' instead of 'DateTime.UtcNow'"
        $rule.HelpLink | Should -Be 'https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0249.md'
        $rule.Enabled | Should -BeFalse
        $rule.DefaultSeverity | Should -Be 'suggestion'
        $rule.Severity | Should -Be 'warning'
    }

    It 'keeps quotes in the title' {
        $rule = Read-EditorConfigRule -Path (Join-Path $analyzers 'Analyzer.SonarAnalyzer.CSharp.editorconfig') |
            Where-Object Id -EQ 'S6617'

        $rule.Title | Should -Be '"Contains" should be used instead of "Any" for simple equality checks'
    }

    It 'returns no help link when the block has none' {
        $rule = Read-EditorConfigRule -Path (Join-Path $analyzers 'Analyzer.SonarAnalyzer.CSharp.editorconfig') |
            Where-Object Id -EQ 'S9500'

        $rule.HelpLink | Should -BeNullOrEmpty
    }

    It 'accepts Windows line endings' {
        $text = (Get-Content -LiteralPath (Join-Path $analyzers 'Analyzer.Microsoft.CodeAnalysis.NetAnalyzers.editorconfig') -Raw) -replace "`r?`n", "`r`n"
        $path = Join-Path $TestDrive 'crlf.editorconfig'
        Set-Content -LiteralPath $path -Value $text -NoNewline

        (Read-EditorConfigRule -Path $path | Where-Object Id -EQ 'CA2027').Title |
            Should -Be 'Avoid string.Format with a single argument'
    }
}
