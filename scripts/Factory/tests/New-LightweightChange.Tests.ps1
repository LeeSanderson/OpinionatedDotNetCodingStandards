BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $bumps = @(
        [pscustomobject]@{ Name = 'Shouldly'; Path = 'tests/Sample.Tests/Sample.Tests.csproj'; From = '4.3.0'; To = '4.4.0' }
        [pscustomobject]@{ Name = 'CliWrap'; Path = 'tests/Sample.Tests/Sample.Tests.csproj'; From = '3.12.0'; To = '3.13.0' }
    )
    $date = [datetime]::new(2026, 12, 21, 8, 30, 0, [System.DateTimeKind]::Utc)
}

Describe 'New-LightweightChange' {
    It 'names the branch and PR after the date' {
        $change = New-LightweightChange -Bump $bumps -Date $date

        $change.Branch | Should -Be 'feat/update-packages-2026-12-21'
        $change.Title | Should -Be 'Update packages 2026-12-21'
    }

    It 'lists every bump in the commit message' {
        $change = New-LightweightChange -Bump $bumps -Date $date

        $change.CommitMessage | Should -Be (@(
                'Update packages 2026-12-21'
                ''
                'Bump Shouldly from 4.3.0 to 4.4.0'
                'Bump CliWrap from 3.12.0 to 3.13.0'
            ) -join "`n")
    }

    It 'writes a PR body with a table of the bumps and the run link' {
        $change = New-LightweightChange -Bump $bumps -Date $date -RunUrl 'https://github.com/o/r/actions/runs/1'

        $change.Body | Should -Be (@(
                'Lightweight bump opened by the Factory. No PRD, no changelog entry and no Release.'
                ''
                '| Package | From | To | File |'
                '| --- | --- | --- | --- |'
                '| Shouldly | 4.3.0 | 4.4.0 | `tests/Sample.Tests/Sample.Tests.csproj` |'
                '| CliWrap | 3.12.0 | 3.13.0 | `tests/Sample.Tests/Sample.Tests.csproj` |'
                ''
                'Opened by [this Factory run](https://github.com/o/r/actions/runs/1).'
            ) -join "`n")
    }

    It 'leaves out the run link when there is no run' {
        (New-LightweightChange -Bump $bumps -Date $date).Body | Should -Not -Match 'Factory run'
    }
}
