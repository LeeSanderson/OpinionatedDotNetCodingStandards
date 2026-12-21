## Problem Statement

The analyzer packages included in `Opinionated.DotNet.CodingStandards` have been updated to
newer versions. The updated packages expose new diagnostic rules that are not yet covered by
the test suite.

## Solution

Update the outdated analyzer package versions in `Directory.Packages.props` and `.nuspec`,
regenerate all analyzer editorconfigs, and add test coverage for each newly-discovered rule.

## Updated Packages

| Package | Old Version | New Version |
|---------|------------|------------|
| Meziantou.Analyzer | 3.0.357 | 3.0.359 |
| SonarAnalyzer.CSharp | 10.38.0.16364 | 10.39.0.17000 |

Other packages bumped on this branch to satisfy CI's `--fail-on-updates` gate (not shipped, no
changelog entry): Shouldly 4.3.0 → 4.4.0.

## Newly Discovered Rules

| Rule ID | Editorconfig | Status |
|---------|-------------|--------|
| MA0249 | Meziantou.Analyzer.editorconfig | Added |
| MA0250 | Meziantou.Analyzer.editorconfig | Added (already has a Rule doc) |
| S9500 | SonarAnalyzer.CSharp.editorconfig | Added |
| S9426 | SonarAnalyzer.CSharp.editorconfig | Stale |

## User Stories

1. As a maintainer, I want the analyzer packages updated so that new rules are enforced on
   consuming projects.
2. As a maintainer, I want each new rule covered by a test so that the package's rule coverage
   is verified.
3. As a maintainer, I want the test suite to remain green after the update so that the package
   remains releasable.

## Implementation Decisions

- `Directory.Packages.props` and `.nuspec` versions are updated in lockstep (the
  `CheckNugetDependenciesMatchProps.cs` script enforces this).
- `scripts/UpdateAnalyzerEditorConfigs.cs` is re-run after each package bump to pick up
  added/stale rule IDs in the editorconfig files.
- Each new rule gets its own issue with guidance on how to write the test and which preconditions
  to exhaust before marking a rule untestable.

## Testing Decisions

- Each new rule needs exactly one `[RuleDoc]` attribute — either a method-level one on a
  `[Fact]` test, or a class-level one in `UntestableRules.cs`.
- Before marking any rule untestable, exhaust the precondition checklist (see AGENTS.md and each
  per-rule issue).
- Run new tests in isolation: `dotnet test --no-build -- --filter-method "*MyNewTest*"` (the test
  project runs on Microsoft.Testing.Platform, so filters go after a bare `--` and are glob-based;
  the old `--filter "FullyQualifiedName~..."` VSTest form fails on the .NET 10 SDK).
- Only run the full suite if shared helpers or package content changed.

## Out of Scope

- Rule coverage for non-analyzer dependencies (e.g., `xunit`, `CliWrap`). Any that were outdated
  are bumped on this branch — CI's repo-wide `--fail-on-updates` gate leaves no choice — but they
  are not part of the published package, so they get no issue here and no changelog entry.
- Changing rule severities for existing rules — that is a separate, deliberate change.

## Further Notes

The editorconfig update script adds every new rule at `warning`, whatever its upstream default.
Review the `Added:` output to identify rules that might warrant a different severity.

Opened by [this Factory run](https://github.com/o/r/actions/runs/1).

<!-- factory-state: {"date":"2026-12-21","analyzers":[{"name":"Meziantou.Analyzer","from":"3.0.357","to":"3.0.359"},{"name":"SonarAnalyzer.CSharp","from":"10.38.0.16364","to":"10.39.0.17000"}],"others":[{"name":"Shouldly","from":"4.3.0","to":"4.4.0"}],"added":[{"id":"MA0249","package":"Meziantou.Analyzer"},{"id":"MA0250","package":"Meziantou.Analyzer"},{"id":"S9500","package":"SonarAnalyzer.CSharp"}],"newlyStale":[{"id":"S9426","package":"SonarAnalyzer.CSharp"}]} -->
