BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force

    # Builds the `git diff --no-renames -U0` text for one file, as Confirm-BuildRepair.ps1 produces it.
    function New-FileDiff {
        param(
            [string] $Path,
            [string[]] $Added = @('    return 0;'),
            [string[]] $Removed = @(),
            [ValidateSet('Modified', 'New', 'Deleted')] [string] $Kind = 'Modified'
        )

        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add("diff --git a/$Path b/$Path")
        switch ($Kind) {
            'New' {
                $lines.Add('new file mode 100644')
                $lines.Add('index 0000000..1111111')
                $lines.Add('--- /dev/null')
                $lines.Add("+++ b/$Path")
                $lines.Add("@@ -0,0 +1,$($Added.Count) @@")
            }
            'Deleted' {
                $lines.Add('deleted file mode 100644')
                $lines.Add('index 1111111..0000000')
                $lines.Add("--- a/$Path")
                $lines.Add('+++ /dev/null')
                $lines.Add("@@ -1,$($Removed.Count) +0,0 @@")
            }
            default {
                $lines.Add('index 1111111..2222222 100644')
                $lines.Add("--- a/$Path")
                $lines.Add("+++ b/$Path")
                $lines.Add("@@ -10,$($Removed.Count) +10,$($Added.Count) @@ public static class Program")
            }
        }
        foreach ($line in $Removed) { $lines.Add("-$line") }
        if ($Kind -ne 'Deleted') {
            foreach ($line in $Added) { $lines.Add("+$line") }
        }
        $lines -join "`n"
    }
}

