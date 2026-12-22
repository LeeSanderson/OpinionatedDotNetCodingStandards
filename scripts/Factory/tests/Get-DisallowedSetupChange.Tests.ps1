BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Get-DisallowedSetupChange' {
    It 'allows the version files and the regenerated analyzer editorconfigs' {
        $changed = @(
            'Directory.Packages.props'
            'packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec'
            'tests/Opinionated.DotNet.CodingStandards.Tests/Opinionated.DotNet.CodingStandards.Tests.csproj'
            'src/Opinionated.DotNet.CodingStandards.Tooling/Opinionated.DotNet.CodingStandards.Tooling.csproj'
            'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers/Analyzer.Meziantou.Analyzer.editorconfig'
        )

        @(Get-DisallowedSetupChange -Path $changed).Count | Should -Be 0
    }

    It 'returns every other changed file' {
        $changed = @(
            'Directory.Packages.props'
            'docs/rule-reference.md'
            'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/Opinionated.editorconfig'
            'tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs'
        )

        Get-DisallowedSetupChange -Path $changed | Should -Be @(
            'docs/rule-reference.md'
            'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/Opinionated.editorconfig'
            'tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs'
        )
    }

    It 'accepts Windows path separators' {
        @(Get-DisallowedSetupChange -Path 'packages\Opinionated.DotNet.CodingStandards\pkgsrc\config\analyzers\Analyzer.SonarAnalyzer.CSharp.editorconfig').Count |
            Should -Be 0
    }
}

Describe 'Get-DisallowedPublishChange' {
    # open-pr commits what the freshness re-check bumped and the changelog, nothing else: the
    # release-notes Claude step ran in this job, and the commit goes on to a tag and NuGet.
    It 'allows the changelog and every file a re-check bump may change' {
        $changed = @(
            'CHANGELOG.md'
            'Directory.Packages.props'
            'packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec'
            'tests/Opinionated.DotNet.CodingStandards.Tests/Opinionated.DotNet.CodingStandards.Tests.csproj'
            'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers/Analyzer.Meziantou.Analyzer.editorconfig'
        )

        @(Get-DisallowedPublishChange -Path $changed).Count | Should -Be 0
    }

    It 'returns anything else, such as code or a workflow' {
        $changed = @('CHANGELOG.md', 'src/Opinionated.DotNet.CodingStandards.Tooling/Program.cs', '.github/workflows/release.yml', 'docs/CHANGELOG.md')

        Get-DisallowedPublishChange -Path $changed | Should -Be @(
            'src/Opinionated.DotNet.CodingStandards.Tooling/Program.cs'
            '.github/workflows/release.yml'
            'docs/CHANGELOG.md'
        )
    }
}
