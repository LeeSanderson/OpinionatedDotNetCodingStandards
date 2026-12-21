---
name: update-nuget-packages
description: Check NuGet packages for newer versions and run the Factory's bump locally and interactively. An Analyzer bump (any bundled analyzer outdated) goes all the way to a published patch release: PRD and Tickets, a test per Added rule, changelog, PR with auto-merge, tag, NuGet publish. A Lightweight bump (only other packages, e.g. xunit, Shouldly, CliWrap) opens a PR with auto-merge and stops at the merge. Use when the user wants to bump NuGet dependencies or asks "are there any NuGet updates?".
---

# Update NuGet packages

This skill is the interactive twin of the **Factory** (AGENTS.md §Factory). The Factory's
scripts in `scripts/Factory/` do every deterministic step; you run them in order, and you do
the judgement steps yourself: build repair, Rule coverage for each Ticket, release notes, and
the checkpoints where you ask the user. Each script's header comment documents its parameters
and outputs; read it before the first call. Local runs differ from the Factory in three ways:
pass `-Local` to the scripts that write to GitHub (they then use your own `gh` login, git
credentials and git identity), there is no sandbox user, and you are the Claude step.

## Conventions

- Run everything from the repo root in PowerShell 7.
- Generated files go in a scratch directory outside the checkout, because the publish scripts
  stage everything (`git add --all`):
  ```powershell
  $date = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
  $out = Join-Path ([System.IO.Path]::GetTempPath()) "update-packages-$date"
  ```
- Outside GitHub Actions, a script prints each step output as `output <name>=<value>`. Pass
  those values to the next script.
- Names, set by the scripts: PRD `Update packages YYYY-MM-DD`, branch
  `feat/<PRD>-update-packages-YYYY-MM-DD`; Lightweight branch `feat/update-packages-YYYY-MM-DD`.
- A failed script, check or merge is a stop: report its exact output to the user. Never
  force-merge, edit branch protection, pass `-Force` to the release-tag script, or retry a
  failed release.

## 1. Detect

Start on an up-to-date, clean `main`. When the current branch is
`feat/<N>-update-packages-YYYY-MM-DD` and `#N` is an open PRD, this is a resumed run: skip to
step 4 with `PRD = N`.

```powershell
git switch main; git pull
New-Item -ItemType Directory -Path $out -Force | Out-Null
dotnet tool restore
dotnet restore Opinionated.DotNet.CodingStandards.slnx
dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --output "$out/outdated-report.json" --output-format json |
    Tee-Object -FilePath "$out/outdated-tool-output.txt"
./scripts/Factory/Invoke-Detect.ps1 -ReportPath "$out/outdated-report.json" -ToolOutputPath "$out/outdated-tool-output.txt"
```

When the user names one package and version, add `-ForcePackage Name@version` and skip every
`--fail-on-updates` gate below.

- `path=none` with open Factory work: name the open PRD or PR and ask the user whether to
  resume it (switch to its branch, then step 4) or stop.
- `path=none` otherwise: report that everything is current and stop.
- `path=lightweight`: go to step 2.
- `path=analyzer`: go to step 3. The `others` packages ride along on the same branch, because
  CI's `--fail-on-updates` gate is repo-wide.

## 2. Lightweight bump

```powershell
./scripts/Factory/Invoke-LightweightBump.ps1 -PackagesJson '<others>' -OutputDirectory "$out/lightweight"
dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
dotnet build Opinionated.DotNet.CodingStandards.slnx
```

**Checkpoint:** show the user the diff and the PR body (`body_path`), and ask before
publishing. Then:

```powershell
./scripts/Factory/Publish-FactoryChange.ps1 -Branch '<branch>' -Title '<title>' -CommitMessagePath '<commit_message_path>' -BodyPath '<body_path>' -Local
./scripts/Factory/Wait-FactoryMerge.ps1 -PullRequest <pr_number>
```

CI runs the full test suite on the PR. Report the PR and its merge, then clean up as in step 7.

## 3. Analyzer bump: bump, build, PRD

1. Work on a scratch branch, so a build repair commit never lands on `main`:
   `git switch --create wip/update-packages-$date`.
