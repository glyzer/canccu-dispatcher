<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Step 13 Gate and stop fixes: deep review

Range: `step-8..f355e85`. The deep reviews of steps 11 and 12 (`docs/reports/step-11-deep-review.md`
and `docs/reports/step-12-deep-review.md`, head a5683a9) already cover the part up to a5683a9. This
review reads the whole range and looks closest at what came after a5683a9:

- #406: the step 12 report (docs only);
- #407: one lookup of canccu-ship's accept record (`ship_channel`, lib/canccu-accepts.sh);
- #408 (#405): the gate workflow runs the base branch's copy of the gate script;
- #409 (#401): a step with no epic or checkpoint that stops, or waits on a later step's issue,
  writes a feed ask for the product owner, and `canccu-status` lists it.

The findings already filed in #411 are not repeated here.

## Architecture

- #405 fits the gate's design. The checkout already fetches the whole history (`fetch-depth: 0`,
  from #396). A new step copies `.github/scripts/review-gate` at `pull_request.base.sha` into
  `$RUNNER_TEMP/gate`, and both the self-test and the verdict check run that copy. If the base has
  no script, the job fails and never falls back to the PR's copy. The dispatcher's own workflow and
  the template are still byte-equal (tests/canccu-ci.sh:142), so the repo dogfoods the change.
- #401 reuses the feed machinery the step already had: `feed_open`, which writes once while open,
  and `feed_settle`. It adds two keys per step, `step-stop-<m>` and `step-xblock-<m>`, next to the
  existing `step-ny-<m>` and `hold-budget-<m>`. All four keys are settled only from `step_tick`,
  which runs only for current steps. If a step leaves the current set (for example, its milestone
  is closed while it is stopped), its open asks are never closed. The two new keys add to a
  lifecycle gap that already existed for the other two (finding below).
- `canccu-status` now calls `fetch && fetch_steps` inside a command substitution, so the reads
  cannot change the globals the rest of the output uses. It does this only when some step file
  holds a needs-you, budget or xblock flag. The grep checks every step file, including steps that
  are no longer current, so a leftover `phase=needs-you` in an old step file costs five GitHub
  reads on every `canccu-status` call and prints nothing.
- #407 is a pure refactor. `ship_channel` prints the channel that `accept_held` used to compute
  inline, and `ship_armed` throws that output away. Both callers read the same awk result as
  before, so behaviour is unchanged.

## Security

- The `git show "$BASE_SHA:…"` step gets the sha from the event payload through `env:`, not by
  `${{ }}` interpolation inside the script, so a PR cannot inject shell into it. The copy lives
  outside the checkout and runs under its own name.
- The PR still controls the workflow file itself (GitHub reads `pull_request` workflows from the
  PR). Three things are in place: docs/security.md and docs/repo-contract.md say so; the
  `GATED_PATHS` default `^\.github/` makes the dispatcher wait for the product owner's accept on
  such a PR; and the residual risk is tracked in #410/#411. No new exposure.
- The rerun job (`actions: write`) is unchanged. A rerun replays the original event payload, so
  `base.sha` may be an older base commit. That commit is still a merged copy of the gate, never
  the PR's.
- #401 writes only to the local feed. The ask text holds the step title and issue numbers, which
  were already in the log lines. No token or path is exposed.

## Contracts

- Feed: the new asks are class `ask`, owner `po` and kind `needs-you`, with the milestone URL.
  contracts.md §3 (line 69) fixes this as "`po` for a step's needs-you". The text form (`step
  <title> stopped: <reason>`, `step <title> waits on #x in step <t> (it blocks #n)`) matches
  docs/reference/steps.md:139-142. The settle line follows the `closes <id>: <state>` form.
- The gate keeps its required-check job name `review-gate` (tests/canccu-ci.sh:152) and its exit
  contract. Only the script's source changed, and CHANGELOG, templates/README.md,
  docs/repo-contract.md and docs/security.md all describe the new source.
- CHANGELOG `Unreleased` has no line for #401, although `canccu-status` output and the product
  owner's feed change. This is docs only and breaks no fixed contract.

## Test quality

- #405: the new "gate job" test (tests/canccu-ci.sh:179-221) extracts the workflow's `run:`
  steps, then runs them in order against a real git repo whose PR branch replaces the script with
  one that always passes. It checks:
  - a `changes` verdict fails through the base's rules, and the PR's script never runs;
  - a `pass` verdict passes, after the base's self-test;
  - a base without the script fails with its error;
  - `BASE_SHA` is wired to `pull_request.base.sha`.

  Before the change, the PR's script would have run and passed, so the first check fails at the
  base. The one check this change removed (the literal `--self-test` path grep) is replaced by the
  stronger run.
- #401: tests/canccu-steps3.sh:101-164 checks:
  - one ask with the reason, written once;
  - the status line;
  - the ask settled and the line gone after the stop resolves;
  - a step already stopped before the upgrade gets its ask;
  - no ask and no line when a checkpoint exists;
  - the cross-step ask, its status line and its settle;
  - the plan and budget status lines.

  Each of these fails at the base: neither the ask nor the status lines existed. One gap: no check
  that the cross-step wait writes no ask when the step has an epic or checkpoint
  (`[ -n "$i" ] && return 0`, lib/canccu-steps.sh:203).
- #407 has no new test. It changes no behaviour, and the accept-carry and merge tests already cover
  `accept_held` and `ship_armed`.
- No test in the range was skipped, deleted without replacement, or loosened.

Blocking:
Non-blocking:
- [correctness] lib/canccu-checkpoint.sh:183 — the `step-stop-<m>` and `step-xblock-<m>` asks are settled only from `step_tick`, which runs only for current steps. If a stopped step with no epic or checkpoint leaves the current set (its milestone is closed with the new work still in it), the ask stays open in the product owner's feed for good. `step-ny-<m>` and `hold-budget-<m>` already had this gap. One sweep in the pass could settle open `step-*-<m>` and `hold-budget-<m>` keys of steps that are no longer current.
- [other] bin/canccu-status:104 — the trigger grep reads every step file, current or not, so a non-current step whose file still says `phase=needs-you` makes every `canccu-status` call do the five GitHub reads of `fetch` and `fetch_steps`, and those reads print nothing.
- [test-gap] tests/canccu-steps3.sh:141 — no check that a cross-step wait of a step with an epic or checkpoint writes no feed ask (lib/canccu-steps.sh:203). The checkpoint case is tested only for the stop.
- [docs] CHANGELOG.md:7 — no `Unreleased` entry for #401, which changes the product owner's feed and `canccu-status` output.
Pre-existing:
- [correctness] lib/canccu-steps.sh:179 — `cross_step_blocks` drops the `?` that `blockers_open` prints when its blockers read fails. One GitHub blip therefore looks like "no wait": `xblock_tick` clears the flag and the `.xblock` file, and on the next pass it re-labels the issue and re-posts its comments. Reached by: lib/canccu-steps.sh:190 — the blip now also settles the step's feed ask, and the next pass opens a new one, which is pushed to the product owner again.
Risk: low — the step's deep-review report
Findings: 0 blocking, 4 non-blocking, 1 pre-existing
Review verdict: pass f355e85aee7727bd05d0c1640dc342c1e4011330
