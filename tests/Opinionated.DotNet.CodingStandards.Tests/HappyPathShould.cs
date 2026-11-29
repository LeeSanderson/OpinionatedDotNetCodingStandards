using Opinionated.DotNet.CodingStandards.Tests.Helpers;
using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests;

public class HappyPathShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    [Fact]
    public async Task ProduceZeroDiagnosticsForFullyCompliantCode()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", "return;\r\n");
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.AllResults().ShouldBeEmpty();
    }

    [Fact]
    public async Task CompileRazorComponentWhenUsingRazorSdk()
    {
        using var project = await CreateProjectBuilderAsync(
            packageReferences: [("Microsoft.AspNetCore.Components.Web", "10.0.0")],
            sdk: "Microsoft.NET.Sdk.Razor");
        await project.AddFileAsync("Program.cs", "return;\r\n");
        await project.AddFileAsync("Hello.razor", "<p>Hello</p>\r\n");
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError().ShouldBeFalse();
    }
}
