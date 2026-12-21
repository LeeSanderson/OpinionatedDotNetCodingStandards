BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Get-PrdBranch' {
    It 'derives a resumed PRD''s branch from its number and title' {
        Get-PrdBranch -Number 140 -Title 'Update packages 2026-12-21' | Should -Be 'feat/140-update-packages-2026-12-21'
    }

    It 'matches the branch prepare pushes for the same PRD' {
        $setup = New-AnalyzerSetupCommit -Prd '140' -Analyzer @([pscustomobject]@{ Name = 'Meziantou.Analyzer'; From = '3.0.357'; To = '3.0.359' }) -Other @() -Date ([datetime]'2026-12-21T09:00:00Z')

        Get-PrdBranch -Number 140 -Title 'Update packages 2026-12-21' | Should -Be $setup.Branch
    }

    It 'refuses an issue that is not a Factory PRD' {
        { Get-PrdBranch -Number 59 -Title 'Factory: update NuGet packages workflow' } | Should -Throw '*#59*'
    }
}
