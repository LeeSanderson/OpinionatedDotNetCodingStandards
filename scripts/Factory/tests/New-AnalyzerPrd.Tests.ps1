BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $bodies = Join-Path $PSScriptRoot 'fixtures' 'bodies'
    function Get-Expected {
        param([string] $Name)
        # Git may check the fixture out with CRLF; the builders always emit LF.
        (Get-Content -LiteralPath (Join-Path $bodies $Name) -Raw) -replace "`r`n", "`n"
    }

    $date = [datetime]::new(2026, 12, 21, 8, 30, 0, [System.DateTimeKind]::Utc)
    $analyzers = @(
        [pscustomobject]@{ Name = 'Meziantou.Analyzer'; Path = 'Directory.Packages.props'; From = '3.0.357'; To = '3.0.359' }
        [pscustomobject]@{ Name = 'SonarAnalyzer.CSharp'; Path = 'Directory.Packages.props'; From = '10.38.0.16364'; To = '10.39.0.17000' }
    )
    $others = @(
        [pscustomobject]@{ Name = 'Shouldly'; Path = 'tests/Sample.Tests/Sample.Tests.csproj'; From = '4.3.0'; To = '4.4.0' }
    )
    $rules = @(
        [pscustomobject]@{ RuleId = 'MA0249'; Package = 'Meziantou.Analyzer'; EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'; HasRuleDoc = $false }
        [pscustomobject]@{ RuleId = 'MA0250'; Package = 'Meziantou.Analyzer'; EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'; HasRuleDoc = $true }
        [pscustomobject]@{ RuleId = 'S9500'; Package = 'SonarAnalyzer.CSharp'; EditorConfig = 'Analyzer.SonarAnalyzer.CSharp.editorconfig'; HasRuleDoc = $false }
    )
    $stale = @(
        [pscustomobject]@{ Id = 'S9426'; Package = 'SonarAnalyzer.CSharp'; EditorConfig = 'Analyzer.SonarAnalyzer.CSharp.editorconfig' }
    )
    $ticketRule = [pscustomobject]@{
        RuleId       = 'MA0251'
        Package      = 'Meziantou.Analyzer'
        EditorConfig = 'Analyzer.Meziantou.Analyzer.editorconfig'
        Title        = 'Do not use "ConfigureAwait(false)" in an ASP.NET Core app'
        HelpLink     = 'https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0251.md'
        Severity     = 'warning'
        HasRuleDoc   = $false
        TargetFile   = 'tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'
        IsNewFile    = $false
        ClassName    = 'MeziantouAnalyzersCoreShould'
        Namespace    = 'Opinionated.DotNet.CodingStandards.Tests.MeziantouAnalyzers'
        MethodName   = 'DoNotUseConfigureAwaitFalseInAnASPNETCoreApp'
    }
}

Describe 'New-AnalyzerPrd' {
    It 'titles the PRD after the date' {
        (New-AnalyzerPrd -Analyzer $analyzers -Other $others -Rule $rules -NewlyStale $stale -Date $date).Title |
            Should -Be 'Update packages 2026-12-21'
    }

    It 'writes the PRD body with the Updated Packages and Newly Discovered Rules tables and the Factory state' {
        $prd = New-AnalyzerPrd -Analyzer $analyzers -Other $others -Rule $rules -NewlyStale $stale -Date $date -RunUrl 'https://github.com/o/r/actions/runs/1'

        $prd.Body | Should -Be (Get-Expected 'prd.md')
    }

    It 'leaves out the other-packages line and the run link when there are none' {
        $body = (New-AnalyzerPrd -Analyzer $analyzers -Other @() -Rule $rules -NewlyStale @() -Date $date).Body

        $body | Should -Not -Match 'Other packages bumped'
        $body | Should -Not -Match 'Factory run'
        $body | Should -Not -Match '\| Stale \|'
    }

    It 'says so when the bump discovered no rules' {
        $body = (New-AnalyzerPrd -Analyzer $analyzers -Other @() -Rule @() -NewlyStale @() -Date $date).Body

        $body | Should -Match '(?m)^\| _None_ \| \| \|$'
    }
}

Describe 'Read-FactoryState' {
    It 'reads back the state a PRD body carries' {
        $body = (New-AnalyzerPrd -Analyzer $analyzers -Other $others -Rule $rules -NewlyStale $stale -Date $date).Body

        $state = Read-FactoryState -Body $body

        $state.date | Should -Be '2026-12-21'
        $state.analyzers[1].to | Should -Be '10.39.0.17000'
        $state.others[0].name | Should -Be 'Shouldly'
        ($state.added | ForEach-Object { $_.id }) | Should -Be @('MA0249', 'MA0250', 'S9500')
        $state.newlyStale[0].id | Should -Be 'S9426'
    }

    It 'fails when the body carries no state' {
        { Read-FactoryState -Body 'A PRD written by hand.' } | Should -Throw '*factory-state*'
    }
}

Describe 'New-RuleTicket' {
    It 'titles the Ticket after the rule' {
        (New-RuleTicket -Rule $ticketRule -Prd '#140').Title | Should -Be 'Test MA0251'
    }

    It 'writes the Ticket body from the rule, with the Precondition checklist and the rule metadata' {
        (New-RuleTicket -Rule $ticketRule -Prd '#140').Body | Should -Be (Get-Expected 'rule-ticket.md')
    }

    It 'tells the implementer to create a split test file when the plan needs one' {
        $rule = $ticketRule.PSObject.Copy()
        $rule.TargetFile = 'tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersNewShould.cs'
        $rule.IsNewFile = $true
        $rule.ClassName = 'MeziantouAnalyzersNewShould'

        (New-RuleTicket -Rule $rule -Prd '#140').Body |
            Should -Match ([regex]::Escape('Create `tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersNewShould.cs` with the class `MeziantouAnalyzersNewShould` in namespace `Opinionated.DotNet.CodingStandards.Tests.MeziantouAnalyzers`'))
    }

    It 'can be read back by the implement job' {
        $metadata = Read-RuleTicket -Body (New-RuleTicket -Rule $ticketRule -Prd '#140').Body

        $metadata.ruleId | Should -Be 'MA0251'
        $metadata.title | Should -Be 'Do not use "ConfigureAwait(false)" in an ASP.NET Core app'
        $metadata.targetFile | Should -Be $ticketRule.TargetFile
        $metadata.isNewFile | Should -BeFalse
        $metadata.methodName | Should -Be 'DoNotUseConfigureAwaitFalseInAnASPNETCoreApp'
    }
}

Describe 'New-RuleReferenceTicket' {
    It 'lists every per-rule Ticket as a blocker' {
        $ticket = New-RuleReferenceTicket -Prd '#140' -Blocker '#141', '#142'

        $ticket.Title | Should -Be 'Update rule reference'
        $ticket.Body | Should -Be (Get-Expected 'rule-reference-ticket.md')
    }

    It 'can start immediately when there are no per-rule Tickets' {
        (New-RuleReferenceTicket -Prd '#140' -Blocker @()).Body |
            Should -Match '(?m)^## Blocked by\n\nNone — can start immediately\.$'
    }
}

Describe 'New-AnalyzerSetupCommit' {
    It 'names the branch after the PRD and the date' {
        (New-AnalyzerSetupCommit -Prd 140 -Analyzer $analyzers -Other $others -Date $date).Branch |
            Should -Be 'feat/140-update-packages-2026-12-21'
    }

    It 'lists every bump in the commit message' {
        (New-AnalyzerSetupCommit -Prd 140 -Analyzer $analyzers -Other $others -Date $date).CommitMessage | Should -Be (@(
                'Bump analyzer packages for PRD #140'
                ''
                'Bump Meziantou.Analyzer from 3.0.357 to 3.0.359'
                'Bump SonarAnalyzer.CSharp from 10.38.0.16364 to 10.39.0.17000'
                'Bump Shouldly from 4.3.0 to 4.4.0'
            ) -join "`n")
    }
}
