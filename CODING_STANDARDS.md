# Coding standards

`/code-review`'s Standards reviewer reads this file. The build enforces most rules in this repo,
so this file covers two things: what the build cannot judge, and what the reviewer should skip
because the build already checks it. For commands, test conventions and git rules, see
`AGENTS.md`.

## We dogfood the package

`Directory.Build.props` and `Directory.Build.targets` import the package's own
`pkgsrc/build/*.props` and `*.targets`. Every project in the solution builds under the exact rules
the package ships to consumers: `TreatWarningsAsErrors`, `Nullable`, `AnalysisLevel=latest-all`,
`EnforceCodeStyleInBuild`, and all six analyzers.

**The build is the first reviewer.** A diff that builds has already passed every analyzer rule.
Do not report analyzer diagnostics again. Review for these things instead:

- **No inline suppressions in repo code.** Do not use `#pragma warning disable` or
  `[SuppressMessage]`. The package keeps S1309 at `suggestion` so that consumers *can* override a
  rule in their own code. This repo holds itself to the stricter standard. If a rule is wrong
  here, it is probably wrong for consumers too.
- **A relaxed rule must also be right for consumers.** Every editorconfig under `pkgsrc/config/`
  ships in the package. If a diff lowers a severity so that repo code compiles, that is a hard
  finding, unless the reason also holds for consumers. Record that reason in the header block of
  the editorconfig (the per-rule comments below the header are regenerated) and in
  `CHANGELOG.md`, and cover it with a test.
- **No local opt-outs.** A project must not override a package default to get a green build. For
  example, it must not set `TreatWarningsAsErrors=false`, add `NoWarn` entries, or skip the
  `Directory.Build.*` imports. The exception is test-harness projects that the tests generate on
  purpose.
- **Dogfooding friction tells us about the package.** If a rule fights idiomatic code in this
  repo, it will fight consumer code too. The fix is a deliberate severity change with a test and a
  changelog entry. A local workaround is not a fix.

## No comments

NoComments.Analyzers bans comments in C# and Razor:

- NOC0001: single-line comments.
- NOC0002: multi-line comments.
- NOC0003: XML documentation comments.
- NOC0004: Razor comments.

Other rules catch commented-out code (S125) and TODO or FIXME tags (S1135, S1134, MA0026).
`CS1591` and `SA1600` are off, so nothing requires documentation comments.

The build catches the comment. The reviewer judges whether the explanation the author wanted to
give ended up somewhere better.

### Where explanations go

| If you wanted to write a comment about… | Put it here instead |
|---|---|
| What the code does | The name of the method, variable or type. Extract a method with a name that says what it does. |
| What behaviour a test checks | The test name: `{Class}Should.{Behavior}`. Also the `[RuleDoc]` description. |
| Why a rule cannot be tested | The `Untestable` string on the class-level `[RuleDoc]` in `UntestableRules.cs`. Cite the structural reason and its source. |
| Why the change was made | The commit message. |
| Context a reviewer needs | The PR description. |
| A TODO, a known gap, or follow-up work | A GitHub issue (see `docs/agents/issue-tracker.md`). Link it from the PR. |
| A decision with trade-offs that people should not argue about again | An ADR in `docs/adr/` (see `docs/agents/domain.md`). |
| A rule that every agent or contributor must follow | `AGENTS.md`. Or this file, if it is a judgement call for review. |
| A deliberate analyzer severity choice | The header block at the top of that analyzer's editorconfig. `UpdateAnalyzerEditorConfigs.cs` regenerates the per-rule comments. |
| Why an MSBuild property is set | An XML `<!-- -->` comment next to it in the `.props` or `.targets` file. |
| Behaviour that consumers see | `README.md`, `CHANGELOG.md`, or `docs/rule-reference.md` (generated: change its source, not the file). |

### Not comments: do not flag these

- **`//` inside a raw string literal that holds probe source for a throwaway test project.** That
  text is test data. It compiles in a separate generated project, not in this solution. Keep it
  when it explains why the probe triggers the rule. That explanation is part of the test's
  evidence.
- **Comments in files the analyzers do not read.** For example: `#` in `.editorconfig`,
  `<!-- -->` in `.props`, `.targets` and `.nuspec`, `#` in `scripts/*.ps1`, and YAML comments in
  `.github/`.
- **The `#!/usr/bin/env dotnet` shebang** at the top of a file-based script.

### Judgement calls for the reviewer

- **A name that only makes sense with a comment** is a *Mysterious Name* finding. Rename it, or
  extract a method.
- **A deleted comment whose information went nowhere** is a finding. The reason must survive in
  one of the places in the table above. Often that is the commit message.
- **Explanation hidden somewhere just to get past the analyzer** is a finding. For example: a
  string constant nobody reads, a variable named like a sentence, or an `#if false` block.
- **A suppression that explains itself is still a suppression.** See the dogfooding rules above.
