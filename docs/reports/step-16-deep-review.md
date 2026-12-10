<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Step 16 Autonomy and waves: deep review

Head: `a6eb89c`. The review comment on #458, kept as written.

## Architecture
- The look-ahead gate in `lib/canccu-lookahead.sh:31` is global. `lookahead_may_plan` and `lookahead_held` count waiting waves, and check how long the product owner has been waiting, across every managed unit in every step and track. `step_tick` (`lib/canccu-checkpoint.sh:263`) uses that one result for every step. So a Parallel-tracks step whose own waves are all merged stops planning whenever the main track has two waiting waves, or one product-owner wait longer than its wave took. Before this change it would have planned.
- Wave accepts (`wave-accept`) and low-queue notices (`queue-empty`) are lines that ask the product owner something, but the notify layer never pushes them. The default `NOTIFY_KINDS` (`lib/canccu-notify.sh:90`, `lib/canccu-config.default:175`) leaves both out. The `words:` list in `lib/canccu-settings.tsv:141` rejects both, so the product owner cannot turn them on. With the default `VISIBLE_ACCEPT=wave`, user-visible PRs used to be pushed as `accept`; now they wait in silence, and `release_tag` holds the step's tag until someone happens to read the feed.
- `canccu-ship --wave` runs `release_held` (`bin/canccu-ship:34`), which does git fetch, tag and push in the clone, outside the dispatcher pass. Nothing locks it against a pass that is tagging the same step at the same time.

## Security

## Contracts
- The feed kind `step-reopened` (`lib/canccu-checkpoint.sh:183`) is missing from the kind table in `docs/plan/contracts.md` §3. It is documented only in `docs/reference/steps.md`. #437 set the precedent with `part-merged`: every feed kind gets a row in the table.

## Test quality
- In `tests/canccu-waveaccept.sh:120`, "… and is made once accepted" only checks that `tag_held` is cleared. It never checks that the tag was created or pushed. `release_held` clears `tag_held` before it calls `step_tag`, so the test passes even if the tag is never made.
- `tests/canccu-lookahead.sh` has no case for more than one step or track, so the global count above is not covered.
- No test covers notification for `wave-accept` or `queue-empty`.

## Cleanup
- `.tmp` is an empty stray file at the repo root, added by e34679b (#441). Remove it.
- Comments still name removed labels as if they were current: `lib/canccu-checkpoint.sh:40-41,61,71,198` (checkpoint-ok, awaiting-accept), `lib/canccu-steps.sh:68` (checkpoint-ok) and `lib/canccu-ping.sh:14-18` (plan-ok, checkpoint-ok). Reword them to `accepted`, or to "closed", where the label went in #435.

Blocking:
1. [correctness] lib/canccu-settings.tsv:141 — wave-accept and queue-empty asks are never pushed to the product owner, and the settings check refuses to enable them
   Evidence: with the default `VISIBLE_ACCEPT=wave`, `wave_ask` runs `feed_open "wave-accept-$m" po ask wave-accept …`, but `notify_wanted` only pushes kinds in `NOTIFY_KINDS='accept plan question needs-you checkpoint step-done'`. Running `canccu config NOTIFY_KINDS '… wave-accept'` fails against `words:accept|plan|question|needs-you|checkpoint|step-done|idle|hold|polish|handover`. contracts §2 says an `ask` is "pushed to a person: yes, to its owner". The result is that the step tag stays held with no notice to anyone.
   Fix: add `wave-accept` and `queue-empty` to the settings words list and to the `NOTIFY_KINDS` default (or map `wave-accept` to `accept` in `notify_kind`), and add a test in `tests/canccu-notify.sh`.
2. [correctness] lib/canccu-lookahead.sh:31 — the look-ahead gate counts waiting waves and product-owner holds across all steps and tracks, not per step
   Evidence: step A (main track) has two waves waiting for the product owner. Step B (Parallel track) has every wave merged and ready issues left. `step_tick` B reaches `lookahead_may_plan || return 0` (`lib/canccu-checkpoint.sh:263`) and returns, so no planner starts for B. At step-8, B planned.
   Fix: give `lookahead_may_plan` and `lookahead_held` a step argument, filter units by `st_get step` (or by track), pass `$m` from `step_tick`, and add a cross-track test to `tests/canccu-lookahead.sh`.
3. [contract] lib/canccu-checkpoint.sh:183 — the new feed kind `step-reopened` is not in the contracts.md §3 kind table
   Evidence: `feed - info step-reopened - - - "step …: reopened for new work ($w)"`, but `docs/plan/contracts.md` §3 has no `step-reopened` row (#437 set the precedent: every feed kind is listed).
   Fix: add the `step-reopened` row (class info, not pushed) to contracts.md §3 through the product owner, since docs/plan is gated, or add a Roadmap note asking for it.
Non-blocking:
- [test-gap] tests/canccu-waveaccept.sh:120 — the held-tag test does not check that the tag is created or pushed after the accept
- [test-gap] tests/canccu-lookahead.sh:1 — no test covers two steps or tracks sharing the look-ahead gate
- [other] lib/canccu-checkpoint.sh:183 — a reopened step whose checkpoint is already closed passes that checkpoint again at once (`checkpoint_tick` sees it closed and calls `step_done`), though docs/reference/steps.md says the checkpoint comes again
- [other] lib/canccu-idle.sh:75 — the project-stall ask is settled only when work starts; if the stalled unit gets an owner without a run starting, the ask stays open
- [other] bin/canccu-ship:34 — `release_held` (fetch, tag, push in the clone) runs with no lock against a dispatcher pass that is tagging the same step
- [other] lib/canccu-deepreport.sh:1 — a second deep review of the same step reuses the cleanup issue through `polish_lookup` and does not add its new cleanup items to it
Pre-existing:
Maintainer accept: none
Risk: high — the step changes accept rules (wave accept), release tagging, the planning gate and step reopening, which together decide what reaches the product owner and when a step ships
Findings: 3 blocking, 6 non-blocking, 0 pre-existing
Review verdict: changes a6eb89c5f6635cdb6bcdbf746528bc061ab88c2e
