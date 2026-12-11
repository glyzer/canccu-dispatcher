<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Step 15 Steps and merging fixes: deep review

Range: `step-8..0adf1b0`. The deep reviews of steps 11 to 14 (`docs/reports/step-1{1,2,3,4}-deep-review.md`,
head faaae9d) already cover the range up to faaae9d. This review reads the whole range and looks
most closely at what came after faaae9d:

- #422: the step 14 report (docs only);
- #423 (#312, #318): a failed blocker read keeps a package's issues held, and a merged part PR
  queues its issue again;
- #425 (#410): the review gate runs on `pull_request_target`.

The findings already filed in #424 are not repeated here.

## Architecture

- #312 reuses the existing return code 2 of `eligible_issue` (lib/canccu-planner.sh:58, "blockers
  unreadable") and adds no new package state:
  - `package_status` (lib/canccu-steps.sh:236-240) gives `blocked` when an issue's read failed and
    no other issue is ineligible. Any rc 1 still gives `refused`, whatever the order of the
    issues, as the issue's `Decided:` asks.
  - `blocked` is live, so `held_issues` keeps the package's issues, and the issues of its
    dependants, out of `planner_issues`.
  - `plan_unread` (lib/canccu-steps.sh:298-305) stops both ways a planner can start:
    `start_planner` (lib/canccu-planner.sh:205) and `wave_rolls` (lib/canccu-steps.sh:264).
    `plan_retry` only moves the step to `idle`, so the next pass still goes through
    `start_planner`.
  - `wave_over` does not count a `blocked` package. A wave whose only other package is waiting
    for its accept therefore goes `idle` in the failing pass. `plan_unread` keeps the planner
    out, and in the next pass `idle` goes back to `running` through `wave_can_start`. The
    steps2 test runs this path.
  - Every read goes through the per-pass `BLOCKERS_CACHE` (bin/canccu-dispatch:249). `plan_unread`
    re-reads only cached answers, so a pass makes no new GitHub call, as the criterion asks. A
    cached `?` also keeps every caller in the pass consistent.
- The second half of #312 (a feed line for a step's needs-you) was done earlier by #401 and #414,
  as the leader's comment on the issue says. `step_ask` writes kind `needs-you`.
- #318 adds `part_of` (lib/canccu-merge.sh:91-95), which needs both a `Part <k> of #n` line and a
  `Refs` naming `#n`. The new branch in `merged_left` sits between `named` (a `Closes`, which
  still wins) and `left` (needs-you). The unit is released by the same `unit_merged`, and only
  then are the parts re-labelled. In a package, a member the body does not name as a part still
  gets needs-you.
- #318 deletes the merged head branch on GitHub (lib/canccu-merge.sh:62-66), so that the next
  part's worker, which gets the same branch name, can push. A failed delete is only logged.
- #425 moves the gate's trigger to `pull_request_target`. Both copies of the workflow are still
  byte-equal. The checkout is the base branch, and the PR's commits are fetched as objects only
  (`refs/pull/<n>/head`), which the carry-over check (`merges_of_base`) needs. The rerun job now
  lists the runs of event `pull_request_target`. The dispatcher's own `gate_rerun`
  (lib/canccu-mqueue.sh:77) reads run ids from `statusCheckRollup` and does not depend on the
  event name.

## Security

- `part_of` reads the PR body, which the worker writes. A worker could mark its PR a part so that
  it gets `ready` instead of `needs-you`. The merge itself still needs a person: `classify`
  makes a single-issue PR that closes nothing `manual` (lib/canccu-github.sh:328), and a
  package's PR must close exactly its issues (:323). So every part waits for an accept, as
  merging.md:82 says, and a fake part costs no unreviewed merge.
- The branch delete takes `headRefName` of a unit's PR. A PR from a fork is never a unit's PR
  (lib/canccu-github.sh:33, :39), so the name is a branch of `$REPO` itself. It goes to `gh api`
  as an argument, never through a shell.
- #425: the gate job has read scopes only (`contents`, `issues`, `pull-requests`). It checks out
  the base with `persist-credentials: false` and runs the base's script. Of the PR it only
  fetches objects (`--no-tags --no-recurse-submodules`). The token goes only to that fetch,
  through an inline credential helper that reads it from the step's `env:`. `merge-tree` runs on
  the PR's objects with the runner's config, and a PR cannot set merge drivers there. No
  `${{ }}` expression is spliced into a `run:` line: the PR number, SHAs and refs all go through
  `env:`.
- The follow-up already in #424 (#426) is not repeated: a second workflow can still report a job
  named `review-gate`.

## Contracts

- Feed kinds: docs/plan/contracts.md §3 fixes the `kind` field as "the table below"
  (docs/plan/contracts.md:58), and lib/canccu-feed.sh:3 names that section as the feed's
  contract. #318 writes a new kind, `part-merged` (lib/canccu-merge.sh:70), and lists it in
  docs/reference/leader.md:189 but not in the contract's table (docs/plan/contracts.md:64-82).
  Every other kind the code writes (`closed`, `hold`, `polish`, `reply`, `stall`, `step-done`,
  and the `ask` kinds) is in that table. This is the one blocking finding.
