# AGENTS.md

## What this is

`Opinionated.DotNet.CodingStandards` is a NuGet **development-dependency package** — not
a code library. It bundles six Roslyn analyzer packages (Meziantou.Analyzer,
Microsoft.CodeAnalysis.BannedApiAnalyzers, Microsoft.CodeAnalysis.NetAnalyzers,
NoComments.Analyzers, SonarAnalyzer.CSharp, StyleCop.Analyzers) plus `.editorconfig` files and MSBuild
`.props`/`.targets`. When installed it turns on strict compiler settings and enforces
code-style, quality, banned-API, and complexity rules on the consuming project.
`SonarAnalyzer.CSharp` is LGPL-3.0; it runs at build time only and is not redistributed.

The package emits **no production assembly** — the shipped payload is the files under
`packages/Opinionated.DotNet.CodingStandards/pkgsrc/`.

## Stack

- C# / .NET. The package project targets `netstandard2.0`; the test project targets `net10.0`.
- Packaging is driven by a hand-maintained `.nuspec` (not auto-generated metadata).
- Tests: **xUnit + Shouldly + CliWrap**. They pack the real package, build a throwaway
  project that references it, and assert on the SARIF build output.
- The test project runs on **Microsoft.Testing.Platform (MTP)**, not VSTest: xunit.v3 4.x dropped
  VSTest support on the .NET 10 SDK. That means the test project is an `Exe`, `global.json` carries
  `"test": { "runner": "Microsoft.Testing.Platform" }`, and there is no reference to
  `Microsoft.NET.Test.Sdk` or `xunit.runner.visualstudio` (both are VSTest components). The
  practical consequence is the filter syntax below — plain `dotnet test` is unchanged.

## Commands

```powershell
dotnet build Opinionated.DotNet.CodingStandards.slnx          # build (warnings = errors)
dotnet test  Opinionated.DotNet.CodingStandards.slnx          # run the integration tests
dotnet test --no-build -- --filter-class "*CodeAnalysisRulesDesign*"   # run one test class
dotnet test --no-build -- --filter-namespace "*CodeAnalysisRules*"     # run a subdirectory of classes
dotnet test --no-build -- --filter-method "*MyNewTestMethod*"          # run one test method
dotnet ./scripts/CheckNugetDependenciesMatchProps.cs          # verify nuspec deps == Directory.Packages.props
Invoke-Pester -Path scripts/Factory/tests                     # Factory module tests (Pester 5+)
```

**Do not use `--filter "FullyQualifiedName~..."`.** That is VSTest syntax; passing it routes
`dotnet test` down the VSTest path, which errors out on the .NET 10 SDK. MTP filter options go
after a bare `--` so they reach the test app: `--filter-class`, `--filter-method`,
`--filter-namespace`, `--filter-trait` and their `--filter-not-*` counterparts, all glob-based.

CI builds with `-c Release`. Tests spin up real `dotnet pack`/`dotnet build` processes,
so they need network access to nuget.org and are slower than typical unit tests (~40 min full suite).

## Test speed

**Always verify a new test in isolation first** using a filter before running the full suite:

```powershell
dotnet build
dotnet test --no-build -- --filter-method "*MyNewTestMethod*"
```

**Skip the full suite and commit directly** when ALL of the following hold — these changes
cannot regress existing tests:

1. The only source changes are new `[Fact]` methods added to existing `*Should.cs` test classes
   (and/or removing the corresponding `[RuleDoc]` entry from `UntestableRules.cs`)
2. No changes to shared test helpers: `ProjectBuilder`, `PackageFixture`, `PathHelpers`,
   `RuleReferenceGenerator`, `RuleDocAttribute`, or any file under `tests/*/Helpers/`
3. No changes to package content: `pkgsrc/`, `*.editorconfig`, `*.nuspec`, `Directory.Packages.props`

If **any** of those conditions is false, run the full suite (`dotnet test`) before committing.

## Project structure

- `src/` — the package project (uses `NuSpecFile`, `GeneratePackageOnBuild` is on, so
  **every build packs**).
- `packages/.../pkgsrc/` — the actual shipped payload: `build/`, `buildTransitive/`,
  `buildMultiTargeting/` MSBuild logic, and `config/*.editorconfig` + `defaultBannedApis/`.
