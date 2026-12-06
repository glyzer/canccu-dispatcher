<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Step 12 "Gate carry-over": deep review

Range: `step-8..a5683a9f27801f2d8cdb92051bceeacc7dba47b9`. The part up to `553152f` was covered by
the step 11 report (docs/reports/step-11-deep-review.md), and its findings are not repeated here.
What this step adds is PR #397 (that report), PR #399 (#398: a voided review's spend line carries
its mode), PR #400 (removes the unused `comment_pr`) and PR #402 (#396: `review-gate` carries a
`pass` over clean merges of the base branch). The findings already filed in #404 (and #403, the
gate script running from the PR's own checkout) are not repeated.

## Architecture

- #402 puts a second copy of the "clean merges of main" test into the standalone gate script
  (`merges_of_base`, templates/repo/.github/scripts/review-gate:35). It cannot source
  `main_merge_only` (lib/canccu-mainmerge.sh:14) because the template is a 0BSD file copied into
  other repos. The two are the same per-commit test: two parents, the second an ancestor of the
  base ref, and a tree equal to `merge-tree --write-tree`. Only the walk differs: 5 steps in the
  dispatcher, 50 in the gate. The difference is consistent with how each one anchors. The
  dispatcher moves `pass_sha` with every carried merge (postpass_step, lib/canccu-merge.sh:333),
  so it walks one step at a time. The gate's verdict stays on the first passed head. In practice
  the gate accepts a superset of the heads the dispatcher arms. Only after more than 50 merges of
  main with no new review would the dispatcher arm a head that the gate fails, and that head would
  end in the `MERGE_WAIT_MIN` needs-you. No test checks the two copies against one shared case
  list, so they could drift apart. Today they agree.
- #402 closes a gap in the merge flow that was older than the issue. Both postpass_step (an
  auto-class merge of main: "no new review") and keep_accept (an accepted manual PR) armed
  auto-merge on a head that the old gate always failed, because the verdict names the earlier
  head. Now the required check agrees with the dispatcher's decision.
- The gate checks the head, while the dispatcher's carry-over setting is about the accept. As the
  PR's Decisions made: line says, the gate carries the verdict over even with
  `KEEP_ACCEPT_ON_MAIN_MERGE=0`. The dispatcher still disarms auto-merge on any new head
  (merging_step, lib/canccu-merge.sh:222). The gate no longer backs that up while the dispatcher
  is not running (see Security).
- #399 now writes the mode on the void path through the same `review_cost_mode` as
  `spend_review_note`. Every writer of a `review-<pr>` outcome now carries `mode=`, so the cost
  report's "no mode = old line" rule holds again (step 11's blocking 1).
- #400 removes `comment_pr`, which had no callers left in lib/, bin/, libexec/ or tests/.

## Security

- The carry-over cannot be reached through comment text. Only the reviewer's newest unedited
  verdict counts, and it must be `pass`. `changes`, an edited verdict and an unparseable verdict
  still fail, and the self-test covers each of them. The sha that is walked to comes from that
  verdict, and the head comes from the API. `GATE_BASE` is set through `env:`, never interpolated
  into the script. The walk runs only git plumbing (`rev-list`, `merge-base`, `merge-tree`,
  `rev-parse`) on the checkout, with no hooks and no repo-supplied config. A merge with a resolved
  conflict, a merge with an extra edit, a merge of a branch that is not the base, and an own commit
  after the merges all fail (self-test cases).
- A new path exists through GitHub auto-merge, which stays armed when someone with write access
  pushes. Example: a PR is armed on head H, and the dispatcher is stopped, paused or off its
  host. A clean merge of main is pushed, for example with GitHub's "Update branch". The old gate
  failed the new head, so nothing merged until the dispatcher looked. The new gate passes it, so
  GitHub merges it once CI is green, with no new accept even when `KEEP_ACCEPT_ON_MAIN_MERGE=0`
  ("`0`: every push asks again", docs/reference/config.md:95). While the dispatcher is running,
  its 60-second pass disarms auto-merge long before CI finishes. The PO accepted the
  carry-over-regardless choice as a Decision made, so this is filed as non-blocking.
- `fetch-depth: 0` keeps `persist-credentials: false`, and the job's token is still read-only.
  #404 already lists the job's time limit on a large repo.

