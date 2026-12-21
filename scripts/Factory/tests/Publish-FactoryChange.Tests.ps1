Describe 'Publish-FactoryChange.ps1' {
    BeforeEach {
        $repository = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repository, (Join-Path $repository 'src') | Out-Null
        Push-Location $repository
        git init --quiet
        Set-Content -LiteralPath 'CHANGELOG.md' -Value '# Changelog'
        Set-Content -LiteralPath 'src/Code.cs' -Value 'class Code { }'
        git add --all
        git -c user.name=T -c user.email=t@example.com commit --quiet --message 'Base'

        $script = Join-Path $PSScriptRoot '..' 'Publish-FactoryChange.ps1'
        $messagePath = Join-Path $TestDrive 'message.txt'
        $bodyPath = Join-Path $TestDrive 'body.md'
        Set-Content -LiteralPath $messagePath -Value 'Add the v1.0.4 changelog'
        Set-Content -LiteralPath $bodyPath -Value 'Closes #140'
        $publish = @{
            Branch            = 'feat/140-update-packages-2026-12-21'
            Title             = 'Update packages 2026-12-21'
            CommitMessagePath = $messagePath
            BodyPath          = $bodyPath
            ArtifactDirectory = (Join-Path $TestDrive 'artifacts')
            Local             = $true
            DryRun            = $true
        }
    }

    AfterEach {
        Pop-Location
    }

    It 'publishes the changelog' {
        Add-Content -LiteralPath 'CHANGELOG.md' -Value '## [v1.0.4]'

        & $script @publish

        Get-Content -LiteralPath (Join-Path $TestDrive 'artifacts' 'changes.diff') -Raw | Should -BeLike '*CHANGELOG.md*'
    }

    # A Claude step ran earlier in the job; whatever it wrote must not ride along to a release.
    It 'refuses to commit a file outside the open-pr allow-list' {
        Add-Content -LiteralPath 'CHANGELOG.md' -Value '## [v1.0.4]'
        Add-Content -LiteralPath 'src/Code.cs' -Value '// changed'

        { & $script @publish } | Should -Throw '*open-pr allow-list*src/Code.cs*'
    }
}
