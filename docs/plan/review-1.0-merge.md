<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Review before 1.0: merge and accept

Part of [`review-1.0.md`](review-1.0.md), read at the commit it names.

## Merge and accept

Read: lib/canccu-merge.sh, lib/canccu-mergecall.sh, lib/canccu-mqueue.sh, lib/canccu-mainmerge.sh, lib/canccu-accepts.sh, lib/canccu-aftermerge.sh, lib/canccu-ask.sh, lib/canccu-cidigest.sh, lib/canccu-recurring.sh, lib/canccu-releasered.sh, bin/canccu-ship; `resume` (lib/canccu-actions.sh) and `conflict_task` (lib/canccu-followup.sh) for the merge run; hosts/max.conf and hosts/pro.conf for its model; docs/reference/merging.md, and the live-comment part of docs/security.md.

- **M1. A cancelled review-gate run leaves an accepted PR BLOCKED, and the dispatcher waits.**
  Kind: both
  Severity: high
  Where: lib/canccu-merge.sh:243
  Evidence: with auto-merge armed, `merging_step` only waits until `MERGE_WAIT_MIN` (240 min), then needs-you. It never reads the gate check on the armed head. The gate's concurrency group is per PR with `cancel-in-progress: true` (.github/workflows/review-gate.yml:34), and it runs on `edited` (review-gate.yml:15). The accept form edits the PR body right at the accept (lib/canccu-ask.sh:164), so the accept fires a gate run that cancels the one in flight, and the `rerun-on-verdict` job's reruns race it too. There were 23 cancelled gate runs, and a hand `gh run rerun` on five PRs (evidence 2, and the hand merges of evidence 8).
  Fix: in `merging_step`, when the verdict passes for the armed head, no `REVIEW_CHECKS` check is running (`review_checks_running`), and the newest gate check on the head is CANCELLED, rerun it once per head and log it. In the gate, key the group on the head sha, or drop body-only `edited` events, so an edit no longer cancels a run of the same head.
  Size: M
  Saves: up to 240 minutes and a hand rerun or hand merge per hit; no tokens are spent either way.