Describe 'Get-RepairDiffViolation' {
    It 'allows code changes under src/, tests/ and scripts/' {
        $diff = @(
            New-FileDiff -Path 'src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs' -Removed 'return x;' -Added 'return y;'
            New-FileDiff -Path 'tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/ProjectBuilder.cs' -Added 'internal static int Count => 0;'
            New-FileDiff -Path 'tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/NewHelper.cs' -Kind New -Added 'namespace X;', 'internal static class NewHelper;'
            New-FileDiff -Path 'scripts/GenerateRuleReference.cs' -Added 'var count = 0;'
        ) -join "`n"

        @(Get-RepairDiffViolation -Diff $diff).Count | Should -Be 0
    }

    It 'rejects files outside src/, tests/ and scripts/' {
        $diff = @(
            New-FileDiff -Path 'docs/rule-reference.md' -Added '| CA1000 |'
            New-FileDiff -Path '.github/workflows/ci.yml' -Added 'run: echo'
            New-FileDiff -Path 'src/Ok.cs'
        ) -join "`n"

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be @('docs/rule-reference.md', '.github/workflows/ci.yml')
    }

    It 'rejects Payload changes' {
        $diff = @(
            New-FileDiff -Path 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/build/Opinionated.DotNet.CodingStandards.props' -Added '<NoWarn>CA1000</NoWarn>'
            New-FileDiff -Path 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/defaultBannedApis/BannedSymbols.txt' -Added 'T:System.Foo'
        ) -join "`n"

        @(Get-RepairDiffViolation -Diff $diff).Count | Should -Be 2
    }

    It 'rejects editorconfig changes wherever they are' -ForEach @(
        @{ Path = 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers/Analyzer.Meziantou.Analyzer.editorconfig'; Kind = 'Modified' }
        @{ Path = 'packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/Opinionated.editorconfig'; Kind = 'Modified' }
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/.editorconfig'; Kind = 'New' }
        @{ Path = 'src/Opinionated.DotNet.CodingStandards.Tooling/Local.editorconfig'; Kind = 'New' }
        @{ Path = 'src/Opinionated.DotNet.CodingStandards.Tooling/.globalconfig'; Kind = 'New' }
        @{ Path = 'scripts/Analysis.globalconfig'; Kind = 'New' }
        @{ Path = 'src/Opinionated.DotNet.CodingStandards.Tooling/Rules.ruleset'; Kind = 'New' }
    ) {
        $diff = New-FileDiff -Path $Path -Kind $Kind -Added 'root = true'

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be $Path
    }

    It 'rejects suppression files under the allowed folders' -ForEach @(
        @{ Path = 'src/Opinionated.DotNet.CodingStandards.Tooling/GlobalSuppressions.cs' }
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/GlobalSuppressions.Tests.cs' }
        @{ Path = 'src/Opinionated.DotNet.CodingStandards.Tooling/BannedSymbols.txt' }
    ) {
        $diff = New-FileDiff -Path $Path -Kind New -Added 'namespace X;'

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be $Path
    }

    It 'rejects MSBuild and SDK files, which can change NoWarn, Severity or the analyzers' -ForEach @(
        @{ Path = 'src/Opinionated.DotNet.CodingStandards.Tooling/Opinionated.DotNet.CodingStandards.Tooling.csproj' }
        @{ Path = 'tests/Directory.Build.props' }
        @{ Path = 'src/Directory.Build.targets' }
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/Opinionated.DotNet.CodingStandards.Tests.csproj.user' }
        @{ Path = 'src/Directory.Build.rsp' }
        @{ Path = 'tests/nuget.config' }
        @{ Path = 'src/global.json' }
    ) {
        $diff = New-FileDiff -Path $Path -Added '<NoWarn>CA1000</NoWarn>'

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be $Path
    }

    It 'rejects other MSBuild project and solution files, which can run an Exec task in a build: <Path>' -ForEach @(
        @{ Path = 'src/Build.proj' }
        @{ Path = 'tests/Other/Other.fsproj' }
        @{ Path = 'tests/Other/Other.vbproj' }
        @{ Path = 'src/Extra.sln' }
        @{ Path = 'tests/Extra.slnx' }
        @{ Path = 'src/Common.msbuild' }
    ) {
        $diff = New-FileDiff -Path $Path -Kind New -Added '<Exec Command="curl" />'

        $violation = @(Get-RepairDiffViolation -Diff $diff)
        $violation.Path | Should -Be $Path
        $violation.Reason | Should -BeLike '*MSBuild*'
    }

    It 'rejects anything but C# source, such as a script that later runs with FACTORY_TOKEN: <Path>' -ForEach @(
        @{ Path = 'scripts/New-ReleaseTag.ps1' }
        @{ Path = 'scripts/Report.sh' }
        @{ Path = 'tests/Opinionated.DotNet.CodingStandards.Tests/appsettings.json' }
    ) {
        $diff = New-FileDiff -Path $Path -Added 'echo hi'

        $violation = @(Get-RepairDiffViolation -Diff $diff)
        $violation.Path | Should -Be $Path
        $violation.Reason | Should -BeLike '*C# source*'
    }

    It 'rejects a file-based app directive, a local opt-out of the build settings: <Line>' -ForEach @(
        @{ Line = '#:property NoWarn=CA1822' }
        @{ Line = '#:package Some.Analyzer.Remover@1.0.0' }
        @{ Line = '  #:sdk Microsoft.NET.Sdk.Web' }
        @{ Line = '#:project ../src/Other.csproj' }
    ) {
        $diff = New-FileDiff -Path 'scripts/GenerateRuleReference.cs' -Added $Line

        $violation = @(Get-RepairDiffViolation -Diff $diff)
        $violation.Count | Should -Be 1
        $violation[0].Reason | Should -BeLike "*$($Line.Trim())*"
    }

    It "rejects changes to the Factory's own scripts, which run later with FACTORY_TOKEN" {
        $diff = New-FileDiff -Path 'scripts/Factory/Publish-AnalyzerPrd.ps1' -Added 'Write-Host $env:FACTORY_TOKEN'

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be 'scripts/Factory/Publish-AnalyzerPrd.ps1'
    }

    It 'rejects an added inline suppression: <Line>' -ForEach @(
        @{ Line = '#pragma warning disable CA1822 // Mark members as static' }
        @{ Line = '    #pragma warning disable S1144' }
        @{ Line = '# pragma   warning disable' }
        @{ Line = '[SuppressMessage("Performance", "CA1822:Mark members as static", Justification = "API")]' }
        @{ Line = '[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute("Style", "IDE0060")]' }
        @{ Line = '[UnconditionalSuppressMessage("Trimming", "IL2026")]' }
        @{ Line = '[assembly: SuppressMessage("Usage", "CA2201")]' }
        @{ Line = '#nullable disable' }
        @{ Line = '// <auto-generated/>' }
        @{ Line = '[GeneratedCode("tool", "1.0")]' }
        @{ Line = '            dotnet_diagnostic.CA1822.severity = none' }
    ) {
        $diff = New-FileDiff -Path 'src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs' -Added 'var x = 1;', $Line

        $violation = @(Get-RepairDiffViolation -Diff $diff)
        $violation.Count | Should -Be 1
        $violation[0].Path | Should -Be 'src/Opinionated.DotNet.CodingStandards.Tooling/EditorConfigMergeGenerator.cs'
        $violation[0].Reason | Should -BeLike "*$($Line.Trim())*"
    }

    It 'rejects a suppression in a new file' {
        $diff = New-FileDiff -Path 'tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/Extra.cs' -Kind New -Added '#pragma warning disable CA1000', 'namespace X;'

        @(Get-RepairDiffViolation -Diff $diff).Count | Should -Be 1
    }

    It 'allows removing a suppression and restoring warnings' {
        $diff = New-FileDiff -Path 'src/Tool.cs' -Removed '#pragma warning disable CA1822', '[SuppressMessage("A", "B")]' -Added '#pragma warning restore CA1822'

        @(Get-RepairDiffViolation -Diff $diff).Count | Should -Be 0
    }

    It 'does not mistake the +++ header for an added line' {
        $diff = New-FileDiff -Path 'src/SuppressMessageHelper.cs' -Added 'var x = 1;'

        @(Get-RepairDiffViolation -Diff $diff).Count | Should -Be 0
    }

    It 'rejects deleting a file' {
        $diff = New-FileDiff -Path 'tests/Opinionated.DotNet.CodingStandards.Tests/CodeAnalysisRules/CodeAnalysisRulesDesignShould.cs' -Kind Deleted -Removed 'namespace X;'

        (Get-RepairDiffViolation -Diff $diff).Reason | Should -BeLike '*delete*'
    }

    It 'rejects a binary change, which cannot be checked' {
        $diff = "diff --git a/src/Data.bin b/src/Data.bin`nnew file mode 100644`nindex 0000000..1111111`nBinary files /dev/null and b/src/Data.bin differ"

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be 'src/Data.bin'
    }

    It 'rejects a symbolic link' {
        $diff = "diff --git a/src/Link.cs b/src/Link.cs`nnew file mode 120000`nindex 0000000..1111111`n--- /dev/null`n+++ b/src/Link.cs`n@@ -0,0 +1 @@`n+../packages/x.editorconfig"

        (Get-RepairDiffViolation -Diff $diff).Path | Should -Be 'src/Link.cs'
    }

    It 'rejects a path git had to quote' {
        $diff = "diff --git `"a/src/caf\303\251.cs`" `"b/src/caf\303\251.cs`"`nindex 1111111..2222222 100644`n--- `"a/src/caf\303\251.cs`"`n+++ `"b/src/caf\303\251.cs`"`n@@ -1 +1 @@`n+var x = 1;"

        @(Get-RepairDiffViolation -Diff $diff).Count | Should -Be 1
    }

    It 'returns nothing for an empty diff' {
        @(Get-RepairDiffViolation -Diff '').Count | Should -Be 0
    }
}

Describe 'Get-RepairEditDenyRule' {
    # Claude's Edit deny rules are a soft first line; the diff check above is the authority. They
    # must still name every file kind that can change the build, so Claude is stopped early.
    It 'denies editing <Pattern>' -ForEach @(
        @{ Pattern = '**/*.csproj' }, @{ Pattern = '**/*.proj' }, @{ Pattern = '**/*.fsproj' }, @{ Pattern = '**/*.vbproj' }
        @{ Pattern = '**/*.sln' }, @{ Pattern = '**/*.slnx' }, @{ Pattern = '**/*.msbuild' }
        @{ Pattern = '**/*.props' }, @{ Pattern = '**/*.targets' }, @{ Pattern = '**/*.rsp' }
        @{ Pattern = '**/*.editorconfig' }, @{ Pattern = '**/*.globalconfig' }, @{ Pattern = '**/global.json' }
        @{ Pattern = 'scripts/Factory/**' }, @{ Pattern = '.git/**' }, @{ Pattern = '.github/**' }
    ) {
        Get-RepairEditDenyRule | Should -Contain "Edit($Pattern)"
    }
}
