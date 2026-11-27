namespace Opinionated.DotNet.CodingStandards.Tests.Helpers;

internal sealed class TemporaryDirectory : IDisposable
{
    private TemporaryDirectory(string fullPath) => this.FullPath = fullPath;

    public string FullPath { get; }

    public static TemporaryDirectory Create()
    {
        var path = Path.GetFullPath(Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N")));
        Directory.CreateDirectory(path);
        return new TemporaryDirectory(path);
    }

    public string GetPath(string relativePath)
    {
        return Path.Combine(this.FullPath, relativePath);
    }

    public void CreateTextFile(string relativePath, string content)
    {
        var path = this.GetPath(relativePath);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, content);
    }

    public void Dispose() => _ = this.TryDeleteBestEffortSinceOnlyTestsCreateIt();

    private bool TryDeleteBestEffortSinceOnlyTestsCreateIt()
    {
        try
        {
            Directory.Delete(this.FullPath, recursive: true);
            return true;
        }
        catch (IOException)
        {
            return false;
        }
        catch (UnauthorizedAccessException)
        {
            return false;
        }
    }
}