- `tests/` — integration tests and their helpers (`ProjectBuilder`, `PackageFixture`).
  - Top-level `*Should.cs` files cover cross-cutting concerns (happy path, package metadata,
    StyleCop, banned-API).
  - Large test classes are split into logically-grouped files under a folder named after the
    originator: `CodeAnalysisRules/`, `CodingStandards/`, `MeziantouAnalyzers/`,
    `SonarAnalyzerRules/`. Each split file is named `<OriginalClass><Group>Should.cs` and
    its namespace mirrors the folder.
  - `UntestableRules.cs` holds class-level `[RuleDoc]` entries for rules that cannot be
    triggered by the single-project build harness.
- `scripts/` — `dotnet` file-based apps (dependency sync, editorconfig and rule-reference
  generators, import casing) and the release-tag scripts.
  - `scripts/Factory/` — the **Factory** (see §Factory).
- The solution **dogfoods itself** via `Directory.Build.props`/`.targets`, which import
  the package's own props/targets.

## Key file paths

| Purpose | Path |
|---------|------|
| Test base class | `tests/Opinionated.DotNet.CodingStandards.Tests/CodingStandardsTestBase.cs` |
| SARIF assertion helper | `tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/BuildOutputFile.cs` |
| Throwaway project builder | `tests/Opinionated.DotNet.CodingStandards.Tests/Helpers/ProjectBuilder.cs` |
| Untestable rules catalog | `tests/Opinionated.DotNet.CodingStandards.Tests/UntestableRules.cs` |
| Analyzer editorconfigs | `packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers/` |

## Canonical test pattern

```csharp
public class MyAnalyzerRulesShould(PackageFixture fixture, ITestOutputHelper testOutputHelper)
    : CodingStandardsTestBase(fixture, testOutputHelper)
{
    [Fact]
    [RuleDoc("RULEXX", "Rule description", HelpLink = "https://...")]
    public async Task ShortDescriptionOfViolation()
    {
        using var project = await CreateProjectBuilderAsync(
            // optional: properties: [("NuGetAudit", "false")],
            // optional: packageReferences: [("Microsoft.Extensions.Logging.Abstractions", "10.0.0")]
        );
        await project.AddFileAsync("Program.cs", """
            namespace test;
            // ... code that TRIGGERS the rule ...
            public static class Program { public static int Main() => 0; }
            """);
        var buildOutput = await project.BuildAndGetOutputAsync();
        buildOutput.HasError("RULEXX").ShouldBeTrue();
    }
}
```

**`BuildOutputFile` assertion API** (all methods are on the value returned by `BuildAndGetOutputAsync`):
- `buildOutput.HasError("RULEID")` — rule fires as `error` (most common — package sets most rules to `warning` which the ErrorLog treats as `error`)
- `buildOutput.HasWarning("RULEID")` — rule fires as `warning`
- `buildOutput.HasNote("RULEID")` — rule fires as `note`
- `buildOutput.HasError()` — any error exists (used in happy-path / negative tests)

## How to add a new rule test

1. **Find the right file** — pick the `*Should.cs` file for the rule's analyzer family:
   `CodeAnalysisRules/`, `MeziantouAnalyzers/`, `SonarAnalyzerRules/`, or a top-level file
   (e.g. `StyleCopAnalyzersShould.cs`). Keep files under 1000 lines; create a new split file
   if the target is near that limit.
2. **Write the test** using the canonical pattern above.
3. **Remove from `UntestableRules.cs`** if a class-level `[RuleDoc]` for this rule ID already
   exists there.
4. **Verify in isolation** before committing:
   ```powershell
   dotnet build
   dotnet test --no-build -- --filter-method "*MyNewTestMethod*"
   ```

## Test conventions

Every active rule must be covered by exactly one `[RuleDoc]` attribute — enforced by
`RuleDocCoverageShould`. Keep these rules in mind when adding or modifying tests:

- **Positive tests** get a method-level `[RuleDoc]`:
  ```csharp
  [Fact]
  [RuleDoc("CA1000", "Do not declare static members on generic types",
      HelpLink = "https://learn.microsoft.com/...")]
  public async Task ProhibitStaticMembersOnGenericTypes() { ... }
  ```
- **Negative and toggle tests** must NOT carry `[RuleDoc]`.
- **Untestable rules** — those that cannot fire in the single-project build harness — get a
  class-level `[RuleDoc]` in `UntestableRules.cs` with a non-null `Untestable` reason.
- **One `[RuleDoc]` per rule ID** across the entire test assembly; the coverage test enforces
  uniqueness.
