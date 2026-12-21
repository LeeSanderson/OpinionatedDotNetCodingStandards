using Opinionated.DotNet.CodingStandards.Tests.Helpers;
using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests.MeziantouAnalyzers;

public class MeziantouAnalyzersCoreShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    [Fact]
    [RuleDoc("MA0250", "Do not use \"ConfigureAwait(false)\" in an ASP.NET Core app",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0250.md")]
    public async Task DoNotUseConfigureAwaitFalseInAnAspNetCoreApp()
    {
        using var project = await CreateProjectBuilderAsync();
        var buildOutput = await project.BuildAndGetOutputAsync();
        buildOutput.HasError("MA0250").ShouldBeTrue();
        buildOutput.HasError("MA0249").ShouldBeFalse();
    }

    [Fact]
    [RuleDoc(
        "MA0001", "StringComparison is missing")]
    public async Task RequireStringComparison()
    {
        using var project = await CreateProjectBuilderAsync();
        var buildOutput = await project.BuildAndGetOutputAsync();
        buildOutput.HasError("MA0001").ShouldBeTrue();
    }
}
