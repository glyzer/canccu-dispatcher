<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Review before 1.0: steps and packages

Part of [`review-1.0.md`](review-1.0.md), read at the commit it names.

## Steps and packages

Read: lib/canccu-steps.sh, lib/canccu-queue.sh, lib/canccu-planner.sh, lib/canccu-plan.jq, lib/canccu-packages.sh, lib/canccu-checkpoint.sh, lib/canccu-deep.sh, docs/reference/steps.md, all in full; the step and context-pack parts of docs/reference/packages.md and docs/reference/config-steps.md, against the code.

- **S1. A GitHub blip reading blockers invalidates a paid plan.**
  Kind: both
  Severity: medium
  Where: lib/canccu-queue.sh:15
  Evidence: `blockers_open` prints `?` when the dependencies API fails, and `?` counts as blocked. At the planner's reap, `plan_allowed` calls `eligible_issue` again for each issue (lib/canccu-planner.sh:86). One failed read makes the issue "unknown" (lib/canccu-plan.jq:71), which rejects the whole plan and stops the step for the lead (evidence 6).
  Fix: when a blockers read failed during validation, keep the plan and validate it again next pass, instead of rejecting it. Only a read that succeeds and shows a blocker makes the issue unknown.
  Size: S
  Saves: a planner run ($10 at most) and a needs-you per blip.

- **S2. A plan that overlaps a running package is rejected, not fixed.**
  Kind: both
  Severity: medium
  Where: lib/canccu-plan.jq:82
  Evidence: the planner is told to name an overlapping running package in `depends_on`. When it does not, validation rejects the plan ("overlaps running …") and the step stops for the lead (evidence 6). The dispatcher has `running_areas` and knows the dependency to add.
  Fix: add the running package to the new package's `depends_on` and log the decision in the plan file, instead of rejecting. Reject only when that would make a cycle.
  Size: S
  Saves: a planner run and a lead's needs-you per miss.

- **S3. A step in needs-you with no epic waits silently.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-planner.sh:274
  Evidence: `step_needs_you` with no open epic or checkpoint only logs it. It writes no comment and no feed line. `plan_retry` waits for the label to be removed from an issue that is not there, so only a hand edit of the state frees the step (evidence 6). A step stop warns once; a plan needs-you does not.
  Fix: write a feed ask for it (owner `po`, as the step-budget hold does at lib/canccu-steps.sh:160), and let the lead plan again with a command, or with a new epic once one is opened.
  Size: S
  Saves: a step that stalls until someone reads the log.

- **S4. An invalid plan always costs a lead's look and a full replan.**
  Kind: both
  Severity: medium
  Where: lib/canccu-planner.sh:238
  Evidence: any error in the plan check sends the step to `step_needs_you`. The planner gets no chance to fix its own plan, though the dispatcher has the exact error list ("overlaps running …", "unknown issue …", a bad name). All 3 invalid plans of evidence 6 went this way. When the lead removes the label, a new fresh planner reads every issue and the repo again.
  Fix: on the first invalid plan of a wave, rerun the planner once with the rejected plan and the error list ("fix only these; change nothing else"). Go to needs-you only when that also fails.
  Size: M
  Saves: most invalid plans' needs-you, and a full planner read per plan with a small error.

- **S5. The health pass reads again every diff the deep review just read.**
  Kind: tokens
  Severity: medium
  Where: lib/canccu-packages.sh:91
  Evidence: the health prompt lists the step's PRs and says "read them with gh pr view <n> and gh pr diff <n>". It runs right after the deep review, which has already read the step's whole diff from `deep_base` (lib/canccu-deep.sh:37). It only needs the files to work on. On max it runs on `MODEL` (Opus): max.conf sets no `HEALTH_MODEL`, while pro.conf sets Sonnet. Its budget is `BUDGET_HEALTH` ($60).
  Fix: give the health prompt the list of files the step changed (`git diff --name-only` from `deep_base` to the head) in place of the PR list and the diff reads. Set `HEALTH_MODEL` to Sonnet in max.conf, as pro.conf does. The checklist is mechanical.
  Size: S
  Saves: the read of every PR diff per step, and the cost gap from Opus to Sonnet on the health run on max.

- **S6. A polish issue is filed twice when the create errors after it went through.**
  Kind: tokens
  Severity: low
  Where: lib/canccu-deep.sh:152
  Evidence: when `gh issue create` returns an error, the code logs "retrying next pass" and the next pass creates the issue again. A GitHub timeout after the write goes through leaves two polish issues, and a package run is planned for each. `polish_lookup` exists but only runs when the create printed no link (line 157).
  Fix: call `polish_lookup` for the title before the create, and use the issue it finds.
  Size: S
  Saves: a duplicate polish package run after a GitHub timeout.

The rest is sound because the dispatcher checks the planner's output with its own rules (`eligible_issue` again at `start_package`), so a wrong plan cannot start work outside the step. It retries closing the checkpoint before it marks the step done. Step tags are never moved. A lost checkpoint ends the cadence round. A step-budget hold lets reviews and merges go on. The deep review earns its cost: every step that ran one left a polish issue with 1 to 5 blocking items, and all of them are closed. The planner is a small share of the spend (1% to 5% per step, against 18% to 40% for reviews).
