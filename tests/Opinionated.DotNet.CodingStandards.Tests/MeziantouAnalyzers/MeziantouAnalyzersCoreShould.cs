using Opinionated.DotNet.CodingStandards.Tests.Helpers;
using Shouldly;

namespace Opinionated.DotNet.CodingStandards.Tests.MeziantouAnalyzers;

public class MeziantouAnalyzersCoreShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    [Fact]
    [RuleDoc("MA0015", "Specify the parameter name in ArgumentException",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0015.md")]
    public async Task SpecifyParameterNameInArgumentException()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public void M(string value) => throw new System.ArgumentException("message");
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0015").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0017", "Abstract types should not have public or internal constructors",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0017.md")]
    public async Task AbstractTypesShouldNotHavePublicConstructors()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public abstract class AbstractFoo
            {
                public AbstractFoo() { }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0017").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0019", "Use EventArgs.Empty",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0019.md")]
    public async Task UseEventArgsEmpty()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public event System.EventHandler? MyEvent;
                public void M() => MyEvent?.Invoke(this, new System.EventArgs());
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0019").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0022", "Return Task.FromResult instead of returning null",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0022.md")]
    public async Task ReturnTaskFromResultInsteadOfNull()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public System.Threading.Tasks.Task<int> GetCount() => null!;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0022").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0027", "Prefer rethrowing an exception implicitly",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0027.md")]
    public async Task PreferRethrowingExceptionImplicitly()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public void M()
                {
                    try { }
                    catch (System.Exception ex) { throw ex; }
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0027").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0029", "Combine LINQ methods",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0029.md")]
    public async Task CombineLinqMethods()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public int[] M(int[] items) =>
                    items.Where(x => x > 0).Where(x => x < 10).ToArray();
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0029").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0030", "Remove useless OrderBy call",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0030.md")]
    public async Task RemoveUselessOrderByCall()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public int[] M(int[] items) =>
                    items.OrderBy(x => x).OrderBy(x => x).ToArray();
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0030").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0035", "Do not use dangerous threading methods",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0035.md")]
    public async Task DoNotUseDangerousThreadingMethods()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public void M()
                {
                    System.Threading.Thread.CurrentThread.Suspend();
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0035").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0037", "Remove empty statement",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0037.md")]
    public async Task RemoveEmptyStatement()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public void M() { ; }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0037").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0040", "Forward the CancellationToken parameter to methods that take one",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0040.md")]
    public async Task ForwardCancellationTokenParameter()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public async System.Threading.Tasks.Task M(System.Threading.CancellationToken ct)
                {
                    await System.Threading.Tasks.Task.Delay(100);
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0040").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0042", "Do not use blocking calls in an async method",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0042.md")]
    public async Task DoNotUseBlockingCallsInAsyncMethod()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public async System.Threading.Tasks.Task M()
                {
                    System.Threading.Thread.Sleep(100);
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0042").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0044", "Remove useless ToString call",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0044.md")]
    public async Task RemoveUselessToStringCall()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public string M(string value) => $"{value.ToString()}";
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0044").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0052", "Replace constant Enum.ToString with nameof",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0052.md")]
    public async Task ReplaceConstantEnumToStringWithNameof()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public static string S = System.StringComparison.Ordinal.ToString();
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0052").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0055", "Do not use finalizer",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0055.md")]
    public async Task DoNotUseFinalizer()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                ~C() { }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0055").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0056", "Do not call overridable members in constructor",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0056.md")]
    public async Task DoNotCallOverridableMembersInConstructor()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class Base
            {
                public Base() { M(); }
                public virtual void M() { }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0056").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0060", "The value returned by Stream.Read/Stream.ReadAsync is not used",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0060.md")]
    public async Task ObserveStreamReadReturnValue()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public void M()
                {
                    var s = new System.IO.MemoryStream(new byte[10]);
                    var buf = new byte[10];
                    s.Read(buf, 0, 10);
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0060").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0063", "Use Where before OrderBy",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0063.md")]
    public async Task UseWhereBeforeOrderBy()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public int[] M(int[] items) =>
                    items.OrderBy(x => x).Where(x => x > 0).ToArray();
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0063").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0067", "Use Guid.Empty",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0067.md")]
    public async Task UseGuidEmpty()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public static System.Guid EmptyGuid = new System.Guid();
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0067").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0068", "Invalid parameter name for nullable attribute",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0068.md")]
    public async Task DetectInvalidParameterNameForNullableAttribute()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            using System.Diagnostics.CodeAnalysis;
            namespace test;
            public class C
            {
                [return: NotNullIfNotNull("wrongParamName")]
                public string? M(string? value) => value;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0068").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0072", "Do not throw from a finally block",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0072.md")]
    public async Task DoNotThrowFromFinallyBlock()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public void M()
                {
                    try { }
                    finally { throw new System.Exception(); }
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0072").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0073", "Avoid comparison with bool constant",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0073.md")]
    public async Task AvoidComparisonWithBoolConstant()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public bool M(bool condition) => condition == true;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0073").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0079", "Forward the CancellationToken using .WithCancellation()",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0079.md")]
    public async Task ForwardCancellationTokenWithWithCancellation()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public async System.Threading.Tasks.Task M(
                    System.Collections.Generic.IAsyncEnumerable<int> source,
                    System.Threading.CancellationToken ct)
                {
                    await foreach (var item in source)
                    {
                        _ = item;
                    }
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0079").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0023", "Add RegexOptions.ExplicitCapture",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0023.md")]
    public async Task RequireExplicitCaptureWhenRegexOptionsArgumentIsPresent()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            using System.Text.RegularExpressions;
            namespace test;
            public class C
            {
                public bool M(string input) => new Regex("([a-z]+)", RegexOptions.None).IsMatch(input);
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasNote("MA0023").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0227", "Avoid using 'Enumerable.Contains' on a set",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0227.md")]
    public async Task ProhibitEnumerableContainsWithComparerOnASet()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public bool M(HashSet<string> set, string value)
                    => set.Contains(value, StringComparer.Ordinal);
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0227").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0239", "Use 'typeof' instead of 'GetType()' when the type is sealed",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0239.md")]
    public async Task UseTypeofInsteadOfGetTypeOnSealedType()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public sealed class SealedFoo
            {
            }
            public class C
            {
                public System.Type M(SealedFoo value) => value.GetType();
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0239").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0240", "Do not use banned syntax",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0240.md")]
    public async Task ProhibitSyntaxKindListedInBannedSyntaxesAdditionalFile()
    {
        using var project = await CreateProjectBuilderAsync(additionalFiles: ["BannedSyntaxes.txt"]);
        await project.AddFileAsync("BannedSyntaxes.txt", "GotoStatement; Use structured control flow instead");
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public class C
            {
                public int M()
                {
                    goto end;
                end:
                    return 0;
                }
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0240").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0241", "The banned syntax entry is not valid",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0241.md")]
    public async Task ReportMisspelledSyntaxKindInBannedSyntaxesFile()
    {
        using var project = await CreateProjectBuilderAsync(additionalFiles: ["BannedSyntaxes.txt"]);
        const string misspelledGotoStatementSyntaxKind = "GotoStatment; Use structured control flow instead";
        await project.AddFileAsync("BannedSyntaxes.txt", misspelledGotoStatementSyntaxKind);
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0241").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0242", "Use a value factory to compute the value only when the key is not in the ConcurrentDictionary",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0242.md")]
    public async Task UseValueFactoryForConcurrentDictionaryWhenValueIsAnObjectCreation()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            using System.Collections.Concurrent;
            namespace test;
            public class C
            {
                public List<int> M(ConcurrentDictionary<string, List<int>> dict)
                    => dict.GetOrAdd("key", new List<int>());
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0242").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0243", "Use an escape sequence for invisible characters",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0243.md")]
    public async Task RequireEscapeSequenceForInvisibleCharacters()
    {
        using var project = await CreateProjectBuilderAsync();
        const string realTabEmittedOnlyIntoTheGeneratedFile = "\t";
        await project.AddFileAsync("Program.cs", $$"""
            namespace test;
            public static class Greeter
            {
                public static string GetMessage() => "Hello{{realTabEmittedOnlyIntoTheGeneratedFile}}World";
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0243").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0244", "Use a decimal literal instead of converting a floating-point constant to decimal",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0244.md")]
    public async Task RequireDecimalLiteralInsteadOfConvertingFloatingPointConstant()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public static class Prices
            {
                public static decimal GetPrice() => (decimal)1.5;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0244").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0245", "Review the conversion of a floating-point value to decimal",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0245.md")]
    public async Task ReviewNonConstantFloatingPointToDecimalConversion()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            namespace test;
            public static class Converter
            {
                public static decimal ToDecimal(double value) => (decimal)value;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0245").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0246", "Conditional nullable attribute requires a member that returns bool",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0246.md")]
    public async Task RequireBoolReturnForConditionalNullableAttribute()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            using System.Diagnostics.CodeAnalysis;
            namespace test;
            public static class Lookup
            {
                public static void Find([NotNullWhen(true)] out string? value) => value = null;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0246").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0247", "MemberNotNull attribute has no effect",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0247.md")]
    public async Task ProhibitIneffectiveMemberNotNullAttribute()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            using System.Diagnostics.CodeAnalysis;
            namespace test;
            public sealed class Holder
            {
                private string? _value;

                [MemberNotNull(nameof(_value))]
                public static void Init()
                {
                }

                public string? Value => _value;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0247").ShouldBeTrue();
    }

    [Fact]
    [RuleDoc("MA0248", "DoesNotReturnIf attribute requires a bool parameter",
        HelpLink = "https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0248.md")]
    public async Task RequireBoolParameterForDoesNotReturnIfAttribute()
    {
        using var project = await CreateProjectBuilderAsync();
        await project.AddFileAsync("Program.cs", """
            using System.Diagnostics.CodeAnalysis;
            namespace test;
            public static class Guard
            {
                public static int Check([DoesNotReturnIf(false)] int value) => value;
            }
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();

        buildOutput.HasError("MA0248").ShouldBeTrue();
    }
}
