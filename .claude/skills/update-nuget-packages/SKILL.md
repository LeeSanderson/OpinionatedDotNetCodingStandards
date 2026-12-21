---
name: update-nuget-packages
description: Check NuGet packages for newer versions. For the six owned analyzer packages, autonomously drive the entire release end-to-end — PRD and issues, /implement-spec, cleanup, changelog, PR with auto-merge, tag, and a published NuGet release. For any other package (e.g. xunit, Shouldly, CliWrap, Microsoft.NET.Test.Sdk), take a lightweight path instead — update the version reference, build, test, and commit directly, with no PRD or release. Use when the user wants to bump NuGet dependencies (analyzer or not) or asks "are there any NuGet updates?".
---

# Update NuGet Packages

This skill has two paths — see "Choosing a path" immediately below before doing anything else.

**PATH = full** — for the six analyzer packages this skill fully owns. Check them for new
versions and, if any are found, run the whole release lifecycle autonomously: apply the version
bump, regenerate editorconfigs, open a PRD issue with per-rule sub-issues, implement them via
`/implement-spec`, confirm they are closed, update the changelog, open a PR, merge it once it's green, and cut +
publish the new patch release.

**PATH = lightweight** — for every other package (e.g. `xunit`, `Shouldly`, `CliWrap`,
`Microsoft.NET.Test.Sdk`). Update its single version reference, run a full build and test pass,
and commit directly on a feature branch — no PRD, no issues, no editorconfig regeneration, no
changelog, no release. See "Lightweight path" near the end of this document.

## Choosing a path

- **PATH = "full"** when the package(s) this invocation is about include any of the six owned
  analyzer packages — `Meziantou.Analyzer`, `Microsoft.CodeAnalysis.BannedApiAnalyzers`,
  `Microsoft.CodeAnalysis.NetAnalyzers`, `NoComments.Analyzers`, `SonarAnalyzer.CSharp`,
  `StyleCop.Analyzers`. This is
  also the default when the skill is invoked generically with no specific package named (e.g.
  "are there any NuGet updates?") — steps 1–12 below check exactly these six packages.
- **PATH = "lightweight"** only when every package this invocation is about is outside that list
  of six — whether the invocation names one specific non-analyzer package directly (e.g. "bump
  CliWrap to the latest version", or a package flagged by the dependency-check workflow's
  tracking issue) or several non-analyzer packages at once.
- If the invocation mixes at least one owned analyzer package with one or more non-analyzer
  packages, PATH is always **"full"** for the analyzer package(s): handle those via steps 1–12. An
  analyzer-package bump never takes the lightweight shortcut, even when it arrives bundled with
  unrelated packages.

> **The repo-wide outdated gate overrides the tempting split here.** CI runs
> `dotnet tool run dotnet-outdated <solution> --fail-on-updates` (`.github/workflows/ci.yml`, step
> "Check for outdated packages"), which fails the PR when **any** referenced package in the
> solution has a newer version — analyzer or not. So a full-path run cannot defer non-analyzer
> bumps to a later invocation and still merge: the PR sits red until every package is current.
>
> Resolve it by scope, not by path. On a full-path run, **every** outdated package gets bumped on
> the same branch, but only the six owned analyzer packages get the PRD/issue/changelog treatment:
>
> | | Bumped on the PRD branch? | Gets PRD + per-rule issues? | Gets a CHANGELOG entry? |
> |---|---|---|---|
> | Owned analyzer package | yes | yes | yes |
> | Any other outdated package | **yes — CI requires it** | no | no — it is not a dependency of the published package (the `.nuspec` lists only the six analyzers) |
>
> A *lightweight* invocation is still the right path when no analyzer package is involved at all;
> it just cannot be used to postpone a non-analyzer bump that is blocking a full-path PR.

Skip straight to "## Lightweight path" near the end of this document when PATH = lightweight.
Continue with step 0 immediately below when PATH = full.

## What "autonomous" means here — read before invoking

This section describes PATH = full only; the lightweight path has no comparable multi-step
release lifecycle to be autonomous about — see "## Lightweight path" for its much shorter list of
checkpoints.

Once you decide there's an update to apply, this skill does not stop to ask before each subsequent
step — it commits, pushes, opens a PR, merges to `main`, tags, and triggers a real publish to
NuGet.org, all in one run, because that end-to-end automation is exactly what was asked for. The
checkpoints that remain are the ones spelled out below, not a general "pause and confirm":

- Step 10's commit is **local only** — nothing is pushed until step 12.5, so up to that point a
  human still has a natural window to `git reset`/inspect before anything becomes visible upstream.
- Step 11 only continues into step 12 on an unambiguous, fully-successful `/implement-spec` run
  (every sub-issue of the PRD closed as completed). Anything less and the run stops and
  reports — it does not guess or partially proceed.
- Steps 12.6, 12.8, and 12.9 each have a **stop-and-notify-loudly** condition (PR won't merge,
  `New-ReleaseTag.ps1` fails, the release workflow fails). None of those are ever silently retried,
  forced through, or worked around — see the Rules section.

## 0. Detect context

Before doing anything else, capture two facts that control later steps:

**Current branch:**

```powershell
git rev-parse --abbrev-ref HEAD
```