- **Before marking a rule untestable, exhaust the precondition checklist first:** (1) add a
  real `PackageReference` if the rule guards on a type in an external package; (2) use stub
  types for type-existence gates; (3) pin `LangVersion=12` if C# 13 overload routing might
  redirect calls to a new span overload the analyzer can't match. Only record a rule as
  untestable when a structural reason applies:
  - **EnforceOnBuild.Never** — certain IDE rules are tagged `Never` in the Roslyn source;
    they never emit diagnostics at `dotnet build` regardless of editorconfig severity.
  - **IDE Features-assembly gate** — the reporting analyzer lives in
    `Microsoft.CodeAnalysis.CSharp.Features` (IDE/LSP only), not the build-time CodeStyle
    package. Check the source path: `Analyzers/` = builds; `Features/` = IDE-only.
  - **NetFramework mscorlib gate** — rules that check `System.String` is in `mscorlib`
    structurally cannot fire on `net10.0` (it lives in `System.Private.CoreLib`).
  - **Formatter-backed** — rules that emit `IDE0055` instead of their own ID at build time;
    the rule ID itself never appears in SARIF.
- Keep test files under **1000 lines**. If a file grows past that, split it into a new
  subdirectory using the `<OriginalClass><Group>Should` naming convention above.

## Code style

This repo enforces its own standards — the build treats analyzer warnings as errors.
Don't fight the analyzers; write code that passes them: file-scoped namespaces, `var`,
braces on all control flow, language keywords over BCL type names, `readonly` fields,
correct modifier order. If a rule genuinely shouldn't apply, change the editorconfig
deliberately rather than suppressing inline. Review-time judgement calls (dogfooding, where
explanations go instead of comments) live in `CODING_STANDARDS.md`.

## Critical constraints

- **Keep `.nuspec` `<dependencies>` in sync with `Directory.Packages.props`.** Versions
  must match exactly; the script above and a CI step enforce it. Update both together.
- **A given .NET analysis rule can be configured only once** across all the imported
  global editorconfig files — don't duplicate a `dotnet_diagnostic.<id>.severity` line in
  two files under `config/`.
- The `pkgsrc/**` glob in the `.nuspec` ships everything under `pkgsrc/` — anything added
  there becomes part of the public package.
- **InternalsVisibleTo auto-injection.** The package auto-injects an `InternalsVisibleTo`
  attribute pointing at the test project, silently suppressing friend-assembly-sensitive
  CA rules. Opt back in by adding an `.editorconfig` to the throwaway project
  (`CreateProjectBuilderAsync` has no parameter for it):
  ```csharp
  await project.AddFileAsync(".editorconfig", """
      [*.cs]
      dotnet_code_quality.CA1852.ignore_internalsvisibleto = true
      """);
  ```

## Factory