- **M2. A red CI that is not the PR's pays fix runs.**
  Kind: tokens
  Severity: high
  Where: lib/canccu-followup.sh:338
  Evidence: `ci_red` merges main, reruns the failed jobs once (`ci_rerun`), then starts a fix run up to `FIX_ATTEMPTS`. It never asks whether the failure is the PR's. `ci_digest` already sets `DIGEST_INFRA` from `CI_INFRA_PATTERN` (lib/canccu-cidigest.sh:82), but only release-reds on main read it. Nothing compares the job with main's CI on the same job (main's state is read only for the digest). There were 20 CI fix runs. Of the 10 that named their job, 6 failed only `CI (oldstable)`, which was mostly the Debian 12 zombie processes before `--init` (#353). After `FIX_ATTEMPTS`, 7 units went to needs-you (evidence 1).
  Fix: before the fix run, when `DIGEST_INFRA` is set or the same job is red on main's head, rerun once more (or wait for main to go green) and say so, instead of starting a fix run. A red that is only TIMED_OUT or CANCELLED gets the second rerun too. Only a failure the PR could have caused pays a fix run.
  Size: M
  Saves: most fix runs on infra reds (each up to `BUDGET_RESUME`'s $20) and the needs-you that follows when they are used up.

- **M3. A rerun that GitHub calls already running goes to needs-you after 10 minutes.**
  Kind: quality
  Severity: low
  Where: lib/canccu-followup.sh:245
  Evidence: "This workflow is already running" was seen 8 times and "the rerun waits for them" 11 times (evidence 1). `busy_wait` waits up to `CI_WAIT_MIN` (90 min) for a run with jobs still running. `rerun_wait`, for GitHub's refusal, gives up after 600 s, which is shorter than one `CI (oldstable)` job (timeout 20 min). Neither spends tokens.
  Fix: on the refusal, read the run again. If it is in progress (a rerun someone else started), wait on it like `busy_wait`; needs-you only when it is not running.
  Size: S
  Saves: a needs-you, and the lead's look, for a rerun that is already doing what was asked.

- **M4. CHANGELOG conflicts pay a worker merge run.**
  Kind: both
  Severity: medium
  Where: lib/canccu-followup.sh:120
  Evidence: every PR adds its line at the top of `## Unreleased` (CHANGELOG.md:7), so any two PRs in flight conflict there. The repo has no `.gitattributes`, so `main_merge`'s plain `git merge` stops, and `conflict_merge` resumes the worker for a merge run (lib/canccu-merge.sh:186). Evidence 3: 8 conflict lines, 4 merge runs, and the recurring finding #322.
  Fix: add `CHANGELOG.md merge=union` to `.gitattributes`, so the script merge keeps both lines with no AI run. For projects, `conflict_merge` can resolve a conflict confined to a union-style file the same way before it pays a merge run.
  Size: S
  Saves: one merge run (`MERGE_MODEL`, `BUDGET_RESUME`) per CHANGELOG conflict, and the review findings it brings (#322).

- **M5. "Merged but left open" is not in the feed (#319).**
  Kind: quality
  Severity: medium
  Where: lib/canccu-merge.sh:67
  Evidence: `merged_left` labels the left issue needs-you, comments, drops the unit's state (`st_rm`), and logs it. With no unit state, no feed line follows, so a leader that waits on the feed never sees it (evidence 7).
  Fix: the feed ask #319 specifies, one per issue left open.
  Size: S
  Saves: hours of an issue that waits with nobody told.

- **M6. A product owner's comment posted while a run is alive is dropped, and only the log says so.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-accepts.sh:181
  Evidence: `user_comments` marks every comment by `USER_LOGIN` whose time falls inside a run of the unit (`unit_runs`) as `live`, and leaves it out of every answer, needs-work and plan-ok. The run holds the same login, so the rule itself is right (docs/reference/merging.md:165). The only trace is a `warn_once` line in dispatch.log. No comment on the issue or PR and no feed line tells the product owner. A needs-work written while the review or a fix run is up is therefore lost with no notice: the product owner sees their comment on GitHub and waits for a run that never comes.
  Fix: when a live comment is dropped, post one marked comment on the lead issue ("your comment at <time> came while a run was alive under the same login and was not taken; post it again once the run ends"), and add a feed line. Keep it once per comment, as the `warn_once` key already is.
  Size: S
  Saves: a needs-work or an answer lost without notice, and the hours of waiting on it.

- **M7. On the max profile a merge run runs on Opus.**
  Kind: tokens
  Severity: low
  Where: lib/canccu-actions.sh:95
  Evidence: a merge run takes `MERGE_MODEL`, then `FIX_MODEL`, then `MODEL`. hosts/max.conf sets neither of the first two, so a conflict resolution (`conflict_task`: merge main in, keep both sides, run the conflicting files' tests, push) runs on `MODEL`, Opus. hosts/pro.conf gets Sonnet through `FIX_MODEL`. The resolution is checked anyway: `postpass_step` gives it a fix-check, or a full review on a gated or risky path (lib/canccu-merge.sh:338). The run is fresh by default (`RESUME_ON=answer,plan`), so it pays the handoff and the task each time.
  Fix: set `MERGE_MODEL` to the Sonnet model in hosts/max.conf, as pro.conf already does through `FIX_MODEL`.
  Size: S
  Saves: the Opus price on every merge run (4 in evidence 3), with the fix-check still guarding quality.

- **M8. The doc quotes a `canccu-ship` line that the code does not print.**
  Kind: quality
  Severity: low
  Where: bin/canccu-ship:49
  Evidence: docs/reference/merging.md:162 says `canccu-ship` prints `` <head> has no review pass yet; sent to the fix-check first ``. The code prints `has no review pass yet; checked (review or fix-check) first`. A person who greps the log for the documented line finds nothing.
  Fix: quote the code's line in merging.md.
  Size: S
  Saves: a wrong grep while triaging an accept.

The rest is sound. Every merge call is pinned with `--match-head-commit`. Transient errors retry at most `MERGE_RETRY` times, and every wait ends at `MERGE_WAIT_MIN` or `NO_CHECKS_MIN` in a needs-you. A crash between `queue_kick`'s dequeue and enqueue leads to the "out of the queue" needs-you. `ask_block` never writes a body it could not read. `findings_record` runs once per PR (`findings.checked`), and release-red's comment, close and flaky filings are kept across retries (`rr_said`, `rr_filed`). The script merge of main runs once per head, so a conflict never loops.
