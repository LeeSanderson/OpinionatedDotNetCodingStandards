using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests;

public class AnalyzerResolverShould
{
    private static readonly Version ToolingRoslynThatCannotLoadTheRoslyn59Build = new(5, 6);

    [Fact]
    public void SelectHighestRoslynFolderThatIsLoadable()
    {
        List<string> candidates =
        [
            "analyzers/dotnet/roslyn4.8/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn5.0/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn5.9/cs/Meziantou.Analyzer.dll",
        ];

        var selected = AnalyzerResolver.SelectBestRoslynVersion(candidates, ToolingRoslynThatCannotLoadTheRoslyn59Build);

        selected.ShouldBe(["analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.dll"]);
    }

    [Fact]
    public void SelectAllDllsFromTheChosenRoslynFolder()
    {
        List<string> candidates =
        [
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.CodeFixers.dll",
            "analyzers/dotnet/roslyn5.9/cs/Meziantou.Analyzer.dll",
        ];

        var selected = AnalyzerResolver.SelectBestRoslynVersion(candidates, ToolingRoslynThatCannotLoadTheRoslyn59Build);

        selected.ShouldBe([
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.CodeFixers.dll",
        ], ignoreOrder: true);
    }

    [Fact]
    public void FallBackToTheLowestFolderWhenEveryFolderIsTooNew()
    {
        List<string> candidates =
        [
            "analyzers/dotnet/roslyn5.9/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn6.0/cs/Meziantou.Analyzer.dll",
        ];

        var selected = AnalyzerResolver.SelectBestRoslynVersion(candidates, ToolingRoslynThatCannotLoadTheRoslyn59Build);

        selected.ShouldBe(["analyzers/dotnet/roslyn5.9/cs/Meziantou.Analyzer.dll"]);
    }

    [Fact]
    public void CompareRoslynFolderVersionsNumericallyNotLexically()
    {
        List<string> candidates =
        [
            "analyzers/dotnet/roslyn4.8/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn4.14/cs/Meziantou.Analyzer.dll",
        ];

        var selected = AnalyzerResolver.SelectBestRoslynVersion(candidates, new Version(4, 14));

        selected.ShouldBe(["analyzers/dotnet/roslyn4.14/cs/Meziantou.Analyzer.dll"]);
    }

    [Fact]
    public void KeepFlatAndPlatformNeutralDllsAlongsideVersionedOnes()
    {
        List<string> candidates =
        [
            "analyzers/SonarAnalyzer.CSharp.dll",
            "analyzers/dotnet/Some.Analyzer.dll",
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.dll",
            "analyzers/dotnet/roslyn5.9/cs/Meziantou.Analyzer.dll",
        ];

        var selected = AnalyzerResolver.SelectBestRoslynVersion(candidates, ToolingRoslynThatCannotLoadTheRoslyn59Build);

        selected.ShouldBe([
            "analyzers/SonarAnalyzer.CSharp.dll",
            "analyzers/dotnet/Some.Analyzer.dll",
            "analyzers/dotnet/roslyn5.6/cs/Meziantou.Analyzer.dll",
        ], ignoreOrder: true);
    }

    [Fact]
    public void ReturnUnversionedCandidatesUnchangedWhenNoRoslynFoldersExist()
    {
        List<string> candidates =
        [
            "analyzers/SonarAnalyzer.CSharp.dll",
            "analyzers/dotnet/cs/Microsoft.CodeAnalysis.NetAnalyzers.dll",
        ];

        var selected = AnalyzerResolver.SelectBestRoslynVersion(candidates, ToolingRoslynThatCannotLoadTheRoslyn59Build);

        selected.ShouldBe(candidates, ignoreOrder: true);
    }

    [Fact]
    public async Task ResolveDllsFromTheLowerCasePackageFolderNuGetExtractsTo()
    {
        var cancellationToken = TestContext.Current.CancellationToken;
        var root = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        try
        {
            var packagesFolder = Path.Combine(root, "packages");
            var expectedDll = Path.Combine(packagesFolder, "meziantou.analyzer", "3.0.357", "analyzers", "dotnet", "cs", "Meziantou.Analyzer.dll");
            Directory.CreateDirectory(Path.GetDirectoryName(expectedDll)!);
            await File.WriteAllTextAsync(expectedDll, string.Empty, cancellationToken);

            var projectPath = Path.Combine(root, "project", "Test.csproj");
            var objFolder = Path.Combine(root, "project", "obj");
            Directory.CreateDirectory(objFolder);
            var assets = $$"""
                {
                  "libraries": {
                    "Meziantou.Analyzer/3.0.357": {
                      "type": "package",
                      "path": "meziantou.analyzer/3.0.357",
                      "files": [ "analyzers/dotnet/cs/Meziantou.Analyzer.dll" ]
                    }
                  },
                  "packageFolders": { {{System.Text.Json.JsonSerializer.Serialize(packagesFolder + Path.DirectorySeparatorChar)}}: {} }
                }
                """;
            await File.WriteAllTextAsync(Path.Combine(objFolder, "project.assets.json"), assets, cancellationToken);

            var packages = await AnalyzerResolver.ResolveAsync(projectPath, Path.Combine(root, "editorconfigs"), cancellationToken);

            packages.ShouldHaveSingleItem().DllPaths.ShouldBe([expectedDll]);
        }
        finally
        {
            Directory.Delete(root, recursive: true);
        }
    }
}
