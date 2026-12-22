BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $state = [pscustomobject]@{
        date       = '2026-12-21'
        analyzers  = @([pscustomobject]@{ name = 'Meziantou.Analyzer'; from = '3.0.357'; to = '3.0.359' })
        others     = @([pscustomobject]@{ name = 'Shouldly'; from = '4.3.0'; to = '4.4.0' })
        added      = @([pscustomobject]@{ id = 'MA0249'; package = 'Meziantou.Analyzer' })
        newlyStale = @()
    }
    $meziantou = [pscustomobject]@{ Name = 'Meziantou.Analyzer'; Path = 'Directory.Packages.props'; From = '3.0.359'; To = '3.0.360' }
    $sonar = [pscustomobject]@{ Name = 'SonarAnalyzer.CSharp'; Path = 'Directory.Packages.props'; From = '10.38.0.16364'; To = '10.39.0.17000' }
    $xunit = [pscustomobject]@{ Name = 'xunit.v3'; Path = 'tests/Sample.Tests/Sample.Tests.csproj'; From = '4.0.4'; To = '4.0.5' }
    $shouldly = [pscustomobject]@{ Name = 'Shouldly'; Path = 'tests/Sample.Tests/Sample.Tests.csproj'; From = '4.4.0'; To = '4.4.1' }
    $noRules = @(
        [pscustomobject]@{ EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'; Package = 'Meziantou.Analyzer'; Added = [string[]]@(); Stale = [string[]]@('MA0212') }
    )
    $newRules = @(
        [pscustomobject]@{ EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'; Package = 'Meziantou.Analyzer'; Added = [string[]]@('MA0252', 'MA0253'); Stale = [string[]]@() }
    )
}

Describe 'Get-FreshnessVerdict' {
    It 'finds nothing to do when nothing newer was published during the run' {
        (Get-FreshnessVerdict -Analyzer @() -Other @() -Update @() -Prd 140).Action | Should -Be 'Current'
    }

    It 'folds in newer packages that are not Bundled analyzers' {
        (Get-FreshnessVerdict -Analyzer @() -Other $xunit -Update @() -Prd 140).Action | Should -Be 'FoldIn'
    }

    It 'folds in a newer analyzer version whose regeneration adds no rules' {
        (Get-FreshnessVerdict -Analyzer $meziantou -Other $xunit -Update $noRules -Prd 140).Action | Should -Be 'FoldIn'
    }

    It 'fails on a newer analyzer version that adds rules, pointing to resume_prd' {
        $verdict = Get-FreshnessVerdict -Analyzer $meziantou -Other @() -Update $newRules -Prd 140

        $verdict.Action | Should -Be 'Fail'
        $verdict.AddedRule | Should -Be @('MA0252', 'MA0253')
        $verdict.Message | Should -BeLike '*Meziantou.Analyzer 3.0.359 -> 3.0.360*'
        $verdict.Message | Should -BeLike '*MA0252, MA0253*'
        $verdict.Message | Should -BeLike '*resume_prd: 140*'
        $verdict.Message | Should -BeLike '*Nothing was pushed*'
    }

    # A later run is blocked while the PRD is open, and a dispatch with resume_prd re-checks and
    # fails again until the branch is on the newer version with Tickets for its rules. Only the
    # skill's Extend step does that, so the message must send the maintainer there.
    It 'points a Fail at the Extend recovery, not at waiting for a later run' {
        $verdict = Get-FreshnessVerdict -Analyzer $meziantou -Other @() -Update $newRules -Prd 140

        $verdict.Message | Should -BeLike '*/update-nuget-packages*'
        $verdict.Message | Should -BeLike '*Extend*'
        $verdict.Message | Should -BeLike '*AGENTS.md*'
        $verdict.Message | Should -Not -BeLike '*later run*'
    }
}

Describe 'Get-StaleRuleWarning' {
    It 'warns about each newly stale rule that still has a Positive test' {
        $docs = @(
            [pscustomobject]@{ RuleId = 'MA0212'; Path = 'MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'; MethodName = 'ProhibitThing' }
            [pscustomobject]@{ RuleId = 'MA0300'; Path = 'UntestableRules.cs'; MethodName = '' }
        )
        $stale = @(
            [pscustomobject]@{ Id = 'MA0212'; Package = 'Meziantou.Analyzer' }
            [pscustomobject]@{ Id = 'MA0300'; Package = 'Meziantou.Analyzer' }
            [pscustomobject]@{ Id = 'MA0301'; Package = 'Meziantou.Analyzer' }
        )

        Get-StaleRuleWarning -NewlyStale $stale -RuleDoc $docs | Should -Be @(
            'MA0212 is no longer reported by Meziantou.Analyzer, but MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs still tests it (ProhibitThing). Move it to UntestableRules.cs by hand.'
        )
    }

    It 'returns nothing when no stale rule has a Positive test' {
        @(Get-StaleRuleWarning -NewlyStale @() -RuleDoc @()).Count | Should -Be 0
    }
}

Describe 'Merge-FactoryState' {
    It 'moves a folded-in analyzer''s target version and keeps the version it started from' {
        $merged = Merge-FactoryState -State $state -Analyzer $meziantou -Other @() -NewlyStale @()

        $merged.analyzers.Count | Should -Be 1
        $merged.analyzers[0].from | Should -Be '3.0.357'
        $merged.analyzers[0].to | Should -Be '3.0.360'
    }

    It 'adds an analyzer that was not part of the bump yet' {
        $merged = Merge-FactoryState -State $state -Analyzer $sonar -Other @() -NewlyStale @()

        ($merged.analyzers | ForEach-Object { "$($_.name) $($_.from) $($_.to)" }) |
            Should -Be @('Meziantou.Analyzer 3.0.357 3.0.359', 'SonarAnalyzer.CSharp 10.38.0.16364 10.39.0.17000')
    }

    It 'keeps packages that are not Bundled analyzers out of the analyzers' {
        $merged = Merge-FactoryState -State $state -Analyzer @() -Other $xunit, $shouldly -NewlyStale @()

        ($merged.analyzers | ForEach-Object { $_.name }) | Should -Be @('Meziantou.Analyzer')
        ($merged.others | ForEach-Object { "$($_.name) $($_.from) $($_.to)" }) | Should -Be @('Shouldly 4.3.0 4.4.1', 'xunit.v3 4.0.4 4.0.5')
    }

    It 'adds rules made stale by a folded-in version once' {
        $stale = @(
            [pscustomobject]@{ Id = 'MA0212'; Package = 'Meziantou.Analyzer'; EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig' }
        )
        $already = Merge-FactoryState -State $state -Analyzer @() -Other @() -NewlyStale $stale

        $merged = Merge-FactoryState -State $already -Analyzer $meziantou -Other @() -NewlyStale $stale

        ($merged.newlyStale | ForEach-Object { "$($_.id) $($_.package)" }) | Should -Be @('MA0212 Meziantou.Analyzer')
    }

    It 'keeps the date and Added rules' {
        $merged = Merge-FactoryState -State $state -Analyzer $meziantou -Other $xunit -NewlyStale @()

        $merged.date | Should -Be '2026-12-21'
        $merged.added[0].id | Should -Be 'MA0249'
    }

    It 'keeps empty lists empty when nothing newer was published (an Analyzer bump with no other packages)' {
        $analyzerOnly = Read-FactoryState -Body '<!-- factory-state: {"date":"2026-12-22","analyzers":[{"name":"Meziantou.Analyzer","from":"3.0.357","to":"3.0.359"}],"others":[],"added":[],"newlyStale":[]} -->'

        $merged = Merge-FactoryState -State $analyzerOnly -Analyzer @() -Other @() -NewlyStale @()

        ($merged.analyzers | ForEach-Object { "$($_.name) $($_.from) $($_.to)" }) | Should -Be @('Meziantou.Analyzer 3.0.357 3.0.359')
        @($merged.others).Count | Should -Be 0
        @($merged.added).Count | Should -Be 0
    }
}
