BeforeAll {
    $workflow = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' '..' '..' '.github' 'workflows' 'update-nuget-packages.yml') -Raw

    # The text of one job, from its key to the next job's key, without comment lines.
    function Get-Job([string] $Name) {
        $match = [regex]::Match($workflow, "(?ms)^  $([regex]::Escape($Name)):\r?\n.*?(?=^  [\w-]+:\r?\n|\z)")
        if (-not $match.Success) { throw "The workflow has no '$Name' job." }
        $match.Value -replace '(?m)^\s*#.*\r?\n', ''
    }
}

# ADR 0001 / #71: a job that holds FACTORY_TOKEN must not run code that Claude may have written as
# the runner user, since a process left behind could read the token from a later step.
Describe 'The Factory workflow' {
    It 'keeps FACTORY_TOKEN out of open-pr, which runs repo code after Claude steps' {
        Get-Job 'open-pr' | Should -Not -Match 'FACTORY_TOKEN'
    }

    It 'publishes from a job that sets up no .NET and runs no dotnet' {
        $job = Get-Job 'publish-pr'

        $job | Should -Match 'secrets\.FACTORY_TOKEN'
        $job | Should -Not -Match '\bdotnet\b'
    }

    It 'runs publish-pr''s scripts from the workflow''s own commit, not the branch checkout' {
        $job = Get-Job 'publish-pr'
        $scripts = @([regex]::Matches($job, '\S*scripts/Factory/\S+\.ps1') | ForEach-Object Value)

        $job | Should -Match 'ref: \$\{\{ github\.sha \}\}'
        $scripts | Should -Not -BeNullOrEmpty
        $scripts | Where-Object { -not $_.StartsWith('../trusted/') } | Should -BeNullOrEmpty
    }

    # A cancelled run must not leave a half-made PR behind (see the workflow's concurrency).
    It 'never publishes after the run is cancelled' {
        Get-Job 'publish-pr' | Should -Match '(?m)^    if: .*!cancelled\(\)'
    }

    # release_version with dry_run runs the release checks alone; the tag must never be pushed then.
    It 'never tags on a dry run' {
        Get-Job 'release' | Should -Match '(?m)^    if: .*inputs\.dry_run != true'
    }

    # release_version skips detect, and with it every job that edits the repo or runs Claude.
    It 'skips detect, and so every bump job, for a release-only run' {
        Get-Job 'detect' | Should -Match '(?m)^    if: .*inputs\.release_version == '''''
        Get-Job 'release-check' | Should -Match 'inputs\.release_version \|\| needs\.open-pr\.outputs\.version'
        Get-Job 'release' | Should -Match 'inputs\.release_version \|\| needs\.open-pr\.outputs\.version'
    }

    It 'runs prepare''s publish script from the copy saved before any Claude step' {
        $job = Get-Job 'prepare'

        $job | Should -Not -Match '\./scripts/Factory/Publish-AnalyzerPrd\.ps1'
        $job.IndexOf('factory-trusted') | Should -BeLessThan $job.IndexOf('Initialize-FactorySandbox.ps1')
    }
}
