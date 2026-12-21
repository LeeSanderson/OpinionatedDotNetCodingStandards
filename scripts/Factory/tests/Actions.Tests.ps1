BeforeAll {
    . (Join-Path $PSScriptRoot '..' 'Actions.ps1')
}

Describe 'Invoke-WithFactoryGitCredential' {
    BeforeEach {
        $savedToken = $env:FACTORY_TOKEN
        $env:FACTORY_TOKEN = $null
    }

    AfterEach {
        $env:FACTORY_TOKEN = $savedToken
    }

    It 'refuses to run without FACTORY_TOKEN' {
        { Invoke-WithFactoryGitCredential { 'pushed' } } | Should -Throw '*FACTORY_TOKEN*'
    }

    It 'runs a local push with the caller''s own git credentials and adds none' {
        $result = Invoke-WithFactoryGitCredential -Local { "$env:GIT_CONFIG_COUNT|pushed" }

        $result | Should -Be '|pushed'
    }
}

Describe 'Invoke-FactoryCommit' {
    BeforeEach {
        $repository = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repository | Out-Null
        Push-Location $repository
        git init --quiet
        git config user.name 'Local Maintainer'
        git config user.email 'maintainer@example.com'
        git config commit.gpgsign false
        Set-Content -LiteralPath 'Directory.Packages.props' -Value '<Project />'
        git add --all
        $messagePath = Join-Path $TestDrive 'commit-message.txt'
        Set-Content -LiteralPath $messagePath -Value 'Bump analyzer packages for PRD #140' -NoNewline
    }

    AfterEach {
        Pop-Location
    }

    It 'commits as the Factory author' {
        Invoke-FactoryCommit -MessagePath $messagePath -AuthorName 'Opinionated Factory' -AuthorEmail 'opinionated-factory@users.noreply.github.com'

        git log -1 --format='%an <%ae>|%s' | Should -Be 'Opinionated Factory <opinionated-factory@users.noreply.github.com>|Bump analyzer packages for PRD #140'
    }

    It 'commits a local run as the git user who runs it' {
        Invoke-FactoryCommit -MessagePath $messagePath -AuthorName 'Opinionated Factory' -AuthorEmail 'opinionated-factory@users.noreply.github.com' -Local

        git log -1 --format='%an <%ae>' | Should -Be 'Local Maintainer <maintainer@example.com>'
    }

    It 'fails when git cannot commit' {
        git reset --quiet

        { Invoke-FactoryCommit -MessagePath $messagePath -AuthorName 'Opinionated Factory' -AuthorEmail 'opinionated-factory@users.noreply.github.com' } | Should -Throw '*git commit*'
    }
}
