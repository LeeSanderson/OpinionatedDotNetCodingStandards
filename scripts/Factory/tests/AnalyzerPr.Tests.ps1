BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $bodies = Join-Path $PSScriptRoot 'fixtures' 'bodies'
    function Get-Expected {
        param([string] $Name)
        # Git may check the fixture out with CRLF; the builders always emit LF.
        (Get-Content -LiteralPath (Join-Path $bodies $Name) -Raw) -replace "`r`n", "`n"
    }

    # The PRD body prepare wrote (fixtures/bodies/prd.md is New-AnalyzerPrd's expected output).
    $prdBody = Get-Expected 'prd.md'
    $state = [pscustomobject]@{
        date       = '2026-12-21'
        analyzers  = @([pscustomobject]@{ name = 'Meziantou.Analyzer'; from = '3.0.357'; to = '3.0.360' })
        others     = @([pscustomobject]@{ name = 'Shouldly'; from = '4.3.0'; to = '4.4.0' })
        added      = @()
        newlyStale = @()
    }
    $changelog = "## [v1.0.4]`n`n### Changed`n`n- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.360."
    $folded = @([pscustomobject]@{ Name = 'Meziantou.Analyzer'; From = '3.0.359'; To = '3.0.360' })
}

Describe 'New-AnalyzerPr' {
    It 'closes the PRD and reuses its summary, with the packages and the changelog section' {
        $pr = New-AnalyzerPr -Prd 140 -PrdBody $prdBody -State $state -Version 'v1.0.4' -Changelog $changelog -FoldedIn @() -RunUrl 'https://github.com/o/r/actions/runs/1'

        $pr.Body | Should -Be (Get-Expected 'analyzer-pr.md')
    }

    It 'takes the PRD title and the branch prepare pushed' {
        $pr = New-AnalyzerPr -Prd 140 -PrdBody $prdBody -State $state -Version 'v1.0.4' -Changelog $changelog -FoldedIn @()

        $pr.Title | Should -Be 'Update packages 2026-12-21'
        $pr.Branch | Should -Be 'feat/140-update-packages-2026-12-21'
    }

    It 'uses a <PRD> placeholder for an Analyzer dry run, which has no PRD' {
        $pr = New-AnalyzerPr -Prd 0 -PrdBody $prdBody -State $state -Version 'v1.0.4' -Changelog $changelog -FoldedIn @()

        ($pr.Body -split "`n")[0] | Should -Be 'Closes #<PRD>'
        $pr.Branch | Should -Be 'feat/<PRD>-update-packages-2026-12-21'
        ($pr.CommitMessage -split "`n")[0] | Should -Be 'Add the v1.0.4 changelog for PRD #<PRD>'
    }

    It 'leaves out the other-packages line and the run link when there are none' {
        $only = $state.PSObject.Copy()
        $only.others = @()

        $body = (New-AnalyzerPr -Prd 140 -PrdBody $prdBody -State $only -Version 'v1.0.4' -Changelog $changelog -FoldedIn @()).Body

        $body | Should -Not -Match 'Other packages'
        $body | Should -Not -Match 'Factory run'
    }

    It 'still opens with Closes when the PRD body has no Problem Statement or Solution' {
        $body = (New-AnalyzerPr -Prd 140 -PrdBody 'Written by hand.' -State $state -Version 'v1.0.4' -Changelog $changelog -FoldedIn @()).Body

        $body | Should -Match '^Closes #140\n'
        $body | Should -Not -Match '## Solution'
    }

    It 'commits the changelog and lists what the re-check folded in' {
        (New-AnalyzerPr -Prd 140 -PrdBody $prdBody -State $state -Version 'v1.0.4' -Changelog $changelog -FoldedIn $folded).CommitMessage |
            Should -Be (@(
                    'Add the v1.0.4 changelog for PRD #140'
                    ''
                    'Bump Meziantou.Analyzer from 3.0.359 to 3.0.360'
                ) -join "`n")
    }

    It 'commits only the changelog when nothing was folded in' {
        (New-AnalyzerPr -Prd 140 -PrdBody $prdBody -State $state -Version 'v1.0.4' -Changelog $changelog -FoldedIn @()).CommitMessage |
            Should -Be 'Add the v1.0.4 changelog for PRD #140'
    }
}
