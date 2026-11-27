## Parent PRD

`issues/prd.md`

## What to build

Give consumers a tested, copy-paste way back to v0.0.23 behaviour, and document the "No comments"
position in the consumer README. See PRD → Implementation Decisions → **Downgrade mechanism** and
**Documentation**, and Testing Decisions → **Downgrade snippet**.

Test:
- Add a toggle test (no `[RuleDoc]`) that holds the downgrade snippet as a constant: `is_global = true`, `global_level = 1`, and `dotnet_diagnostic.NOC0001.severity = suggestion` through `NOC0004`.
- The test writes the snippet as `.globalconfig` at the project root, together with a C# file containing single-line, block and `///` comments and a `.razor` file (Razor SDK) containing `@* *@`.
- It asserts that NOC0001, NOC0002, NOC0003 and NOC0004 each appear as notes (`HasNote`), and that `HasError()` is false.

README (the consumer README shipped in the package): add a top-level section, "No comments (NoComments.Analyzers)", after "Configurable ban toggles", in this order:
1. A strong recommendation to keep the rules on, especially in codebases written largely by AI agents. Name the four failure modes: tautological comments, stale comments, comments used as excuses for hacky code, and detailed decision records that belong in ADRs outside the code.
2. The four rules, each linked to its NoComments rule documentation.
3. The note that `///` is reported as NOC0003 because the package turns on documentation-file generation, and that it stays on because IDE0005 needs it at build time.
4. The remove-all command: `dotnet format analyzers --diagnostics NOC0001 NOC0002 NOC0003`.
5. A "Downgrading to suggestions" subsection containing:
   - the snippet, copied verbatim from the test constant
   - where to put it: a `.globalconfig` at the project root is picked up automatically; anywhere else needs a `GlobalAnalyzerConfigFiles` item
   - the warning that `.editorconfig` section severity and `#pragma` don't work for NOC0004
   - the per-rule option, for example keeping NOC0001/NOC0002 at warning and downgrading NOC0003

## Acceptance criteria

- [ ] The new toggle test passes in isolation (`--filter-method`).
- [ ] The README snippet is identical, character for character, to the test constant.
- [ ] The README section appears after "Configurable ban toggles" and opens with the keep-it-on recommendation before any downgrade content.
- [ ] The NOC0004 warning and the registration instructions are present.
- [ ] Full suite passes (chunked by namespace with `--max-threads 3`). The consumer README lives under `pkgsrc/`, so the AGENTS.md skip-the-suite exemption doesn't apply.

## Blocked by

- Blocked by `issues/002-add-nocomments-analyzers-dependency.md`

## User stories addressed

- User story 9
- User story 10
- User story 11
- User story 12
- User story 13
- User story 14
- User story 15
- User story 16
- User story 17
- User story 18
- User story 20
- User story 21
- User story 26
- User story 27
