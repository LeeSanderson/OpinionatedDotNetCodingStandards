BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
    $jobs = (Get-Content (Join-Path $PSScriptRoot 'fixtures' 'github' 'run-jobs.json') -Raw | ConvertFrom-Json).jobs
    $runUrl = 'https://github.com/o/r/actions/runs/1'
}

Describe 'New-FailureComment' {
    It 'names the failing job and step and links to the job and the run' {
        New-FailureComment -Job $jobs -RunUrl $runUrl | Should -Be (@(
                'The Factory run failed in job `await-merge`, step `Wait for the PR to merge`.'
                ''
                'See [the failing job](https://github.com/o/r/actions/runs/1/job/12) in [this Factory run](https://github.com/o/r/actions/runs/1).'
                'The Factory does not retry. Fix the cause, then re-run the workflow or finish by hand.'
            ) -join "`n")
    }

    It 'falls back to the run link when no job reports a failure' {
        $jobs = @($jobs | Where-Object name -NE 'await-merge')

        New-FailureComment -Job $jobs -RunUrl $runUrl | Should -BeLike 'The Factory run failed. See*(https://github.com/o/r/actions/runs/1)*'
    }

    It 'names a cancelled job, which is how a timeout shows up' {
        $cancelled = @([pscustomobject]@{ name = 'await-merge'; conclusion = 'cancelled'; html_url = 'https://j'; steps = @() })

        New-FailureComment -Job $cancelled -RunUrl $runUrl | Should -Match '^The Factory run failed in job `await-merge`\.\n'
    }
}