## Contracts

- docs/repo-contract.md, docs/security.md, templates/README.md, the workflow's header comment and
  the script's usage comment all state the new pass rule in the same terms: the current head, or
  a head that only clean merges of the base branch were added to since.
  docs/plan/contracts.md fixes no gate rule, so no `Roadmap note:` was needed.
- The carry-over log line in docs/reference/merging.md (`` verdict for <passed> carries over
  <head>: merges of main only ``) matches the script (review-gate:212). The self-test and
  tests/canccu-accept-carry.sh grep for that exact text. It says "main" even when the base has
  another name, which the PR's Decisions made: line states.
- The passed line now names the verdict's sha, not the head: `review-gate passed: 'pass' on
  <sha> by <who>.`. The two are the same in every case except a carry-over, which is logged on
  the line before. No doc fixes the old wording.
- A repo that keeps its old gate files gets no carry-over. The CHANGELOG tells users to copy
  both files again, and `repocheck` already notes a gate file that differs from this version's
  template (lib/canccu-repocheck.sh:79). If only one of the two files is copied, nothing breaks:
  an old script ignores `GATE_BASE`, and a new script without `GATE_BASE` carries nothing over.
- The spend.log column 15 now has `verdict=void,mode=<m>`, the form docs/reference/state.md
  already gives for review outcomes.

## Test quality

- The gate's self-test builds a real git history: two clean merges carry over, and the own
  commit, the merge plus an edit, the merge of a side branch and the resolved conflict each
  fail. It also checks `changes`, an edited verdict, an unparseable newer verdict, an unknown
  sha, a base change after a carried verdict and an unset `GATE_BASE`, and that the carry-over
  is logged. tests/canccu-ci.sh:145 runs the self-test and fails on any `FAIL` line, so a broken
  carry-over would fail it.
- tests/canccu-accept-carry.sh:80 runs the template script against the dispatcher test's own
  clone, on the head the dispatcher carried the accept to (`MB_MM1`) and on an own commit
  (`MB_PC`). It then follows the unit to merged. Without the change the first check fails.
- No test pins the two workflow lines the carry-over depends on: `fetch-depth: 0`
  (review-gate.yml:49) and `GATE_BASE` (review-gate.yml:62). Both tests set `GATE_BASE`
  themselves. If the workflow went back to `sparse-checkout` or lost the env line, every test
  would stay green while the carry-over silently stopped in every repo.
- tests/canccu-spend.sh:216 (#398) fails before #399: the void line had no `mode=`. The
  tests/canccu-costs.sh change adds a `verdict=void,mode=fix-check` line and updates the counts
  to match. It is a fixture extension that passes both before and after, and it states the
  report's behaviour for such lines. It does not weaken a check.
- No test was skipped or weakened in the range. The `comment_pr` removal is covered by the
  existing suite, because nothing called it.

Blocking:
Non-blocking:
- [security] templates/repo/.github/workflows/review-gate.yml:62 — with the dispatcher not running, an auto-merge armed on a passed head merges a later clean merge of main (e.g. GitHub's "Update branch", a write-access push keeps auto-merge armed) once CI is green, because the gate now passes that head; this skips the new accept `KEEP_ACCEPT_ON_MAIN_MERGE=0` asks for ("`0`: every push asks again", docs/reference/config.md:95). The old gate failed such a head. Note it in docs/reference/merging.md, or have the dispatcher's carry-over decision (not the gate alone) be what arms the head.
- [test-gap] tests/canccu-ci.sh:147 — no check that the gate workflow (and its template) keeps `fetch-depth: 0` and sets `GATE_BASE`; both tests set `GATE_BASE` themselves, so dropping either line leaves the suite green while the carry-over stops working in every repo.
- [test-gap] templates/repo/.github/scripts/review-gate:35 — `merges_of_base` duplicates `main_merge_only` (lib/canccu-mainmerge.sh:14) by design; no test runs both on one shared set of histories, so the two can drift apart unnoticed.
Pre-existing:
Risk: low — the step's deep-review report
Findings: 0 blocking, 3 non-blocking, 0 pre-existing
Review verdict: pass a5683a9f27801f2d8cdb92051bceeacc7dba47b9
