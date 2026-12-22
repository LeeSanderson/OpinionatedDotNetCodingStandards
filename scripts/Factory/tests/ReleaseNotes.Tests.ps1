BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $changelog = @(
        '# Changelog'
        ''
        '## [Unreleased]'
        ''
        '## [v1.0.4]'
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
        ''
        '## [v1.0.3]'
        ''
        '### Changed'
        ''
        '- Bumped Meziantou.Analyzer from 3.0.344 to 3.0.357.'
        ''
    ) -join "`n"

    $notes = @(
        'SonarAnalyzer.CSharp 10.39: `S3626` no longer reports a labeled `continue` as the last statement of an inner loop as redundant.'
        'Meziantou.Analyzer 3.0.359: `MA0042` now also reports `Task.Wait`.'
    )

    $expected = @(
        '# Changelog'
        ''
        '## [Unreleased]'
        ''
        '## [v1.0.4]'
        ''
        '### Changed'
        ''
        '- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359.'
        '- Bumped SonarAnalyzer.CSharp from 10.38.0.16364 to 10.39.0.17000.'
        '- SonarAnalyzer.CSharp 10.39: `S3626` no longer reports a labeled `continue` as the last'
        '  statement of an inner loop as redundant.'
        '- Meziantou.Analyzer 3.0.359: `MA0042` now also reports `Task.Wait`.'
        ''
        '### Removed'
        ''
        '- `S9426` (cancellation tokens should be passed to "await foreach") is no longer reported'
        '  by SonarAnalyzer.CSharp 10.39.0.17000.'
        ''
        '## [v1.0.3]'
        ''
        '### Changed'
        ''
        '- Bumped Meziantou.Analyzer from 3.0.344 to 3.0.357.'
        ''
    ) -join "`n"
}

Describe 'Get-ReleaseNoteSource' {
    BeforeAll {
        $map = [pscustomobject]@{
            'SonarAnalyzer.CSharp' = @(
                'https://github.com/SonarSource/sonar-dotnet/releases/tag/{to}'
                'https://raw.githubusercontent.com/SonarSource/sonar-dotnet/master/CHANGES.md'
            )
        }
    }

    It 'fills the bump''s versions into the analyzer''s URLs and lists their hosts once' {
        $bump = [pscustomobject]@{ name = 'SonarAnalyzer.CSharp'; from = '10.38.0.16364'; to = '10.39.0.17000' }

        $source = Get-ReleaseNoteSource -Map $map -Analyzer $bump

        $source.Name | Should -Be 'SonarAnalyzer.CSharp'
        $source.From | Should -Be '10.38.0.16364'
        $source.To | Should -Be '10.39.0.17000'
        $source.Url | Should -Be @(
            'https://github.com/SonarSource/sonar-dotnet/releases/tag/10.39.0.17000'
            'https://raw.githubusercontent.com/SonarSource/sonar-dotnet/master/CHANGES.md'
        )
        $source.Domain | Should -Be @('github.com', 'raw.githubusercontent.com')
    }

    It 'refuses an analyzer the map does not know' {
        $bump = [pscustomobject]@{ name = 'Some.New.Analyzer'; from = '1.0.0'; to = '1.1.0' }

        { Get-ReleaseNoteSource -Map $map -Analyzer $bump } | Should -Throw '*Some.New.Analyzer*'
    }

    It 'has an https entry in the repo''s map for every Bundled analyzer' {
        $repoRoot = Join-Path $PSScriptRoot '..' '..' '..'
        $repoMap = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' 'release-notes-sources.json') -Raw | ConvertFrom-Json
        $nuspec = Join-Path $repoRoot 'packages' 'Opinionated.DotNet.CodingStandards' 'Opinionated.DotNet.CodingStandards.nuspec'

        foreach ($id in Get-BundledAnalyzerId -NuspecPath $nuspec) {
            $source = Get-ReleaseNoteSource -Map $repoMap -Analyzer ([pscustomobject]@{ name = $id; from = '1.0.0'; to = '1.0.1' })
            $source.Url | Should -Not -BeNullOrEmpty -Because $id
            $source.Url | Should -Match '^https://' -Because $id
        }
    }
}

