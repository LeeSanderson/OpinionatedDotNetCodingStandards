namespace Opinionated.DotNet.CodingStandards.Tests;

[RuleDoc("S4792", "Configuring loggers is security-sensitive",
    HelpLink = "https://rules.sonarsource.com/csharp/RSPEC-4792/",
    Untestable = """
        S4792 was deprecated upstream.
        """)]
[RuleDoc("CA2218", "Override GetHashCode on overriding Equals",
    Untestable = """
        NETFRAMEWORK MSCORLIB GATE.
        """)]
public static class UntestableRules;
