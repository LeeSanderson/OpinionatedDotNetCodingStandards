using Opinionated.DotNet.CodingStandards.Tests.Helpers;
using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests;

public class TransitiveConsumptionShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    [Fact]
    public async Task EnforceRulesViaBuildTransitiveInAppThatOnlyProjectReferencesALibraryUsingThePackage()
    {
        using var project = new ProjectBuilder(Fixture, TestOutputHelper);

        await project.AddFileAsync("lib/lib.csproj",
            """
            <Project Sdk="Microsoft.NET.Sdk">
              <PropertyGroup>
                <TargetFramework>net$(NETCoreAppMaximumVersion)</TargetFramework>
                <Nullable>enable</Nullable>
                <ImplicitUsings>enable</ImplicitUsings>
              </PropertyGroup>
              <ItemGroup>
                <PackageReference Include="Opinionated.DotNet.CodingStandards" Version="*" />
              </ItemGroup>
            </Project>
            """);

        await project.AddFileAsync("lib/Lib.cs", string.Empty);

        await project.AddFileAsync("test.csproj",
            """
            <Project Sdk="Microsoft.NET.Sdk">
              <PropertyGroup>
                <OutputType>exe</OutputType>
                <TargetFramework>net$(NETCoreAppMaximumVersion)</TargetFramework>
                <Nullable>enable</Nullable>
                <ImplicitUsings>enable</ImplicitUsings>
                <ErrorLog>BuildOutput.sarif,version=2.1</ErrorLog>
              </PropertyGroup>
              <ItemGroup>
                <ProjectReference Include="lib/lib.csproj" />
              </ItemGroup>
            </Project>
            """);

        await project.AddFileAsync("Program.cs", "_ = System.DateTime.Now;");

        var buildOutput = await project.BuildAndGetOutputAsync();
        buildOutput.HasError("RS0030").ShouldBeTrue();
    }
}
