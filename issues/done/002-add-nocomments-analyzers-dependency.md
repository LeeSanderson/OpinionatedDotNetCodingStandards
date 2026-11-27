## Parent PRD

`issues/prd.md`

## What to build

Bundle NoComments.Analyzers 0.1.0 as the sixth analyzer dependency, with NOC0001–NOC0004 enforced at
`warning`, and make this repository pass under the new default. This issue is **atomic** on purpose:
adding the dependency makes the repository's own build fail (it dogfoods the package), and the
rule-doc coverage test fails until the four rules have tests. See PRD → Implementation Decisions →
**Dependency and versioning**, **Severity configuration** and **Dogfooding**, and Further Notes.

Scope:
- Add NoComments.Analyzers 0.1.0 to the central package versions and the nuspec dependencies, at identical versions.
- Add the `nocomments.analyzers` entry to the analyzer-resolver allow map, pointing at a new `Analyzer.NoComments.Analyzers.editorconfig`.
- Seed that editorconfig with the standard `is_global = true` / `global_level = 0` header, then run the editorconfig regeneration script so it lists NOC0001–NOC0004 at `warning`. Confirm the script output lists all **six** editorconfigs, because the allow map silently skips unknown ids.
- Leave S125, S1134, S1135 and documentation-file generation unchanged.
- Remove this repository's C# comments: run `dotnet format analyzers --diagnostics NOC0001 NOC0002 NOC0003`, then review by hand. Where a comment carried real meaning, turn it into a well-named method, variable or test name rather than deleting it. Comments that are deliberately part of a test's sample code (for example the S125, S1134 and S1135 positive samples) stay.
- Add one positive `[RuleDoc]` test each for NOC0001 (single-line), NOC0002 (block), NOC0003 (`///` documentation comment, relying on the package's default documentation-file generation) and NOC0004 (Razor `@* *@` in a `.razor` file, built with the `Microsoft.NET.Sdk.Razor` option from issue 001). Help links point to the NoComments rule docs.
- Check the negative tests that assert `ShouldBeFalse` for comments inside their samples, and fix any the new rules now break.
- Regenerate the rule reference document.

## Acceptance criteria

- [ ] `dotnet ./scripts/CheckNugetDependenciesMatchProps.cs` passes with six dependencies.
- [ ] The editorconfig regeneration script in `--check` mode passes, and its output lists six editorconfigs including the NoComments one.
- [ ] Each NOC rule ID is configured exactly once across the imported global configs, at `warning`.
- [ ] `dotnet build` of the solution succeeds with zero NOC diagnostics (warnings are errors).
- [ ] NOC0001, NOC0002, NOC0003 and NOC0004 each have exactly one positive `[RuleDoc]` test asserting `HasError("NOCxxxx")`; none are in the untestable catalog.
- [ ] The rule-doc coverage test passes.
- [ ] The rule reference check passes and the reference lists NOC0001–NOC0004.
- [ ] Every comment removed from non-test-sample code was either redundant or turned into a name; nothing meaningful was simply lost.
- [ ] Full suite passes (chunked by namespace with `--max-threads 3`).

## Blocked by

- Blocked by `issues/001-projectbuilder-sdk-parameter.md`

## User stories addressed

- User story 1
- User story 2
- User story 3
- User story 4
- User story 5
- User story 6
- User story 7
- User story 8
- User story 19
- User story 24
- User story 28
- User story 31
- User story 32
- User story 33
- User story 35
- User story 36
