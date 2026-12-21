# Opinionated .NET Coding Standards

A NuGet package that enforces strict, opinionated code-quality rules on every .NET project that
references it, together with the tests that prove each rule really takes effect.

## Language

### The package

**Package**:
Opinionated.DotNet.CodingStandards: a development-only NuGet package that turns on strict build
settings and **Rules** in every **Consumer**.
_Avoid_: library, SDK

**Consumer**:
A project that references the **Package** and builds under its **Rules**.
_Avoid_: client, user, consuming app

**Bundled analyzer**:
One of the six third-party analyzer packages the **Package** pulls in: Meziantou, BannedApi,
NetAnalyzers, NoComments, Sonar and StyleCop.
_Avoid_: plugin, dependency

**Payload**:
Everything the **Package** ships to a **Consumer**: its build configuration, editorconfigs and
**Banned API** lists.
_Avoid_: content, assets

**Dogfooding**:
This repo building its own code under the **Package's** **Payload**, so the repo is held to the
same **Rules** it ships.
_Avoid_: self-hosting

**Banned API**:
A .NET symbol a **Consumer** must not call, listed in one of the **Package's** default
banned-symbol lists, such as non-UTC dates or Newtonsoft.Json.
_Avoid_: forbidden API, blocked call

**Test project**:
A **Consumer** that the **Package** treats as tests (by default, one whose name ends in "Tests").
It gets relaxed **Rules** and **Friend-assembly access**.

**Friend-assembly access**:
The grant the **Package** adds automatically so that a **Test project** can see the internals of
the project it tests. It hides some **Rules** unless a **Consumer** opts out.
_Avoid_: IVT injection

### Rules

**Rule**:
One diagnostic that a **Bundled analyzer** or the compiler can report, identified by its Rule ID
(for example CA1000, S125 or MA0246).
_Avoid_: check, warning, diagnostic

**Severity**:
The level the **Package** sets for a **Rule**: none, silent, suggestion, warning or error.
Warnings fail the build.
_Avoid_: level, priority

**Active rule**:
A **Rule** whose **Severity** is suggestion, warning or error. Only **Active rules** need
**Rule coverage** and appear in the **Rule reference**.
_Avoid_: enabled rule

**Rule reference**:
The published list of every **Active rule** with its **Severity** and help link, generated from
the **Package's** editorconfigs.
_Avoid_: rule list, rule docs

### Analyzer updates

**Analyzer bump**:
Moving a **Bundled analyzer** to a newer stable version. It brings **Added rules** and
**Stale rules**, and ends in a **Release**.
_Avoid_: upgrade, update

**Added rule**:
A Rule ID that first appears with an **Analyzer bump** and needs **Rule coverage** before the
**Release**.
_Avoid_: new diagnostic

**Stale rule**:
A Rule ID the newer **Bundled analyzer** no longer has. It is retired in the same
**Analyzer bump**, together with its test.
_Avoid_: removed rule, dead rule

**Lightweight bump**:
Updating a package that is not a **Bundled analyzer**, such as xunit. It has no **PRD**, no
**Release** and no changelog entry.
_Avoid_: minor bump

### Rule coverage

**Rule coverage**:
The guarantee that every **Active rule** has exactly one **Rule doc**. It is checked on every
test run.
_Avoid_: test coverage

**Rule doc**:
The single record that ties a Rule ID to its evidence: either a **Positive test**, or an
**Untestable rule** with its reason.
_Avoid_: rule attribute, annotation

**Positive test**:
A test that builds a **Probe** and proves the **Rule** fires at its configured **Severity**. Only
**Positive tests** carry a **Rule doc**.

**Negative test**:
A test that proves a **Rule** does not fire, or that a **Consumer** setting switches it off (a
toggle test). It never carries a **Rule doc**.

**Probe**:
The smallest source code written to make one **Rule** fire in the **Harness**.
_Avoid_: sample, snippet, repro

**Harness**:
The test machinery that packs the real **Package**, builds a throwaway single-project
**Consumer** around a **Probe**, and reads which **Rules** it reports.
_Avoid_: test fixture, sandbox

**Precondition**:
A condition an analyzer checks before it will report a **Rule**, which a **Probe** can be made to
meet: for example, a type from an external package being present. An unmet **Precondition** is
fixable; a **Structural gate** is not.
_Avoid_: confounder, blocker, gotcha

### Untestable rules

**Untestable rule**:
An **Active rule** that structurally cannot fire in the **Harness**. Its **Rule doc** records the
**Structural gate** as the reason.
_Avoid_: skipped rule, dead rule

**Structural gate**:
The reason a **Rule** can never fire at build: it is an **IDE-only rule**, its analyzer exists
only in the IDE, it checks only .NET Framework targets, or it is a **Formatter-backed rule**.
_Avoid_: limitation, blocker

**Formatter-backed rule**:
A **Rule** whose violations are reported at build under the formatter's own Rule ID (IDE0055),
never under its own.

**IDE-only rule**:
A **Rule** that its analyzer marks as never running at build, so it only appears in an editor.
_Avoid_: EnforceOnBuild.Never

### Workflow

**PRD**:
A GitHub issue that describes one body of work, such as an **Analyzer bump**. Its **Tickets**
are its sub-issues.
_Avoid_: spec, epic

**Ticket**:
One independently implementable slice of a **PRD**, such as covering one **Added rule**.
_Avoid_: task, story, issue

**Factory**:
The unattended automation that carries an **Analyzer bump** or a **Lightweight bump** from
detection to merge (and, for an **Analyzer bump**, to **Release**) without a human.
_Avoid_: bot, pipeline, CI

**Release**:
A patch version of the **Package**, tagged and published to NuGet.org with a matching changelog
entry.
_Avoid_: deploy, ship
