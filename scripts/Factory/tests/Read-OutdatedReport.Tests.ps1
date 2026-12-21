BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
    $fixtures = Join-Path $PSScriptRoot 'fixtures' 'outdated'
}

Describe 'Read-OutdatedReport' {
    It 'returns each outdated package once, sorted by name, across projects' {
        $packages = Read-OutdatedReport -Path (Join-Path $fixtures 'report.json')

        $packages.Name | Should -Be @('Meziantou.Analyzer', 'Microsoft.CodeAnalysis.CSharp', 'Shouldly')
        $shouldly = $packages | Where-Object Name -EQ 'Shouldly'
        $shouldly.Current | Should -Be '4.3.0'
        $shouldly.Latest | Should -Be '4.4.0'
    }

    It 'ignores the tool severity when the versions already match' {
        $packages = Read-OutdatedReport -Path (Join-Path $fixtures 'report.json')

        $packages.Name | Should -Not -Contain 'StyleCop.Analyzers'
        $packages.Name | Should -Not -Contain 'xunit.v3'
    }

    It 'returns nothing when the report is missing and the tool said everything is current' {
        $packages = Read-OutdatedReport -Path (Join-Path $fixtures 'missing.json') -ToolOutputPath (Join-Path $fixtures 'up-to-date.txt')

        @($packages).Count | Should -Be 0
    }

    It 'throws when the report is missing and the tool did not say everything is current' {
        { Read-OutdatedReport -Path (Join-Path $fixtures 'missing.json') -ToolOutputPath (Join-Path $fixtures 'crashed.txt') } |
            Should -Throw '*was not written*'
    }

    It 'throws when the report no longer looks like a dotnet-outdated report' {
        { Read-OutdatedReport -Path (Join-Path $fixtures 'unrecognised.json') } |
            Should -Throw '*schema may have changed*'
    }
}
