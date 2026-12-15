<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
Deep review of step 18 1.2 VM friction:

## Architecture

- Queued comments (#562) start their rounds from three places: the end of a run in `needs_you` (question, or unfinished work) and in `to_accept`. `queued_round` checks `fix_left`, but the round itself never uses up a fix, so that check never ends a chain of queued rounds (see Blocking 1).
- The flaky handling (`lib/canccu-flaky.sh`), the whole-workflow rerun and the merge-queue requeue fit together. `ci_rerun2` shares the rerun slot without double counting, and the requeue happens once per head. Step asks moved to the open checkpoint (`step_ask_issue`) or the feed, which is a sound replacement for the collected notes.

## Security

- `ack_cmd` (`lib/canccu-ack.sh:23`) does not check who runs it. `brake` is limited to the product owner (`_brake_po`), but `ack` is not. A worker run under the same login could ack its own unit, which hides its needs-you lines and stall checks from the feed.

## Contracts

- The feed kinds `review-set-red`, `merged` and `ack-ended`, the retired keys, `INTAKE` default off and `DIGEST` match `docs/reference/contracts.md` §2 and `config.default`. I found nothing new.

## Test quality

- `tests/canccu-cirerun.sh` (whole rerun, flaky record, requeue), `tests/canccu-verdict.sh` (the regression class) and `tests/canccu-highrisk.sh` test behaviour, not wiring. No test covers a queued round that follows another queued round. The other gaps are already in #574.

## Cleanup

- [2 dead code] `lib/canccu_monitor/activity.py:53`, `lib/canccu_monitor/recent.py:20`: these still read `steps[].notes`. Since #572 the snapshot always writes `notes: []`, so this code can never show anything.

Blocking:
1. [correctness] lib/canccu-resume.sh:68 — a queued round never uses up a fix, so `fix_left` never stops a chain of queued rounds: they can repeat without limit
   Evidence: queued_round's comment says "It counts in no budget"; the check `fix_left "$n" "$pr"` stays true because nothing in queued_round calls fix_count. A run started by queued_round collects every comment made under USER_LOGIN after cq_at (no marker, no "Answer:"/"Needs the product owner:" prefix). If that run posts such a comment on the PR or issue and then ends at to_accept (lib/canccu-actions.sh:206) or needs_you (:45), the next queued round starts, and so on. Only CAP/share in may_start can stop it; it has no fix limit and no USD limit. #562 asked that "fix_left still applies", and ci_red says "nothing repeats unbounded".
   Fix: make queued rounds count, either with fix_count "$n" "$pr" in queued_round or with their own small limit (e.g. once per head, recorded in a cq_head key), or ignore comments created during a run that queued_round itself started; add a test where a queued round's run leaves a comment and no third round starts.
Non-blocking:
- [security] lib/canccu-ack.sh:23 — ack_cmd does not check the caller the way _brake_po does for brake; a worker run under the same login can ack its own unit and hide its needs-you and stall lines
- [other] lib/canccu-brake.sh:84 — brake_engage writes a po `ask needs-you` feed line even when the product owner engaged the brake by hand, so they get asked to release a brake they just set, and the line stays unsettled
- [other] lib/canccu_monitor/activity.py:53 — monitor still reads steps[].notes, which is always [] since #572 (dead code)
Pre-existing:
Risk: normal — 70 commits touch CI reruns, the merge queue, the review brake, risk and resume rounds; the loop finding is limited to units with queued comments and is bounded by CAP
Findings: 1 blocking, 3 non-blocking, 0 pre-existing
Review verdict: changes 165d5b590a056055ff729a77a7a6f6eab86a3204