2. Bump and regenerate:
   ```powershell
   ./scripts/Factory/Invoke-AnalyzerBump.ps1 -AnalyzersJson '<analyzers>' -OthersJson '<others>' -OutputDirectory "$out/prepare"
   dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
   ```
   On a Windows checkout the `--check` baseline can report DRIFT on every editorconfig (CRLF
   against the generator's LF). The script tolerates it.
3. Build: `dotnet build Opinionated.DotNet.CodingStandards.slnx -c Release | Tee-Object "$out/prepare/build.log"`.
   When it is red, a new Rule fires on the repo's own code (Dogfooding). Repair it under the
   Factory's build-repair boundary:
   - `git add --all` first, so the bump is staged and your repair is the unstaged diff. Mark
     any file you create with `git add --intent-to-add`, so the diff includes it.
   - Change code under `src/`, `tests/` and `scripts/` only (never `scripts/Factory/`). Every
     Severity, editorconfig and Payload file stays as generated, and the fix is real code, not
     a suppression.
   - Check the repair, rebuild, and commit only its paths:
     ```powershell
     Import-Module ./scripts/Factory/Factory.psm1 -Force
     $diff = git -c core.quotePath=true diff --no-renames --no-color --unified=0 --src-prefix=a/ --dst-prefix=b/
     Get-RepairDiffViolation -Diff ($diff -join "`n")   # must return nothing
     dotnet build Opinionated.DotNet.CodingStandards.slnx -c Release
     $message = New-BuildRepairCommit -BuildError (Get-BuildError -Log (Get-Content "$out/prepare/build.log" -Raw))
     git commit --only -m $message -- <repaired paths>
     ```
   **Checkpoint:** when a green build would need a Severity change, stop and ask the user.
   That is always a human decision.
4. Create the PRD, the per-rule Tickets and the `Update rule reference` Ticket, then commit and
   push the setup:
   ```powershell
   ./scripts/Factory/Publish-AnalyzerPrd.ps1 -BumpPath "$out/prepare/bump.json" -Local
   git branch -D wip/update-packages-$date
   ```
   Record `prd_number` as `PRD` and `branch`. The script warns when a newly stale rule still has
   a Positive test; tell the user, because that test now fails until it moves to the untestable
   rules catalog.

## 4. Tickets

Work the PRD's Tickets one at a time in this checkout, on `branch`. The test harness needs a
real `.git` directory, so never use a worktree, and two Tickets at once corrupt the shared
`bin/`/`obj/`. Pick the next Ticket with the Factory's rule:

```powershell
Import-Module ./scripts/Factory/Factory.psm1 -Force
$repo = gh repo view --json nameWithOwner --jq .nameWithOwner
$tickets = @(gh api --paginate --slurp "repos/$repo/issues/$PRD/sub_issues?per_page=100" | ConvertFrom-Json | ForEach-Object { $_ } |
    ForEach-Object { $_ | Add-Member -NotePropertyName blocked_by -NotePropertyValue @(gh api "repos/$repo/issues/$($_.number)/dependencies/blocked_by" | ConvertFrom-Json) -PassThru })
Select-NextTicket -Ticket $tickets -Exclude <Tickets that failed this run>
```

For a **rule Ticket** (`Test <ID>`), the Ticket body is the spec: target file, Rule doc
template and the precondition checklist to exhaust before declaring a rule untestable. Write
the test with the `tdd` skill and AGENTS.md §How to add a new rule test. Then run the Factory's
Ticket checks; all must pass:

```powershell
$rule = Read-RuleTicket -Body (gh issue view <n> --json body --jq .body | Out-String)
$changed = @(ConvertFrom-GitStatus -Text ((git status --porcelain=v1 -z --untracked-files=all) -join "`n"))
Get-DisallowedTicketChange -Path $changed -Rule $rule                                                                              # must return nothing
$doc = Measure-RuleDoc -Root tests/Opinionated.DotNet.CodingStandards.Tests -RuleId $rule.ruleId                                   # Passed must be true
dotnet build Opinionated.DotNet.CodingStandards.slnx
dotnet test --no-build -- --filter-method "*$($doc.MethodName)*"                                                                    # skip when $doc.Untestable
```

Commit with `git commit -m (New-TicketCommitMessage -Rule $rule -Number <n> [-Untestable])`.

For the **`Update rule reference` Ticket**, follow its body: the full Rule doc coverage test
passes, then `dotnet ./scripts/GenerateRuleReference.cs` regenerates `docs/rule-reference.md`.
Commit with `New-TicketCommitMessage -Number <n> -RuleReference`.

After each commit, `git push origin HEAD`, then close the Ticket with a comment naming the
commit and branch. **Checkpoint:** when a Ticket's checks fail and you can't fix it, ask the
user whether to retry, take another approach, or stop with the Ticket open. Step 5 needs every
sub-issue of the PRD closed.

## 5. Changelog and PR

1. Re-check freshness. `-DryRun` here only keeps the script from commenting on the PRD, so a
   failure comes to you instead:
   ```powershell
   ./scripts/Factory/Invoke-FreshnessRecheck.ps1 -Prd $PRD -OutputDirectory "$out/open-pr" -DryRun
   dotnet tool run dotnet-outdated Opinionated.DotNet.CodingStandards.slnx --fail-on-updates
   ```
   Newer packages without new rules are folded into the working tree automatically.
   **Checkpoint:** when it fails because a newer analyzer version adds Rules, ask the user:
   - **Extend:** keep the bump the re-check left in the tree. For each Added rule in
     `$out/open-pr/recheck/bump.json` that `Get-AddedRulePlan` reports without a Rule doc,
     create a Ticket from `New-RuleTicket` (a sub-issue of the PRD, and a blocker of the
     `Update rule reference` Ticket, reopened if closed). Add the rules and the new analyzer
     version to the PRD body's `factory-state` comment, so the changelog lists them. Commit
     and push the bump, then go back to step 4.
   - **Stop:** `git restore .` and leave the PRD open. CI's outdated gate blocks the PR until
     the newer version is covered.
2. Write the changelog section, PR body and commit message:
   ```powershell
   ./scripts/Factory/New-AnalyzerChangelog.ps1 -Prd $PRD -StatePath '<state_path>' -PrdBodyPath '<prd_body_path>' -FoldedPath '<folded_path>' -OutputDirectory "$out/open-pr"
   ```
3. Release notes (best effort, the Factory's third Claude step). For each analyzer in
   `state_path`, get its sources with
   `Get-ReleaseNoteSource -Map (Get-Content scripts/Factory/release-notes-sources.json -Raw | ConvertFrom-Json) -Analyzer <analyzer>`,
   follow the instructions in `scripts/Factory/prompts/release-notes.md`, and write the bullets
   to `$out/open-pr/release-notes/<analyzer name>/release-notes.md`. Then merge them:
   ```powershell
   ./scripts/Factory/Add-ReleaseNotes.ps1 -NotesDirectory "$out/open-pr/release-notes" -Version '<version>' -SectionPath '<changelog_section_path>' -BodyPath '<body_path>' -CommitMessagePath '<commit_message_path>'
   ```
4. Commit, push, open the PR and arm auto-merge:
   ```powershell
   ./scripts/Factory/Publish-FactoryChange.ps1 -Branch '<branch>' -Title '<title>' -CommitMessagePath '<commit_message_path>' -BodyPath '<body_path>' -ExistingBranch -Local
   ```

## 6. Merge, tag, publish

```powershell
./scripts/Factory/Wait-FactoryMerge.ps1 -PullRequest <pr_number>
git switch main; git pull
./scripts/New-ReleaseTag.ps1 -Patch -SkipTests
./scripts/Factory/Wait-FactoryPublish.ps1 -Tag '<version>'
```

`-SkipTests` matches the Factory: CI already ran the full suite on the merged branch, and the
script's other checks still run. When `Wait-FactoryMerge.ps1` fails on CI's "Check for outdated
packages" step, a package was published mid-run: ask the user before re-running step 5.1 on the
branch. When publishing fails, say clearly that the tag already exists.

## 7. Clean up and report

Once the PR is `MERGED`: `git fetch --prune` and `git branch -D <branch>` (the API's merged
state is the authority). Report the path taken (Analyzer or Lightweight), the bumped packages,
the PRD, the PR, and for an Analyzer bump the released version on NuGet.org.