The **Factory** (`.github/workflows/update-nuget-packages.yml`) carries a NuGet bump from
detection to merge with no human. An Analyzer bump (any bundled analyzer outdated) goes on to
a published patch release; a Lightweight bump (only other packages outdated) stops at the
merge. It runs only on `workflow_dispatch` for now; the Monday 08:30 UTC schedule is commented
out until the first dry runs are reviewed (#69). The dispatch inputs:

| Input | Effect |
|-------|--------|
| `dry_run` | No GitHub writes; the generated bodies, changelog and diffs are uploaded as artifacts. |
| `force_package` | `Name@version`: treat that one package version as the only target, even when nothing is outdated. |
| `resume_prd` | PRD number: continue an unfinished Analyzer bump on its branch from the next open Ticket. |
| `release_version` | `vX.Y.Z`: only run release-check, release and await-publish for a version already merged with its changelog heading (e.g. after a failed release). With `dry_run`, only the checks run. |

```powershell
gh workflow run update-nuget-packages.yml -f dry_run=true -f force_package=Meziantou.Analyzer@3.0.359
gh workflow run update-nuget-packages.yml -f resume_prd=140
```

Secrets (repo secrets the maintainer configures):
- `FACTORY_TOKEN` — every push, issue, PR, merge and tag. Writes made with `GITHUB_TOKEN`
  don't trigger CI or `release.yml`. Only script steps receive it; dry runs never do.
- `CLAUDE_CODE_OAUTH_TOKEN` — only the Claude steps (Ticket tests, build repair, release notes).

Names: PRD `Update packages YYYY-MM-DD`, branch `feat/<PRD>-update-packages-YYYY-MM-DD`;
a Lightweight bump has no PRD and uses `feat/update-packages-YYYY-MM-DD`. While a Factory PRD
or PR is open, a run without `resume_prd` skips.

Code: `scripts/Factory/`. Pure logic lives in `Factory.psm1`, tested with Pester in
`scripts/Factory/tests/` (fixtures under `tests/fixtures/`, run by CI). Thin orchestration
scripts wrap it with `gh`, `git`, `dotnet` and `claude -p`; `prompts/` holds the Claude
prompt templates. Put new deterministic logic in the module with a Pester test; orchestration
scripts and the workflow are checked by dry runs, and the workflow's token isolation also by
`tests/FactoryWorkflow.Tests.ps1`. Claude only edits files and never receives a
write token; scripts make every check and every GitHub write
(`docs/adr/0001-factory-agentic-boundary.md`). The `/update-nuget-packages` skill runs the same
scripts interactively; their `-Local` switch uses your own `gh` login and git credentials.

Isolation rules for Factory changes:
- Claude, and every build or test of code Claude wrote, runs as the sandbox user
  (`Initialize-FactorySandbox.ps1`, `Invoke-FactorySandbox`/`Invoke-FactoryClaude` in
  `Sandbox.ps1`). Never run repo code as the runner user in a job that holds `FACTORY_TOKEN`
  once Claude may have edited the repo. Split the job instead, and give the token only to the
  second job (see `open-pr`/`publish-pr` and `release-check`/`release`). A token step after a
  Claude step never runs the edited checkout's Factory scripts. ADR 0001 has the full rule.
- Scripts that commit or push call `Enable-FactoryGitIsolation` (no hooks, no global or system
  git config) unless `-Local`.
- Call native commands through `Invoke-Native`. Quote the end-of-options marker (`'--'`):
  PowerShell drops a bare `--` before any function sees it. Never pass a `*` through it: on
  Linux PowerShell expands it to matching file names. Filter in PowerShell instead, or call
  the command directly with a quoted literal. `tests/Actions.Tests.ps1` checks both rules.

Failures: `notify-failure` comments on the PRD (Analyzer bump) or PR (Lightweight bump) and
assigns the repo owner. A failure before either exists opens a tracking issue instead.

Recovering from a freshness failure ("A newer analyzer adds rules"): a newer Bundled analyzer
version with new rules came out during the run, and `open-pr` failed before pushing.
Re-dispatching with `resume_prd` alone fails the same way. Instead:
1. Check out the PRD's branch and run `/update-nuget-packages`. It resumes the PRD.
2. At the freshness checkpoint (skill step 5.1), choose **Extend**: keep the newer version, add
   a Ticket for each new rule, record the rules and version in the PRD's `factory-state`
   comment, then commit and push the bump.
3. Finish the Tickets locally, or dispatch with `resume_prd: <PRD>` to let the Factory do them.

## Agent skills

### Issue tracker

Issues, PRDs and tickets are GitHub issues on this repo, managed with `gh`. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`), plus `prd`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context. See `docs/agents/domain.md`.

## Git & boundaries

- **Never commit or push directly to `main`.** All changes must land via a feature branch
  and PR.
- **Branch naming — PRD-linked work:** PRDs and tickets are GitHub issues. Every ticket
  that is a sub-issue of PRD issue `#N` commits to `feat/<N>-<slug>`, where `<slug>` is the
  PRD's title in kebab-case. Example: tickets under PRD #61 "Renovate branch protection"
  all land on `feat/61-renovate-branch-protection`.
- **Branch naming — standalone issues:** an issue with no parent PRD commits to
  `feat/<number>-<slug>` from its own number and title. Example: #70 "Fix something" →
  branch `feat/70-fix-something`.
- **Unexpected branch:** when invoked on a branch that does not match the expected name
  derived from the issue, warn the user and default to refusing — do not mix unrelated
  issues onto the same branch. Ask the user to switch branches manually.
- Commit/push only when asked.
- **Never commit secrets** (e.g. the NuGet.org API key) — they belong in CI secrets, not
  the repo.
- Skills under `.claude/skills/` are intentionally **.NET-generic and project-agnostic** —
  keep them free of project-specific class names when editing. The exception is
  `update-nuget-packages`, which drives this repo's Factory scripts; it may name scripts and
  files, but still no test class names.
