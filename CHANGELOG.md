# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [v1.0.4]

### Changed

- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359.
- Meziantou.Analyzer 3.0.358: `MA0036` now also reports classes that contain only nested
  types, which it previously missed, and suggests making them static.

## [v1.0.3]

### Added

- `MA0246` (conditional nullable attribute requires a member that returns `bool`) is enforced as
  a **warning**. It reports `[NotNullWhen]`, `[MaybeNullWhen]` or `[MemberNotNullWhen]` on a
  member that does not return `bool`.
- `MA0247` (`MemberNotNull` attribute has no effect) is enforced as a **warning**. It reports a
  `[MemberNotNull]` that names no member, or a static method that names an instance member.
- `MA0248` (`DoesNotReturnIf` attribute requires a `bool` parameter) is enforced as a
  **warning**. It reports `[DoesNotReturnIf]` on a parameter that is not a `bool`.

### Changed

- Bumped Meziantou.Analyzer from 3.0.344 to 3.0.357.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 11.0.100 to 11.0.101.

## [v1.0.2]

### Added

- `S9426` (pass available cancellation tokens to `await foreach` via `WithCancellation`) is
  enforced as a **warning**. It reports an `await foreach` over an `IAsyncEnumerable<T>` that does
  not call `.WithCancellation(token)` when a `CancellationToken` is in scope.

### Changed

- Bumped SonarAnalyzer.CSharp from 10.37.0.15768 to 10.38.0.16364.
- Sonar 10.38 renamed `S1075` from "URIs should not be hardcoded" to "Paths to user home
  directories should not be hardcoded". It still reports the hardcoded URI that this package's
  test uses, so the rule still applies. It stays a **warning**.

## [v1.0.1]

### Changed

- Bumped Meziantou.Analyzer from 3.0.342 to 3.0.344.

## [v1.0.0]

### Breaking changes

- Code comments are now reported by default. The package bundles NoComments.Analyzers, and
  its four rules (NOC0001–NOC0004) are enforced as **warnings**. With warnings treated as
  errors, a project that contains `//`, `/* */`, `///` or Razor `@* *@` comments no longer
  builds after the upgrade.
- `///` documentation comments are reported as NOC0003. The package still turns on
  `GenerateDocumentationFile`, because IDE0005 needs it at build time.
- NoComments.Analyzers needs Visual Studio 17.14 or later, or .NET SDK 9.0.300 or later.

#### Upgrading from 0.x

To remove all C# comments automatically, run:

```shell
dotnet format analyzers --diagnostics NOC0001 NOC0002 NOC0003
```

To keep the v0.0.23 build behaviour instead, downgrade the four rules to suggestions with
this global analyzer config:

```ini
is_global = true
global_level = 1

dotnet_diagnostic.NOC0001.severity = suggestion
dotnet_diagnostic.NOC0002.severity = suggestion
dotnet_diagnostic.NOC0003.severity = suggestion
dotnet_diagnostic.NOC0004.severity = suggestion
```

Save it as a file named `.globalconfig` in the project root (next to the `.csproj`), where the
.NET SDK picks it up automatically. If you put it anywhere else, register it in your project
file or a `Directory.Build.props`:

```xml
<ItemGroup>
  <GlobalAnalyzerConfigFiles Include="path/to/NoComments.globalconfig" />
</ItemGroup>
```

`.editorconfig` section severity and `#pragma warning disable` do not work for NOC0004. Only a
global config like the one above can change its severity. See "No comments
(NoComments.Analyzers)" in the package README for the full guidance, including how to
downgrade single rules.

### Added

- Added NoComments.Analyzers 0.1.0 as the sixth bundled analyzer package, with these rules
  enforced as **warnings**:
  - `NOC0001`: single-line comments (`//`).
  - `NOC0002`: multi-line comments (`/* */`).
  - `NOC0003`: documentation comments (`///`).
  - `NOC0004`: Razor comments (`@* *@`).
- We strongly recommend keeping these rules on, especially in codebases written largely by AI
  agents. They stop tautological and stale comments, comments used as excuses for hacky code,
  and detailed decision records that belong in ADRs outside the code.

### Changed

- `S6802` (avoid lambda expressions in loops in Blazor markup) is now covered by a test. It was
  previously listed as untestable, but it fires in a Razor component that uses an `@onclick`
  lambda inside `@foreach`. Its severity is unchanged.
- The overlapping Sonar rules `S125`, `S1134` and `S1135` are unchanged, so a project that
  downgrades the NoComments rules gets the same results as on v0.0.23.

## [v0.0.23]

### Changed

