using System.Reflection;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.Diagnostics;

namespace Opinionated.DotNet.CodingStandards.Tooling;

public static class DescriptorExtractor
{
    public static IReadOnlyList<RuleDescriptor> Extract(IEnumerable<string> dllPaths)
    {
        var paths = dllPaths.ToList();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var descriptors = new List<RuleDescriptor>();
        var loader = new SimpleAnalyzerAssemblyLoader(paths);

        PreloadAllSoCrossDllDependenciesResolve(loader, paths);

        foreach (var dllPath in paths)
        {
            CollectFromDll(dllPath, loader, seen, descriptors);
        }

        return descriptors;
    }

    private static void PreloadAllSoCrossDllDependenciesResolve(IAnalyzerAssemblyLoader loader, IEnumerable<string> paths)
    {
        foreach (var path in paths)
        {
            _ = TryPreloadBestEffort(loader, path);
        }
    }

    private static bool TryPreloadBestEffort(IAnalyzerAssemblyLoader loader, string path)
    {
        try
        {
            loader.LoadFromPath(path);
            return true;
        }
        catch (BadImageFormatException)
        {
            return false;
        }
        catch (FileLoadException)
        {
            return false;
        }
        catch (IOException)
        {
            return false;
        }
    }

    private static void CollectFromDll(
        string dllPath,
        IAnalyzerAssemblyLoader loader,
        ISet<string> seen,
        ICollection<RuleDescriptor> descriptors)
    {
        var reference = new AnalyzerFileReference(dllPath, loader);
        reference.AnalyzerLoadFailed += (_, _) => { };

        _ = TryCollectSkippingAnalyzersThatFailToLoad(reference, seen, descriptors);
    }

    private static bool TryCollectSkippingAnalyzersThatFailToLoad(
        AnalyzerFileReference reference,
        ISet<string> seen,
        ICollection<RuleDescriptor> descriptors)
    {
        try
        {
            foreach (var analyzer in reference.GetAnalyzers(LanguageNames.CSharp))
            {
                CollectFromAnalyzer(analyzer, seen, descriptors);
            }

            return true;
        }
        catch (BadImageFormatException)
        {
            return false;
        }
        catch (ReflectionTypeLoadException)
        {
            return false;
        }
        catch (InvalidOperationException)
        {
            return false;
        }
    }

    private static void CollectFromAnalyzer(
        DiagnosticAnalyzer analyzer,
        ISet<string> seen,
        ICollection<RuleDescriptor> descriptors)
    {
        foreach (var diagnostic in analyzer.SupportedDiagnostics)
        {
            if (!seen.Add(diagnostic.Id))
            {
                continue;
            }

            descriptors.Add(new RuleDescriptor(
                diagnostic.Id,
                diagnostic.Title.ToString(),
                diagnostic.HelpLinkUri ?? string.Empty,
                MapSeverity(diagnostic.DefaultSeverity),
                diagnostic.IsEnabledByDefault));
        }
    }

    private static RuleDefaultSeverity MapSeverity(DiagnosticSeverity severity) => severity switch
    {
        DiagnosticSeverity.Hidden => RuleDefaultSeverity.Hidden,
        DiagnosticSeverity.Info => RuleDefaultSeverity.Info,
        DiagnosticSeverity.Warning => RuleDefaultSeverity.Warning,
        DiagnosticSeverity.Error => RuleDefaultSeverity.Error,
        _ => RuleDefaultSeverity.Hidden,
    };

    private sealed class SimpleAnalyzerAssemblyLoader : IAnalyzerAssemblyLoader
    {
        private readonly Dictionary<string, string> _dllPathBySimpleAssemblyName;

        public SimpleAnalyzerAssemblyLoader(IEnumerable<string> dllPaths)
        {
            _dllPathBySimpleAssemblyName = dllPaths
                .GroupBy(p => Path.GetFileNameWithoutExtension(p), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            AppDomain.CurrentDomain.AssemblyResolve += ResolveDependencyFromSiblingDirectory;
        }

        private Assembly? ResolveDependencyFromSiblingDirectory(object? sender, ResolveEventArgs args)
        {
            var simpleName = new AssemblyName(args.Name).Name;
            if (simpleName is not null && _dllPathBySimpleAssemblyName.TryGetValue(simpleName, out var path))
            {
                return Assembly.LoadFrom(path);
            }

            return null;
        }

        public void AddDependencyLocation(string fullPath)
        {
            var name = Path.GetFileNameWithoutExtension(fullPath);
            _dllPathBySimpleAssemblyName.TryAdd(name, fullPath);
        }

        public Assembly LoadFromPath(string fullPath) => Assembly.LoadFrom(fullPath);
    }
}
