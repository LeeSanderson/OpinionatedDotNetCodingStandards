using Opinionated.DotNet.CodingStandards.Tests.Helpers;
using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests.CodeAnalysisRules;

public class CodeAnalysisRulesUsageModernShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    private const string CompilerFeatureThatAllowsHashColonDirectivesInANormalProject = "FileBasedProgram";
    private const string AnalyzerOnlyInspectsTheFileAtThisPath = "$([System.IO.Path]::Combine($(MSBuildProjectDirectory), 'Program.cs'))";

    [Fact]
    [RuleDoc("CA2266", "File-based program entry point should start with '#!'",
        HelpLink = "https://learn.microsoft.com/dotnet/fundamentals/code-analysis/quality-rules/ca2266")]
    public async Task RequireShebangInFileBasedProgramEntryPointUsingIncludeDirective()
    {
        using var project = await CreateProjectBuilderAsync(properties:
        [
            ("Features", CompilerFeatureThatAllowsHashColonDirectivesInANormalProject),
            ("EntryPointFilePath", AnalyzerOnlyInspectsTheFileAtThisPath),
        ]);
        await project.AddFileAsync(
            "Program.cs",
            """
            #:include Helpers.cs
            namespace test;
            public static class Program
            {
                public static int Main() => 0;
            }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("CA2266").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("CA2267", "Quote whitespace in file-based program directive values",
        HelpLink = "https://learn.microsoft.com/dotnet/fundamentals/code-analysis/quality-rules/ca2267")]
    public async Task QuoteWhitespaceInFileBasedProgramDirectives()
    {
        using var project = await CreateProjectBuilderAsync(properties: [("Features", CompilerFeatureThatAllowsHashColonDirectivesInANormalProject)]);
        await project.AddFileAsync(
            "Program.cs",
            """
            #:property Description=Hello World
            namespace test;
            public static class Program
            {
                public static int Main() => 0;
            }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("CA2267").ShouldBeTrue();
    }
}
