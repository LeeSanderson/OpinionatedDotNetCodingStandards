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

    # ADR 0001 / #71: open-pr saves the change without FACTORY_TOKEN; publish-pr applies it on a
    # fresh checkout and pushes.
    Context 'handing the change from open-pr to publish-pr' {
        BeforeEach {
            $baseTree = (git rev-parse 'HEAD^{tree}').Trim()
            $saved = Join-Path $TestDrive 'saved'
            $save = $publish.Clone()
            $save.Remove('DryRun')
            $save.ArtifactDirectory = $saved
            $save.SavePatch = $true
            $publish.ArtifactDirectory = Join-Path $TestDrive 'published'
            $publish.PatchPath = Join-Path $saved 'changes.diff'
            $publish.BaseTree = $baseTree
        }

        It 'publishes the saved change on a clean checkout of the same tree' {
            Add-Content -LiteralPath 'CHANGELOG.md' -Value '## [v1.0.4]'
            & $script @save
            git reset --quiet --hard HEAD

            & $script @publish

            Get-Content -LiteralPath (Join-Path $TestDrive 'published' 'changes.diff') -Raw | Should -BeLike '*+## `[v1.0.4`]*'
        }

        It 'refuses to publish when the branch moved after open-pr saved the change' {
            Add-Content -LiteralPath 'CHANGELOG.md' -Value '## [v1.0.4]'
            & $script @save
            git reset --quiet --hard HEAD
            Add-Content -LiteralPath 'src/Code.cs' -Value '// pushed meanwhile'
            git -c user.name=T -c user.email=t@example.com commit --quiet --all --message 'Moved'

            { & $script @publish } | Should -Throw '*branch moved*'
        }

        # publish-pr checks again what it is about to push: the patch artifact is not trusted.
        It 'refuses a patch that changes a file outside the allow-list' {
            New-Item -ItemType Directory -Path $saved -Force | Out-Null
            Add-Content -LiteralPath 'src/Code.cs' -Value '// planted'
            git diff | Set-Content -LiteralPath $publish.PatchPath
            git reset --quiet --hard HEAD

            { & $script @publish } | Should -Throw '*open-pr allow-list*src/Code.cs*'
        }

        # An Analyzer dry run has no pushed branch: prepare's setup diff is replayed first.
        It 'replays the setup diff before applying the patch' {
            $setupDiff = Join-Path $TestDrive 'setup.diff'
            Add-Content -LiteralPath 'CHANGELOG.md' -Value '## [Unreleased]'
            git diff | Set-Content -LiteralPath $setupDiff
            git -c user.name=T -c user.email=t@example.com commit --quiet --all --message 'Setup'
            $publish.BaseTree = (git rev-parse 'HEAD^{tree}').Trim()
            Add-Content -LiteralPath 'CHANGELOG.md' -Value '## [v1.0.4]'
            & $script @save
            git reset --quiet --hard 'HEAD~1'

            & $script @publish -SetupDiffPath $setupDiff

            Get-Content -LiteralPath 'CHANGELOG.md' -Raw | Should -BeLike "*Unreleased*v1.0.4*"
        }
    }
}
