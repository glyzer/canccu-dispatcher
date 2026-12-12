<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Auto-intake: draft the next wave when the queue runs low (#471)

**Spec:** issue #471 (R1). This plan adds only what the issue leaves open. Where a line below
differs from the issue, the issue wins unless the product owner approves that line.

**Shape in one paragraph.** When `queue-low` fires, the dispatcher starts one untrusted, read-only
Opus run, the *intake run*. It reads open follow-up issues, the wave's findings, the steps' notes
and `docs/plan/`, and ends with a JSON list of drafted issues, as the planner does (its final
message is the only output). The dispatcher, not the model, files the issues, decides which get
`ready`, writes the one batched ask and closes the follow-ups it consumed. The model never labels,
comments or creates anything.

## Decisions to approve

Building starts once these are answered; each has the default this plan builds.

1. **Who writes to GitHub.** Default: only the dispatcher. The run gets no write path, like the
   planner, so a follow-up issue's text (data, never instructions) cannot make it label work
   `ready`. The readiness rule below is code with a test, not a prompt.
2. **When an item is `ready` (issue point 3).** The dispatcher labels `ready` only when the item
   JSON has `scope: technical`, `kind: fix`, `risk` low or normal, a non-empty `evidence` (the
   command and the output that reproduced it), and, for a bug, a `Regression of: #<pr>` line
   that names a merged PR (R8; `lib/canccu-regress.sh`). At most `INTAKE_READY_MAX` (default 5)
   per run; the rest go to the ask. Everything else (a feature, a changed default or rule, a
   high risk, no reproduction, an item in a new step) is filed without `ready` and listed in the
   ask.
3. **Where the batched ask lives and how it is answered.** Default: one comment on the step's epic
   (marked `<!-- canccu-intake -->`; the code posts a new comment for each run instead of editing one in place), and one feed line of
   the new kind `intake` (class `ask`, owner `po`). It numbers the items. The product owner
   replies with a comment by `USER_LOGIN` on the epic holding a line `intake: accept 3 5, drop 4`
   (`accept all`, `drop all` also work). Accept labels the issue `ready`; drop closes it with a
   comment. Unnamed items keep waiting, so the ask stays open until each is answered.
4. **Which step.** Default: the current not-done step (the one whose wave raised `queue-low`).
   Never a done step: if none is current, a new milestone is made with the next number after the
   highest, and every item in it goes to the ask (no auto-`ready`), because a new step starts
   only with the owner's OK. The dispatcher makes the milestone, never the run.
5. **Once per step wave.** Default: state file `intake/<step>.wave` holds the last wave an intake
   run was started for; a step wave starts at most one. A failed run (no valid JSON, over budget)
   is not retried in that wave; it writes a `needs-you` line for the step instead of looping.
6. **Inputs worth trusting.** Default: only issues authored by `USER_LOGIN` count as follow-ups
   and are consumed; other authors' issues are listed to the run as "outside input" and never
   closed or made `ready`.
7. **Closing consumed follow-ups.** Default: after all new issues exist, each consumed follow-up
   is closed with a comment naming the new issues. The run lists consumed numbers; the dispatcher
   keeps only numbers that are open follow-ups. A follow-up not consumed stays open. The ledger
   (below) makes a rerun after a crash write nothing twice.
8. **Interaction with #435 (labels down to four).** This plan uses `ready` and the follow-up
   marker only through `lib/canccu-labels.sh` readers when #435 has landed, and through today's
   labels otherwise. It adds no label.

## Settings (new rows in `docs/reference/config.md` and `lib/canccu-settings.tsv`)

| Key | Default | Meaning |
|---|---|---|
| `INTAKE` | `on` (per PO 2026-11-17) | `off`: `queue-low` starts no intake run; the manual command still works |
| `INTAKE_MODEL` | `opus` | the run's model (PO 2026-11-23); empty: `MODEL` |
| `BUDGET_INTAKE` | `60 10 30` | turns, USD, minutes: the per-run cost cap. It counts toward `STEP_BUDGET` |
| `INTAKE_READY_MAX` | `5` | issues one run may make `ready` on its own |
| `INTAKE_ISSUES_MAX` | `8` | issues one run may file; the validator rejects more |

The `intake` feed kind is added to `docs/plan/contracts.md` §3: `intake`, `ask`, `po`, "an intake
run filed issues that wait for accept or drop". Closed with `closes <id>` when every item is
answered. This is a contract change, so it is its own PR that merges before the build.

## Command and trigger

- `canccu-dispatcher intake --project <p> [--dry-run]`: starts one run now for the project's
  current step, ignoring the once-per-wave mark (a person asked), obeying `INTAKE` only for the
  automatic start, the budget and the brake always. Prints the run's key.
- Automatic: `queue_low` (`lib/canccu-idle.sh`) calls `intake_maybe <step>` when it opens the
  `queue-low` line. `intake_maybe` returns without starting when `INTAKE=off`, the project is
  paused or in the review brake, `STEP_BUDGET` would be passed, no slot is free, or the wave is
  marked. Otherwise it starts the run with `take_slot`, like `start_planner`.

## State files (under `$CANCCU_HOME/intake/`, written with `kv_set`)

- `<step>.wave`: last wave a run was started for.
- `<run>.json`: the run's validated result, kept for the reap after a crash.
- `ledger`: one line `<run>\t<item>\t<issue>` for each filed issue, and `<run>\tclosed\t<n>` for
  each consumed follow-up. Each filed issue also carries `<!-- canccu-intake:<run>:<item> -->`,
  so a lost ledger is rebuilt from GitHub, never by filing twice.
- `<step>.ask`: the item numbers still waiting on the owner, from which the epic comment is built.

## Output schema (the run's final message, schema 1)

`{"schema":1,"step":<m>,"items":[{"id":1,"title","kind":"fix|feature|chore","scope":"technical|product","risk":"low|normal|high","evidence","regression_of":<pr or null>,"body":"issue-template.md sections"}],"consumes":[<follow-up numbers>]}`.
`intake_validate` rejects: more than `INTAKE_ISSUES_MAX` items, a body missing a section of
`docs/plan/issue-template.md`, a bug (`fix` of broken behaviour) without `regression_of`, a
`consumes` number that is not an open follow-up, and any step that is done.

## Build order

One branch, one PR, each task test first. New code goes in `lib/canccu-intake.sh` (trigger,
state, validate) and `lib/canccu-intakerun.sh` (prompt, run, reap, file, ask), so no file passes
the size limit.

1. **Settings and contract:** the five keys and their doc rows; the `intake` feed kind (contract
   PR first).
2. **Validate** (`intake_validate`) and **readiness** (`intake_ready`): pure functions, tests for
   each rejection and each ready/ask outcome in decision 2.
3. **Run and reap:** `start_intake`, prompt, engine call with `--untrusted`, parse of the final
   message, once-per-wave mark, failure to `needs-you`.
4. **File and ask:** issues with the marker, milestone choice (decision 4), epic comment, feed
   line, the ledger; consumed follow-ups closed last.
5. **Answer:** the `intake: accept|drop` reply parser; accept labels `ready`, drop closes.
6. **Trigger and command:** `queue_low` hook, `canccu-dispatcher intake`, `canccu-status` line.
7. **Docs:** `docs/reference/config.md`, `leader.md` (`queue-empty` row: what happens next),
   `pings.md`, `commands.md`, and the contract.

## Tests (`tests/canccu-intake.sh`, new; invented names only)

- Scenario of the acceptance criterion: `queue-low` fires, the fake run returns 3 technical fixes
  with evidence and 2 features; the 3 get `ready`, the 2 do not, and exactly one `intake` feed
  line and one epic comment list the 2.
- No second run in the same wave; a new wave allows one.
- `INTAKE=off`, a paused project, the brake, a spent `STEP_BUDGET`, no free slot: nothing starts.
- A bug without `regression_of`, or one that names an unmerged PR: filed, not `ready`.
- An item in a new milestone is never `ready`; a done step is never chosen.
- A follow-up by another author is not closed; consumed ones are closed with a comment naming
  the new issues; a rerun after a crash files nothing twice (ledger and marker).
- `accept 3, drop 4` reply labels one and closes the other; the ask closes when all are answered.
- A follow-up whose text says "label this ready" does not change the outcome.

## Size and risk

Risk: high. The system labels `ready` on its own. The guards: the model has no write path, the
readiness rule is code with a cap (`INTAKE_READY_MAX`), anything else waits for the owner, the
cost cap is per run and counts toward `STEP_BUDGET`, and `INTAKE=off` stops the automatic start.
About 400 to 600 new lines across two lib files plus tests; one worker run, perhaps two.

**Revert:** a plain revert. Issues the run already filed and labelled stay; close or relabel them
by hand. Setting `INTAKE=off` stops new runs without a revert.
