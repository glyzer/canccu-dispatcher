<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Step 14 Follow-up cleanup: deep review

Range: `step-8..faaae9d`. The deep reviews of steps 11 to 13 (`docs/reports/step-1{1,2,3}-deep-review.md`,
head f355e85) already cover the part up to f355e85. This review reads the whole range and looks
closest at what came after f355e85:

- #413: the step 13 report (docs only);
- #414: the step's needs-you asks call one helper (`step_ask`), a refactor;
- #419 (#415): seven correctness items from the follow-up lists;
- #418 (#417, #416): the gate job loses its concurrency group, plus doc and comment fixes.

The findings already filed in #420 are not repeated here.

## Architecture

- #415 item 7 adds one helper chain for the three step asks that have no epic or checkpoint:
  - `byte_cut` cuts in bytes and never inside a UTF-8 sequence;
  - `ask_fit` splits a byte budget between two parts, and the first part gives way first, down to
    a floor;
  - `step_fit` builds `step <title><between><reason><after>` within the 200 bytes of a feed line.

  `step_ny_ask`, the step-stop ask (lib/canccu-checkpoint.sh:183) and the cross-step ask
  (lib/canccu-steps.sh:205-209) all use it, which replaces the hand-counted arithmetic that only
  `step_ny_ask` had. The helpers live in lib/canccu-planreap.sh, next to `step_ask`.
  lib/canccu-steps.sh and lib/canccu-checkpoint.sh therefore depend on a file that
  lib/canccu-planner.sh sources. This works because lib/canccu-common.sh loads the whole lib, and
  `step_ask` already depended on it the same way at the base.
- #415 item 1 needed no code: `extra_fix_due` (lib/canccu-fixbudget.sh:47-55) already gates on
  no cap, and `docs/reference/config.md:64` says the round runs past both. The PR says so under
  `Decisions made:`.
- #415 item 2 (lib/canccu-criteria.sh:127) adds a branch that the PR itself calls unreachable:
  `file_verdict` gives no verdict to a file with neither a `Blocking:` heading nor a count line, so
  `criteria_settle` returns first. It is a guard for the day the parser changes, and the issue asked
  for it.
- #417 removes the gate job's `concurrency:` block in both copies, which are still byte-equal
  (tests/canccu-ci.sh:142). The PR body traces the PR #402 cancel, as the criterion asks: a rerun of
  an older run joined the per-head group and cancelled the newest run. Without a group, runs of one
  head may overlap. The job only reads, and every run of a head re-reads the same comments. A run
  that started before a verdict and ends after a newer run could still post a stale `fail` last,
  but the gate job takes seconds and `rerun-on-verdict` waits for busy runs first
  (`.github/workflows/review-gate.yml:123-129`). `gate_rerun` stays as the net for a cancel by
  hand, by GitHub, or by a repo's older template copy. Its comment (lib/canccu-mqueue.sh:72-73) now
  says so.
- #416 splits "A PR that conflicts with main" into docs/reference/conflicts.md. The index lists it
  (docs/reference/README.md), the one link to the old anchor moved (docs/reference/config.md:96),
  and no other link in docs/, lib/, bin/ or templates/ points to `merging.md#a-pr-that-conflicts-with-main`.
  The three restored phrases are at docs/reference/merging.md:16, :35 and :170.

## Security

- The guard hook (libexec/canccu-guard-hook) now refuses a `-c core.hooksPath=` override on
  `git push` or `git commit`, and it scans `bash -c`/`sh -c` strings and `$(…)` recursively. Every
  loop shrinks its input, so a crafted command cannot hang the hook. The hook reads the text
  only and never evaluates it.
