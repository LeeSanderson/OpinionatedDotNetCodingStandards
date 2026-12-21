BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
    $nuspec = Join-Path $PSScriptRoot 'fixtures' 'references' 'Package.nuspec'

    function New-Package([string] $Name, [string] $Current = '1.0.0', [string] $Latest = '1.0.1') {
        [pscustomobject]@{ Name = $Name; Current = $Current; Latest = $Latest }
    }
}

Describe 'Get-BundledAnalyzerId' {
    It 'reads the Bundled analyzers from the nuspec dependencies' {
        Get-BundledAnalyzerId -NuspecPath $nuspec | Should -Be @('Meziantou.Analyzer', 'StyleCop.Analyzers')
    }
}

Describe 'Select-BumpPath' {
    BeforeAll {
        $analyzers = 'Meziantou.Analyzer', 'StyleCop.Analyzers'
    }

    It 'picks the Analyzer bump path when any Bundled analyzer is outdated, keeping the others for the same branch' {
        $plan = Select-BumpPath -Package (New-Package 'Shouldly'), (New-Package 'meziantou.analyzer') -AnalyzerId $analyzers

        $plan.Path | Should -Be 'Analyzer'
        $plan.Analyzers.Name | Should -Be @('meziantou.analyzer')
        $plan.Others.Name | Should -Be @('Shouldly')
    }

    It 'picks the Lightweight bump path when only other packages are outdated' {
        $plan = Select-BumpPath -Package (New-Package 'Shouldly'), (New-Package 'CliWrap') -AnalyzerId $analyzers

        $plan.Path | Should -Be 'Lightweight'
        @($plan.Analyzers).Count | Should -Be 0
        $plan.Others.Name | Should -Be @('Shouldly', 'CliWrap')
    }

    It 'picks no path when nothing is outdated' {
        $plan = Select-BumpPath -Package @() -AnalyzerId $analyzers

        $plan.Path | Should -Be 'None'
    }

    It 'never moves a Bundled analyzer onto a pre-release' {
        $plan = Select-BumpPath -Package (New-Package 'StyleCop.Analyzers' '1.3.180' '1.4.0-beta.1'), (New-Package 'Shouldly') -AnalyzerId $analyzers

        $plan.Path | Should -Be 'Lightweight'
        $plan.Analyzers | Should -BeNullOrEmpty
        $plan.Others.Name | Should -Be @('Shouldly')
    }
}

Describe 'ConvertFrom-ForcePackage' {
    It 'splits Name@version' {
        $forced = ConvertFrom-ForcePackage -Value 'Shouldly@4.4.0'

        $forced.Name | Should -Be 'Shouldly'
        $forced.Version | Should -Be '4.4.0'
    }

    It 'keeps pre-release labels' {
        (ConvertFrom-ForcePackage -Value 'xunit.v3@5.0.0-pre.12').Version | Should -Be '5.0.0-pre.12'
    }

    It 'throws on a value without a version' -TestCases @(
        @{ Value = 'Shouldly' }, @{ Value = 'Shouldly@' }, @{ Value = '@4.4.0' }, @{ Value = 'Shou ldly@4.4.0' }
    ) {
        { ConvertFrom-ForcePackage -Value $Value } | Should -Throw '*Name@version*'
    }
}
