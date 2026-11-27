# Opinionated.DotNet.CodingStandards

Strongly opinionated coding standards for .NET — a single development-dependency
package that wires in six Roslyn analyzer packages plus a curated editorconfig,
MSBuild props, and targets so every project in your solution enforces the same
quality bar automatically.

The bundled analyzer packages are Meziantou.Analyzer,
Microsoft.CodeAnalysis.BannedApiAnalyzers, Microsoft.CodeAnalysis.NetAnalyzers,
NoComments.Analyzers, SonarAnalyzer.CSharp and StyleCop.Analyzers.

## Installation

### Recommended: centralise across the whole solution

The point of this package is that **every** project in a solution enforces the same
standards. The cleanest way to guarantee that is [Central Package Management
(CPM)](https://learn.microsoft.com/nuget/consume-packages/central-package-management)
with a `GlobalPackageReference`. Declaring it once in a `Directory.Packages.props` at
the solution root applies it to every project automatically — no per-project edits, and
no risk of one project drifting out of line.

Create (or edit) `Directory.Packages.props` next to your `.slnx`:

```xml
<Project>
  <PropertyGroup>
    <ManagePackageVersionsCentrally>true</ManagePackageVersionsCentrally>
  </PropertyGroup>

  <ItemGroup>
    <!-- Applies to every project in the solution; one place to bump the version -->
    <GlobalPackageReference Include="Opinionated.DotNet.CodingStandards" Version="0.0.2" />
  </ItemGroup>
</Project>
```

A `GlobalPackageReference` is implicitly a development-only dependency
(`PrivateAssets="all"`), so it never flows to your published assemblies or transitive
consumers, and you never repeat the reference in individual `.csproj` files.

### Single project

For a one-off project, add it directly instead:

```bash
dotnet add package Opinionated.DotNet.CodingStandards
```

Because it is a `developmentDependency` package it has no impact on your published
assemblies or transitive consumers.

## Rule reference

The full table of enforced rules (rule ID, description, severity, help link) is in
[`docs/rule-reference.md`](https://github.com/LeeSanderson/OpinionatedDotNetCodingStandards/blob/main/docs/rule-reference.md)
in the repository.

## Configurable ban toggles

Seven banned-API groups are enabled by default. Each can be opted out of individually
by setting the corresponding MSBuild property to `false` in your project file or in a
`Directory.Build.props`.

```xml
<PropertyGroup>
  <!-- Opt out of any toggle you don't need: -->
  <BanNonUtcDateApis>false</BanNonUtcDateApis>
  <BanInvariantCultureStringComparisonApis>false</BanInvariantCultureStringComparisonApis>
  <BanEnumTryParseWithoutIgnoreCaseApis>false</BanEnumTryParseWithoutIgnoreCaseApis>
  <BanRoundWithoutMidpointRoundingApis>false</BanRoundWithoutMidpointRoundingApis>
  <BanUseOfCultureInfoConstructorApis>false</BanUseOfCultureInfoConstructorApis>
  <BanUseOfTupleInFavourOfValueTupleApis>false</BanUseOfTupleInFavourOfValueTupleApis>
  <BanUseOfNewtonsoftJsonApis>false</BanUseOfNewtonsoftJsonApis>
</PropertyGroup>
```

| Property | What it bans | Reason |
|----------|-------------|--------|
| `BanNonUtcDateApis` | `DateTime.Now`, `DateTimeOffset.Now`, etc. | Prefer explicit UTC to avoid timezone bugs |
| `BanInvariantCultureStringComparisonApis` | `string.Compare` / `IndexOf` without `StringComparison` | Locale-sensitive comparisons are non-deterministic |
| `BanEnumTryParseWithoutIgnoreCaseApis` | `Enum.TryParse` without `ignoreCase` parameter | Silently case-sensitive parsing is a common bug |
| `BanRoundWithoutMidpointRoundingApis` | `Math.Round` without `MidpointRounding` | Default banker's rounding surprises most developers |
| `BanUseOfCultureInfoConstructorApis` | `new CultureInfo(...)` | Prefer `CultureInfo.GetCultureInfo` (cached, safer) |
| `BanUseOfTupleInFavourOfValueTupleApis` | `Tuple<T1, T2, ...>` | Use `(T1, T2)` value-tuple syntax instead |
| `BanUseOfNewtonsoftJsonApis` | `Newtonsoft.Json` types | Prefer `System.Text.Json` |

## No comments (NoComments.Analyzers)

Comments are reported as warnings by default. We strongly recommend keeping these rules
on, especially in codebases written largely by AI agents. Comments in such codebases tend
to fail in four ways:

- **Tautological comments** restate what the code already says, adding noise without
  information.
- **Stale comments** describe what the code used to do. The compiler never checks them, so
  they drift out of date and mislead readers.
- **Comments used as excuses for hacky code** justify a workaround in prose instead of
  fixing it or making it explicit in names, types and tests.
- **Detailed decision records** explain why a design was chosen. They belong in
  Architecture Decision Records (ADRs) outside the code, not inline.

Express intent through well-named methods, variables, types and tests instead.

The four rules are:

| Rule | What it reports |
|------|-----------------|
| [NOC0001](https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0001.md) | Single-line comments (`//`) |
| [NOC0002](https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0002.md) | Multi-line comments (`/* */`) |
| [NOC0003](https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0003.md) | Documentation comments (`///`) |
| [NOC0004](https://github.com/LeeSanderson/NoComments.Analyzers/blob/main/docs/rules/NOC0004.md) | Razor comments (`@* *@`) |

`///` blocks are reported as NOC0003, not NOC0001, because this package turns on
documentation-file generation (`GenerateDocumentationFile`). It stays on because IDE0005
(unused `using` directives) needs it to run at build time, so don't turn it off to
silence NOC0003.

To remove all C# comments from an existing codebase in one step, apply the analyzer's
code fix:

```bash
dotnet format analyzers --diagnostics NOC0001 NOC0002 NOC0003
```

### Downgrading to suggestions

If you can't adopt the rules yet, this global analyzer config downgrades all four rules
to suggestions. Comments then still show in the IDE, so you can remove them gradually,
and the build behaves exactly as it did before these rules were added:

```ini
is_global = true
global_level = 1

dotnet_diagnostic.NOC0001.severity = suggestion
dotnet_diagnostic.NOC0002.severity = suggestion
dotnet_diagnostic.NOC0003.severity = suggestion
dotnet_diagnostic.NOC0004.severity = suggestion
```

Save it as a file named `.globalconfig` in the project root (next to the `.csproj`), where
the .NET SDK picks it up automatically. If you put it anywhere else, register it in your
project file or a `Directory.Build.props`:

```xml
<ItemGroup>
  <GlobalAnalyzerConfigFiles Include="path/to/NoComments.globalconfig" />
</ItemGroup>
```

`global_level = 1` is higher than the level of the package's own config, so your
severities win.

> **Warning:** `.editorconfig` section severity (for example under `[*.cs]` or
> `[*.razor]`) and `#pragma warning disable` do not work for NOC0004. Razor comments are
> reported on the Razor file itself, which has no C# syntax tree, so only a global config
> like the one above can change their severity.

You can also set each rule separately in the same global config. For example, to keep
single-line and multi-line comments as warnings but downgrade only documentation
comments:

```ini
is_global = true
global_level = 1

dotnet_diagnostic.NOC0001.severity = warning
dotnet_diagnostic.NOC0002.severity = warning
dotnet_diagnostic.NOC0003.severity = suggestion
```

## Style and naming conventions

The following choices are configured via editorconfig and apply across the solution.
They are enforced as IDE suggestions where a Roslyn diagnostic exists; otherwise they
are expressed as editorconfig formatting rules.

### `var` usage

Use `var` everywhere the type is apparent or inferred — for built-in types, when the
type appears on the right-hand side, and everywhere else.

```csharp
var count = 0;
var items = new List<string>();
var result = GetResult();
```

### Namespace declarations

File-scoped namespaces (`namespace Foo;`) are preferred over block-scoped
(`namespace Foo { … }`).

### Braces

All control-flow blocks (`if`, `for`, `while`, etc.) must use braces, even for
single-line bodies.

### Expression-bodied members

- **Properties and accessors**: expression bodies (`=>`) preferred.
- **Methods and constructors**: block bodies preferred.

### Operator placement when wrapping

When a binary expression wraps across lines, the operator goes at the **beginning** of
the continuation line.

### Accessibility modifiers

Explicit accessibility modifiers are required on all non-interface members.

### Naming conventions

| Symbol | Convention | Example |
|--------|-----------|---------|
| Interfaces | `I` prefix + PascalCase | `IRepository` |
| Classes, structs, enums | PascalCase | `OrderService` |
| Methods, properties, events | PascalCase | `GetById`, `IsValid` |
| Private instance fields | `_camelCase` | `_repository` |
| `static readonly` fields | PascalCase | `DefaultTimeout` |
| `const` fields | PascalCase | `MaxRetries` |
| Parameters and local variables | camelCase | `orderId`, `result` |

### `using` directives

- Placed **outside** the namespace declaration.
- `System.*` directives sorted first.
- No blank lines between import groups.

### Language keywords vs BCL types

Use language keywords (`int`, `string`, `bool`) rather than BCL type names
(`Int32`, `String`, `Boolean`) for both locals and member access.

### Nullable reference types and warnings-as-errors

Nullable context is enabled and all warnings are treated as errors.
`implicit usings` and the latest C# language version are also set by default.