Set `ON_FEATURE_BRANCH = true` when the result is anything other than `main` or `master`.

**Active PRD:**

PRDs and tickets are GitHub issues — see `docs/agents/issue-tracker.md`. When the current branch
matches `feat/<N>-<slug>`, check whether `#N` is an open PRD:

```powershell
gh issue view <N> --json number,title,state,labels
```

Set `ACTIVE_PRD_EXISTS = true` and record `ACTIVE_PRD = <N>` when it is `OPEN` and labelled `prd`.

**Combined flag — extend mode:**

`EXTEND_MODE = ON_FEATURE_BRANCH AND ACTIVE_PRD_EXISTS`

When `EXTEND_MODE` is true, steps 3 and 8 behave differently (detailed below). Steps 1–2, 4–7, 9–12 are unchanged.

## 1. Read current versions

Read `Directory.Packages.props` to capture the current versions of all six analyzer packages:

- `Meziantou.Analyzer`
- `Microsoft.CodeAnalysis.BannedApiAnalyzers`
- `Microsoft.CodeAnalysis.NetAnalyzers`
- `NoComments.Analyzers`
- `SonarAnalyzer.CSharp`
- `StyleCop.Analyzers`

## 2. Check NuGet for newer versions

For each package, fetch its version list from NuGet:

```
GET https://api.nuget.org/v3-flatcontainer/{package-id-lowercased}/index.json
```

Parse the `versions` array. Strategy per package:

For **all six** packages, select the highest version that has no pre-release suffix (no `-` in
the version string). Never move a package onto a pre-release build.

This includes `StyleCop.Analyzers`. It used to ship only betas, so this package once tracked its
pre-release builds. Since 1.3.180 it has stable releases, and the package depends on those. A
newer beta (e.g. `1.4.x-beta`) is not an update. `dotnet-outdated` agrees: when the current
version is stable it ignores newer pre-releases, so CI's gate never asks for one. If you think a
beta is worth taking, ask the user first. It changes the published package's dependency from
stable to pre-release for every consumer.

Compare to current. Collect a list of packages that have a newer version available.

Then run the **same check CI runs**, so nothing can surprise the PR later:

```powershell
dotnet tool restore
dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
```

Record its findings as two separate lists — they are handled differently from here on:

- `ANALYZER_OUTDATED` — the owned analyzer packages with a newer version. These drive steps 3–12
  (PRD, issues, changelog, release).
- `OTHER_OUTDATED` — every other outdated package it reports (e.g. `xunit.v3`). These are bumped in
  step 4 on the same branch, and otherwise ignored: no issue, no changelog entry. See the table in
  "Choosing a path" for why they cannot be deferred.

Use `dotnet-outdated` (the pinned local tool) rather than a bare `dotnet outdated`, so this check
and CI's always agree; a discrepancy between them is exactly the failure this is here to prevent.

If **both** lists are empty, output a summary and stop:
```
All analyzer packages are already up to date:
  Meziantou.Analyzer: 3.0.104 (current)
  Microsoft.CodeAnalysis.BannedApiAnalyzers: 4.14.0 (current)
  ...
No other outdated packages.
```

If `ANALYZER_OUTDATED` is empty but `OTHER_OUTDATED` is not, there is no PRD to write — that is a
**lightweight-path** run for those packages. Say so and switch to "## Lightweight path".

## 3. Create and switch to a feature branch

> **This step is skipped entirely when no updates were found in step 2.**
> **This step is also skipped when `EXTEND_MODE` is true** — the work stays on the current feature branch, whose PRD issue (`ACTIVE_PRD` from step 0) is the home for the new tickets.

When `EXTEND_MODE` is **false** (i.e. we are on `main` or there is no active PRD), create the PRD issue first, then a dedicated branch named from it. The branch name must follow AGENTS.md's PRD-linked naming rule (`feat/<N>-<slug>`) — not an ad hoc name — because step 11 tells `/implement-spec` to use that branch as its integration branch, and AGENTS.md's unexpected-branch rule refuses work on a branch whose name doesn't match the PRD.

1. **Create the PRD issue now** with the title `Update analyzer packages YYYY-MM-DD` (today's
   date, from the `currentDate` system context or `Get-Date -Format "yyyy-MM-dd"`), label `prd`,
   and a placeholder body — step 8 fills in the body once the rule list is known:
   ```powershell
   gh issue create --title "Update analyzer packages YYYY-MM-DD" --label prd --body "Body written by /update-nuget-packages step 8."
   ```
   Record its number as `ACTIVE_PRD`. Before creating, check for an open `prd` issue with the same
   title (`gh issue list --label prd --state open --search "<title> in:title"`) and reuse it rather
   than creating a duplicate (a resumed run).
2. Set the branch name to `feat/<ACTIVE_PRD>-update-analyzer-packages-YYYY-MM-DD` (the title in
   kebab-case). Example: PRD #140 → `feat/140-update-analyzer-packages-2026-12-21`.
3. Check whether the branch already exists:
   ```powershell
   git show-ref --verify --quiet refs/heads/<branch>
   ```
4. If the branch **does not exist** → `git checkout -b <branch>`.
5. If the branch **already exists** (a resumed run) → `git checkout <branch>`.

## 4. Update version files

