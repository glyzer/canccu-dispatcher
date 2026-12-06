<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Step 11 "After 1.0": deep review

Range: `step-8..553152f1f649aea391bad17ac816575a9d5c7152`. That covers PR #393 (#388, #389) and
PR #394 (#390, #391, #392), plus the 1.0 release commits #383 and #387, which are docs and the
version only. The follow-ups already filed in #395 are not repeated here.

## Architecture

- #388 changes what "newest" means for the gate rerun alone. `gate_rerun`
  (lib/canccu-mqueue.sh:87) now picks the run with the highest run id (`max_by([.id, .t])`).
  `review_checks_running` (lib/canccu-github.sh:175) and the CI selection at
  lib/canccu-github.sh:154 still pick by `completedAt`. So the merge flow now uses two
  definitions of "the run GitHub counts" for one rollup. PR #393 names this as a follow-up, but
  #395 does not list it. It is filed under Pre-existing below.
- #390 adds the review mode to the outcome column through `spend_review_note`, but that is not
  the only writer of a `review-<pr>` outcome. The void path (lib/canccu-pipeline.sh:90) still
  writes `verdict=void` with no mode. The report reads "no mode" as "an old line". As a result, a
  run from after the change is counted as old and filed under `review:full`, even when it was a
  fix-check (blocking 1).
- `review_cost_mode` defines `light` as the REVIEW_LIGHT low-risk review (`reviews/<pr>.light`).
  The light-paths review (`review_light`, lib/canccu-reviewrun.sh:195), which runs on the light
  model and logs "light review", is reported as `full`. The doc (docs/reference/state.md, column
  15) is consistent with the code, but the label no longer matches the dispatcher's own log
  wording.
- `own_commit_stats` now skips merges of main by ancestry (any parent other than the first that
  `origin/<base>` holds). It counts every other merge by its first-parent diff. When ancestry
  cannot be read, the merge counts in full, so the error leans toward a full review, which matches
  the function's stated bias.
- `costs_report` now ends with `costs_leader`, which reads the same transcript directory as
  `kpi_report` (`leader_transcripts`). The two readers differ: `kpi_report` deduplicates lines by
  `message.id` and `costs_leader` does not. #395 already lists this.

## Security

No finding. The new inputs were checked:

- `LEADER_MODEL` is a locked setting, typed `name`. canccu-up quotes it with `printf %q` before it
  reaches tmux `send-keys`.
- The gate rerun's run ids come from the rollup URLs of the checks named in `REVIEW_CHECKS`. The
  rerun is limited to `-R $REPO` and runs once per head.
- `costs_leader` reads transcripts as data through `jq fromjson?`.
- The worker's new no-prompt path starts no claude and frees its lock.
- `_rc_md` only greps the decoded API content.
- The review-set `expect` change touches only the test runner.

## Contracts

- docs/plan/contracts.md:79 (feed kinds, added by #383) says a `reply` line is written whenever a
  Telegram reply is kept. Since #391 item 2 (lib/canccu-notify.sh:337), it is written only with
  `LEADER=on`, as the `step-done` row already says for its own kind. The issue asked for this
  behaviour, so it is not a contract break. But the table now differs from the code, and #394
  carries no `Roadmap note:` for it (AGENTS.md: "Never edit `docs/plan/` as part of another
  issue: write a `Roadmap note:` in the PR body instead").
- The spend.log column 15 gains `mode=`, as docs/reference/state.md documents. Readers of the
  first 15 columns are unaffected (tests/canccu-spend.sh rechecks the outcome string).
- `costs_runs` now emits seven columns. Its only consumers (`costs_report`, `costs_digest`) read
  the first five as before, and the report's existing lines are unchanged (tests/canccu-costs.sh
  "the head of the report is unchanged", "the old sections stay").
- `LEADER_MODEL` has its row in lib/canccu-settings.tsv, lib/canccu-config.default,
  docs/reference/config.md, hosts.md and leader.md. tests/canccu-config.sh checks that the table
  matches the defaults, which is how `doctor` knows the key.

## Test quality

- tests/canccu-merge.sh:132 replays PR #383's rollup (two `review-gate` runs, the cancelled one
  with the higher id and the earlier `completedAt`). It expects one rerun of 46703826227, and it
  fails under the old `max_by(.t)`. The reverse case changed behaviour too and has no test: the
  higher-id run passed, and an older run's cancelled attempt completed later. The old code reran
  that one; the new code does not.
