## Parent PRD

`issues/prd.md`

## What to build

**HITL.** Cut the v1.0.0 major release. See PRD → Implementation Decisions → **Documentation**
(CHANGELOG bullet) and **Dependency and versioning**.

- Write the CHANGELOG `## [v1.0.0]` entry:
  - `### Breaking changes`: comments are now reported by default (NOC0001–NOC0004 as warnings, so builds fail). Add an "Upgrading from 0.x" block that repeats the downgrade snippet inline, matching the README and test constant word for word, and says where to put the file and how to register it. Note that NoComments.Analyzers needs Visual Studio 17.14+ or .NET SDK 9.0.300+.
  - `### Added`: the NoComments.Analyzers 0.1.0 dependency and the four rules.
  - `### Changed`: the outcome of issue 004 for S6802, either promoted or its untestable reason corrected.
- Open the PR from `feat/prd` to `main`.
- After merge, a human runs `New-ReleaseTag.ps1 -Major` on `main`, which should produce `v1.0.0` from `v0.0.23` and runs the full suite itself.

## Acceptance criteria

- [ ] The CHANGELOG has a `## [v1.0.0]` heading. The release-tag script checks for it.
- [ ] The snippet in the CHANGELOG matches the README and the test constant exactly.
- [ ] The PR is open with all CI checks green.
- [ ] Human sign-off on the breaking change and its wording before merge.
- [ ] After merge, the tag is `v1.0.0` and the package is published.

## Blocked by

- Blocked by `issues/002-add-nocomments-analyzers-dependency.md`
- Blocked by `issues/003-downgrade-snippet-test-and-readme.md`
- Blocked by `issues/004-promote-s6802-with-razor-sdk.md`
- Blocked by `issues/005-six-analyzer-packages-docs-and-skill.md`

## User stories addressed

- User story 22
- User story 23