For each package in `ANALYZER_OUTDATED`, update **both** files in a single pass — they must never
drift:

### `Directory.Packages.props`

Change the `version=` attribute on the matching `<PackageReference>` element.

### `packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec`

Change the `version=` attribute on the matching `<dependency>` element inside `<metadata>/<dependencies>`.

### Then bump everything in `OTHER_OUTDATED`

Each of these has exactly **one** version reference. Look in `Directory.Packages.props` first, then
the `.csproj` that uses it:

```powershell
Select-String -Path Directory.Packages.props -Pattern '"<PackageId>"'
Select-String -Path *.csproj -Pattern '<PackageId>' -Recurse
```

Change that one attribute and nothing else — **do not** touch the `.nuspec` for these. The
`.nuspec` declares the published package's dependencies, and it lists only the six analyzers; a
test-only package like `xunit.v3` does not belong there, and adding it would fail
`CheckNugetDependenciesMatchProps.cs` in step 6. If a package turns up in more than one place, stop
and report the inconsistency rather than guessing which to change.

Confirm the gate is now satisfied before going on — this is the check that failed the PR when the
skill previously deferred these:

```powershell
dotnet restore
dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
```

It must print `No outdated dependencies were detected`.

## 5. Run the editorconfig update script

```powershell
dotnet ./scripts/UpdateAnalyzerEditorConfigs.cs
```

Capture stdout. The output reports, for each editorconfig, what rule IDs were added and removed:

```
SonarAnalyzer.CSharp.editorconfig:
  Added: S1001, S1234, ...
  Stale: S9999
  Written.
```

Parse all `Added:` lines across every editorconfig to collect the complete set of newly-added rule IDs.

If the script errors with "No analyzer packages resolved", restore first:

```powershell
dotnet restore && dotnet ./scripts/UpdateAnalyzerEditorConfigs.cs
```

## 6. Verify package-version sync

```powershell
dotnet ./scripts/CheckNugetDependenciesMatchProps.cs
```

If this fails, the `Directory.Packages.props` and `.nuspec` versions are still mismatched — fix before proceeding.

## 7. Build to confirm no regressions

```powershell
dotnet build
```

If the build fails because a newly-added rule fires on the repo's own code, the editorconfig severity for that rule needs adjusting before proceeding. Only suppress a rule in editorconfig deliberately — never inline.

## 8. Write or extend the PRD

### When `EXTEND_MODE` is true — extend the existing PRD

Read the body of `ACTIVE_PRD` (`gh issue view <ACTIVE_PRD> --json body --jq .body`). Locate the two Markdown tables inside it:

- **`## Updated Packages`** table — append one new row per package that was bumped in this run.
- **`## Newly Discovered Rules`** table — append one new row per rule added in this run.

Do **not** alter any other section of the PRD. Write the edited body back with
`gh issue edit <ACTIVE_PRD> --body-file <temp file>` (write the file under the session scratchpad,
not the repo). `ACTIVE_PRD` is still the PRD for step 9.

If either table is missing from the active PRD (it may have been created by a different process), add the missing table immediately after the section heading.

Skip the rest of this step (the "create new PRD" path below).

### When `EXTEND_MODE` is false — create a new PRD

Replace the placeholder body of `ACTIVE_PRD` (created in step 3) with
`gh issue edit <ACTIVE_PRD> --body-file <temp file>`. Write the temp file under the session
scratchpad, not the repo.

Use this template (fill in the real package and rule data):

```markdown
## Problem Statement

The analyzer packages included in `Opinionated.DotNet.CodingStandards` have been updated to
newer versions. The updated packages expose new diagnostic rules that are not yet covered by
the test suite.

## Solution

Update the six analyzer package versions in `Directory.Packages.props` and `.nuspec`,
regenerate all analyzer editorconfigs, and add test coverage for each newly-discovered rule.

## Updated Packages

| Package | Old Version | New Version |
|---------|------------|------------|
| Meziantou.Analyzer | x.y.z | a.b.c |

## Newly Discovered Rules

| Rule ID | Editorconfig | Status |
|---------|-------------|--------|
| S1234 | SonarAnalyzer.CSharp.editorconfig | Added |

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

The editorconfig update script adds new rules at their default/suggested severity. Review the
`Added:` output to identify rules that might warrant a different severity.
```

## 9. Create one issue per new rule

For each rule ID collected in step 4, first check whether a `[RuleDoc]` already exists anywhere in the test assembly:

```powershell
Select-String -Path "tests\**\*.cs" -Pattern '"RULEID"' -Recurse
```

If a `[RuleDoc]` already exists for the rule, skip it — no new issue needed.

For each uncovered rule, determine the following before writing the issue:

### Target test file

| Rule prefix | Default target |
|-------------|---------------|
| `S` | `tests/.../SonarAnalyzerRules/` — pick a `SonarAnalyzerRules*Should.cs` file under 1000 lines |
| `CA` | `tests/.../CodeAnalysisRules/` — pick a `CodeAnalysisRules*Should.cs` file under 1000 lines |
| `MA` | A `MeziantouAnalyzers*Should.cs` file |
| `SA` | `StyleCopAnalyzersShould.cs` |
| `IDE` | `tests/.../CodingStandards/` — pick the appropriate split file |

