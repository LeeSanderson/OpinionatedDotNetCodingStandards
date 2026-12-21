---
name: clean-up-prd
description: Verify every ticket under a PRD GitHub issue is closed, then close the PRD issue. Use when the user explicitly says "clean up PRD", or when a PRD's work is complete and the PRD needs closing.
---

PRDs and tickets are GitHub issues. See `docs/agents/issue-tracker.md` for the conventions.

1. **Find the PRD.** Use the issue number the user gave. Otherwise derive it from the current
   branch (`feat/<N>-<slug>` → `#N`), or list open PRDs with
   `gh issue list --label prd --state open`. If more than one candidate remains, ask.
2. **Check its tickets.** List the sub-issues:
   ```bash
   gh api --paginate repos/{owner}/{repo}/issues/<N>/sub_issues --jq '.[] | "#\(.number) \(.state) \(.title)"'
   ```
   If any are still open, summarise what remains and ask whether to close the PRD anyway or
   address the open tickets first.
3. **Wait for approval** before closing anything, unless the caller states it is an autonomous
   continuation that has already established every ticket is done (as `/update-nuget-packages`
   does).
4. **Close the PRD** with an explanatory comment:
   ```bash
   gh issue comment <N> --body "All tickets complete: <list>. Closing the PRD."
   gh issue close <N> --reason completed
   ```
   If the PR that lands the work says `Closes #<N>`, the merge closes it instead; then just
   confirm the tickets are closed and say so.

Nothing changes in the repository, so there is nothing to commit.
