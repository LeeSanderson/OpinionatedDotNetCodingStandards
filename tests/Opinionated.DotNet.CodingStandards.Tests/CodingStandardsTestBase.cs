using Opinionated.DotNet.CodingStandards.Tests.Helpers;

namespace Opinionated.DotNet.CodingStandards.Tests;

public class CodingStandardsTestBase(PackageFixture fixture, ITestOutputHelper testOutputHelper)
{
    protected PackageFixture Fixture => fixture;
    protected ITestOutputHelper TestOutputHelper => testOutputHelper;

    internal async Task<ProjectBuilder> CreateProjectBuilderAsync(
        (string Name, string Value)[]? properties = null,
        (string Name, string Version)[]? packageReferences = null,
        string[]? additionalFiles = null,
        string sdk = ProjectBuilder.DefaultSdk)
    {
        var project = new ProjectBuilder(fixture, testOutputHelper);
        await project.AddCsprojFileAsync(properties, packageReferences, additionalFiles, sdk);
        return project;
    }
}
