BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    $template = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' 'prompts' 'implement-ticket.md') -Raw
    $body = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'bodies' 'rule-ticket.md') -Raw
}

Describe 'New-TicketPrompt' {
    BeforeAll {
        $prompt = New-TicketPrompt -Template $template -Number 143 -Body $body
    }

    It 'fills every placeholder in the implement-ticket template' {
        $prompt | Should -Not -Match '@@[A-Z_]+@@'
    }

    It 'names the Ticket, the rule and the files Claude may change' {
        $prompt | Should -Match '#143'
        $prompt | Should -Match 'MA0251'
        $prompt | Should -Match ([regex]::Escape('tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs'))
        $prompt | Should -Match ([regex]::Escape('tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs'))
    }

    It 'includes the Ticket body without its hidden metadata' {
        $prompt | Should -Match 'Precondition checklist'
        $prompt | Should -Not -Match 'factory-rule'
    }

    It 'tells Claude to create the target file when the Ticket asks for a new split file' {
        $newFile = $body -replace '"isNewFile":false', '"isNewFile":true'

        New-TicketPrompt -Template $template -Number 143 -Body $newFile | Should -Match 'does not exist yet'
    }

    It 'refuses a Ticket that has no factory-rule metadata' {
        { New-TicketPrompt -Template $template -Number 145 -Body '## Parent' } | Should -Throw '*factory-rule*'
    }
}
