using Opinionated.DotNet.CodingStandards.Tests.Helpers;
using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests;

public class NoCommentsAnalyzersShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    private const string DowngradeToSuggestionsGlobalConfigCopiedVerbatimIntoTheReadme = """
        is_global = true
        global_level = 1

        dotnet_diagnostic.NOC0001.severity = suggestion
        dotnet_diagnostic.NOC0002.severity = suggestion
        dotnet_diagnostic.NOC0003.severity = suggestion
        dotnet_diagnostic.NOC0004.severity = suggestion
        """;

    [Fact]
    [RuleDoc("NOC0001", "Do not use single-line comments",
        HelpLink = "https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0001.md")]
    public async Task ProhibitSingleLineComments()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;

            public static class Program
            {
                public static int Main()
                {
                    // Return success.
                    return 0;
                }
            }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("NOC0001").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("NOC0002", "Do not use multi-line comments",
        HelpLink = "https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0002.md")]
    public async Task ProhibitMultiLineComments()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;

            public static class Program
            {
                public static int Main()
                {
                    /* Return success. */
                    return 0;
                }
            }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("NOC0002").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("NOC0003", "Do not use documentation comments",
        HelpLink = "https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0003.md")]
    public async Task ProhibitDocumentationCommentsBecauseDocumentationFileGenerationIsOn()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;

            public static class Program
            {
                /// <summary>Runs the program.</summary>
                /// <returns>The exit code.</returns>
                public static int Main() => 0;
            }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("NOC0003").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("NOC0004", "Do not use Razor comments",
        HelpLink = "https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0004.md")]
    public async Task ProhibitRazorCommentsInRazorComponents()
    {
        using var project = await CreateProjectBuilderAsync(
            packageReferences: [("Microsoft.AspNetCore.Components.Web", "10.0.0")],
            sdk: "Microsoft.NET.Sdk.Razor");
        await project.AddFileAsync("Program.cs", "return;\r\n");
        await project.AddFileAsync("Hello.razor", """
            @* Greets the user. *@
            <p>Hello</p>

            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("NOC0004").ShouldBeTrue();
    }

    [Fact]
    public async Task ReportAllCommentKindsAsNotesWhenTheDowngradeSnippetIsAppliedAtTheProjectRoot()
    {
        using var project = await CreateProjectBuilderAsync(
            packageReferences: [("Microsoft.AspNetCore.Components.Web", "10.0.0")],
            sdk: "Microsoft.NET.Sdk.Razor");
        await project.AddFileAsync(".globalconfig", DowngradeToSuggestionsGlobalConfigCopiedVerbatimIntoTheReadme);
        await project.AddFileAsync("Program.cs", """
            namespace test;

            public static class Program
            {
                /// <summary>
                /// Runs the program.
                /// </summary>
                /// <param name="args">The command-line arguments.</param>
                /// <returns>The exit code.</returns>
                public static int Main(string[] args)
                {
                    // Exit with the argument count.
                    /* Exit cleanly. */
                    return args.Length;
                }
            }
            """);
        await project.AddFileAsync("Hello.razor", """
            @* Greets the user. *@
            <p>Hello</p>

            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("NOC0001").ShouldBeTrue();
        buildOutput.HasNote("NOC0002").ShouldBeTrue();
        buildOutput.HasNote("NOC0003").ShouldBeTrue();
        buildOutput.HasNote("NOC0004").ShouldBeTrue();
        buildOutput.HasError().ShouldBeFalse();
    }
}