If the target file is at or near 1000 lines, create a new split file following the `<OriginalClass><Group>Should` naming convention from AGENTS.md.

### HelpLink

| Rule prefix | HelpLink pattern |
|-------------|-----------------|
| `CA` | `https://learn.microsoft.com/en-us/dotnet/fundamentals/code-analysis/quality-rules/{ruleid-lowercase}` |
| `S` | `https://rules.sonarsource.com/csharp/{RULEID}/` |
| `MA` | `https://www.meziantou.net/analyzer/rules/{number}` (MA rule number without leading zeros) |
| `SA` | `https://github.com/DotNetAnalyzers/StyleCopAnalyzers/blob/master/documentation/{RULEID}.md` |
| `IDE` | `https://learn.microsoft.com/en-us/dotnet/fundamentals/code-analysis/style-rules/{ruleid-lowercase}` |

### Suggested method name

Convert the rule description to PascalCase. For example, "Do not use string.Empty" → `ProhibitStringEmpty`.

### Ticket issue

Create one GitHub issue per uncovered rule, titled `Test {RULEID}`, labelled `ready-for-agent`, and
attach it to the PRD as a sub-issue. Write the body to a temp file under the session scratchpad
first, then:

```powershell
$url = gh issue create --title "Test {RULEID}" --label ready-for-agent --body-file <temp file>
$n = ($url -split '/')[-1]
$id = gh api repos/{owner}/{repo}/issues/$n --jq .id
gh api --method POST repos/{owner}/{repo}/issues/<ACTIVE_PRD>/sub_issues -F sub_issue_id=$id
```

(`gh` 2.94+ can do this in one step with `gh issue create --parent <ACTIVE_PRD>`.) Record each
ticket's number for the final ticket's blocking edges.

Use this body template:

```markdown
## Parent

#{ACTIVE_PRD}

## What to build

Add a test (or untestable declaration) for rule **{RULEID}** — *{rule description}* — from the
`{package name}` analyzer.

## Acceptance criteria

- [ ] Either a `[Fact]` with `[RuleDoc("{RULEID}", ...)]` exists in `{target test file}`, or a
      class-level `[RuleDoc("{RULEID}", ..., Untestable = "...")]` exists in `UntestableRules.cs`
- [ ] `RuleDocCoverageShould` reports no missing, duplicate or orphaned `[RuleDoc]` entry **for
      `{RULEID}`**. Other rules added by this same bump may still show as uncovered until their own
      issues land. That is expected and does not fail this issue. The final rule-reference issue
      requires the whole coverage test to pass.
- [ ] If testable: `dotnet test --no-build -- --filter-method "*{SuggestedMethodName}*"` passes

## How to implement the test

Add a `[Fact]` to `{target test file}`:

```csharp
[Fact]
[RuleDoc("{RULEID}", "{rule description}",
    HelpLink = "{helplink}")]
