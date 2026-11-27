## Parent PRD

`issues/prd.md`

## What to build

Re-investigate S6802 ("Using lambda expressions in loops should be avoided in Blazor markup section"),
which is currently in the untestable catalog. Its two recorded reasons are:
1. No `.razor` file in the harness. Issue 001 removes this.
2. `IsEnabledByDefault=false` stops it surfacing even with severity=warning. This is likely a false
   confounder: an editorconfig severity enables off-by-default rules, as the CA5395 promotion showed.

See PRD → Testing Decisions → **S6802**.

Before declaring it untestable, read SonarAnalyzer's report predicate for S6802 to find out what it
actually needs. Then attempt a positive test: a project on `Microsoft.NET.Sdk.Razor` with a `.razor`
component whose markup has a `@for`/`@foreach` loop containing an event handler lambda, such as
`@onclick="() => Select(i)"`. Add real `PackageReference`s if the analyzer gates on component types.

## Acceptance criteria

- [ ] **Either** S6802 has a positive `[RuleDoc]` test that passes in isolation, and its entry is removed from the untestable catalog,
- [ ] **or** it stays in the untestable catalog with a rewritten reason that records what was observed: the probe tried, the analyzer predicate it failed, and the SARIF result. The `IsEnabledByDefault` claim is removed unless it was actually shown to be the cause.
- [ ] Exactly one `[RuleDoc]` exists for S6802, and the rule-doc coverage test passes.
- [ ] The rule reference document is regenerated if the entry moved.

## Blocked by

- Blocked by `issues/001-projectbuilder-sdk-parameter.md`

## User stories addressed

- User story 30
