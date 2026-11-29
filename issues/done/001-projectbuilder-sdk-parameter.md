## Parent PRD

`issues/prd.md`

## What to build

Let the integration-test harness build throwaway projects with an SDK other than `Microsoft.NET.Sdk`,
so that Razor-only rules (NOC0004, S6802) can be tested with a real `.razor` file instead of being
marked untestable. See PRD → Implementation Decisions → **Test harness**.

Add an optional SDK parameter to the throwaway-project builder's csproj generation, defaulting to
`Microsoft.NET.Sdk`, and thread it through the test base's project-creation helper. Existing callers
must not need to change.

This is a shared-helper change, so it is NOT covered by the AGENTS.md "skip the full suite" exemption.

## Acceptance criteria

- [ ] The project-creation helper accepts an optional SDK value; omitting it produces exactly the same csproj as today.
- [ ] A test (no `[RuleDoc]`) creates a project with `Microsoft.NET.Sdk.Razor`, adds a minimal `.razor` component with no comments, and asserts the build has no errors. This proves Razor components compile in the harness.
- [ ] All existing callers compile unchanged.
- [ ] Full suite passes (chunked by namespace with `--max-threads 3`).

## Blocked by

None - can start immediately

## User stories addressed

- User story 29