- Bumped Meziantou.Analyzer from 3.0.341 to 3.0.342. No new rules.
- Bumped SonarAnalyzer.CSharp from 10.36.0.15337 to 10.37.0.15768. No new rules. `S6444` (regex
  without timeout) no longer reports constant patterns that have no quantifiers.
- StyleCop.Analyzers stays on the stable 1.3.180. The package now tracks stable StyleCop
  releases only, and does not take pre-release builds such as 1.4.x-beta.

## [v0.0.22]

### Added

- `S9414` (join local variable declarations and assignments) is enforced as a **warning**. It
  reports a local that is declared without an initializer and then assigned on the next
  statement, such as `int value; value = 42;`.
- `S9415` (mark local functions `static` when they don't capture variables) is enforced as a
  **warning**. It reports a local function that captures no enclosing state but is not
  declared `static`.
- `S9422` (lock object fields should use `System.Threading.Lock`) is enforced as a **warning**.
  It reports a private `object` field that is used only as a `lock` target and can safely
  become a `System.Threading.Lock`.

### Changed

- Bumped Meziantou.Analyzer from 3.0.322 to 3.0.341. No new rules.
- Bumped SonarAnalyzer.CSharp from 10.35.0.4138 to 10.36.0.15337.
- Bumped StyleCop.Analyzers from 1.3.177-beta to 1.3.180. This is the first stable (non
  pre-release) StyleCop.Analyzers release that this package depends on. No new rules.

## [v0.0.21]

### Added

- `CA1517` (use `ReadOnlySpan<T>`/`ReadOnlyMemory<T>` instead of `Span<T>`/`Memory<T>`) is now
  enforced as a **warning**. It reports `Span<T>` or `Memory<T>` parameters that are only ever
  read. Upstream ships it as a suggestion; this package raises it.
- `CA1876` (do not use `AsParallel` in `foreach`) is now enforced as a **warning**. A `foreach`
  over `AsParallel()` enumerates the results one by one, so the parallel query gives no benefit.
  Upstream ships it as a suggestion; this package raises it.
- `CA1877` (collapse consecutive `Path.Combine` or `Path.Join` operations) is now enforced as a
  **warning**. It reports nested calls such as `Path.Combine(Path.Combine(a, b), c)`, which can
  be one call. Upstream ships it as a suggestion; this package raises it.
- `CA2026` (prefer `JsonElement.Parse` over `JsonDocument.Parse().RootElement`) is now enforced
  as a **warning**. The `JsonDocument` is never disposed, so its pooled memory is not returned.
  Upstream ships it as a suggestion; this package raises it.
- `CA2027` (cancel `Task.Delay` after `Task.WhenAny` completes) is now enforced as a **warning**.
  It reports a `Task.Delay` with no cancellation token that is used as a timeout in
  `Task.WhenAny`. The timer keeps running after the other task wins. Upstream ships it as a
  suggestion; this package raises it.
- `CA2028` (avoid a redundant `Regex.IsMatch` call before `Regex.Match`) is now enforced as a
  **warning**. Calling `IsMatch` before `Match` with the same input runs the regex twice.
  Upstream ships it as a suggestion; this package raises it.
- `CA2267` (quote whitespace in file-based program directive values) is enforced as a
  **warning**. It reports unquoted `#:` directive values that contain whitespace, such as
  `#:property Description=Hello World`.

### Changed

- Bumped Meziantou.Analyzer from 3.0.320 to 3.0.322. No new rules.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 10.0.403 to 11.0.100. This is a major version;
  it adds the seven rules above.
- Bumped StyleCop.Analyzers from 1.3.151-beta to 1.3.177-beta. No new rules.

## [v0.0.20]

### Added

- `MA0244` (use a decimal literal instead of converting a floating-point constant to decimal) is
  now enforced as a **warning**. It reports conversions such as `(decimal)1.5`, which go through an
  inexact `double`. Write the literal as `1.5m` instead.
- `MA0245` (review the conversion of a floating-point value to decimal) is now enforced as a
  **warning**. It reports conversions of non-constant `double`/`float` values to `decimal` (casts,
  `Convert.ToDecimal`, `decimal.CreateChecked` and similar). These can carry binary
  floating-point error into decimal arithmetic. Upstream ships it disabled; this package turns it
  on.

### Changed

- Bumped Meziantou.Analyzer from 3.0.317 to 3.0.320.

## [v0.0.19]

### Changed

- Bumped Meziantou.Analyzer from 3.0.315 to 3.0.317. No new rules; upstream stops offering code
  fixes for `MA0146`, `MA0177` and `MA0204` when the fix would not change the code.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 10.0.402 to 10.0.403. No new rules.
- Bumped StyleCop.Analyzers from 1.3.133-beta to 1.3.151-beta. No new rules.

## [v0.0.18]

### Added

- `MA0243` (use an escape sequence for invisible characters) is now enforced as a **warning**. It
  reports raw invisible characters, such as a literal tab or zero-width space, inside string and
  character literals. Write them as escapes (`"\t"`, `"​"`) so they show up in review. Upstream
  ships it disabled; this package turns it on.
- `SA1143` (conditional expressions must be formatted consistently) is now enforced as a
  **warning**. A ternary must fit on one line, put `?` and `:` at the start of indented
  continuation lines, or align a chain of conditions.
- `SA1315` (parameter names should match inherited names) is now enforced as a **warning**. It
  reports overrides and interface implementations that rename an inherited parameter.
- `SA1653` (only one partial declaration should contain summary documentation) is now enforced as
  a **warning**.
- `SA1654` (properly encode generic brackets) is now enforced as a **warning**. A `cref` must
  write generic type arguments with braces (`List{T}`), not escaped angle brackets
  (`List&lt;T&gt;`).
- `SA1317` (identifiers should use only Latin letters) and `SX1412` (store files as UTF-8 without
  a byte order mark) are now enabled at **suggestion**. They show as notes and never fail the
  build. Both are deliberately set below `warning`: `SX1412` would fail every project whose `.cs`
  files carry a UTF-8 BOM (a common editor default on Windows), and `SA1317` would fail codebases
  with non-English identifiers. Raise either one in your own `.editorconfig` to enforce it.

### Changed

- Bumped Meziantou.Analyzer from 3.0.302 to 3.0.315. It adds `MA0243` (see above). The other
  upstream changes are code-fix fixes and fewer false positives. Among rules this package enables,
  `MA0067` no longer reports `System.Guid` used as an attribute, `MA0093` no longer suggests
  `EventArgs.Empty` for generic event args, `MA0182` removes every part of a partial type and now
  analyzes delegate signatures, and `MA0194` no longer throws on invalid code.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 10.0.401 to 10.0.402. No new or removed rule IDs.
- Bumped StyleCop.Analyzers from 1.3.1-beta to 1.3.133-beta. It adds the six StyleCop rules above.
  Every other StyleCop rule except `SA1649` stays at `none`.

## [v0.0.17]

### Changed

- Bumped Meziantou.Analyzer from 3.0.294 to 3.0.302. No rule IDs were added or removed. Upstream
  changed what two rules report — `MA0002` now treats the xunit assertions that take an
  `IEqualityComparer<T>` as ordinal under `report_only_non_ordinal`, and `MA0031` no longer
  suggests `Skip(n).Any()` when `n` is not a constant — but this package has both at `none`, so
  nothing changes for consumers. The remaining releases are performance work in `MA0001`, `MA0002`,
  `MA0011`, `MA0015`, `MA0026`, `MA0043`, `MA0074`, `MA0150` and `MA0202`. All 117 Meziantou rule
  tests pass unchanged.
- Bumped StyleCop.Analyzers from 1.2.0-beta.556 to 1.3.1-beta, the first StyleCop release in
  several years. Upstream audited every rule against C# 8 through the C# 15 previews (records,
  file-scoped namespaces, primary constructors, collection expressions, partial properties,
  extension blocks, the `field` keyword, unions), fixed a long backlog of false positives and
  crashes, and now lets every `stylecop.json` setting be set from `.editorconfig`. This package
  enforces only `SA1649` (file name should match first type name) from StyleCop; every other
  StyleCop rule stays at `none`, so the upstream behaviour changes to rules such as `SA1600`,
  `SA1316`, `SA1312`, `SA1205`, `SA1304`, `SA1122` and `SA1130` only reach projects that re-enable
  those rules in their own `.editorconfig` — read the upstream
  [1.3.1-beta release notes](https://github.com/DotNetAnalyzers/StyleCopAnalyzers/releases/tag/1.3.1-beta)
  before doing so. `SA1649` itself now also checks C# 15 union declarations and C# 14 extension
  blocks, matches escaped identifiers (`@class`) to file names, and its code fix handles linked
  files. The existing `SA1649` test passes unchanged.
  - **Packaging note:** `StyleCop.Analyzers` is no longer a metapackage. Up to 1.2.0-beta.556 the
    analyzer DLL came from a transitive `StyleCop.Analyzers.Unstable` dependency; from 1.3.1-beta
    it ships in `StyleCop.Analyzers` itself, so that transitive package disappears from consumers'
    restore graphs and lock files. No action is needed. StyleCop's per-rule documentation also moved
    from the repository's `documentation/` folder to GitHub Pages
    (`https://dotnetanalyzers.github.io/StyleCopAnalyzers/<id>.html`), which is what the help-link
    comments in the shipped `Analyzer.StyleCop.Analyzers.Unstable.editorconfig` now point at.

## [v0.0.16]

### Added

- `MA0242` (use a value factory to compute the value only when the key is not in the
  `ConcurrentDictionary`) is now enforced as a **warning**. `ConcurrentDictionary.GetOrAdd(key,
  value)` and `AddOrUpdate(key, addValue, updateValueFactory)` evaluate their value argument
  *before* the call, so the work is done on every call even when the key is already present and
  the result is thrown away. The `Func<TKey, TValue>` overloads defer it to the miss path.
  The rule is deliberately narrow: it reports only values that are not cheap to evaluate — method
  calls, object creations, collection expressions, string concatenations, interpolated strings,
  indexers and `await` expressions — and stays silent for constants, locals, fields, properties,
  casts and built-in operators over those, so it does not flag `GetOrAdd(key, 0)`. Upstream enables
  it at `suggestion`; this package raises it to `warning`. Where the discarded evaluation has side
  effects that must always happen, suppress the diagnostic deliberately rather than reshaping the
  call.

### Changed

- Bumped Meziantou.Analyzer from 3.0.266 to 3.0.294. `MA0242` is the only new rule ID, and
  `MA0212` was removed (see below). No other already-enforced rule changed what it reports in this
  project's test suite.
- Bumped SonarAnalyzer.CSharp from 10.34.0.3385 to 10.35.0.4138. This version adds no new rule IDs
  and no already-enforced rule changed what it reports — all 352 Sonar rule tests pass unchanged.

### Removed

- `MA0212` (use `MemoryMarshal.GetReference` instead of indexing at 0) no longer exists in
  Meziantou.Analyzer as of 3.0.294. This package had it at `warning`, so consumers lose that
  diagnostic — nothing replaces it, and no consumer action is needed. As with `MA0165` in
  [v0.0.13], the now-inert entry is left in `Analyzer.Meziantou.Analyzer.editorconfig` at
  `severity = none` alongside the other long-standing stale entries.

## [v0.0.15]

### Added

- `MA0240` (do not use banned syntax) and `MA0241` (the banned syntax entry is not valid) are now
  enforced as **warnings**. Together they are the syntax-level counterpart of this package's
  `BannedSymbols.txt` / `RS0030` setup: instead of banning an API, they let a project ban a
  *language construct* — `goto`, `lock`, primary constructors, nested conditional expressions,
  methods with too many parameters — and explain what to use instead, without anyone writing a
  dedicated analyzer.
  - `MA0240` reports each construct listed in a `BannedSyntaxes.txt` file, with that entry's
    message. Each line is either the case-sensitive name of a `Microsoft.CodeAnalysis.CSharp.SyntaxKind`
    member (`GotoStatement`), which is matched in a single pass over the syntax tree, or an XPath 1.0
    query over the tree exposed as an XML document (`//ClassDeclaration/ParameterList`). As of
    Meziantou.Analyzer 3.0.265/3.0.266 those XPath queries can also read the semantic model through
    a `semantic:` attribute family, so an entry can select a construct by the type or symbol it
    binds to rather than by shape alone — a query that uses no `semantic:` prefix never requests a
    semantic model, so it stays cheap.
  - `MA0241` reports the lines of that file which `MA0240` cannot apply — a misspelled `SyntaxKind`
    member (the names are case-sensitive, so `gotostatement` is invalid), an invalid XPath query, a
    query that returns something other than a node-set, an undefined namespace prefix, or an unknown
    `semantic:` attribute. The remaining valid lines still apply, so the diagnostic exists precisely
    so that a typo cannot silently disable a ban.
- **Neither rule changes anything for existing consumers.** Both are enabled at `warning` upstream
  by default and this package leaves them there, but `MA0240` does nothing at all until a project
  supplies a banned syntax file, and this package ships none — the choice of which language
  constructs to ban belongs to the consuming repository, not to these standards. To use them, add a
  `BannedSyntaxes.txt` beside a project or at the root of the repository; Meziantou.Analyzer picks
  up the closest one the way MSBuild finds the closest `Directory.Build.props`, and also reads any
  `BannedSyntaxes.*.txt` added explicitly as an `AdditionalFiles` item. Set
  `MeziantouIncludeBannedSyntaxesFile=false` in a `Directory.Build.props` to stop that automatic
  discovery.

### Changed

- Bumped Meziantou.Analyzer from 3.0.259 to 3.0.266. `MA0240` and `MA0241` are the only new rule
  IDs. Upstream also fixed a false positive in `MA0005` (no longer reported for the `params` array
  synthesized by a collection expression) and in `MA0028` (no longer reported for the concatenation
  of constant strings and chars); both are configured to `none` in this package, so those fixes are
  invisible to consumers. `MA0234`, which this package enforces at `warning`, had its internal
  collections swapped from concurrent to locked ones with no change to what it reports.

## [v0.0.14]

### Added

- Twelve new rules covering `System.Diagnostics.Tracing.EventSource` correctness are now enforced
  as **warnings**. ETW builds an event's manifest reflectively from the concrete `EventSource`
  subclass, and `EventSource` swallows manifest-construction failures by design, so every defect in
  this family is silent at compile time *and* at runtime — the event simply never fires, or is
  decoded against the wrong schema. They fall into three groups:
  - *Shape of the type* — `MA0226` (an `EventSource` subclass should be `sealed`), `MA0233` (an
    abstract `EventSource` must not declare event methods), `MA0231` (an event method must not be
    `static`) and `MA0232` (an event method must not be an explicit interface implementation).
    Each describes a member that ETW's reflective discovery cannot see.
  - *Event identity* — `MA0228` (the event id must be greater than zero; ETW reserves `0`),
    `MA0229` (the id is already used by another event) and `MA0230` (the name is already used).
    Note that an event's name **is its method name**, so `MA0230` fires on overloads, not on the
    `EventName` argument.
  - *What is actually written* — `MA0234` (the id passed to `WriteEvent` must match the `[Event]`
    attribute), `MA0235` (the payload must match the method's parameters — an arity check),
    `MA0236` (the payload must use the parameters' declared order), `MA0237` (a method calling
    `WriteEventWithRelatedActivityId` must declare the related activity id as its first parameter,
    named `relatedActivityId`) and `MA0238` (the parameter type is not one ETW can serialise —
    `DateTime`, `Guid`, `byte[]`, `IntPtr`, enums, `string` and the primitives are; `Uri`, `object`,
    `DateTimeOffset`, `decimal` and collections are not).
- `MA0227` (avoid using `Enumerable.Contains` on a set) is now enforced as a **warning**. It fires
  on the two shapes where a set's O(1) lookup silently degrades to a linear scan: passing a
  comparer (`set.Contains(value, StringComparer.Ordinal)`, which has no `ICollection<T>` fast path
  at all), and searching for a value whose type differs from the set's element type (an `object` in
  a `HashSet<string>`, say). `Enumerable.Contains` only delegates to the set's own lookup when the
  source implements `ICollection<T>` *for the searched value's type*. Covers `HashSet<T>`,
  `ISet<T>`, `IReadOnlySet<T>` and `IImmutableSet<T>` receivers.
- `MA0239` (use `typeof` instead of `GetType()` when the type is sealed) is now enforced as a
  **warning**. When the receiver's static type is `sealed`, `GetType()` is a virtual call that can
  only ever return that one type, so `typeof(T)` is exactly equivalent, resolved at compile time,
  and cannot throw on a null receiver. Upstream ships this rule at `suggestion`; it is enforced
  here at `warning` because it fires only on that narrow, mechanically fixable shape — unlike
  `MA0214`/`MA0215`/`MA0217`/`MA0219`, which were deliberately downgraded for firing on ubiquitous
  idiomatic code.

All fourteen rules are disabled by default upstream; this package turns each of them on.

### Changed

- Bumped Meziantou.Analyzer from 3.0.228 to 3.0.259. The fourteen rules above are the only new rule
  IDs, but upstream also widened three rules this package already enforces: `MA0206` now also
  reports on `record struct` and interface declarations, `MA0068` now reports on
  `[NotNullIfNotNull]` parameter and property placements, and `MA0179` now detects a constant on
  the left-hand side of a length comparison. `MA0209` and `MA0210` each had false positives fixed,
  so they should fire slightly less often. `MA0070` (enforced here at `suggestion`) now reports on
  every declaration that can be obsolete. Other rules changed upstream in this range — `MA0018`,
  `MA0028`, `MA0051`, `MA0089`, `MA0147`, `MA0148` and `MA0149` — are all configured to `none` in
  this package, so those changes are invisible to consumers.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 10.0.400 to 10.0.401. No new or removed rule IDs.
- Bumped SonarAnalyzer.CSharp from 10.33.0.1635 to 10.34.0.3385. No new or removed rule IDs, but
  five rules — `S1264`, `S2692`, `S3249`, `S3885` and `S6670` — became disabled-by-default
  upstream. This package sets each of them to `warning` explicitly, so **nothing changes for
  consumers**; only the regenerated metadata comments in
  `Analyzer.SonarAnalyzer.CSharp.editorconfig` moved.

## [v0.0.13]

### Added

- `MA0221` (`TryGetValue` method should use `[MaybeNullWhen(false)]` on the value parameter) is now
  enforced as a **warning**. It fires only on the `IDictionary<TKey, TValue>.TryGetValue`
  implementation of a type, and only when the `out` parameter is nullable-annotated (`out TValue?`)
  but carries no `[MaybeNullWhen(false)]`. Without the attribute a caller in a nullable context is
  not told that the value is only meaningful when the method returned `true`, so the compiler
  cannot warn about dereferencing it on the `false` path.
- `MA0222` (`JsonSourceGenerationOptions` should set `RespectNullableAnnotations`) and `MA0223`
  (`JsonSourceGenerationOptions` should set `RespectRequiredConstructorParameters`) are now enforced
  as **warnings**. Both fire on any `JsonSerializerContext`-derived type whose
  `[JsonSourceGenerationOptions]` attribute does not explicitly set the property — including a type
  with no such attribute at all. Setting either property to `true` or `false` satisfies the rule; a
  single `[JsonSourceGenerationOptions(JsonSerializerDefaults.Strict)]` satisfies both, since
  `Strict` configures each of them.
- `MA0224` (`JsonSerializerOptions` should set `RespectNullableAnnotations`) and `MA0225`
  (`JsonSerializerOptions` should set `RespectRequiredConstructorParameters`) are now enforced as
  **warnings**. These are the runtime counterparts of the two rules above, firing on a
  `new JsonSerializerOptions(...)` expression that never sets the property — whether in the object
  initializer or by later assignment. Both `System.Text.Json` options default to `false` for
  backwards compatibility, which means deserialization silently tolerates a `null` for a
  non-nullable reference type and a missing `required` constructor parameter; the rules force that
  choice to be made explicitly. `JsonSerializerDefaults.Strict` again satisfies both, and the copy
  constructor (`new JsonSerializerOptions(other)`) is exempt.

All five rules are disabled by default upstream; this package turns each of them on at `warning`.

### Changed

- Bumped Meziantou.Analyzer from 3.0.200 to 3.0.228. The five rules above are the only new rule
  IDs; no already-enforced rule changed behaviour in this project's test suite.

### Removed

- `MA0165` (make interpolated string) no longer exists in Meziantou.Analyzer as of this version. It
  was already configured at `severity = none` in this package, so nothing changes for consumers;
  the now-inert entry is left in `Analyzer.Meziantou.Analyzer.editorconfig` alongside the other
  long-standing stale entries.

## [v0.0.12]

### Added

- `MA0220` (the configured regular expression is not valid) is now enforced as a **warning**. It
  does not analyse source code — it validates `.editorconfig` option values, reporting when one of
  the regex-valued options (`MA0003.excluded_methods_regex`, `MA0104.namespaces_regex`, and the
  legacy misspelled `MA0104.namepaces_regex`) cannot be compiled to a `Regex`. Without it a typo in
  one of those options silently changes the owning rule's behaviour. Note that it validates the
  value regardless of whether the owning rule is itself enabled.
- `MA0218` (the language attribute is empty) is now enforced as a **warning**. It fires when the
  `language`/`lang` attribute of a `<c>` or `<code>` element in an XML comment is present but has
  no value, e.g. `/// <summary>Sample <c language="">{ "value": 1 }</c>.</summary>` — an
  unambiguous typo rather than a missing optional convention.
- `MA0219` (set the language attribute in XML comment) is enforced as a **suggestion**, not a
  warning, so it surfaces as a note without failing a build. It fires on *every* `<c>`/`<code>`
  element that has no `language` attribute, so at `warning` it would break the build of
  essentially any consumer that documents its API. The attribute is only a convention — it is not
  part of the XML documentation comment specification, tools may ignore it, and upstream ships the
  rule at `hidden` severity for exactly that reason. This mirrors the existing `MA0214`/`MA0215`/
  `MA0217` decisions, and the rationale is recorded in the header of
  `Analyzer.Meziantou.Analyzer.editorconfig`. Note the rule does not fire when the element contains
  a single C# keyword — `MA0154` already covers that case with `<see langword="..." />`.

### Changed

- Bumped Meziantou.Analyzer from 3.0.177 to 3.0.200. The three rules above are the only new rule
  IDs; no already-enforced rule changed behaviour in this project's test suite.

## [v0.0.11]

### Changed 

- Set `end_of_line` to `crlf` to ensure consistent line endings across different platforms
- `S3242` reduce severity level from warning to suggestion due to false positives as outlined [here](https://github.com/SonarSource/sonar-dotnet/issues/1036)

## [v0.0.10]

### Added

- `MA0213` (simplify negated boolean expression) is now enforced as a **warning**. It fires on a
  negated `&&`/`||` expression where at least one operand is itself negated, e.g.
  `!(!first && second)`.
- `MA0214` (use `await` instead of returning the task), `MA0215` (return the task instead of
  awaiting it) and `MA0217` (use a static lambda) are enforced as **suggestions**, not warnings, so
  they surface as notes without failing a build. Two deliberate reasons:
  - `MA0214` and `MA0215` are exact inverses that fire on the *same* expression. At `warning` they
    form an unsatisfiable pair — returning a task trips `MA0214`, awaiting it trips `MA0215` — which
    would leave no way to make the build pass.
  - `MA0217` fires on every non-capturing lambda, including idiomatic LINQ, so enforcing it as a
    warning would break the build of essentially any consumer that uses LINQ.

  The rationale is also recorded in the header of `Analyzer.Meziantou.Analyzer.editorconfig`.
- `MA0216` (remove unnecessary closed modifier) is configured as a **warning**, but only actually
  enforces for consumers whose SDK ships Roslyn 5.9 or newer. Meziantou.Analyzer multi-targets
  Roslyn, and the analyzer behind `MA0216` exists only in its `roslyn5.9` folder — the compiler
  picks the folder matching its own Roslyn version, so on older SDKs no loaded analyzer defines the
  id and the editorconfig entry is simply ignored. It is configured rather than omitted so it
  starts enforcing automatically as consumers move to newer SDKs.

### Changed

- Bumped Meziantou.Analyzer from 3.0.140 to 3.0.177. **`MA0130` (GetType() should not be used on
  System.Type instances) no longer fires at all in this release** — an upstream regression, not a
  deliberate narrowing. Its analyzer reports only when the `GetType()` receiver resolves to
  something inheriting `System.Type`; 3.0.140 resolved that receiver through the implicit conversion
  to `object`, while 3.0.177 does not, and since calling `object.GetType()` on a `System.Type`
  receiver always goes through that conversion, the receiver now always resolves to `System.Object`.
  Confirmed by bisection (the same test passes on 3.0.140 and fails on 3.0.177 with an identical
  checkout and SDK) and by five distinct source shapes producing no diagnostic. The rule is
  deliberately left configured at `warning` so it resumes working automatically once upstream is
  fixed; consumers should not rely on `MA0130` coverage in the meantime.
- `MA0023` was broadened upstream and is now titled "Use RegexOptions.ExplicitCapture or named
  groups" (previously "Add RegexOptions.ExplicitCapture"), so named groups now satisfy it. This
  package configures `MA0023` as a suggestion, so the change surfaces as a note.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 10.0.302 to 10.0.400. No new rules are enforced
  and no enforced rule changed behaviour in this project's test suite.
- Bumped SonarAnalyzer.CSharp from 10.31.0.145097 to 10.33.0.1635. No new rules are enforced and no
  enforced rule changed behaviour in this project's test suite.

## [v0.0.9]

### Changed

- Bumped Meziantou.Analyzer from 3.0.125 to 3.0.140. No new rules are enforced, but `MA0060`
  (the return value of the method should be used) is substantially broadened. It previously only
  flagged an ignored `Stream.Read`/`Stream.ReadAsync` result; it now also flags ignored return
  values from `TextReader`/`BinaryReader` reads, the non-mutating `System.String` methods
  (`Trim`, `Replace`, `Substring`, `ToUpper`, `Split`, …), the immutable collection interfaces,
  any method annotated `[Pure]`, and any `bool`-returning `TryParse*` method that has an
  `out`/`ref` parameter — plus `out` parameters marked `[DoNotIgnore]` that are discarded with
  `out _`. Expect new `MA0060` warnings on code that throws these results away; the `TryParse`
  half can be disabled on its own with
  `dotnet_diagnostic.MA0060.enable_tryparse_pattern = false`. The bump also reduces false
  positives in two other enforced rules, `MA0202` (comment-only branches) and `MA0211` (fields).
- Bumped SonarAnalyzer.CSharp from 10.30.0.144632 to 10.31.0.145097. No new rules are enforced —
  the two rules introduced in this release (`S8733`, `S8718`) ship as SonarQube server-side rules
  with no Roslyn analyzer in the NuGet package, so they cannot fire during a build. The bump does
  fix false positives in three already-enforced rules: `S1144` (no longer raised for types
  registered with `Microsoft.Extensions.DependencyInjection`), `S3267` (no longer raised on Entity
  Framework `IQueryable`s), and `S1244` (no longer raised for a NaN check written as
  `x.Equals(double.NaN)`).

## [v0.0.8]

### Fixed

- Fixed `MSB4019` build failures on case-sensitive filesystems (e.g. `ubuntu-latest` CI runners).
  Every previously published version (`0.0.1`–`0.0.7`) shipped with a casing mismatch between an
  MSBuild `<Import Project="...">` path and the actual shipped file name; NTFS/APFS resolve this
  case-insensitively, so it only ever surfaced on Linux. Consumers building on Windows or macOS are
  unaffected and require no changes. The already-published `0.0.1`–`0.0.7` versions on nuget.org are
  not retroactively fixed or re-published — upgrade to `v0.0.8` to unblock Linux builds.
- Added `scripts/CheckImportPathCasing.cs`, a new pre-flight check wired into `New-ReleaseTag.ps1`
  and CI, that verifies every `.props`/`.targets` `<Import Project="...">` resolves with exact,
  case-sensitive casing — preventing this class of bug from shipping again.

### Added

- Four new enforced rules exposed by the analyzer bump below, all at `warning` severity: `MA0212`
  (use `MemoryMarshal.GetReference` instead of indexing at 0), `S8949` (use the overload accepting
  a `CancellationToken`), `S8969` (null-forgiving operators should not be redundant), and `S8970`
  (null-forgiving operators should not be used when nullable warnings are disabled).
- A new `ubuntu-latest` CI job mirroring the existing `windows-latest` job (full
  restore/build/test/pack), guarding against future cross-platform packaging regressions.

### Changed

- Bumped Meziantou.Analyzer from 3.0.123 to 3.0.125.
- Bumped SonarAnalyzer.CSharp from 10.29.0.143774 to 10.30.0.144632.

## [v0.0.7]

### Changed

- `S1309` (track uses of in-source issue suppressions) downgraded from `warning` to
  `suggestion`. Inline overrides (`#pragma warning disable`, `[SuppressMessage]`,
  `// NOSONAR`) for a specific instance no longer fail the build; they still surface as a
  build-time note so the override stays visible.

## [v0.0.6]

### Added

- One new enforced rule from Meziantou.Analyzer 3.0.123, at `warning` severity: `MA0211`
  (use multi-line syntax for XML summary comments).

### Changed

- Bumped Meziantou.Analyzer from 3.0.121 to 3.0.123.
- Bumped Microsoft.CodeAnalysis.NetAnalyzers from 10.0.301 to 10.0.302.
- Bumped SonarAnalyzer.CSharp from 10.28.0.143324 to 10.29.0.143774. No new rules are enforced,
  but `S6444` (regular expressions should be executed with a timeout) now also flags `Regex`
  constructions that the prior analyzer version did not catch; pass a `TimeSpan` timeout
  argument to satisfy the rule.

## [v0.0.5]

### Changed

- Bumped Meziantou.Analyzer from 3.0.115 to 3.0.121.
- Bumped Microsoft.CodeAnalysis.BannedApiAnalyzers from 4.14.0 to 5.6.0.
- Bumped SonarAnalyzer.CSharp from 10.27.0.140913 to 10.28.0.143324.

### Removed

- `S4792` (configuring loggers is security-sensitive) — deprecated upstream by
  SonarAnalyzer.CSharp; the diagnostic is no longer produced by any bundled analyzer.

## [v0.0.4]

### Added

- Two new enforced rules from Meziantou.Analyzer 3.0.115, both at `warning` severity:
  `MA0209` (use `in` keyword for `in` parameter) and `MA0210` (use `in` keyword to call
  the `in` overload).

### Changed

- Bumped Meziantou.Analyzer from 3.0.114 to 3.0.115.

## [v0.0.3]

### Changed

- Bumped Meziantou.Analyzer from 3.0.109 to 3.0.114. No new rules are enforced, but
  `MA0206` (remove unnecessary braces in type declaration) now also flags empty type
  bodies such as `class Foo { }`; replace them with `class Foo;` to satisfy the rule.


## [v0.0.2]

### Added

- Two new enforced rules from Meziantou.Analyzer 3.0.109, both at `warning` severity:
  `MA0207` (`[FixedAddressValueType]` fields must be static) and `MA0208`
  (`[FixedAddressValueType]` fields must be value types).

### Changed

- Bumped Meziantou.Analyzer from 3.0.108 to 3.0.109.


## [v0.0.1]

### Added

- Initial package release with Roslyn analyzers, editorconfig rules, and MSBuild props/targets.
- Seven configurable `Ban*` opt-out toggles: `BanNonUtcDateApis`, `BanInvariantCultureStringComparisonApis`, `BanEnumTryParseWithoutIgnoreCaseApis`, `BanRoundWithoutMidpointRoundingApis`, `BanUseOfCultureInfoConstructorApis`, `BanUseOfTupleInFavourOfValueTupleApis`, `BanUseOfNewtonsoftJsonApis`.
- Bundled analyzers: Meziantou.Analyzer, Microsoft.CodeAnalysis.BannedApiAnalyzers, Microsoft.CodeAnalysis.NetAnalyzers, SonarAnalyzer.CSharp (LGPL-3.0), StyleCop.Analyzers.