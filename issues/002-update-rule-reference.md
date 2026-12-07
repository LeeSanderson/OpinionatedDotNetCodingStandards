## Parent PRD

`issues/prd-update-2026-12-07.md`

## What to build

Regenerate `docs/rule-reference.md` now that all new rule tests from this bump have been
written (or declared untestable). The reference is generated from the editorconfig files and
the test assembly's `[RuleDoc]` attributes, so it must be regenerated **after** all per-rule
issues are complete to include the correct test links.

Before regenerating, update the `S1075` `[RuleDoc]` description in
`tests/Opinionated.DotNet.CodingStandards.Tests/SonarAnalyzerRules/SonarAnalyzerRulesBestPracticesShould.cs`
from "URIs should not be hardcoded" to "Paths to user home directories should not be hardcoded",
matching the title Sonar 10.38 now gives the rule (see the editorconfig). Do not change the test's
code or method name — it still passes on 10.38.

## Acceptance criteria

- [ ] `RuleDocCoverageShould` passes in full (every active rule covered exactly once)
- [ ] The `S1075` `[RuleDoc]` description matches the 10.38 title
- [ ] `docs/rule-reference.md` has been regenerated and the new rule IDs appear in it
- [ ] The file is committed

## How to implement

Run the generation script:

```powershell
dotnet ./scripts/GenerateRuleReference.cs
```

Verify the new rule IDs appear in `docs/rule-reference.md`, then commit.

## Blocked by

- `issues/001-test-s9426.md`

## User stories addressed

- User story 3 (test suite remains green and package remains releasable)
