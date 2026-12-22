using System.Diagnostics;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Opinionated.DotNet.CodingStandards.Tooling;

public static class AnalyzerResolver
{
    private const string StyleCopEditorConfigKeepsNameOfRetiredUnstableMetapackageDependency =
        "Analyzer.StyleCop.Analyzers.Unstable.editorconfig";

    private static readonly IReadOnlyDictionary<string, string> PackageAllowMap =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["meziantou.analyzer"] = "Analyzer.Meziantou.Analyzer.editorconfig",
            ["microsoft.codeanalysis.bannedapianalyzers"] = "Analyzer.Microsoft.CodeAnalysis.BannedApiAnalyzers.editorconfig",
            ["microsoft.codeanalysis.netanalyzers"] = "Analyzer.Microsoft.CodeAnalysis.NetAnalyzers.editorconfig",
            ["nocomments.analyzers"] = "Analyzer.NoComments.Analyzers.editorconfig",
            ["sonaranalyzer.csharp"] = "Analyzer.SonarAnalyzer.CSharp.editorconfig",
            ["stylecop.analyzers"] = StyleCopEditorConfigKeepsNameOfRetiredUnstableMetapackageDependency,
        };

    public static Task<IReadOnlyList<AnalyzerPackageInfo>> ResolveAsync(
        string projectPath,
        string analyzerEditorConfigDir)
        => ResolveAsync(projectPath, analyzerEditorConfigDir, CancellationToken.None);

    public static async Task<IReadOnlyList<AnalyzerPackageInfo>> ResolveAsync(
        string projectPath,
        string analyzerEditorConfigDir,
        CancellationToken cancellationToken)
    {
        var projectDir = Path.GetDirectoryName(Path.GetFullPath(projectPath))!;
        var assetsFile = Path.Combine(projectDir, "obj", "project.assets.json");

        if (!File.Exists(assetsFile))
        {
            await RestoreProjectAsync(projectPath, cancellationToken);
        }

        var dllsByPackage = await GetAnalyzerDllsFromAssetsAsync(assetsFile, cancellationToken);

        var packages = new List<AnalyzerPackageInfo>();
        foreach (var (packageId, editorConfigFileName) in PackageAllowMap)
        {
            if (dllsByPackage.TryGetValue(packageId, out var dlls))
            {
                var editorConfigPath = Path.Combine(analyzerEditorConfigDir, editorConfigFileName);
                packages.Add(new AnalyzerPackageInfo(packageId, editorConfigPath, dlls));
            }
        }

        return packages;
    }

    private static async Task RestoreProjectAsync(string projectPath, CancellationToken cancellationToken)
    {
        var psi = new ProcessStartInfo
        {
            FileName = Environment.ProcessPath ?? "dotnet",
            Arguments = $"restore \"{projectPath}\" --nologo --verbosity:quiet",
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
        };

        using var process = Process.Start(psi)
            ?? throw new InvalidOperationException("Failed to start dotnet process.");

        await process.WaitForExitAsync(cancellationToken);
    }

    private static async Task<Dictionary<string, List<string>>> GetAnalyzerDllsFromAssetsAsync(
        string assetsFilePath,
        CancellationToken cancellationToken)
    {
        var json = await File.ReadAllTextAsync(assetsFilePath, cancellationToken);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;

        var packageFolders = ReadPackageFolders(root);
        if (packageFolders.Count == 0)
        {
            return [];
        }

        if (!root.TryGetProperty("libraries", out var libraries))
        {
            return [];
        }

        var result = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);

        foreach (var library in libraries.EnumerateObject())
        {
            var slash = library.Name.IndexOf('/');
            if (slash < 0)
            {
                continue;
            }

            var packageId = library.Name[..slash];

            if (!PackageAllowMap.ContainsKey(packageId))
            {
                continue;
            }

            if (!library.Value.TryGetProperty("files", out var files))
            {
                continue;
            }

            var candidates = CollectCsharpAnalyzerFiles(files);
            var selected = SelectBestRoslynVersion(candidates, NewestRoslynVersionThisProcessCanLoadAnalyzersFor);

            if (selected.Count == 0)
            {
                continue;
            }

            var dlls = ResolveFullDllPaths(selected, ReadNuGetPackageFolderThatMayDifferInCaseFromTheLibraryName(library.Value), packageFolders);

            if (dlls.Count > 0)
            {
                result[packageId] = dlls;
            }
        }

        return result;
    }

    private static List<string> ResolveFullDllPaths(
        IEnumerable<string> selected, string? packageFolderRelativePath, IEnumerable<string> packageFolders)
    {
        var dlls = new List<string>();
        if (string.IsNullOrEmpty(packageFolderRelativePath))
        {
            return dlls;
        }

        foreach (var relPath in selected)
        {
            var relativePart = Path.Combine(
                packageFolderRelativePath.Replace('/', Path.DirectorySeparatorChar),
                relPath.Replace('/', Path.DirectorySeparatorChar));

            var firstPackageFolderContainingDll = packageFolders
                .Select(packageFolder => Path.Combine(packageFolder, relativePart))
                .FirstOrDefault(File.Exists);
            if (firstPackageFolderContainingDll != null)
            {
                dlls.Add(firstPackageFolderContainingDll);
            }
        }

        return dlls;
    }

    private static string? ReadNuGetPackageFolderThatMayDifferInCaseFromTheLibraryName(JsonElement library)
        => library.TryGetProperty("path", out var path) ? path.GetString() : null;

    private static List<string> ReadPackageFolders(JsonElement root)
    {
        if (!root.TryGetProperty("packageFolders", out var packageFolders))
        {
            return [];
        }

        var folders = new List<string>();
        foreach (var folder in packageFolders.EnumerateObject())
        {
            folders.Add(folder.Name);
        }

        return folders;
    }

    private static readonly Regex RoslynVersionPattern = new(@"^roslyn(\d+)\.(\d+)$", RegexOptions.IgnoreCase, TimeSpan.FromSeconds(1));

    private const int SegmentCountOfAnalyzersNameDll = 2;
    private const int SegmentCountOfAnalyzersDotnetNameDll = 3;
    private const int SegmentCountOfAnalyzersDotnetCsNameDll = 4;
    private const int SegmentCountOfAnalyzersDotnetRoslynVersionCsNameDll = 5;
    private const int IndexOfSegmentAfterDotnetHoldingRoslynVersionOrCs = 2;
    private const int IndexOfCsSegmentAfterRoslynVersion = 3;

    private static List<string> CollectCsharpAnalyzerFiles(JsonElement files)
    {
        var result = new List<string>();

        foreach (var fileElement in files.EnumerateArray())
        {
            var filePath = fileElement.GetString();
            if (filePath is null
                || !filePath.EndsWith(".dll", StringComparison.OrdinalIgnoreCase)
                || filePath.EndsWith(".resources.dll", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            var parts = filePath.Split('/');
            if (parts.Length >= SegmentCountOfAnalyzersNameDll && parts[0] == "analyzers" && IsCsharpAnalyzerLayout(parts))
            {
                result.Add(filePath);
            }
        }

        return result;
    }

    private static bool IsCsharpAnalyzerLayout(string[] parts)
    {
        if (parts.Length == SegmentCountOfAnalyzersNameDll)
        {
            return true;
        }

        if (parts.Length < SegmentCountOfAnalyzersDotnetNameDll || parts[1] != "dotnet")
        {
            return false;
        }

        if (parts.Length == SegmentCountOfAnalyzersDotnetNameDll)
        {
            return true;
        }

        if (parts.Length == SegmentCountOfAnalyzersDotnetCsNameDll && parts[IndexOfSegmentAfterDotnetHoldingRoslynVersionOrCs] == "cs")
        {
            return true;
        }

        if (parts.Length == SegmentCountOfAnalyzersDotnetRoslynVersionCsNameDll && RoslynVersionPattern.IsMatch(parts[IndexOfSegmentAfterDotnetHoldingRoslynVersionOrCs]) && parts[IndexOfCsSegmentAfterRoslynVersion] == "cs")
        {
            return true;
        }

        return false;
    }

    private static readonly Version NewestRoslynVersionThisProcessCanLoadAnalyzersFor =
        typeof(Microsoft.CodeAnalysis.SyntaxTree).Assembly.GetName().Version ?? new Version(0, 0);

    public static IReadOnlyList<string> SelectBestRoslynVersion(IEnumerable<string> candidates, Version maxRoslynVersion)
    {
        var all = candidates.ToList();
        var flat = all.Where(p => p.Split('/').Length == SegmentCountOfAnalyzersNameDll).ToList();
        var platformNeutral = all.Where(p => p.Split('/').Length == SegmentCountOfAnalyzersDotnetNameDll).ToList();
        var versioned = all.Where(p => p.Split('/').Length == SegmentCountOfAnalyzersDotnetRoslynVersionCsNameDll).ToList();
        var direct = all.Where(p => p.Split('/').Length == SegmentCountOfAnalyzersDotnetCsNameDll).ToList();

        if (versioned.Count == 0)
        {
            return [.. flat, .. platformNeutral, .. direct];
        }

        var parsedFolders = versioned
            .Select(p => p.Split('/')[IndexOfSegmentAfterDotnetHoldingRoslynVersionOrCs])
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .Select(folder => (folder, match: RoslynVersionPattern.Match(folder)))
            .Where(x => x.match.Success)
            .Select(x => (
                x.folder,
                version: new Version(int.Parse(x.match.Groups[1].Value), int.Parse(x.match.Groups[2].Value))))
            .OrderByDescending(x => x.version)
            .ToList();

        var highestLoadable = parsedFolders.Find(x => x.version <= maxRoslynVersion);
        var closestUnloadableKeepsFailureDiagnosable = parsedFolders.Count > 0 ? parsedFolders[^1].folder : null;
        var bestFolder = highestLoadable.folder ?? closestUnloadableKeepsFailureDiagnosable;

        if (bestFolder is null)
        {
            return direct.Count > 0 ? direct : versioned;
        }

        return [
            .. flat,
            .. platformNeutral,
            .. versioned.Where(p => p.Split('/')[IndexOfSegmentAfterDotnetHoldingRoslynVersionOrCs].Equals(bestFolder, StringComparison.OrdinalIgnoreCase)),
        ];
    }
}
