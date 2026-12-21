BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Update-AnalyzerVersion' {
    BeforeEach {
        $root = Join-Path $TestDrive 'repo'
        Copy-Item -Path (Join-Path $PSScriptRoot 'fixtures' 'references' 'repo') -Destination $root -Recurse -Force

        # The real nuspec has a UTF-8 BOM and tab indents; git may not keep the BOM, so it is added here.
        $nuspec = Join-Path $root 'Package.nuspec'
        $text = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures' 'references' 'Package.nuspec'))
        [System.IO.File]::WriteAllText($nuspec, $text, [System.Text.UTF8Encoding]::new($true))
    }

    AfterEach {
        Remove-Item -LiteralPath $root -Recurse -Force
    }

    It 'moves the props reference and the nuspec dependency to the new version together' {
        $result = Update-AnalyzerVersion -Name 'Meziantou.Analyzer' -Version '3.0.359' -Root $root -NuspecPath $nuspec

        $result.From | Should -Be '3.0.357'
        $result.To | Should -Be '3.0.359'
        $result.Path | Should -Be 'Directory.Packages.props'
        Get-Content (Join-Path $root 'Directory.Packages.props') | Should -Contain '    <PackageReference Include="Meziantou.Analyzer" version="3.0.359">'
        Get-Content $nuspec | Should -Contain "`t`t`t<dependency id=`"Meziantou.Analyzer`" version=`"3.0.359`" />"
    }

    It 'leaves the other dependencies and the nuspec BOM alone' {
        Update-AnalyzerVersion -Name 'Meziantou.Analyzer' -Version '3.0.359' -Root $root -NuspecPath $nuspec | Out-Null

        $bytes = [System.IO.File]::ReadAllBytes($nuspec)
        $bytes[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)
        Get-Content $nuspec | Should -Contain "`t`t`t<dependency id=`"StyleCop.Analyzers`" version=`"1.3.180`" />"
    }

    It 'changes nothing when the nuspec does not list the package' {
        Set-Content -LiteralPath (Join-Path $root 'Directory.Packages.props') -Value '<Project><ItemGroup><PackageReference Include="Only.In.Props" version="1.0.0" /></ItemGroup></Project>'

        { Update-AnalyzerVersion -Name 'Only.In.Props' -Version '1.1.0' -Root $root -NuspecPath $nuspec } |
            Should -Throw '*nuspec*'
        Get-Content (Join-Path $root 'Directory.Packages.props') -Raw | Should -Match 'version="1.0.0"'
    }

    It 'changes nothing when the props and nuspec versions already disagree' {
        $drifted = [System.IO.File]::ReadAllText($nuspec).Replace('"StyleCop.Analyzers" version="1.3.180"', '"StyleCop.Analyzers" version="1.3.179"')
        [System.IO.File]::WriteAllText($nuspec, $drifted, [System.Text.UTF8Encoding]::new($true))

        { Update-AnalyzerVersion -Name 'StyleCop.Analyzers' -Version '1.3.200' -Root $root -NuspecPath $nuspec } |
            Should -Throw '*1.3.179*1.3.180*'
        Get-Content (Join-Path $root 'Directory.Packages.props') -Raw | Should -Match 'StyleCop.Analyzers" version="1.3.180"'
    }
}
