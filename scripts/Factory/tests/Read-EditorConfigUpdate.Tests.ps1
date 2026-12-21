BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $outputPath = Join-Path $PSScriptRoot 'fixtures' 'editorconfig' 'update-output.txt'
}

Describe 'Read-EditorConfigUpdate' {
    It 'returns one entry per editorconfig, mapped to its package' {
        $updates = @(Read-EditorConfigUpdate -Text (Get-Content -LiteralPath $outputPath -Raw))

        $updates.Count | Should -Be 6
        $updates[0].EditorConfig | Should -Be 'Analyzer.Meziantou.Analyzer.editorconfig'
        $updates[0].Package | Should -Be 'Meziantou.Analyzer'
        $updates[5].Package | Should -Be 'StyleCop.Analyzers'
    }

    It 'reads the Added and Stale rule IDs' {
        $updates = @(Read-EditorConfigUpdate -Text (Get-Content -LiteralPath $outputPath -Raw))

        $updates[0].Added | Should -Be @('MA0249', 'MA0250')
        $updates[0].Stale | Should -Be @('MA0165', 'MA0212')
        $updates[2].Added | Should -Be @('CA2027')
    }

    It 'reads (none) as an empty list' {
        $bannedApi = @(Read-EditorConfigUpdate -Text (Get-Content -LiteralPath $outputPath -Raw))[1]

        @($bannedApi.Added).Count | Should -Be 0
        @($bannedApi.Stale).Count | Should -Be 0
    }

    It 'accepts Windows line endings' {
        $text = (Get-Content -LiteralPath $outputPath -Raw) -replace "`r?`n", "`r`n"

        @(Read-EditorConfigUpdate -Text $text)[4].Added | Should -Be @('S9500')
    }

    It 'fails rather than report nothing when the output has no editorconfig blocks' {
        { Read-EditorConfigUpdate -Text 'No analyzer packages resolved. Is the project restored?' } |
            Should -Throw '*no editorconfig blocks*'
    }

    It 'fails when a block is missing its Added or Stale line' {
        { Read-EditorConfigUpdate -Text "Analyzer.Meziantou.Analyzer.editorconfig:`n  Written.`n" } |
            Should -Throw '*Analyzer.Meziantou.Analyzer.editorconfig*'
    }
}

Describe 'Get-NewlyStaleRule' {
    It 'returns only the Stale rules that were not stale before the bump' {
        $before = @(
            [pscustomobject]@{ EditorConfig = 'Analyzer.SonarAnalyzer.CSharp.editorconfig'; Package = 'SonarAnalyzer.CSharp'; Added = @(); Stale = @('S4792') }
            [pscustomobject]@{ EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'; Package = 'Meziantou.Analyzer'; Added = @(); Stale = @('MA0165', 'MA0212') }
        )
        $after = @(Read-EditorConfigUpdate -Text (Get-Content -LiteralPath $outputPath -Raw))

        $stale = @(Get-NewlyStaleRule -Before $before -After $after)

        $stale.Count | Should -Be 4
        ($stale | ForEach-Object { $_.Id }) | Should -Be @('CA1047', 'CA2218', 'CA2224', 'S9426')
        $stale[3].Package | Should -Be 'SonarAnalyzer.CSharp'
    }
}
