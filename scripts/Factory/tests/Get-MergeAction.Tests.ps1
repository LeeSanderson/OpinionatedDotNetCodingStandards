BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
    $cases = Get-Content (Join-Path $PSScriptRoot 'fixtures' 'github' 'pr-view.json') -Raw | ConvertFrom-Json
}

Describe 'Get-MergeAction' {
    It 'confirms a merged PR' {
        (Get-MergeAction -PullRequest $cases.merged).Action | Should -Be 'Merged'
    }

    It 'fails when the PR was closed without merging' {
        $result = Get-MergeAction -PullRequest $cases.closed

        $result.Action | Should -Be 'Fail'
        $result.Reason | Should -BeLike '*closed without merging*'
    }

    It 'waits while checks are running' {
        (Get-MergeAction -PullRequest $cases.running).Action | Should -Be 'Wait'
    }

    It 'waits for auto-merge once the checks pass, ignoring skipped checks' {
        (Get-MergeAction -PullRequest $cases.skipped).Action | Should -Be 'Wait'
    }

    It 'fails as soon as a check fails, naming the check' {
        $result = Get-MergeAction -PullRequest $cases.failed

        $result.Action | Should -Be 'Fail'
        $result.Reason | Should -BeLike "*'build'*FAILURE*"
    }

    It 'fails on a failed commit status' {
        $result = Get-MergeAction -PullRequest $cases.statusError

        $result.Action | Should -Be 'Fail'
        $result.Reason | Should -BeLike "*'license/cla'*ERROR*"
    }

    It 'updates the branch the first time the PR is behind' {
        (Get-MergeAction -PullRequest $cases.behindDone).Action | Should -Be 'UpdateBranch'
    }

    It 'waits for the new checks after the one branch update' {
        (Get-MergeAction -PullRequest $cases.behindRunning -BranchUpdated).Action | Should -Be 'Wait'
    }

    It 'fails, without a second update, when the PR is behind again after the checks finish' {
        $result = Get-MergeAction -PullRequest $cases.behindDone -BranchUpdated

        $result.Action | Should -Be 'Fail'
        $result.Reason | Should -BeLike '*behind*already updated once*'
    }

    It 'fails when the PR has merge conflicts' {
        $result = Get-MergeAction -PullRequest $cases.dirty

        $result.Action | Should -Be 'Fail'
        $result.Reason | Should -BeLike '*conflict*'
    }
}