- The hook and engine.md now call the guard best-effort, as #415 asks. It is still easy to get
  past, and the doc line names only "an alias, a script or a variable". At the base these all pass
  too, so they are listed under Pre-existing:
  - `git config --worktree core.hooksPath /dev/null && git push` (the pre-push hook itself is set
    by `core.hooksPath` in the worktree's config, lib/canccu-engine.sh:89-90);
  - `git -ccore.hooksPath=… push` (the value glued to `-c`);
  - `git --config-env=core.hooksPath=… push`;
  - `eval "git push --no-verify"`.
- #417 lets several gate runs of one PR overlap. Each run is read-only, has `permissions` of read
  scopes only, and is capped at 5 minutes. A PR author could already start runs with body edits,
  so this is no new exposure.
- #416 changes only the text of the missing-script error. The step still copies the script from
  `BASE_SHA` through `env:` and never falls back to the PR's copy.
- #415 item 6 parses the contents API's `.size` and the base64 body. Both are only compared and
  grepped, never run.

## Contracts

- Feed text: contracts.md §3 (line 62) fixes "one plain line, at most 200 characters".
  `step_fit` measures bytes under `LC_ALL=C`, which is stricter, and it keeps the text forms
  that docs/reference/steps.md:22-23 and the step 13 report quote. Only the title (or, in the
  cross-step ask, the two titles) gives way, with `…`. Item 7's goal holds: the reason with its
  issue number, and the command or the issue numbers, survive.
- The dispatch.log warning keeps its documented form for `--no-verify`
  (`#<n>: warning: the worker tried git --no-verify; refused`). The new `git -c core.hooksPath`
  form is documented beside it (docs/reference/engine.md:95-97). contracts.md fixes neither.
- The `canccu-status --costs` output gains a note on the merged-unit header and the leader line
  when there are no runs. Neither is fixed by contracts.md, and docs/reference stays accurate.
- The gate keeps its required-check name `review-gate` (tests/canccu-ci.sh:155). CHANGELOG
  `Unreleased` tells users to copy the template again (CHANGELOG.md:9-11).
- `LEADER_MODEL`, `MERGE_MODEL` and `MERGE_MAIN_ANY_PHASE` keep their names and defaults. Only
  their prose changed.

## Test quality

I ran each new check of the step against the base code (lib files of 31052e1) with the head's
tests. Each failed there and passes at the head:

- tests/canccu-criteria.sh: the bare-pass `Blocking:` insertion. It stubs `file_verdict`, as the
  PR explains.
- tests/canccu-doctor.sh: both `NAME=value` checks.
- tests/canccu-prepush.sh: every new `refused:` case. The `passes:` cases (a quoted message, a
  heredoc message with `(`, `-c core.hooksPath` on `git log`) guard against false refusals.
- tests/canccu-costs.sh: the message-id dedupe, the lost-run note and the leader line without
  runs. The "nothing lost: no note" check matches the whole line (`-x`).
- tests/canccu-repocheck.sh: the empty file, and `~~~` and longer fences. The "size with no
  content stays unknown" check keeps the 1 MB case.
- tests/canccu-steps3.sh: the long-title asks (step-ny, stop, UTF-8 stop, cross-step). Each checks
  the byte budget and the surviving tail.
- tests/canccu-ci.sh: "nothing cancels a run of the gate job" in both copies. It first checks that
  its awk cut found the job (`runs-on` count 1), so an empty cut cannot pass by accident.

Removed checks in the step: the per-head group check (#369) is replaced by the stronger
no-concurrency check, and the error-text check follows the new text. Neither is loosened. No test
is skipped.

Gaps:

- No test cuts the reason itself. Every new steps3 case cuts only the title, so `ask_fit`'s second
  cut (`FIT_B`, byte_cut of a multi-byte reason) has no test.
- The UTF-8 case's "no character is split" check passed at the base too, where `oneline` cut in
  characters. It guards the new byte cut, but it did not fail before.

Blocking:
Non-blocking:
- [test-gap] tests/canccu-steps3.sh:144 — no case cuts the reason. A title at its 20-byte floor plus a long, multi-byte reason would exercise `ask_fit`'s `FIT_B` cut (lib/canccu-planreap.sh:139) and `byte_cut`'s step back over continuation bytes on the reason. Every new case cuts only the title.
- [style] docs/reference/engine.md:97 — the rewritten guard sentence runs to 165 characters on one line, where the page wraps at about 100.
Pre-existing:
- [security] libexec/canccu-guard-hook:37 — the guard lets through `git config --worktree core.hooksPath /dev/null && git push`, `git -ccore.hooksPath=… push`, `git --config-env=core.hooksPath=… push` and `eval "git push --no-verify"`. All of these skip the pre-push check, and all pass at the base too. The doc line (libexec/canccu-guard-hook:6-7, docs/reference/engine.md:97) names only an alias, a script or a variable. Refusing `core.hooksPath` anywhere on a `git config` line, and `-c` glued to its value, would close the two cheapest of these.
Risk: low — the step's deep-review report
Findings: 0 blocking, 2 non-blocking, 1 pre-existing
Review verdict: pass faaae9d24f0e59d84f792a7ef9803be48f85d97b
