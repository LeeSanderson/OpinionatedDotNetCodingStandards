BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $fixtures = Join-Path $PSScriptRoot 'fixtures' 'changelog'
    function Get-Fixture {
        param([string] $Name)
        # Git may check the fixture out with CRLF; the builders always emit LF.
        (Get-Content -LiteralPath (Join-Path $fixtures $Name) -Raw) -replace "`r`n", "`n"
    }

    $added = @(
        [pscustomobject]@{ Id = 'MA0249'; Title = 'Do not use ConfigureAwait(false) in an ASP.NET Core app'; Severity = 'warning' }
        [pscustomobject]@{ Id = 'S9500'; Title = '"Contains" should be used instead of "Any" for simple equality checks'; Severity = 'error' }
    )
    $analyzers = @(
        [pscustomobject]@{ name = 'SonarAnalyzer.CSharp'; from = '10.38.0.16364'; to = '10.39.0.17000' }
        [pscustomobject]@{ name = 'Meziantou.Analyzer'; from = '3.0.357'; to = '3.0.359' }
    )
    $removed = @(
        [pscustomobject]@{ Id = 'S9426'; Title = 'Cancellation tokens should be passed to "await foreach"'; Package = 'SonarAnalyzer.CSharp' }
    )
}

Describe 'New-ChangelogSection' {
    It 'writes Added, Changed and Removed for the version, wrapped at 90 columns' {
        $section = New-ChangelogSection -Version 'v1.0.4' -Added $added -Analyzer $analyzers -Removed $removed

        $section | Should -Be (@(
                '## [v1.0.4]'
                ''
                '### Added'
                ''
                '- `MA0249` (do not use ConfigureAwait(false) in an ASP.NET Core app) is enforced as a'
                '  **warning**.'
                '- `S9500` ("Contains" should be used instead of "Any" for simple equality checks) is'
                '  enforced as an **error**.'
                ''
                '### Changed'
                ''
                '- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359.'
                '- Bumped SonarAnalyzer.CSharp from 10.38.0.16364 to 10.39.0.17000.'
                ''
                '### Removed'
                ''
                '- `S9426` (cancellation tokens should be passed to "await foreach") is no longer reported'
                '  by SonarAnalyzer.CSharp 10.39.0.17000.'
            ) -join "`n")
    }

    It 'omits Removed when no rule became stale' {
        $section = New-ChangelogSection -Version 'v1.0.4' -Added $added -Analyzer $analyzers -Removed @()

        $section | Should -Not -Match '### Removed'
        $section | Should -Match '(?s)### Changed\n\n- Bumped Meziantou\.Analyzer from 3\.0\.357 to 3\.0\.359\.\n- Bumped SonarAnalyzer\.CSharp from 10\.38\.0\.16364 to 10\.39\.0\.17000\.$'
    }

    It 'omits Added when the bump added no rules' {
        $section = New-ChangelogSection -Version 'v1.0.4' -Added @() -Analyzer $analyzers -Removed @()

        $section | Should -Be (@(
                '## [v1.0.4]'
                ''
                '### Changed'
                ''
                '- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359.'
                '- Bumped SonarAnalyzer.CSharp from 10.38.0.16364 to 10.39.0.17000.'
            ) -join "`n")
    }

    It 'keeps a title that starts with an acronym as it is' {
        $rule = [pscustomobject]@{ Id = 'S1075'; Title = 'URIs should not be hardcoded'; Severity = 'warning' }

        New-ChangelogSection -Version 'v1.0.4' -Added $rule -Analyzer $analyzers -Removed @() |
            Should -Match ([regex]::Escape('- `S1075` (URIs should not be hardcoded) is enforced as a **warning**.'))
    }

    It 'names a stale rule''s package without a version when the package was not bumped' {
        $rule = [pscustomobject]@{ Id = 'SA1000'; Title = 'Keywords should be spaced correctly'; Package = 'StyleCop.Analyzers' }

        New-ChangelogSection -Version 'v1.0.4' -Added @() -Analyzer $analyzers -Removed $rule |
            Should -Match ([regex]::Escape("- ``SA1000`` (keywords should be spaced correctly) is no longer reported by`n  StyleCop.Analyzers."))
    }
}

Describe 'Add-ChangelogSection' {
    It 'inserts the section below an empty Unreleased heading' {
        $section = New-ChangelogSection -Version 'v1.0.4' -Added $added -Analyzer $analyzers -Removed $removed

        Add-ChangelogSection -Changelog (Get-Fixture 'before.md') -Section $section | Should -Be (Get-Fixture 'after.md')
    }

    It 'keeps CRLF line endings when the changelog has them' {
        $section = New-ChangelogSection -Version 'v1.0.4' -Added $added -Analyzer $analyzers -Removed $removed

        $updated = Add-ChangelogSection -Changelog ((Get-Fixture 'before.md') -replace "`n", "`r`n") -Section $section

        $updated | Should -Be ((Get-Fixture 'after.md') -replace "`n", "`r`n")
    }

    It 'refuses a changelog that already has the version' {
        $section = New-ChangelogSection -Version 'v1.0.3' -Added @() -Analyzer $analyzers -Removed @()

        { Add-ChangelogSection -Changelog (Get-Fixture 'before.md') -Section $section } | Should -Throw '*already has*v1.0.3*'
    }

    It 'refuses a changelog without an Unreleased heading' {
        $section = New-ChangelogSection -Version 'v1.0.4' -Added @() -Analyzer $analyzers -Removed @()

        { Add-ChangelogSection -Changelog "# Changelog`n`n## [v1.0.3]`n" -Section $section } | Should -Throw '*Unreleased*'
    }
}