- The `part-merged` line follows the other fields of §3: owner `-` for class `info`, the issue as
  its unit (as the `needs-you` line for a `left` member does), and its text stays well under 200
  characters. `NOTIFY_KINDS` does not list it, so it is never pushed, which fits class `info`.
- The PR-body format `Part <n> of #<issue>` + `Refs #<issue>` is documented in
  docs/reference/merging.md:77-82 and CHANGELOG `Unreleased`, and the code matches that text.
  The issue's "(n < M)" has no `M` in that format. The last part is told apart by its `Closes`,
  which `named` checks first.
- Package states: #312 keeps the state set of docs/reference/packages.md. It reuses `blocked`, and
  the doc now says when (docs/reference/packages.md:81-83).
- The gate keeps its required-check name `review-gate` and its activity types
  (tests/canccu-ci.sh:155, :162). CHANGELOG tells users to copy the workflow again.

## Test quality

I ran each new check of #423 against the base lib (1662d37) with the head's tests. Each one below
failed there:

- tests/canccu-steps2.sh: `unread-held` (no planner; `blocked`, held `103 104 105`; the next pass
  starts b with no planner), `unread-other` (no planner for the other issue; with the read back,
  only `#106`), and `unread-rolling` (no planner, no `rolls on`). Each of the two `plan_unread`
  call sites has its own failing check: removing either one makes `unread-other` or
  `unread-rolling` fail.
- tests/canccu-merge.sh: `merged-part` (labels, no needs-you, release and branch delete, feed line,
  log) and `merged-part-other` (in a package, only the named member is queued). Its body also
  holds a `Part 1 of #60` line for member 6, which checks the `\b` after the issue number.

Checks that passed at the base too, on purpose: `unread-not-ready` (the criterion's "lost `ready`
still refuses"; its unread issue 103 comes before 104, so an "unread wins" order would fail it),
`merged-part-norefs` (a part line without `Refs` still gets needs-you) and "the next pass starts
a new worker". They guard behaviour that must not change.

#425: tests/canccu-ci.sh pins the trigger list, the five `pull_request_target` step guards, the
default checkout without `ref:`/`repository:`, the read-only token, and the runs query's event.
It also runs the workflow's own steps against a bare origin that has the PR only under
`refs/pull/50/head`. The working tree stays at the base, and a carry-over of a clean merge
passes from the fetched objects.

No check of the step is removed, skipped or loosened. The old checkout fixture was replaced by a
stricter one (clone of a bare origin, `GATE_BASE` on the remote ref).

Gaps:

- `part_of` accepts Markdown decoration (`**Part 1 of #5**`, `> Part …`, `Refs: #5`), but every
  case uses plain lines.
- The rerun job's fake `gh` returns runs whose `head_sha` and `head_branch` are the PR's. At
  review time, the runs API lists no `pull_request_target` run of review-gate.yml in this repo, so
  nothing yet shows that GitHub records those two fields that way for this event. If GitHub
  records the base branch instead, the rerun job finds no run, and only `gate_rerun` or a person
  reruns the gate. Answered since: gate run 48072785986 (event `pull_request_target`) carries the
  PR's `head_sha` and `head_branch` `pkg-16-deep`.

Blocking:
1. [contract] lib/canccu-merge.sh:70 — the new feed kind `part-merged` is not in the kind table of the feed contract.
   Evidence: docs/plan/contracts.md:58 fixes the field as "| kind | the table below |", and the table (docs/plan/contracts.md:64-82) has no `part-merged` row. The code writes `feed - info part-merged "$m" "$pr" …`, and every other kind the lib writes is in the table.
   Fix: add the row "| `part-merged` | `info` | `-` | a merged part PR (`Part <n> of #<issue>` with `Refs`) queued its issue again |" to the table in docs/plan/contracts.md §3, next to `polish`.
Non-blocking:
- [test-gap] tests/canccu-merge.sh:317 — no case for the Markdown forms that `part_of` accepts (`**Part 1 of #5**`, `> Part 1 of #5`, `Refs: #5`); every part body uses plain lines.
- [test-gap] tests/canccu-ci.sh:191 — the rerun job's runs query assumes that a `pull_request_target` run carries the PR's `head_sha` and `head_branch`. The fake `gh` takes this as given; confirmed since by gate run 48072785986, so not carried to the follow-up.
Pre-existing:
- [correctness] lib/canccu-merge.sh:75 — `merged_left` releases the unit (`unit_merged`, :61) before it edits the issue's labels, and ignores a failed edit. A blip leaves the issue with `in-progress` and no unit, and no later pass retries. Reached by: lib/canccu-merge.sh:69 (the part loop #318 added inside this step's range): the same shape, and its feed line says "queued again" even when the edit failed. At the base, the same part PR took the `left` path and was stranded the same way.
Risk: low — the step's deep-review report
Findings: 1 blocking, 2 non-blocking, 1 pre-existing
Review verdict: changes 0adf1b09d15d47602e0755ced4dbd389f8dce48e
