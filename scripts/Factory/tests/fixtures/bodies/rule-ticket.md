## Parent

#140

## What to build

Add a test (or untestable declaration) for rule **MA0251** — *Do not use "ConfigureAwait(false)" in an ASP.NET Core app* — from the
`Meziantou.Analyzer` analyzer.

## Acceptance criteria

- [ ] Either a `[Fact]` with `[RuleDoc("MA0251", ...)]` exists in `tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs`, or a
      class-level `[RuleDoc("MA0251", ..., Untestable = "...")]` exists in `UntestableRules.cs`
- [ ] `RuleDocCoverageShould` reports no missing, duplicate or orphaned `[RuleDoc]` entry **for
      `MA0251`**. Other rules added by this same bump may still show as uncovered until their own
      issues land. That is expected and does not fail this issue. The final rule-reference issue
      requires the whole coverage test to pass.
- [ ] If testable: `dotnet test --no-build -- --filter-method "*DoNotUseConfigureAwaitFalseInAnASPNETCoreApp*"` passes

## How to implement the test

Add a `[Fact]` to `tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs`:

```csharp
[Fact]
[RuleDoc("MA0251", "Do not use \"ConfigureAwait(false)\" in an ASP.NET Core app",
    HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0251.md")]
public async Task DoNotUseConfigureAwaitFalseInAnASPNETCoreApp()
{
    using var project = await CreateProjectBuilderAsync();
    await project.AddFileAsync("Program.cs", """
        namespace test;
        // TODO: add code that triggers MA0251
        public static class Program { public static int Main() => 0; }
        """);
    var buildOutput = await project.BuildAndGetOutputAsync();
    buildOutput.HasError("MA0251").ShouldBeTrue();
}
```

## Precondition checklist (exhaust before marking untestable)

Work through these in order:

1. **Add a package reference** if the rule guards on types in an external package:
   - Logging rules (`CA1727`, `CA1848`, `CA2253`, `CA2254`, `CA2017`, `CA1873`, `CA2023`):
     add `("Microsoft.Extensions.Logging.Abstractions", "10.0.0")` to `packageReferences`.
   - ASP.NET Core MVC rules (`CA5391`, `CA5395`):
     add `("Microsoft.AspNetCore.Mvc", "2.3.10")` and set
     `properties: [("NuGetAudit", "false"), ("NoWarn", "NU1903;NU1902;CA1515;CA1822")]`.

2. **Use stub types** if the rule merely requires a type to exist in the compilation (no real
   package needed — just declare a matching type with the right name/namespace in `Program.cs`).

3. **Pin `LangVersion=12`** if C# 13 might route single-argument calls to a new `ReadOnlySpan`
   overload that the analyzer can't match (known to affect `CA1842`, `CA1843`).

4. **Opt out of the `InternalsVisibleTo` suppression** if the rule is friend-assembly-sensitive
   (e.g., `CA1852`). The package injects an `InternalsVisibleTo` for the test project, which
   silences these rules. `CreateProjectBuilderAsync` has no parameter for this; add an
   `.editorconfig` to the project instead:
   ```csharp
   await project.AddFileAsync(".editorconfig", """
       [*.cs]
       dotnet_code_quality.MA0251.ignore_internalsvisibleto = true
       """);
   ```

5. **Check `EnforceOnBuild` in Roslyn source** — rules tagged `EnforceOnBuild.Never` are
   structurally silent at `dotnet build` regardless of editorconfig severity. If confirmed,
   mark untestable and cite the source file + the `EnforceOnBuild.cs` / `EnforceOnBuildValues.cs`
   reference.

6. **Check the reporting analyzer's assembly path** — if the reporting class lives in a
   `src/Features/` path (not `src/Analyzers/`), it is IDE/LSP-only and cannot run at build time.
   Mark untestable and cite the path.

7. **Check mscorlib gate** — rules that assert `System.String` is in `mscorlib` cannot fire on
   `net10.0` (it lives in `System.Private.CoreLib`). Mark untestable with that explanation.

Only move the rule to `UntestableRules.cs` after exhausting all of the above.

## Blocked by

None — can start immediately.

## User stories addressed

- User story 2 (add test coverage for each newly-discovered rule)

<!-- factory-rule: {"ruleId":"MA0251","package":"Meziantou.Analyzer","title":"Do not use \"ConfigureAwait(false)\" in an ASP.NET Core app","helpLink":"https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0251.md","targetFile":"tests/Opinionated.DotNet.CodingStandards.Tests/MeziantouAnalyzers/MeziantouAnalyzersCoreShould.cs","isNewFile":false,"className":"MeziantouAnalyzersCoreShould","namespace":"Opinionated.DotNet.CodingStandards.Tests.MeziantouAnalyzers","methodName":"DoNotUseConfigureAwaitFalseInAnASPNETCoreApp"} -->