- tests/canccu-costs.sh covers all four modes, old lines with and without an outcome, a review of
  an unmerged PR, and the leader line with, without and with cost-less transcripts. The deep run
  in the fixture sits on an issue's unit (key `20`). A real deep review runs under its package
  key and its own merged PR. No fixture has a `verdict=void` review line (blocking 1).
- tests/canccu-spend.sh checks each `mode=` value, including a light mark of another head.
- #391's nine items each have a test that fails on main: worker no prompt, notify gate and failed
  write, repocheck fence and empty content, jsonout no-TAB, step_ny_ask cap, accepts mark order,
  rm_tree count, merge of a side branch, review-set places. The rm_tree test changes its expected
  count from 1000 to 3; this states the new behaviour, it does not weaken the test.
- The review-set runner now accepts any listed place, where before it required all of them. The
  test "the other cases' expect lines name one place" pins that only defect-test uses several
  places, so the change affects no other case.
- tests/canccu-models.sh and tests/canccu-hosts.sh pin `MERGE_MODEL` and `LEADER_MODEL` per
  profile. tests/canccu-projects.sh checks the leader pane with and without `--model`.

Blocking:
1. [correctness] lib/canccu-costs.sh:27 — a review line written after #390 with no `mode=` (a voided review or fix-check) is counted as an old line and as `review:full`
   Evidence: merged.log `1900000000\t5\t50\tauto\tfeat: x`, spend.log a fix-check line `…\treview-50\t0.80\tfix-check\t…\tverdict=void`, as lib/canccu-pipeline.sh:90 writes it when the PR moves during the run. `costs_report` prints `review:full  $0.80  1 run` and `1 review had no mode: counted as full`. The run was a fix-check, and the line was not written before modes existed. #390: "Old spend.log lines without a mode count as `full`, and the report says how many there were".
   Fix: pass the mode on the void note too (`spend_note "review-$pr" … verdict=void "mode=$(review_cost_mode "$pr" "$sha")"` at lib/canccu-pipeline.sh:90). Add a tests/canccu-costs.sh line with `verdict=void,mode=fix-check`, and a tests/canccu-spend.sh check that a voided review's outcome carries its mode.
Non-blocking:
- [other] lib/canccu-spend.sh:103 — a light-paths review (`review_light`, lib/canccu-reviewrun.sh:195, light model, logged as "light review") is reported as `mode=full`. Only a REVIEW_LIGHT low-risk review counts as `light`, so the cheaper light-model reviews raise the cost of `review:full`.
- [other] lib/canccu-costs.sh:138 — `$files` is split on spaces: with a `$HOME` or `CLAUDE_CONFIG_DIR` that contains a space, jq reads no file and the report says "transcripts found, no cost in them". Read the list into an array (`mapfile`) and pass `"${files[@]}"`.
- [docs] docs/plan/contracts.md:79 — the `reply` row says the line is written whenever a reply is kept. Since #391 it is written only with `LEADER=on`, and PR #394 has no `Roadmap note:` for it.
- [test-gap] tests/canccu-merge.sh:132 — no case for the reverse rollup (the higher-id gate run passed, an older run's cancelled attempt completed later), whose result changed from a rerun to none.
- [test-gap] tests/canccu-costs.sh:104 — the `deep` run sits on an issue's unit. A real deep review runs under its package key with its own merged PR, and no case shows that unit in the per-unit split.
Pre-existing:
- [correctness] lib/canccu-github.sh:175 — `review_checks_running`, like the CI selection at lib/canccu-github.sh:154, picks the newest run per check by `completedAt`, not by run id. This is the mix-up #388 fixed in `gate_rerun` (named in PR #393's body as a follow-up, and not listed in #395).
Risk: low — the step's deep-review report
Findings: 1 blocking, 5 non-blocking, 1 pre-existing
Review verdict: changes 553152f1f649aea391bad17ac816575a9d5c7152
