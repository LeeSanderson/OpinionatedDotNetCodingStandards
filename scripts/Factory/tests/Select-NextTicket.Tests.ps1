BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    # The PRD's sub-issues as `gh api repos/<repo>/issues/<PRD>/sub_issues` returns them, each with
    # the blocked_by list the implement script attaches from the dependencies API.
    $tickets = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'github' 'sub-issues.json') -Raw | ConvertFrom-Json
}

Describe 'Select-NextTicket' {
    It 'picks the lowest-numbered open Ticket that has no open blockers' {
        # 142 is lower but blocked by the open #90; 145 is blocked by open Tickets.
        (Select-NextTicket -Ticket $tickets).number | Should -Be 143
    }

    It 'skips the Tickets already tried in this run' {
        Select-NextTicket -Ticket $tickets -Exclude 143 | Should -BeNullOrEmpty
    }

    It 'picks a Ticket once every blocker is closed' {
        $unblocked = @(
            [pscustomobject]@{ number = 145; state = 'open'; blocked_by = @([pscustomobject]@{ number = 141; state = 'closed' }) }
            [pscustomobject]@{ number = 150; state = 'OPEN'; blocked_by = @() }
        )

        (Select-NextTicket -Ticket $unblocked).number | Should -Be 145
    }

    It 'returns nothing when every Ticket is closed' {
        $closed = @([pscustomobject]@{ number = 141; state = 'closed'; blocked_by = @() })

        Select-NextTicket -Ticket $closed | Should -BeNullOrEmpty
    }

    It 'treats a Ticket with no blocked_by list as unblocked' {
        $plain = @([pscustomobject]@{ number = 160; state = 'open' })

        (Select-NextTicket -Ticket $plain).number | Should -Be 160
    }
}
