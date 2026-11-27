## Parent PRD

`issues/prd.md`

## What to build

Update every description of the package so it says it bundles **six** analyzer packages, and make
the NuGet-update skill treat NoComments.Analyzers as an owned analyzer package. Future bumps then
take the full PRD, changelog and release path. See PRD → Implementation Decisions → **Documentation**
(last bullet).

Places that say "five":
- the root README
- the consumer README shipped in the package
- AGENTS.md ("What this is"), which also lists the bundled packages by name
- the `update-nuget-packages` skill: its description, PATH rules, the version-capture step and the comparison table

In AGENTS.md and both READMEs, list NoComments.Analyzers alongside the others. Keep the skill
project-agnostic in tone, as AGENTS.md requires, while naming the package where the skill already
names the other five.

## Acceptance criteria

- [ ] No remaining "five analyzer" or "five owned" wording anywhere in the repository; a repo-wide search confirms it.
- [ ] AGENTS.md and both READMEs name NoComments.Analyzers among the bundled packages.
- [ ] The update-nuget-packages skill includes NoComments.Analyzers in the owned set it checks on the full path.
- [ ] Documentation-only change: no build or test run is needed beyond confirming the solution still builds.

## Blocked by

- Blocked by `issues/002-add-nocomments-analyzers-dependency.md`

## User stories addressed

- User story 25
- User story 34
- User story 37
