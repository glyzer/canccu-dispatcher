<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Conflicts with main

Part of the reference; the index is [`README.md`](README.md). The merge policy and your accept:
[`merging.md`](merging.md).

## A PR that conflicts with main

A PR that GitHub marks as conflicting with main (`mergeStateStatus` `DIRTY`), in any phase
(waiting for CI or a fix round's push, waiting for your accept, in auto-merge or a direct merge;
with `MERGE_MAIN_ANY_PHASE=0` only the last three), gets main merged into its branch by script, in
the unit's worktree, without an AI run (auto-merge is disabled first). It is tried once per head,
so a merge that leaves the PR still conflicting never loops. The push is a new head: a merge of
main only needs no new review ([`reviews.md`](reviews.md)). Where git cannot merge it, the worker
gets one merge run (not a fix round of `FIX_ATTEMPTS`) with the conflicting paths; a run that
pushed nothing (its PR is still the passed head when the run ends: no second review), or a merge by script that could not run (no worktree, uncommitted changes, another branch
checked out), is `needs-you`; a git error (a failed fetch or push) is tried again on the next
passes and is `needs-you` after 3 in a row (a fixed bound, as for a red CI; not a setting) (`mm_err`). A PR only behind main (`BEHIND`) is left to the merge queue.
A union-merged `CHANGELOG.md` (`.gitattributes`: `CHANGELOG.md merge=union`, in this repo and
the template) keeps both PRs' lines and needs no merge run.
GitHub runs no `pull_request` checks on a conflicting PR: one still without checks after
`NO_CHECKS_MIN` gets the `needs-you` `no CI checks on PR #<pr>: it conflicts with main, so GitHub
runs no CI on it; merge main into it or say how`. A draft whose contract PR merged gets main merged
in by script ([contract PRs](merging.md#contract-prs)).
