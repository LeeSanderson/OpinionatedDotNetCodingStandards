BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
    $fixtures = Join-Path $PSScriptRoot 'fixtures' 'github'
    $issues = Get-Content (Join-Path $fixtures 'open-issues.json') -Raw | ConvertFrom-Json
    $pullRequests = Get-Content (Join-Path $fixtures 'open-prs.json') -Raw | ConvertFrom-Json
}

Describe 'Find-OpenFactoryWork' {
    It 'finds Factory PRDs by title and prd label, and Factory PRs by branch name' {
        $work = Find-OpenFactoryWork -Issue $issues -PullRequest $pullRequests

        $work | ForEach-Object { "$($_.Kind) #$($_.Number)" } |
            Should -Be @('PRD #72', 'PR #81', 'PR #82')
    }

    It 'finds nothing when no Factory work is open' {
        $work = Find-OpenFactoryWork -Issue ($issues | Where-Object number -LE 71) -PullRequest ($pullRequests | Where-Object number -In 80, 83)

        $work | Should -BeNullOrEmpty
    }

    It 'accepts empty lists' {
        Find-OpenFactoryWork -Issue @() -PullRequest @() | Should -BeNullOrEmpty
    }
}