public async Task {SuggestedMethodName}()
{
    using var project = await CreateProjectBuilderAsync();
    await project.AddFileAsync("Program.cs", """
        namespace test;
        // TODO: add code that triggers {RULEID}
        public static class Program { public static int Main() => 0; }
        """);
    var buildOutput = await project.BuildAndGetOutputAsync();
    buildOutput.HasError("{RULEID}").ShouldBeTrue();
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

4. **Set `ignore_internalsvisibleto=true`** on `CreateProjectBuilderAsync` if the rule is
   friend-assembly-sensitive (e.g., `CA1852`).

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
```

After creating the last per-rule ticket, create one final sub-issue titled
`Update rule reference`, labelled `ready-for-agent`, and mark it **blocked by every per-rule
ticket** using native dependencies, one call per blocker:

```powershell
$blockerId = gh api repos/{owner}/{repo}/issues/<blocker number> --jq .id
gh api --method POST repos/{owner}/{repo}/issues/<final number>/dependencies/blocked_by -F issue_id=$blockerId
```

(`gh` 2.94+: `gh issue create --blocked-by <n>,<n>`.) Use this body:

```markdown
## Parent

#{ACTIVE_PRD}

## What to build

Regenerate `docs/rule-reference.md` now that all new rule tests from this bump have been
written (or declared untestable). The reference is generated from the editorconfig files and
the test assembly's `[RuleDoc]` attributes, so it must be regenerated **after** all per-rule
issues are complete to include the correct test links.

## Acceptance criteria

- [ ] `RuleDocCoverageShould` passes in full (every active rule covered exactly once)
- [ ] `docs/rule-reference.md` has been regenerated and the new rule IDs appear in it
- [ ] The file is committed

## How to implement

Run the generation script:

```powershell
dotnet ./scripts/GenerateRuleReference.cs
```

Verify the new rule IDs appear in `docs/rule-reference.md`, then commit.

## Blocked by

- #{n} (one line per per-rule ticket)

The native blocked-by edges are what `/implement-spec` reads as the task graph; this list is for humans. List every
ticket, never a range like "#101 through #112". If the dependency API call fails, put a
`Blocked by: #n, #n, …` line at the top of the body instead (the issue tracker doc's fallback form).

## User stories addressed

- User story 3 (test suite remains green and package remains releasable)
```

> **Important:** this ticket must always be created, even if there is only one per-rule ticket. It is the gate that confirms the docs are up to date before the PRD is closed.

## 10. Commit the setup

`/implement-spec` branches each ticket from the integration branch, so anything uncommitted
would be missing from every ticket's starting point — and right now the version bump and
editorconfigs are uncommitted. (The PRD and tickets live on GitHub, so there are no issue files to commit.)
Check `git status --porcelain` and confirm it shows exactly `Directory.Packages.props`, the
`.nuspec`, any other bumped project file, and the regenerated editorconfigs under
`pkgsrc/config/analyzers/` — nothing else — then commit them as one commit on the feature branch:

```powershell
git add Directory.Packages.props packages/Opinionated.DotNet.CodingStandards/Opinionated.DotNet.CodingStandards.nuspec
git add packages/Opinionated.DotNet.CodingStandards/pkgsrc/config/analyzers
git commit -m "Bump analyzer packages for PRD #<ACTIVE_PRD>"
```

This is a **local** commit only — nothing is pushed until step 12.5. Print a summary before moving
on:

```
Updated packages:
  SonarAnalyzer.CSharp: 10.27.0.140913 → 10.28.0.XXXXXX

Extended PRD: #140          ← use "Extended" when EXTEND_MODE was true
  (or)
Created PRD: #140           ← use "Created" when EXTEND_MODE was false

Created 13 tickets:
  #141 Test S1234          (S1234 — Description of rule)
  #142 Test CA1234         (CA1234 — Description of rule)
  ...
  #153 Update rule reference  (regenerate docs/rule-reference.md)

Committed to feat/140-update-analyzer-packages-2026-12-21 (not yet pushed). Handing off to /implement-spec...
```

## 11. Hand off to /implement-spec

> **This step only runs when step 2 found at least one update** — if step 2 stopped early because
> everything was already current, there is no PRD to implement and this step doesn't apply.

Continue straight into implementing the PRD — no confirmation needed here. `implement-spec` is
marked `disable-model-invocation`, so the Skill tool can't start it: read
`.claude/skills/implement-spec/SKILL.md` and follow it yourself, with these inputs:

- **Spec**: PRD issue `#<ACTIVE_PRD>`; its tickets are its sub-issues.
- **Integration branch**: the branch from step 3 (already created and checked out — don't create
  another). That's why step 3 named it from the PRD instead of `feat/bump-analyzers-*`.
- **Closing work**: this tracker closes tickets directly (see `docs/agents/issue-tracker.md`), so
  don't open a draft PR — step 12.5 opens the PR. Resolve each ticket by closing it with a comment
  naming its commit.
- **Per-ticket guidance**: each ticket's body (target file, `[RuleDoc]` template, precondition
  checklist) plus AGENTS.md's §Test speed and §Commands. Filters use the Microsoft.Testing.Platform
  form (`dotnet test --no-build -- --filter-method "*Name*"`).

**Overrides to `implement-spec` for this repo.** These take precedence over its steps 4–6 and 9.
Pass them verbatim to every subagent you start.

- **No worktrees, ever.** Every implementer works in the primary checkout, directly on the
  integration branch. This repo's test harness can't run inside a worktree:
  `PathHelpers.GetRootDirectory` looks for a real `.git` **directory**, and a worktree's `.git` is
  a file, so `dotnet test` can't find the repo root. There are no per-ticket branches, so skip the
  merger subagent (step 5) and the worktree clean-up (step 9).
- **One ticket at a time.** Work the frontier sequentially, never concurrently. Pick the
  lowest-numbered open ticket whose blockers are all closed. Start one fresh implementer subagent
  in the **foreground** and wait for it to finish. Then close the ticket and pick the next one.
  Two implementers in one working tree would overwrite each other's edits, race on the git index,
  and corrupt the shared `bin/` and `obj/` build state. Ignore `implement-spec`'s "run in the
  background for maximum concurrency".
- **Exploration stays read-only.** An optional exploration subagent (step 2) may run while no
  implementer is running. It must not edit files or run `dotnet build`, `test`, `pack` or
  `restore`, and it saves its notes outside the repo.
- **Each implementer**, in order: confirms `git status --porcelain` is empty and that the current
  branch is the integration branch. It builds the ticket with the `tdd` skill, runs the AGENTS.md
  gate for what it touched, and commits on the integration branch with `(#<ticket>)` at the end of
  the subject line. It never pushes. If it cannot get the gate green, it restores the tree to a
  clean state and reports failure.
- **After each ticket**, check `git status --porcelain` yourself (it must be empty), then close
  the ticket with a comment naming its commit. If an implementer fails, stop the loop. Do not
  start tickets that depend on the failed one, and report it in the outcome below.
- **The `code-review` fixes (step 7)** are made by one more foreground implementer, under the same
  rules.

Then check the outcome yourself. **Every sub-issue of `#<ACTIVE_PRD>` must be closed as
completed**, and the integration branch must build and pass `dotnet test`:

```powershell
gh api --paginate repos/{owner}/{repo}/issues/<ACTIVE_PRD>/sub_issues --jq '.[] | select(.state=="open") | "#\(.number) \(.title)"'
```

- **No open sub-issues and a green build** → continue to step 12.
- **Anything else** → **stop here.** Leave the branch and PRD as they are. Report the open
  ticket(s) or the failure clearly, and note that the human can resolve it and re-run this skill
  (which resumes in `EXTEND_MODE` on the same branch) later. Do not touch the changelog, and do
  not open a PR on a partially-implemented PRD.

## 12. On full success: clean up, changelog, and release

> Only reached when step 11 reports every targeted issue `done`.

1. **Confirm the PRD's tickets are all closed.** `/implement-spec` closes each ticket it
   finishes. Check none is left open:
   ```powershell
   gh api --paginate repos/{owner}/{repo}/issues/<ACTIVE_PRD>/sub_issues --jq '.[] | select(.state=="open") | .number'
   ```
   Any output → stop and report, as in step 11. Do not close the PRD here: the PR body in step 5
   says `Closes #<ACTIVE_PRD>`, so the merge closes it. (`/clean-up-prd` is the manual equivalent.)

2. **Determine the release version.** List existing tags and find the highest `vMAJOR.MINOR.PATCH`:
   ```powershell
   git tag -l 'v*'
   ```
   Use the exact same selection logic as `scripts/New-ReleaseTag.ps1` (parse `vX.Y.Z`, ignore
   anything that doesn't match, sort numerically, take the highest — default to `v0.0.0` if there
   are none). The release this run will trigger is a **patch** bump of that: `vX.Y.(Z+1)`. Compute
   it here the same way the script will, so the changelog heading matches exactly what
   `New-ReleaseTag.ps1 -Patch` looks for in step 12.8.

3. **Update `CHANGELOG.md`.** Insert a new `## [vX.Y.(Z+1)]` section immediately below
   `## [Unreleased]` (leave `## [Unreleased]` itself empty, matching the existing file), covering
   everything this run changed:
   - `### Added` — one line per newly-enforced rule ID from step 5/9's `Added:` output, in the same
     style as existing entries (severity, one-line rule description, rule ID(s) backticked).
   - `### Changed` — one line per package bump: `Bumped <Package> from <old> to <new>.` If, while
     working through the PRD, you noticed a behavior change to an *existing* rule (not a new rule
     ID) called out in the upstream package's own release notes, add it here too — see the
     `[v0.0.3]` entry for the style.
   - `### Removed` — one line per rule ID that appeared in step 5's `Stale:` output (a rule dropped
     from the newer analyzer version's default set). Omit this heading entirely if nothing went
     stale.
4. **Commit the changelog:**
   ```powershell
   git add CHANGELOG.md
   git commit -m "Update changelog for v<version>"
   ```
5. **Re-check freshness, then push the branch and open the PR.**

   A full-path run takes hours — long enough for an upstream package to publish a new version
   between step 2 and here, which would fail CI's outdated gate on a PR that was correct when it
   was written. Re-run the gate immediately before pushing, and again after any CI failure:

   ```powershell
   dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
   ```

   If it reports anything, resolve by **what the newer version contains**, not by how late it is:

   - **A non-analyzer package** → bump it as in step 4. No issue, no changelog entry. Continue.
   - **An owned analyzer package whose new version adds no rules** → bump it in
     `Directory.Packages.props` *and* the `.nuspec`, re-run
     `dotnet ./scripts/UpdateAnalyzerEditorConfigs.cs`, and confirm it reports `Added: (none)` with
     zero drift in `git status`. That proves there is no new rule to cover, so no PRD work is
     implied: amend the `### Changed` line in the changelog to the new version and continue. Say in
     the commit message why it was safe to fold in (cite the `Added: (none)` result and the upstream
     release notes).
   - **An owned analyzer package whose new version adds rules** → **stop and ask the user.** This is
     genuine new coverage work, not a version-number fix. Folding it in silently would ship rules
     with no test and no `[RuleDoc]`, and `RuleDocCoverageShould` would fail anyway. The options are
     to extend the current PRD with issues for the new rules (the `EXTEND_MODE` path — the branch
     and PRD already exist, so steps 8–11 can simply run again), or to release what is already
     green and pick the newer version up in the next run. Both are defensible; the user picks.

   Then push. If a PR already exists for this branch (possible when resuming an `EXTEND_MODE` run),
   reuse it (`gh pr list --head <branch> --json number`) instead of creating a duplicate.
   ```powershell
   git push -u origin <branch>
   gh pr create --base main --title "<summarize the package bumps>" --body "Closes #<ACTIVE_PRD>`n`n<reuse the PRD's own summary — don't write a second one from scratch>"
   ```
6. **Enable auto-merge and confirm mergeability.**
   ```powershell
   gh pr merge <number> --merge --auto --delete-branch
   ```
   `--merge` matches this repo's existing convention (every past PR here landed as a real merge
   commit, never a squash) — don't switch strategies. The repo already has "delete branch on merge"
   enabled server-side; `--delete-branch` is belt-and-braces.

   Wait for the PR's checks:
   ```powershell
   gh pr checks <number> --watch
   ```
   Then confirm it actually merged:
   ```powershell
   gh pr view <number> --json state,mergedAt,mergeStateStatus,statusCheckRollup
   ```
   - **`state` is `MERGED`** → continue to step 7.
   - **`state` is still `OPEN` immediately after checks complete** → GitHub's auto-merge can take a
     few seconds to actually execute after the last check reports; re-check once after a short
     pause before treating it as blocked.
   - **`mergeStateStatus` is `BEHIND`** → `main` requires PR branches to be up to date
     (`strict: true` in branch protection) and something else landed on `main` while this PR was
     open. Update the branch (`gh pr update-branch <number>`) and re-watch checks once; if it's
     still not merging after that, treat it as blocked.
   - **The `Check for outdated packages` step failed** → this one is *expected and fixable*, not a
     hand-off. It means a package published a newer version while this run was in flight. Go back
     to step 5's re-check and work its three cases (non-analyzer → bump; analyzer with no new rules
     → bump and amend the changelog; analyzer **with** new rules → stop and ask). Push the fix; CI
     re-runs and auto-merge stays armed, so no further action is needed if it goes green. Read the
     exact flagged versions from the job log rather than guessing:
     ```powershell
     gh run view <run-id> --json jobs --jq '.jobs[] | {name, conclusion, failed:[.steps[]|select(.conclusion=="failure")|.name]}'
     gh api repos/{owner}/{repo}/actions/jobs/<job-id>/logs
     ```
     Fixing your own PR to satisfy a legitimate gate is not the same as forcing past one. Treat it
     as blocked only if the same fix fails twice — at that point something else is wrong.
   - **Any other check failed, or it's still `OPEN` after the above** (a genuine build or test
     failure, branch protection blocking it, a required check that never reports, a real conflict,
     anything) → **stop and notify the user loudly**, quoting the exact blocking reason from the
     command output. Do not force-merge, do not edit branch protection, do not retry indefinitely.
     Leave the PR open for a human to resolve.
