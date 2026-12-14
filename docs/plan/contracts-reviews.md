<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Contracts: reviews

Section 8 of [`contracts.md`](contracts.md); a change here is a plan change as there.

## 8. Review findings, the review log and the brake

From Q1, every review and fix-check file has this shape, in this order. The dispatcher's shell
code checks it; the reviewer's prose around it is free.

```
Blocking:
1. [<class>] <file>:<line> — <what is wrong, one line>
   Evidence: <the input or state and the wrong result, or the rule broken and the quoted line>
   Fix: <the concrete change>
Non-blocking:
- [<class>] <file>:<line> — <what>
Pre-existing:
- [<class>] <file>:<line> — <what>
Maintainer accept: <what>            (only for a breaking contract or a destructive migration)
Risk: <low|normal|high> — <why>      (packages)
Findings: <b> blocking, <n> non-blocking, <p> pre-existing
Review verdict: <pass|changes> <sha>
```

- **Classes.** Blocking: `correctness`, `security`, `criterion` (an acceptance criterion not met),
  `contract` (a name, default, text or format of this file not used as written), `data-loss`
  (data lost that the issue does not ask to remove), `test` (a behaviour change without a test that failed before it),
  `regression` (behaviour that works on main breaks with this PR; its `Evidence:` line names what
  main does and what the PR does). Never blocking: `style`,
  `docs`, `simplify`, `test-gap` (a test that could be better), `other`. A finding under
  `Blocking:` with a never-blocking class, no class, or no `Evidence:` line counts as
  non-blocking; the verdict is `changes` only when at least one blocking finding is left.
- **A regression blocks wherever it is listed:** a `regression` with `Evidence:` under
  `Non-blocking:` blocks like one under `Blocking:`, and leaves `<n>` for `<b>`. The unchanged and
  placement demotions do not apply to it; a settled one (a person's decision) does not block.
  Under `Pre-existing:` it is no regression (the base has the bug) and never blocks.
- **Pre-existing:** the bug happens at the base too, with the same input; a changed line that
  calls it, or sits next to it, does not make it new. It is new only when the diff adds a path to
  it, and then the finding names that line as `Reached by: <file:line>`. `test` and `criterion`
  findings are about the diff itself and are never pre-existing. A `security` finding of that
  kind is still listed there; it goes to the follow-up issue with the label `security` and never
  blocks the PR.
- **Placement demotion:** when the PR's changed lines against `origin/<base>` are known, a
  `correctness`, `data-loss` or `contract` finding under `Blocking:` whose cited line is more
  than 3 lines away from every changed line, with no `Reached by:` on a changed line, is the base's
  bug:
  the dispatcher moves it to the follow-ups and counts it in `<demoted>`. A `security` finding is
  never moved this way (it blocks as the pass rule keeps it); `test` and `criterion` are the
  diff's own. Off while the brake is engaged.
- **Count line:** the three numbers count the items as written under each heading, before any
  demotion. A file whose numbers do not match is a review file with no valid verdict.
- **Key:** a finding's key is its class and its file path. Recurring findings (Q1) and the
  no-repeat rule use it; no-repeat also needs the cited lines to overlap.
- **`REVIEW.md`** (optional, repo root, read from `origin/main`): the repo's own review rules
  under the headings `Also check`, `Never blocks` and `Known false positives`. It can add checks
  and name things that never block; it cannot make a blocking class of this section non-blocking,
  change the verdict line, or ask the reviewer to edit, push, comment or label.
- **Review log:** `reviews.log` in the project's home, one line per posted verdict, tab-separated:
  `<time>	<pr>	<sha>	<full|fixcheck>	<pass|changes>	<b>	<n>	<p>	<demoted>	<classes>	<kept>`.
  `<demoted>` counts the findings the dispatcher moved out of `Blocking:`; `<classes>` lists the
  blocking classes left, comma-separated, or `-`; `<kept>` (from 0.3, absent before: read as 0)
  the `Pre-existing:` items the brake kept blocking. Append only, UTC times as in §3.
- **The brake** (from L1; `REVIEW_BRAKE`): engaged when the escaped defects (`Regression of:`) of
  the last `BRAKE_WINDOW` merged PRs are above the 0.2 baseline, or, from T1, when a run of the
  reviewer's test set misses a planted defect the baseline found. While engaged: pre-existing,
  unclassed and evidence-less findings under `Blocking:` block again, the no-repeat rule is off,
  and the full review's effort is one step higher (still under `REVIEW_EFFORT_MAX`). It is stored
  as `brake` (the time and the trigger) in the project's home, shown by `canccu-status` and the
  monitor, and released only by `canccu-dispatcher brake release`, which the leader and runs
  cannot call (as locked settings) and which writes an actions-log line (§7).