Describe 'New-ReleaseNotePrompt' {
    BeforeAll {
        $source = [pscustomobject]@{
            Name   = 'Meziantou.Analyzer'
            From   = '3.0.357'
            To     = '3.0.359'
            Url    = [string[]]@('https://github.com/meziantou/Meziantou.Analyzer/releases', 'https://github.com/meziantou/Meziantou.Analyzer/compare/3.0.357...3.0.359')
            Domain = [string[]]@('github.com')
        }
        $template = "Analyzer @@ANALYZER@@ @@FROM@@ -> @@TO@@`r`nSources:`r`n@@URLS@@`r`nSkip: @@ADDED_RULES@@`r`nWrite: @@OUTPUT_FILE@@"
    }

    It 'fills the analyzer, versions, sources, Added rules and output file into the template' {
        New-ReleaseNotePrompt -Template $template -Source $source -AddedRule 'MA0249', 'MA0250' -OutputFile 'release-notes.md' |
            Should -Be (@(
                    'Analyzer Meziantou.Analyzer 3.0.357 -> 3.0.359'
                    'Sources:'
                    '- https://github.com/meziantou/Meziantou.Analyzer/releases'
                    '- https://github.com/meziantou/Meziantou.Analyzer/compare/3.0.357...3.0.359'
                    'Skip: `MA0249`, `MA0250`'
                    'Write: release-notes.md'
                ) -join "`n")
    }

    It 'says so when the bump added no rules' {
        New-ReleaseNotePrompt -Template $template -Source $source -AddedRule @() -OutputFile 'release-notes.md' |
            Should -Match 'Skip: none\n'
    }

    It 'fills every token of the repo''s release-notes template' {
        $repoTemplate = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' 'prompts' 'release-notes.md') -Raw

        $prompt = New-ReleaseNotePrompt -Template $repoTemplate -Source $source -AddedRule @() -OutputFile 'release-notes.md'

        $prompt | Should -Not -Match '@@'
        $prompt | Should -Match ([regex]::Escape('https://github.com/meziantou/Meziantou.Analyzer/compare/3.0.357...3.0.359'))
    }
}

Describe 'Add-ClaudeCoAuthor' {
    It 'ends the commit message with a Claude co-author trailer' {
        Add-ClaudeCoAuthor -Message "Add the v1.0.4 changelog for PRD #70`n`nBump Shouldly from 4.3.0 to 4.4.0" |
            Should -Be "Add the v1.0.4 changelog for PRD #70`n`nBump Shouldly from 4.3.0 to 4.4.0`n`nCo-Authored-By: Claude <noreply@anthropic.com>"
    }

    It 'adds the trailer only once' {
        $message = "Add the v1.0.4 changelog for PRD #70`n`nCo-Authored-By: Claude <noreply@anthropic.com>"

        Add-ClaudeCoAuthor -Message $message | Should -Be $message
    }
}

Describe 'Add-ReleaseNote' {
    It 'adds the notes, wrapped at 90 columns, after the version''s Bumped lines' {
        Add-ReleaseNote -Changelog $changelog -Version 'v1.0.4' -Note $notes | Should -Be $expected
    }

    It 'keeps CRLF line endings' {
        Add-ReleaseNote -Changelog ($changelog -replace "`n", "`r`n") -Version 'v1.0.4' -Note $notes |
            Should -Be ($expected -replace "`n", "`r`n")
    }

    It 'adds the notes to the changelog section on its own' {
        $section = "## [v1.0.4]`n`n### Changed`n`n- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359."

        Add-ReleaseNote -Changelog $section -Version 'v1.0.4' -Note $notes[1] |
            Should -Be "$section`n- Meziantou.Analyzer 3.0.359: ``MA0042`` now also reports ``Task.Wait``."
    }

    It 'leaves the changelog as it is when there are no notes' {
        Add-ReleaseNote -Changelog $changelog -Version 'v1.0.4' -Note @() | Should -Be $changelog
    }

    It 'refuses a version without Bumped lines under Changed' {
        { Add-ReleaseNote -Changelog $changelog -Version 'v1.0.9' -Note $notes } | Should -Throw '*v1.0.9*'
    }
}

Describe 'Read-ReleaseNote' {
    It 'returns no notes when Claude wrote no file' {
        @(Read-ReleaseNote -Path (Join-Path $TestDrive 'missing.md')).Count | Should -Be 0
    }

    It 'returns no notes when Claude found nothing and left the file empty' {
        $path = Join-Path $TestDrive 'empty.md'
        Set-Content -LiteralPath $path -Value "`n  `n" -NoNewline

        @(Read-ReleaseNote -Path $path).Count | Should -Be 0
    }

    It 'returns each bullet on one line, joining wrapped lines and dropping anything that is not a bullet' {
        $path = Join-Path $TestDrive 'notes.md'
        Set-Content -LiteralPath $path -NoNewline -Value (@(
                '### Changed'
                ''
                'Here are the notes:'
                ''
                '- SonarAnalyzer.CSharp 10.39: `S3626` no longer reports a labeled'
                '  `continue` as redundant.'
                '* Meziantou.Analyzer 3.0.359: `MA0042` now also reports `Task.Wait`.'
                '- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359.'
            ) -join "`r`n")

        Read-ReleaseNote -Path $path | Should -Be @(
            'SonarAnalyzer.CSharp 10.39: `S3626` no longer reports a labeled `continue` as redundant.'
            'Meziantou.Analyzer 3.0.359: `MA0042` now also reports `Task.Wait`.'
        )
    }
}