7. **Land locally.**
   ```powershell
   git checkout main
   git pull
   git fetch --prune
   git branch -D <branch>
   ```
   Force-delete (`-D` not `-d`): the PR's confirmed `MERGED` state from step 6 is the real source
   of truth, not git's local "already merged" heuristic, which can be wrong across merge strategies.
8. **Tag and release.** From `main`:
   ```powershell
   pwsh ./scripts/New-ReleaseTag.ps1 -Patch
   ```
   This re-derives the same version computed in step 2 from the now-updated tag list, re-verifies
   the changelog heading matches, runs the full test suite, then tags and pushes — which triggers
   `.github/workflows/release.yml`. If this script fails for **any** reason (dependency sync check,
   stale rule reference, missing changelog heading, failing tests) → **stop and notify the user
   loudly** with its exact error. Do not pass `-Force` to bypass a check it raised on its own.
9. **Confirm the release workflow succeeds.**
   ```powershell
   gh run list --workflow=release.yml --limit 1 --json databaseId,headBranch,status
   gh run watch <databaseId> --exit-status
   ```
   If the run fails → **stop and notify the user loudly**, including the failing step/logs
   (`gh run view <databaseId> --log-failed`). Be explicit that the tag and GitHub push already
   happened even though publishing failed — NuGet.org may not have the new version yet, and that
   needs a human to investigate and possibly re-run the workflow or push a new patch tag.

