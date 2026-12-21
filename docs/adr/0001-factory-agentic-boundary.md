# The Factory uses Claude only to edit files; scripts own every check and every write

The **Factory** (the unattended workflow that runs an Analyzer bump or a Lightweight bump) uses
Claude Code in three places only: writing the Positive test or Untestable declaration for one
Added rule per Ticket, repairing the repo's own code when a bump breaks the build, and writing
`### Changed` changelog notes from upstream release notes. In each place Claude only edits files.
Deterministic PowerShell scripts do everything else: detecting versions, editing versions,
regenerating editorconfigs, creating the PRD and Tickets, generating the changelog, checking each
Ticket (diff allow-list, exactly one Rule doc, a green build, the filtered test passes),
committing, pushing, opening the PR, merging and tagging. The checks, not Claude's own report,
decide whether a Ticket is done. Write tokens (`FACTORY_TOKEN`) never reach a Claude step, so a
prompt injection in fetched web content can't push, merge or publish.

## Considered Options

- **Run the whole `/update-nuget-packages` skill in one `claude -p` session.** This was rejected.
  It puts a model in charge of releasing to NuGet.org. It needs write tokens in the agent's
  environment. Its steps can't be checked or resumed separately. It also spends a lot of tokens on
  work a script does reliably.
- **Let Claude change Severity to get a build green.** This was rejected. A Severity change is a
  deliberate human decision. Build repair may change only C# code (`*.cs`) under `src/`,
  `tests/` and `scripts/`, and never `pkgsrc/`, editorconfigs, MSBuild files or inline
  suppressions.

## Consequences

- Release notes are best effort. If the Claude step fails or finds nothing, the Release goes ahead
  without those notes.
- When a Ticket fails, it stays open with Claude's summary. The run doesn't open a PR, and
  `resume_prd` continues the work later.
