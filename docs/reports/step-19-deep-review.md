<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
Deep review of step Parallel tracks:

## Architecture

The step's PRs make three structural moves.

- **Labels down to four (#435/#441).** Old labels are rewritten only by `lib/canccu-migrate.sh`, and old-label compatibility is meant to live in `lib/canccu-labels.sh`. In practice, reads of `in-progress`, `blocked`, `epic` and `checkpoint` are still spread over `canccu-queue.sh`, `canccu-github.sh`, `canccu-snapshot-steps.sh`, `canccu-resume.sh` and the new `canccu-idle.sh`. So the plan's "delete it in one place next release" will not hold. `tests/canccu-repo.sh:81` only guards writes.
- **Wave accept (#433).** The wave list is built from a per-unit `accept_owner` field that is set once in `to_accept` and never cleared, so it can carry over from an older head (blocking item 1).
- **Deep review as a final message (#431).** The report is kept in `steps/<m>.deep.md`, posted as a comment, and its `## Cleanup` items become one issue. `deep_finished` and `deep_delivered` hand off cleanly, and the old report-PR path still works for reviews started before the upgrade.

Two smaller seams:
- Look-ahead (#434) adds `ahead`, `w<n>_start` and `w<n>_end`. `step_passed` greps every file under `steps/`, saved reports included.
- On a cadence step, the round check and the wave accept both read `accepted` on the same checkpoint issue. `round_wait` removes that label, so a wave accept that was not read yet is lost.

## Security

- **Review gate (`pull_request_target`).** Neither the workflow nor the script comes from the PR: the workflow runs from the default branch and the script is taken from the base commit. PR commits are only fetched as objects. `merges_of_base` carries a pass only over two-parent merges whose second parent is on the base and whose tree is git's own merge. The timeline check still voids a pass when the base changed. I found no way around it.
- **Guard hook.** The hook now also catches `-c core.hooksPath` and nested `bash -c` / `$(…)`. It says it is best-effort.
- **`Accept: po`** counts from any author, but it can only make a merge stricter. `Type:` lines and the claim marker count only on `USER_LOGIN`'s issues. A plan OK needs `accepted` added by the user after the request. `needs work` is read only from the user's comments.
- **`.github/workflows/review-set.yml`** is the first workflow that reads a secret. It runs only on pushes to main and by hand, with `contents: read`. But it installs `@anthropic-ai/claude-code` from npm unpinned while `ANTHROPIC_API_KEY` is in the job's environment (non-blocking).
- **Event policy.** `gp_apply` touches only the policy named `review-gate events` and prints the command when the narrow token lacks admin rights. An answer that is not exactly `false` is never taken as a public repo.

## Contracts

- The feed kinds `wave-accept`, `queue-empty` (with the text `queue low`), `idle` with unit `-`, and the `hold` used by look-ahead match the `docs/plan/contracts.md` §2 table.
- `VISIBLE_ACCEPT` defaults to `wave` in `canccu-config.default`, `canccu-settings.tsv`, contracts §5 and `config-steps.md`.
- The gated-path exceptions follow #433: `hosts/` becomes a leader accept only under `wave`; `security` and `Accept: po` stay per PR.
- **Broken:** the plan-OK `needs-you` text still tells the product owner to label `plan-ok` (`lib/canccu-pipeline.sh:228`). `docs/reference/pipeline.md:114` and #435 make `accepted` the plan OK. `docs/how-it-works.md:67` also still names `plan-ok` and `needs-work`.
- **Release on silence:** the release-tag hold (`release_tag` / `release_held`) does keep a tag back while any wave row is `new` or `asked`. But a user-visible PR can drop off the list entirely (blocking item 1), and then nothing holds for it.

## Test quality

- **Wave accept.** `tests/canccu-waveaccept.sh` sets `accept_owner=po` by hand. No test runs a unit through `to_accept` (po), then a requeue or `needs work`, then an auto merge. That is the path that drops a PR from the wave list.
- **Regressions command.** `tests/canccu-regress.sh:44-48` calls `rg` three times around the route swap. The run with empty lists is never checked, so the `no escaped defects in the last N days` branch is untested.
- **Review set on CI.** The new workflow is pinned by `tests/canccu-ci.sh` only for its shape (one secret, its triggers). Nothing checks that a missed planted defect turns it red, and today it cannot (blocking item 3).
- **Covered:**
  - The event-policy create, update, denied and private-repo cases, and its `--check`, are tested with stubs.
  - The `Regression of:` line is tested on the deep polish issue, the security follow-up and the recurring-finding issue.
  - The gate's carry-over self-test covers own commits, edited merges, a merge of another branch, a resolved conflict and a base change.

## Cleanup
- `.tmp`: an empty file committed by #441; remove it.
- `lib/canccu-exits.sh:53-56`: half of the old `wait_blocked` comment (about adding `blocked`, which is no longer done) is left above the new one and breaks off mid-sentence; delete it.
- `lib/canccu-checkpoint.sh:39-41`: the `health_labels_clear` comment still names `awaiting-accept` and `checkpoint-ok`, which the code no longer reads; reword it to the `needs-you` it clears.
- `lib/canccu-idle.sh:30,50`, `lib/canccu-waveaccept.sh` (`wave_no`, `release_held`), `lib/canccu-checkpoint.sh:64,128`: the same "for each `steps/*` whose name is a number" loop appears again and again; use one `step_ids` helper (like `wave_steps`).

Blocking:
1. [correctness] lib/canccu-actions.sh:188 — `accept_owner` is set in `to_accept` and never cleared, so a later head that merges automatically skips the wave accept list
   Evidence: a step's PR is classified manual with a product-owner reason (say `maintainer accept: …`), so `to_accept` stores `accept_owner=po`. The product owner comments `needs work`, or the worker pushes; `new_cycle` / `requeue` keep `accept_owner`. The new head's review has no such line, so under `VISIBLE_ACCEPT=wave` it classifies `auto` with `visible` set. `visible_record` (lib/canccu-waveaccept.sh:15) sees `accept_owner = po` and lists nothing. The product owner never accepted that head, yet it is never shown to them, and no release tag waits for it.
   Fix: clear `accept_owner=` in `new_cycle` and `requeue`, or better, in `visible_record` compare the accepted head (`accept_sha` / `carried`) with the merged head and list the PR unless the product owner accepted that exact head. Add a test: po accept, requeue, auto merge, PR on the list.
2. [contract] lib/canccu-pipeline.sh:228 — the plan-ready `needs-you` tells the product owner to label `plan-ok`, a label #435 dropped
   Evidence: `needs_you "$n" "plan ready for OK: … — label this issue \`plan-ok\` to approve, or comment"`. `docs/reference/pipeline.md:114`: "`accepted` on an issue that waits for a plan's OK → The user approved the plan". #435: "`plan-ok` and `checkpoint-ok` become `accepted`". `canccu-init --check` then reports the label the dispatcher asked for as an old label.
   Fix: change the text to "label this issue \`accepted\` to approve, or comment", and pin it in `tests/canccu-labels.sh`.
3. [correctness] .github/workflows/review-set.yml:50 — the CI review set always writes a fresh baseline, so a defect the changed prompt misses ends green
   Evidence: the job starts with an empty `$RUNNER_TEMP/canccu`. `tests/review-set/run:150-152` then writes `review-set-baseline` and runs `(( ${#blocked[@]} )) || exit 0`. Missed cases are compared only against an earlier baseline, which never exists on the runner. A prompt change that makes the reviewer miss `defect-security` passes, so the #432 "runs when a REVIEW_* prompt changes" check only catches false blocks.
   Fix: commit an expected baseline (every `defect-*` case found) and copy it to `$CANCCU_ROOT/projects/tools/review-set-baseline` before the run, or have the workflow fail on any `missed` line of the output.
Non-blocking:
- [other] lib/canccu-idle.sh:13 — `ready_left` counts a `ready` issue held by an open `Blocked by:` as ready work, so `queue low` / `queue-empty` stay silent while nothing can start; it also reads old labels outside `canccu-labels.sh`
- [docs] docs/how-it-works.md:67 — the diagram still names `plan-ok` and `needs-work` as the product owner's actions
- [security] .github/workflows/review-set.yml:43 — `npm install -g @anthropic-ai/claude-code` is unpinned in the one job that holds `ANTHROPIC_API_KEY`
- [test-gap] tests/canccu-regress.sh:44 — the empty-list `rg` run is never checked; the "no escaped defects" branch is untested
- [other] lib/canccu-deep.sh:90 — `step_passed` greps `ahead=<m>` over every file in `steps/`, saved deep reports and `.visible` lists included, instead of the step field files
- [other] lib/canccu-deep.sh:281 — on a cadence step `round_wait` removes `accepted` from the checkpoint, which `wave_answers` also reads as the wave accept; a wave accept not read yet is lost and must be given again
Pre-existing:
Findings: 3 blocking, 6 non-blocking, 0 pre-existing
Review verdict: changes 32d5d7fc7056b5178ca5675cabc6607508ac54fc