If every step above completes cleanly, report the final state, leading with which path was taken:

```
Path taken: full (analyzer pipeline)
<new version, merged PR link, confirmation the package is live on NuGet.org>
```

## Lightweight path (non-analyzer packages)

> Only reached when "Choosing a path" above decided PATH = lightweight. None of steps 0–12 apply —
> this path is a single, self-contained version bump with no PRD, no per-rule issues, no
> editorconfig regeneration, no changelog entry, and no hand-off to `/implement-spec`, since it
> never touches anything that affects the published package's enforced rule set.

1. **Confirm the target and the new version.** Identify the exact package id and the version to
   bump to — from the dependency-check workflow's tracking issue, a version independently confirmed
   on NuGet.org, or the pinned local tool, which is the same one CI's gate uses:
   ```powershell
   dotnet tool restore
   dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx
   ```
   If that listing includes **any of the six owned analyzer packages**, this is not a lightweight
   run — go back to "Choosing a path" and take the full pipeline for those.

2. **Locate its single version reference.** Check `Directory.Packages.props` first — most package
   versions in this repo are centrally managed there:
   ```powershell
   Select-String -Path Directory.Packages.props -Pattern '"<PackageId>"'
   ```
   If it isn't listed there, it's declared directly on a `<PackageReference>` in the project file
   that uses it — search there instead:
   ```powershell
   Select-String -Path *.csproj -Pattern '<PackageId>' -Recurse
   ```
   There should be exactly one version reference for the package. If more than one turns up, stop
   and report the inconsistency rather than guessing which one to change.

3. **Update the version in place.** Change the `Version`/`version` attribute to the new version.
   Do not touch the `.nuspec`, any `.editorconfig`, or `docs/rule-reference.md` — none of those
   reference non-analyzer package versions, and this path never regenerates them.

4. **Create (or reuse) a feature branch.** There's no PRD or issue behind this bump, so use
   AGENTS.md's standalone-issue naming scheme with a descriptive slug in place of an issue number:
   `feat/bump-<package-slug>`, where `<package-slug>` is the package id lowercased with `.`
   replaced by `-` (e.g. `Microsoft.NET.Test.Sdk` → `feat/bump-microsoft-net-test-sdk`). Never
   commit to `main`:
   ```powershell
   git rev-parse --abbrev-ref HEAD
   ```
   - On `main`/`master` → `git checkout -b feat/bump-<package-slug>`.
   - Already on a feature branch for this exact bump (a resumed run) → stay on it.
   - On any other branch → stop and report; do not mix this bump onto unrelated work in progress.

