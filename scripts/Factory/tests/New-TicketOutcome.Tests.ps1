BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $rule = Read-RuleTicket -Body (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'bodies' 'rule-ticket.md') -Raw)
}

Describe 'New-TicketCommitMessage' {
    It 'describes a Positive test, references the Ticket and credits Claude' {
        $message = New-TicketCommitMessage -Rule $rule -Number 143

        ($message -split "`n")[0] | Should -Be 'Test MA0251 (Do not use "ConfigureAwait(false)" in an ASP.NET Core app) (#143)'
        ($message -split "`n")[-1] | Should -Be 'Co-Authored-By: Claude <noreply@anthropic.com>'
    }

    It 'describes an Untestable rule declaration' {
        $message = New-TicketCommitMessage -Rule $rule -Number 143 -Untestable

        ($message -split "`n")[0] | Should -Be 'Declare MA0251 untestable (#143)'
    }

    It 'describes the deterministic Rule reference update without crediting Claude' {
        $message = New-TicketCommitMessage -Number 145 -RuleReference

        $message | Should -Be 'Update rule reference (#145)'
    }
}

Describe 'New-TicketFailureComment' {
    It 'names the failed check, its detail, Claude''s summary and the run' {
        $comment = New-TicketFailureComment -Check 'Ticket allow-list' -Detail 'Changed files outside the allow-list: docs/rule-reference.md' -Summary 'RESULT: GAVE UP' -RunUrl 'https://github.com/o/r/actions/runs/1'

        $comment | Should -Match 'Ticket allow-list'
        $comment | Should -Match 'docs/rule-reference.md'
        $comment | Should -Match 'RESULT: GAVE UP'
        $comment | Should -Match ([regex]::Escape('https://github.com/o/r/actions/runs/1'))
        $comment | Should -Match 'resume_prd'
    }

    It 'says so when Claude left no summary' {
        New-TicketFailureComment -Check 'Build' -Detail 'dotnet build failed.' -Summary '' -RunUrl '' | Should -Match 'no summary'
    }
}
