BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
    $runs = Get-Content (Join-Path $PSScriptRoot 'fixtures' 'github' 'release-runs.json') -Raw | ConvertFrom-Json
}

Describe 'Get-PublishAction' {
    It 'waits while release.yml has not started for the tag' {
        $result = Get-PublishAction -Run $runs -Tag 'v1.0.5'

        $result.Action | Should -Be 'Wait'
        $result.Reason | Should -Be 'release.yml has not started for v1.0.5 yet.'
    }

    It 'waits while the newest run for the tag is still running, ignoring an older failed run' {
        $result = Get-PublishAction -Run $runs -Tag 'v1.0.4'

        $result.Action | Should -Be 'Wait'
        $result.Reason | Should -Be 'release.yml is in_progress for v1.0.4.'
        $result.RunId | Should -Be 302
        $result.Url | Should -Be 'https://github.com/o/r/actions/runs/302'
    }

    It 'reports Published when the newest run for the tag succeeded' {
        $result = Get-PublishAction -Run $runs -Tag 'v1.0.3'

        $result.Action | Should -Be 'Published'
        $result.Reason | Should -Be 'release.yml published v1.0.3.'
        $result.RunId | Should -Be 290
    }

    It 'fails when the newest run for the tag did not succeed' {
        $result = Get-PublishAction -Run @($runs | Where-Object databaseId -NE 302) -Tag 'v1.0.4'

        $result.Action | Should -Be 'Fail'
        $result.Reason | Should -Be 'release.yml finished with failure for v1.0.4.'
        $result.Url | Should -Be 'https://github.com/o/r/actions/runs/301'
    }
}

Describe 'Get-FactoryReleaseTag' {
    It 'returns the next patch tag when it is the version the changelog was written for' {
        Get-FactoryReleaseTag -Tag 'v1.0.2', 'v1.0.3' -Version 'v1.0.4' | Should -Be 'v1.0.4'
    }

    It 'refuses when another tag was pushed since the changelog was written' {
        { Get-FactoryReleaseTag -Tag 'v1.0.3', 'v1.0.4' -Version 'v1.0.4' } |
            Should -Throw 'The next patch tag is v1.0.5, but the merged changelog section is for v1.0.4.*'
    }
}

Describe 'New-PublishFailureNote' {
    BeforeAll {
        $releaseJobs = (Get-Content (Join-Path $PSScriptRoot 'fixtures' 'github' 'release-run-jobs.json') -Raw | ConvertFrom-Json).jobs
    }

    It 'says the tag already exists and names the failing release.yml job and step' {
        $note = New-PublishFailureNote -Tag 'v1.0.4' -Reason 'release.yml finished with failure for v1.0.4.' -RunUrl 'https://github.com/o/r/actions/runs/301' -Job $releaseJobs

        $note | Should -Be (@(
                'The tag `v1.0.4` already exists: release.yml finished with failure for v1.0.4.'
                'It failed in job `release`, step `Push to NuGet`. See [the release.yml run](https://github.com/o/r/actions/runs/301).'
                'Do not re-run the Factory for this version. Fix the cause, then re-run the failed release.yml jobs, or delete the tag with `scripts/Remove-LastReleaseTag.ps1` and tag again by hand.'
            ) -join "`n")
    }

    It 'still says the tag exists when release.yml never started' {
        $note = New-PublishFailureNote -Tag 'v1.0.4' -Reason 'release.yml did not start for v1.0.4 within 90 minutes.'

        $note | Should -Be (@(
                'The tag `v1.0.4` already exists: release.yml did not start for v1.0.4 within 90 minutes.'
                'Do not re-run the Factory for this version. Fix the cause, then re-run the failed release.yml jobs, or delete the tag with `scripts/Remove-LastReleaseTag.ps1` and tag again by hand.'
            ) -join "`n")
    }
}

Describe 'Invoke-FactoryRelease.ps1' {
    BeforeEach {
        $savedToken = $env:FACTORY_TOKEN
        $repository = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repository | Out-Null
        Push-Location $repository
        git init --quiet
        git -c user.name=T -c user.email=t@example.com commit --quiet --allow-empty --message 'Release'
        git tag v1.0.3
        $script = Join-Path $PSScriptRoot '..' 'Invoke-FactoryRelease.ps1'
    }

    AfterEach {
        Pop-Location
        $env:FACTORY_TOKEN = $savedToken
    }

    # The release checks build and run repo code that Claude helped write.
    It 'refuses to run the release checks with FACTORY_TOKEN in the environment' {
        $env:FACTORY_TOKEN = 'factory-test-token'

        { & $script -Version 'v1.0.4' -CheckOnly } | Should -Throw '*FACTORY_TOKEN*'
    }

    It 'tags only a commit the release checks passed' {
        $env:FACTORY_TOKEN = 'factory-test-token'

        { & $script -Version 'v1.0.4' } | Should -Throw '*-CheckedCommit*'
    }
}