5. **Run the gate, then a full build and test pass:**
   ```powershell
   dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
   dotnet build
   dotnet test
   ```
   The first command is what CI runs; it must print `No outdated dependencies were detected`. If it
   still reports something, that package needs bumping too before this branch can ever merge —
   bump it here if it is a non-analyzer package, or switch to the full pipeline if it is one of the
   six.
   Both must be clean. If either fails, do **not** commit — report the failure and stop. Never
   suppress or work around a new failure just to force the bump through; a quick bump must never
   regress the solution.

6. **Commit directly.** No PRD, no issue file, no changelog entry:
   ```powershell
   git add Directory.Packages.props   # or the project file that declared the reference
   git commit -m "Bump <Package> from <old> to <new>"
   ```
   This is a local commit only, exactly like PATH = full's step 10 — do not push and do not open a
   PR unless separately asked; that stays a human decision.

7. **Report which path was taken:**
   ```
   Path taken: lightweight (non-analyzer package)
   Bumped <Package>: <old> → <new>
   Branch: feat/bump-<package-slug>
   Build: passed
   Tests: passed
   Committed locally (not pushed).
   ```

## Rules

- **Any bump touching one of the six owned analyzer packages always uses the full pipeline
  (steps 0–12) — never the lightweight shortcut**, even if the same request also mentions
  non-analyzer packages. The lightweight path is reserved for runs where **no** analyzer package is
  involved at all — it is not a way to split non-analyzer packages out of a full-path run, which
  must bump them too; see "Choosing a path" above.
- The lightweight path never creates a PRD, per-rule issues, editorconfig regeneration, or a
  changelog entry, and never hands off to `/implement-spec` — there is no PRD/issue queue behind
  a single, non-analyzer version bump.
- **A full-path run leaves nothing outdated behind.** CI's `--fail-on-updates` gate is repo-wide, so
  every outdated package is bumped on the PRD branch, not deferred to a later invocation. Scope is
  controlled by what each package *gets* (PRD, issues, changelog) — see the table in "Choosing a
  path" — never by leaving it un-bumped.
- Only the six owned analyzer packages ever appear in the `.nuspec`. Never add a non-analyzer
  package to it, however it was bumped; `CheckNugetDependenciesMatchProps.cs` enforces this.
- A package that is not a dependency of the published package gets **no CHANGELOG entry**. The
  changelog is consumer-facing and describes the shipped rule set.
- Re-run the outdated gate immediately before pushing (step 12.5) and after any CI failure on it.
  A long run can go stale mid-flight; a newer analyzer version that adds **no** rules may be folded
  in, but one that **adds** rules is new coverage work and requires asking the user first.
- Always update `Directory.Packages.props` and `.nuspec` together — never drift.
- Always run `CheckNugetDependenciesMatchProps.cs` after editing versions.
- Always run the editorconfig update script and build before writing issues.
- Always create a final `Update rule reference` ticket, blocked by every per-rule ticket.
- Never create an issue for a rule that already has a `[RuleDoc]`.
- Never mark a rule untestable without exhausting the precondition checklist.
- When on a feature branch with an active PRD, extend that PRD and stay on the branch — never
  create a new branch in this situation.
- The feature branch created in step 3 is always named `feat/<ACTIVE_PRD>-<slug>` (AGENTS.md's
  PRD-linked rule), derived from the PRD issue — never an ad hoc name like `feat/bump-analyzers-*`.
  It is the integration branch step 11 hands to `/implement-spec`.
- Step 11 runs `implement-spec` with no worktrees and one ticket at a time, in the primary
  checkout on the integration branch. Never let it go back to its default of a parallel
  worktree per ticket.
- Every new ticket must be a sub-issue of `ACTIVE_PRD` — that link is how `/implement-spec` finds
  it.
- **This skill's autonomy is deliberate, not a shortcut.** Once step 2 finds an update, steps
  10–12 run through to a published release without stopping to ask — that was explicitly
  requested so this skill could run unattended. It is not license to skip the specific gates that
  *do* exist:
  - Step 11 only proceeds into step 12 on an unambiguous, fully-successful `/implement-spec` run.
    Never treat a partial success (any sub-issue still open, or a red build) as good enough.
  - Steps 12.6, 12.8, and 12.9 each have a **stop-and-notify-loudly** condition. Never force-merge,
    never edit branch protection, never pass `-Force` to `New-ReleaseTag.ps1` to push past a check
    it raised, and never silently retry a failed release workflow — all of those turn a visible,
    fixable problem into a confusing one. Report the exact command output and stop.
- `gh pr merge` always uses `--merge` (a real merge commit), matching every prior PR in this repo's
  history — never squash or rebase merge here.
- `git branch -D` (force) is correct in step 12.7 specifically because step 12.6 already confirmed
  `state: MERGED` via the GitHub API — that's the authority, not git's local merge-tracking.
