<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Config: steps, packages, reviews and usage

Part of the reference; the index is [`README.md`](README.md). The other project keys, how to
change a setting and the settings table are in [`config.md`](config.md); the rules keys in
[`rules.md`](rules.md).

## Keys

| Key | Default | Meaning |
|---|---|---|
| `TEST_TIER` | `targeted` | The test rule of worker prompts, fix rounds and the fix-check ([`hosts.md`](hosts.md#the-test-tier)): `targeted`, the touched areas' tests plus `tests/run repo`; `full`, the full suite once before ready. Other values: `targeted` |
| `STEP_BUDGET` | `400` | USD per step: its planner, package, review, fix-check, answerer and health runs ([`steps.md`](steps.md)) |
| `BUDGET_PLAN` | `60 10 30` | The planner of a step's wave |
| `BUDGET_HEALTH` | `250 60 150` | Deprecated: no new health run starts (the deep review walks the checklist). Used only by one started before the upgrade |
| `BUDGET_PACKAGE_MAX` | `600 200 360` | A package's work, resume and review budgets are the issue's times its issue count, each part capped by this |
| `PACKAGE_LINES` | `1500` | The planner's size guide: changed lines per package |
| `BUDGET_LINES` | `300` | Above 0: a package's work, resume and review budgets are multiplied by its planned changed lines over this (rounded up) when that is more than its issue count, still capped by `BUDGET_PACKAGE_MAX`; the planner then gives each package `lines` ([`packages.md`](packages.md#the-planner)). `0`: the issue count only |
| `PACKAGE_MIN_ISSUES` | `3` | Above 1, the planner aims for at least this many issues per package, where they fit together (never unrelated ones); `1`: no nudge |
| `PACKAGE_HOLD_SMALL` | `0` | `1`: the planner may leave a lone small leftover (under about 300 changed lines) out of a wave while an earlier package of its area runs or other issues of its area wait, so it joins a later wave's package of its area ([`packages.md`](packages.md#the-planner)) |
| `CONTEXT_PACK_MODEL` | empty | An experiment: before a package's first build a run on this model (for example a cheaper one) writes `.canccu/context.md` in its worktree, never committed, and the build prompt points to it; empty: off ([`packages.md`](packages.md#the-context-pack)) |
| `BUDGET_PACK` | `30 1 15` | The context pack run: turns, USD, minutes |
| `INTAKE` | `on` | `on`: when a step's wave runs and nothing is ready behind it, one intake run drafts the next issues ([`intake.md`](intake.md)); `off`: only `canccu-dispatcher intake` starts one |
| `INTAKE_MODEL` | `opus` | The intake run's model; empty: `MODEL` |
| `BUDGET_INTAKE` | `120 10 30` | Turns, USD and minutes of one intake run; its cost counts toward `STEP_BUDGET` |
| `INTAKE_READY_MAX` | `5` | Issues one intake run may label `ready` on its own; the rest wait for the owner |
| `INTAKE_ISSUES_MAX` | `8` | Issues one intake run may file; a longer result is invalid |
| `PLAN_MODEL` | empty | The planner's model; empty: `MODEL` |
| `WAVE_ROLLING` | `0` | `1`: the next wave is planned while this one runs, once no package of it waits to start and a run slot is free (`CAP`); `0`: the planner waits for the wave to be over ([`packages.md`](packages.md#waves)). Locked |
| `VISIBLE_ACCEPT` | `wave` | `wave`: a step's user-visible PRs are accepted once per wave ([`merging.md`](merging.md#the-wave-accept)); `pr`: each on its own. Locked |
| `LOOKAHEAD_WAVES` | `1` | Waves that may start past one that only waits on an accept, CI or the gate, the next milestone's too ([`steps.md`](steps.md#look-ahead)); `0`: none. Locked |
| `REVIEW_MODEL` | empty | The full reviewer's model; empty: `MODEL` ([`reviews.md`](reviews.md), "Model by kind") |
| `REVIEW_MODEL_LIGHT` | empty | The full reviewer's model for a light PR: every path docs, a test (`TEST_PATHS`) or a `LIGHT_REVIEW_PATHS` match, none gated; empty: `REVIEW_MODEL` ([`reviews.md`](reviews.md), "Model by kind") |
| `PRE_PUSH_CMD` | empty | A quick check (lint, unit tests) that a worker worktree's pre-push hook runs on the changed files (as arguments and in `CANCCU_CHANGED_FILES`); a failure refuses the push and shows the last 80 lines; `--no-verify` is refused ([`engine.md`](engine.md#the-pre-push-check)); empty: off |
| `PRE_PUSH_MAX_SEC` | 600 | Seconds `PRE_PUSH_CMD` may take before the push is refused |
| `FIXCHECK_MODEL` | empty | The fix-check's model, for example a cheaper one (`claude-sonnet-5-5`); empty: `MODEL` |
| `FIXCHECK_FULL_LINES` | `100` | A push after a passed review that changes more of the PR's own lines than this since the last full review gets a full review, not a fix-check |
| `FIXCHECK_COUNT_MAIN` | `0` | `0`: with main merged in, that count is the PR's own commits only: no merge of main counts, resolved conflict or not; `1`: the whole diff counts, main's lines in the PR's files too ([`reviews.md`](reviews.md)) |
| `FIXCHECK_COUNT_RESOLVED` | `1` | `1` (with `FIXCHECK_COUNT_MAIN=0`): the fix-check's effort, after a merge of main that conflicted, counts from git's merge with the conflict markers, so only the hand-resolved hunks and later commits count ([`review-depth.md`](review-depth.md#the-count-after-a-merge-of-main)). The fix-check or full review choice never counts a merge of main. Locked |
| `FINDINGS_RECUR` | `3` | Merged PRs with findings of the same key (class + file) within `FINDINGS_RECUR_DAYS` days before the dispatcher files one issue `Recurring finding: <class> in <file>`, not `ready` ([`findings.md`](findings.md#recurring-findings)); `0`: never, and nothing is counted |
| `FINDINGS_RECUR_DAYS` | `30` | The window, in days, `FINDINGS_RECUR` counts over |
| `REVIEW_EFFORT_MAX` | empty | The highest effort of a full review and a fix-check on this machine: `low`, `medium` or `high`. It lowers, never raises, and has no exceptions: gated paths and agent configuration are capped too. `reviews/<pr>.effort` then says `(capped)`. Another value is said once in the log and ignored ([`reviews.md`](reviews.md), "Effort by risk") |
| `HEALTH_MODEL` | empty | Deprecated, as `BUDGET_HEALTH`: the model of a health run started before the upgrade; empty: `MODEL` ([`steps.md`](steps.md)) |
| `HEALTH_EFFORT` | empty | Deprecated, as `BUDGET_HEALTH`: that run's `--effort` (`low`, `medium`, `high`, `xhigh`, `max`); empty: none, the account's default effort, as for every other run. Another value is said once in the log and not passed |
| `STEP_DEEP_REVIEW` | `1` | `1`: a step whose work is done gets a deep review of its whole change, health checklist included; its blocking findings become one polish issue ([`steps.md`](steps.md#deep-review-and-polish)) |
| `DEEP_REVIEW_MODEL` | empty | The deep review's model; empty: `REVIEW_MODEL`, else `MODEL` |
| `DEEP_REVIEW_EFFORT` | `medium` | The deep review's `--effort` (`low`, `medium`, `high`, `xhigh`, `max`), capped by `REVIEW_EFFORT_MAX` like every review. A host profile sets it by plan ([`hosts.md`](hosts.md)) |
| `BUDGET_DEEP_REVIEW` | `150 40 120` | The deep review at the end of a step |
| `CADENCE_DAYS` | `14` | Above 0: a step whose milestone description has the line `Cadence: on` gets a round every this many days while it runs: its deep review, polish and checkpoint summary ([`steps.md`](steps.md#cadence-rounds)). `0`: no rounds |
| `STEP_TAG` | `step-{n}` | The step tag the checkpoint OK pushes, with `{n}` for the step title's leading number, else the milestone's; empty: none. Locked |
| `USAGE_SLOW` | `60` | 5-hour usage share (%) from which one run at a time runs, over all projects ([`usage.md`](usage.md)) |
| `USAGE_STOP` | `90` | 5-hour usage share (%) from which no run starts and running workers are asked to stop at a safe point |
| `USAGE_WINDOW_DELTA` | `0` | `1`: each run's spend-log line records the 5-hour window's utilization before and after it ([`state.md`](state.md#the-spend-log)). Off by default: it means something only with one run at a time on a plan with a 5-hour window |
| `USAGE_WEEKLY_DRAIN` | `90` | Weekly usage share (%) from which nothing new starts; work already started finishes |
| `USAGE_WEEKLY_STOP` | `97` | Weekly usage share (%) from which running workers are asked to stop at a safe point, as at `USAGE_STOP`; they continue after the weekly reset |
| `PACE` | `cap` | Weekly pacing against the share of the week gone ([`usage.md`](usage.md#pacing)): `notify` (a log line only), `cap` (at most `PACE_CAP` runs over all projects while ahead) or `pause` (while ahead no new issue or package starts; resumes and fix runs of started work go on); `off`: none |
| `PACE_MARGIN` | `10` | Points the weekly share may be above the share of the week gone before the project counts as ahead |
| `PACE_CAP` | `1` | `PACE=cap`: the runs at once over all projects while ahead |
| `USAGE_MAX_AGE_MIN` | `360` | A usage reading older than this (minutes), or older than the dispatcher's start, counts as unknown: nothing is throttled until a run writes a fresh one ([`usage.md`](usage.md)); `0`: no age limit |
