BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Version references' {
    BeforeEach {
        Copy-Item -Path (Join-Path $PSScriptRoot 'fixtures' 'references' 'repo') -Destination 'TestDrive:\repo' -Recurse -Force
        $root = (Get-Item 'TestDrive:\repo').FullName

        # Git normalises line endings, so the BOM + CRLF project is written byte for byte here.
        $testsProject = New-Item -ItemType Directory -Path (Join-Path $root 'tests' 'Sample.Tests') -Force
        $script:testsProjectBytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes(
            "<Project Sdk=`"Microsoft.NET.Sdk`">`r`n  <ItemGroup>`r`n    <PackageReference Include=`"Shouldly`" Version=`"4.3.0`" />`r`n    <PackageReference Include=`"xunit.v3`" Version=`"4.0.4`" />`r`n    <PackageReference Include=`"Shared.Package`" Version=`"1.0.0`" />`r`n  </ItemGroup>`r`n</Project>`r`n")
        [System.IO.File]::WriteAllBytes((Join-Path $testsProject 'Sample.Tests.csproj'), $script:testsProjectBytes)

        # Build output is gitignored, so the obj copy that must be skipped is written here.
        $obj = New-Item -ItemType Directory -Path (Join-Path $root 'src' 'Sample' 'obj') -Force
        Set-Content -Path (Join-Path $obj 'project.nuget.g.props') -Value '<Project><ItemGroup><PackageReference Include="Shouldly" Version="4.3.0" /></ItemGroup></Project>'
    }

    AfterEach {
        Remove-Item -Path 'TestDrive:\repo' -Recurse -Force
    }

    Describe 'Find-VersionReference' {
        It 'finds a reference in a .csproj, ignoring obj folders and packages that share a prefix' {
            $found = @(Find-VersionReference -Name 'Shouldly' -Root $root)

            $found.Count | Should -Be 1
            $found[0].Path | Should -Be (Join-Path 'tests' 'Sample.Tests' 'Sample.Tests.csproj')
            $found[0].Version | Should -Be '4.3.0'
        }

        It 'finds a lower-case version attribute in Directory.Packages.props' {
            $found = @(Find-VersionReference -Name 'Meziantou.Analyzer' -Root $root)

            $found.Count | Should -Be 1
            $found[0].Path | Should -Be 'Directory.Packages.props'
            $found[0].Version | Should -Be '3.0.357'
        }

        It 'matches the package id case-insensitively and in either attribute order' {
            $found = @(Find-VersionReference -Name 'microsoft.codeanalysis.csharp' -Root $root)

            $found.Count | Should -Be 1
            $found[0].Version | Should -Be '5.13.0'
        }

        It 'ignores test fixtures, which hold sample projects rather than real references' {
            $fixture = New-Item -ItemType Directory -Path (Join-Path $root 'scripts' 'Factory' 'tests' 'fixtures' 'repo') -Force
            Set-Content -Path (Join-Path $fixture 'Directory.Packages.props') -Value '<Project><ItemGroup><PackageReference Include="Meziantou.Analyzer" version="3.0.357" /></ItemGroup></Project>'

            @(Find-VersionReference -Name 'Meziantou.Analyzer' -Root $root).Count | Should -Be 1
        }

        It 'returns every reference when a package is referenced more than once' {
            @(Find-VersionReference -Name 'Shared.Package' -Root $root).Count | Should -Be 2
        }
    }

    Describe 'Update-VersionReference' {
        It 'updates a .csproj reference and leaves the rest of the file byte-for-byte alone' {
            $result = Update-VersionReference -Name 'Shouldly' -Version '4.4.0' -Root $root

            $result.From | Should -Be '4.3.0'
            $result.To | Should -Be '4.4.0'
            $result.Path | Should -Be (Join-Path 'tests' 'Sample.Tests' 'Sample.Tests.csproj')
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path $root 'tests' 'Sample.Tests' 'Sample.Tests.csproj'))
            $expected = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes(
                "<Project Sdk=`"Microsoft.NET.Sdk`">`r`n  <ItemGroup>`r`n    <PackageReference Include=`"Shouldly`" Version=`"4.4.0`" />`r`n    <PackageReference Include=`"xunit.v3`" Version=`"4.0.4`" />`r`n    <PackageReference Include=`"Shared.Package`" Version=`"1.0.0`" />`r`n  </ItemGroup>`r`n</Project>`r`n")
            $bytes | Should -Be $expected
        }

        It 'updates a reference in Directory.Packages.props' {
            Update-VersionReference -Name 'StyleCop.Analyzers' -Version '1.3.200' -Root $root | Out-Null

            Get-Content (Join-Path $root 'Directory.Packages.props') |
                Should -Contain '    <PackageReference Include="StyleCop.Analyzers" version="1.3.200" />'
        }

        It 'stops without changing anything when there is more than one reference' {
            { Update-VersionReference -Name 'Shared.Package' -Version '2.0.0' -Root $root } |
                Should -Throw '*2 version references*'

            Get-Content (Join-Path $root 'src' 'Sample' 'Sample.csproj') -Raw | Should -Match 'Shared.Package" Version="1.0.0"'
            Get-Content (Join-Path $root 'tests' 'Sample.Tests' 'Sample.Tests.csproj') -Raw | Should -Match 'Shared.Package" Version="1.0.0"'
        }

        It 'stops when there is no reference' {
            { Update-VersionReference -Name 'Not.Referenced' -Version '1.0.0' -Root $root } |
                Should -Throw '*no version reference*'
        }
    }
}
