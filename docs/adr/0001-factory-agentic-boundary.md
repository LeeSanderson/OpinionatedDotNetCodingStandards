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

Keeping the token out of the Claude step is not enough on its own. Any process left behind by the
runner user can read the environment of a later step in the same job, and Claude-written code
could leave one behind. So the boundary is per job: **no job that holds `FACTORY_TOKEN` runs code
Claude may have written as the runner user.** Claude, and every build or test of its code, runs as
a separate sandbox user. A job that must run repo code as the runner user after Claude has edited
the repo is split, and the token goes only to the second job, on a fresh runner (`open-pr` and
`publish-pr`, `release-check` and `release`). A token step that follows a Claude step in the same
job runs Factory scripts saved before that Claude step, or checked out from the workflow's own
commit, and never the scripts in the edited checkout. The second job treats everything the
first one hands it (artifacts and job outputs) as untrusted, and checks it again before any write.

## Considered Options

- **Run the whole `/update-nuget-packages` skill in one `claude -p` session.** This was rejected.
  It puts a model in charge of releasing to NuGet.org. It needs write tokens in the agent's
  environment. Its steps can't be checked or resumed separately. It also spends a lot of tokens on
  work a script does reliably.
- **Let Claude change Severity to get a build green.** This was rejected. A Severity change is a
  deliberate human decision. Build repair may change only C# code (`*.cs`) under `src/`,
  `tests/` and `scripts/`, and never `pkgsrc/`, editorconfigs, MSBuild files or inline
  suppressions.

- **Run the freshness re-check in the sandbox instead of splitting `open-pr`.** This was
  rejected (#71). It would keep repo code and the token in one job, and its safety would depend on
  killing every sandbox process before the publish step. A separate `publish-pr` job, which runs
  no `dotnet` and applies a patch artifact, gives a boundary that is easier to check.

## Consequences

- `open-pr` hands its change to `publish-pr` as a patch artifact (`factory-change`). `publish-pr`
  refuses the patch if the branch's tree changed in the meantime, and it checks the open-pr
  allow-list again before it pushes.

- Release notes are best effort. If the Claude step fails or finds nothing, the Release goes ahead
  without those notes.
- When a Ticket fails, it stays open with Claude's summary. The run doesn't open a PR, and
  `resume_prd` continues the work later.
