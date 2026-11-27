# PRD: Enforce "no comments" by default with NoComments.Analyzers (v1.0.0)

## Problem Statement

The package enforces a large opinionated rule set, but it has nothing to say about comments. In
practice comments are the part of a codebase that rots fastest: nothing in the build checks them, so
they drift away from the code they describe. That problem is now much sharper in codebases written
largely by AI agents, which produce:

- **Tautological comments** that restate the next line of code and add nothing.
- **Stale comments** that described an earlier version of the code and were never updated.
- **Excuse comments** — the agent justifying something hacky in prose ("this is a workaround
  because...") instead of fixing it or making the code say it.
- **Decision records in the code** — long rationale blocks that belong in an ADR, outside the
  source, where they can be reviewed and versioned as decisions.

The maintainer has built a separate analyzer package, NoComments.Analyzers, that reports every
comment as a diagnostic. Consumers of this standards package cannot benefit from it without adding
and configuring it themselves, and nothing in the standards package states the "intent belongs in
code, not comments" position.

Turning it on is a breaking change: every existing consumer with comments will see new warnings,
which the package treats as build errors. Consumers need a clear, reliable, tested way back to their
previous behaviour.

## Solution

Bundle NoComments.Analyzers 0.1.0 as a sixth analyzer dependency, with all four of its rules
(single-line, multi-line, documentation and Razor comments) enforced as warnings by default. Release
the change as **v1.0.0**, a major version, to signal the break.

The package README gains a "No comments" section that first argues for keeping the rules on —
particularly for AI-authored codebases — and then gives a copy-paste, test-verified snippet that
downgrades all four rules to suggestions. Applying that snippet returns a consumer to exactly the
v0.0.23 behaviour. The changelog repeats the snippet inline under the breaking change so someone
reading only the release notes can downgrade.

The repository dogfoods the new default: its own comments are removed, with meaningful ones turned
into names.

## User Stories

1. As a consumer upgrading to v1.0.0, I want comments in my C# code to be reported by default, so that intent is expressed through names, types and tests instead of prose.
2. As a consumer, I want single-line comments reported as NOC0001, so that I can identify them by rule ID.
3. As a consumer, I want multi-line comments reported as NOC0002, so that I can identify them by rule ID.
4. As a consumer, I want XML documentation comments reported as NOC0003, so that documentation blocks are treated as comments too.
5. As a consumer with Razor or Blazor files, I want Razor comments reported as NOC0004, so that markup comments are held to the same standard.
6. As a consumer whose codebase is written largely by AI agents, I want tautological comments flagged, so that the agent stops restating code in prose.
7. As a consumer whose codebase is written largely by AI agents, I want stale comments flagged, so that out-of-date descriptions don't mislead readers.
8. As a consumer whose codebase is written largely by AI agents, I want "excuse" comments flagged, so that hacky code is fixed or made explicit rather than justified in prose.
9. As a consumer, I want the README to tell me that decision records belong in ADRs, so that I know where long rationale should go instead.
10. As a consumer reading the README, I want the case for keeping the rules on presented before the downgrade instructions, so that I make an informed choice rather than reaching for the off switch.
11. As a consumer, I want a single command that removes all C# comments with the analyzer's code fix, so that adopting the rules on an existing codebase is cheap.
12. As a consumer, I want to know that `///` is reported as NOC0003 because the package turns on documentation-file generation, so that I'm not surprised by which rule ID fires.
13. As a consumer, I want to understand why documentation-file generation stays on, so that I don't turn it off and lose unused-using detection at build.
14. As a consumer who can't adopt the rules yet, I want a copy-paste snippet that downgrades all four NOC rules to suggestions, so that my build passes again after upgrading.
15. As a consumer applying the downgrade, I want the snippet to cover Razor comments too, so that I don't hit the case where the usual editorconfig approach silently fails.
16. As a consumer, I want an explicit warning that editorconfig section severity and `#pragma` do not work for NOC0004, so that I don't waste time on approaches that cannot work.
17. As a consumer, I want to know where to put the downgrade file and how to register it if it isn't at the project root, so that it actually takes effect.
18. As a consumer applying the downgrade, I want the result to match v0.0.23 behaviour exactly, so that the major version is a safe upgrade for me.
19. As a consumer applying the downgrade, I want commented-out-code, TODO and FIXME rules to remain as they were, so that I don't lose checks I already had.
20. As a consumer with the downgrade applied, I want comments still visible as suggestions in the IDE, so that I can remove them gradually.
21. As a consumer, I want per-rule severity changes to remain possible, so that I can, for example, keep NOC0001/NOC0002 as warnings and downgrade only NOC0003.
22. As a consumer reading the release notes on nuget.org, I want the breaking change and the downgrade snippet stated inline, so that I can recover without visiting the repository.
23. As a consumer, I want the version to jump to 1.0.0, so that tooling and humans treat the upgrade as breaking.
24. As a consumer, I want the rule reference document to list NOC0001–NOC0004, so that the new rules are discoverable alongside the existing ones.
25. As a consumer, I want the package description to say it bundles six analyzer packages, so that the documentation is accurate.
26. As the maintainer, I want the downgrade snippet covered by an automated test, so that a future change can't break the backward-compatibility promise unnoticed.
27. As the maintainer, I want the README snippet to be copied verbatim from the test's constant, so that documentation and test can't drift apart.
28. As the maintainer, I want each NOC rule covered by exactly one rule-doc test, so that the rule-doc coverage check stays green.
29. As the maintainer, I want the test harness to build projects with a non-default SDK, so that Razor-only rules can be tested rather than marked untestable.
30. As the maintainer, I want S6802 re-investigated with a real Razor component, so that a likely false "untestable" claim is either promoted or replaced with an accurate reason.
31. As the maintainer, I want this repository to follow the no-comments default itself, so that the package doesn't ship a standard its own codebase opts out of.
32. As the maintainer, I want meaningful comments in this repository converted into well-named methods and variables, so that removing comments doesn't lose information.
33. As the maintainer, I want NoComments.Analyzers recognised by the editorconfig regeneration tooling, so that future bumps regenerate its editorconfig like the other five.
34. As the maintainer, I want the NuGet-update skill to treat NoComments.Analyzers as an owned analyzer package, so that its bumps get the full PRD, changelog and release path.
35. As the maintainer, I want the nuspec dependencies and central package versions to stay in sync, so that the dependency-sync check and CI keep passing.
36. As the maintainer, I want negative tests whose code samples contain comments fixed, so that the new rules don't cause false failures in the existing suite.
37. As an AI agent working in this repository, I want AGENTS.md to describe six analyzer packages, so that my understanding of the package matches reality.

## Implementation Decisions

**Dependency and versioning**
- Add NoComments.Analyzers **0.1.0** as a sixth dependency, in both the central package versions file and the nuspec dependency list, at identical versions. It is the maintainer's own package; it is taken as-is rather than first cutting a 1.0 of it. Exact version pinning plus the full update path covers the risk of depending on a 0.x package.
- This package's next release is **v1.0.0**, cut with the release-tag script's major switch (from v0.0.23).

**Severity configuration**
- NOC0001–NOC0004 are enforced at `warning` in a new global analyzer editorconfig dedicated to NoComments, following the one-file-per-analyzer convention. It carries the same `is_global = true` / `global_level = 0` header as its siblings.
- The analyzer-resolver allow map gains an entry mapping the `nocomments.analyzers` package to that editorconfig. Because the generator writes no header for a file that doesn't exist yet, the file is seeded with the standard header before the regeneration tool runs. The generator gives new rules `warning` by default, and the tooling's Roslyn version is new enough to load the NoComments DLL.
- Each NOC rule is configured exactly once across all imported global configs.
- S125 (commented-out code), S1134 (FIXME) and S1135 (TODO) are **left unchanged at warning**. In default mode a TODO comment is reported twice (S1135 and NOC0001); this is accepted so that a downgraded consumer gets exactly v0.0.23 behaviour.
- Documentation-file generation **stays on by default**. It is required for IDE0005 (unused usings) to run at build. Consequence: `///` blocks are reported as NOC0003, not NOC0001.
- The Meziantou Blazor rules currently set to `none` (MA0115–MA0119, MA0122) are not changed.

**Downgrade mechanism (documentation only)**
- No new MSBuild property or toggle is introduced. The downgrade is a documented global analyzer config:
  - `is_global = true`
  - `global_level = 1` (higher than the package's level 0, so it wins)
  - `dotnet_diagnostic.NOC0001.severity = suggestion` through `NOC0004`
- A file named `.globalconfig` at the project root is picked up automatically; anywhere else it must be registered as a `GlobalAnalyzerConfigFiles` item. The docs state this.
- The docs warn that editorconfig section severity and `#pragma warning disable` cannot affect NOC0004 (Razor comments are reported on the Razor file, which has no C# syntax tree), which is why the snippet is a global config.
- Per-rule changes are documented as an advanced option using the same global config with mixed severities.

**Test harness**
- The throwaway-project builder gains an optional SDK parameter, defaulting to `Microsoft.NET.Sdk`, threaded through from the test base's project-creation helper. Existing callers are unaffected.

**Dogfooding**
- The repository's own C# comments (about 917 single-line comment lines across 59 files, plus any documentation and block comments) are removed, using the NoComments code fix through `dotnet format analyzers` for NOC0001–NOC0003, followed by hand review. Where a comment carried real meaning, it is turned into a well-named method, variable or test name rather than simply deleted.
- Comments that are deliberately part of a test's sample code (for example the S125, S1134 and S1135 positive tests) are sample content, not repository comments, and remain.

**Documentation**
- The consumer README (shipped in the package and shown on nuget.org) gains a top-level section, "No comments (NoComments.Analyzers)", placed after "Configurable ban toggles", in this order:
  1. A strong recommendation to keep the rules on, especially in codebases written largely by AI agents, naming the four failure modes: tautological comments, stale comments, comments used as excuses for hacky code, and decision records that belong in ADRs outside the code.
  2. The four rules, linked to their rule documentation.
  3. The NOC0003 / documentation-file-generation note.
  4. The remove-all command.
  5. A "Downgrading to suggestions" subsection containing the snippet verbatim, where to place and register it, the NOC0004 warning, and the per-rule option.
- The CHANGELOG `v1.0.0` entry opens with `### Breaking changes` and an "Upgrading from 0.x" block repeating the snippet inline, followed by `### Added` (the dependency and four rules) and `### Changed` (the S6802 outcome).
- The rule reference document is regenerated so NOC0001–NOC0004 appear.
- "Five analyzer packages" becomes "six" in both READMEs, AGENTS.md and the NuGet-update skill; the skill lists NoComments.Analyzers as an owned package on the full path.

**Branching**
- Per AGENTS.md, issues whose parent PRD is `issues/prd.md` land on `feat/prd`.

## Testing Decisions

- Tests follow the existing integration pattern: pack the real package, build a throwaway project that references it, and assert on the SARIF output through the build-output helper (`HasError`, `HasWarning`, `HasNote`). They test observable diagnostics, not the internals of the generator or the MSBuild files.
- **NOC0001–NOC0003**: one positive test each with a method-level `[RuleDoc]`, using a plain C# sample containing the relevant comment kind and asserting the rule fires as an error. The NOC0003 sample relies on the package's default documentation-file generation.
- **NOC0004**: one positive test with a `[RuleDoc]`, using the new SDK parameter set to `Microsoft.NET.Sdk.Razor` and a `.razor` component containing a Razor comment. It is not marked untestable.
- **Downgrade snippet**: one toggle test with no `[RuleDoc]`. It writes the snippet (held as a constant in the test; the README copies it verbatim) into the throwaway project, alongside a C# file with single-line, block and documentation comments and a `.razor` file with a Razor comment. It asserts all four NOC rules appear as notes and that no error exists.
- **S6802**: attempt a positive test using a `.razor` component with a lambda event handler inside a loop. If it fires, move its `[RuleDoc]` from the untestable catalog to the test. If it doesn't, keep it untestable but rewrite the reason to record what was actually observed, dropping the `IsEnabledByDefault` claim (editorconfig severity enables off-by-default rules, as the CA5395 promotion showed).
- **Existing negative tests**: the 11 tests asserting `ShouldBeFalse` are checked for comments inside their samples and fixed where the new rules now fire.
- **Coverage**: the rule-doc coverage test must stay green, so the dependency, the dogfood cleanup and the NOC0001–NOC0004 tests land together.
- **Suite runs**: the SDK parameter and the dependency change touch shared helpers and package content, so the full suite runs (chunked, `--max-threads 3`) rather than isolated filters alone.
- **Prior art**: the existing analyzer-family test classes (Sonar, CodeAnalysis, Meziantou) for positive tests; the `PackageReference`-driven tests (logging, ASP.NET Core MVC) for tests that change the throwaway project's setup; the existing toggle and negative tests for the no-`[RuleDoc]` snippet test; the Blazor tests (S6797 and siblings) for component-oriented samples.

## Out of Scope

- An MSBuild property or toggle for NoComments severity (rejected in favour of documentation only).
- Changing S125, S1134 or S1135.
- Turning off documentation-file generation by default.
- Enabling the Meziantou Blazor rules currently set to `none`, or any other rule-policy change bundled into the major release.
- Releasing NoComments.Analyzers 1.0 or changing that package in any way.
- A comment-based suppression syntax or any exemption for license headers, TODOs or tool directives (NoComments has none by design).
- Removing HTML comments from Razor markup (NoComments doesn't report them).

## Further Notes

**Proposed issue breakdown, in dependency order:**
1. Add an optional SDK parameter to the throwaway-project builder. A small, independent helper change.
2. **Atomic:** add NoComments.Analyzers 0.1.0, the allow-map entry and the seeded, generated editorconfig; remove this repository's comments; add the NOC0001–NOC0004 `[RuleDoc]` tests; fix affected negative tests; regenerate the rule reference; run the full suite. This can't be split: adding the dependency makes the repository's own build fail, and the coverage test fails until the four rules have tests.
3. Downgrade snippet toggle test plus the new README section.
4. S6802 promotion attempt, or an accurate untestable reason.
5. "Five" becomes "six" in both READMEs, AGENTS.md and the NuGet-update skill.
6. **HITL release:** CHANGELOG `v1.0.0`, PR, then tag with the major switch.

Issue 2 is the largest, mostly because of the hand review of removed comments. Meaningful comments should become names, not just be deleted.

NoComments.Analyzers needs Visual Studio 17.14+ or .NET SDK 9.0.300+. This repository's SDK (pinned by `global.json`) already meets that; consumers on older toolchains would be affected, which is a further reason to release as a major version and to mention it in the changelog.
