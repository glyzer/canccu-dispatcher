<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Shared formats

Several packages use the formats below. They are fixed here once; an issue refers to this file
instead of describing them again. A change here is a plan change (see [`README.md`](README.md)).
Nothing in this file exists in the code yet unless it says so.

## 1. Owner

Every item that waits for someone has exactly one owner: `po` or `leader`. The first
matching line decides:

1. `LEADER=off` (the default) → `po`.
2. Class `interrupt` (section 2) → `po`.
3. A checkpoint, or a question the answerer escalated ("Needs the product owner:") → `po`.
4. An accept whose reason is one of these → `po`:
   - the PR touches `USER_VISIBLE_PATHS` (reason text: `users see it: <first matching path>`);
     under `VISIBLE_ACCEPT=wave` a step's unit gets no accept for this: the PR is listed for the
     wave's `wave-accept` instead, unless an issue of it is labelled `security`;
   - the PR touches a gated path or agent config (`hosts/` alone: only with `VISIBLE_ACCEPT=pr`);
   - the review has a `Maintainer accept:` line (breaking contract, destructive migration);
   - an issue of the unit has an `Accept: po` line in its body;
   - the risk is high and `LEADER_ACCEPTS_HIGH_RISK=0`;
   - `LEADER_ACCEPTS=none`.
5. A plan-tier plan (its `plan` item) or the accept of its plan PR (reason `plan tier`) → `po`.
6. Everything else → `leader`.
7. An item of owner `leader` that the leader has not acknowledged for 60 minutes becomes
   `po` (one new feed line, kind `handover`).

The owner is stored in the unit's state as `owner` and shown by `canccu-status`, the snapshot and
the monitor. `po` is the product owner. Older text that says "lead" means `leader`; the review
line `Maintainer accept:` keeps its name.

## 2. Class

Every event has one class:

| Class | Means | Pushed to a person |
|---|---|---|
| `interrupt` | the dispatcher is dead (0.2: the stale heartbeat of §3 is the signal; the notifier of 0.3 writes the line); a security stop; all work is stopped and only the product owner can release it | at once, never capped, quiet hours do not hold it |
| `ask` | an accept, a decision, a checkpoint, a needs-you (kinds `needs-you` and `pr-needs-you`, owner by §1) | yes, to its owner |
| `info` | everything else worth keeping (merged, step done) | never; the digest carries it |

`PING_KINDS` keeps working: its kinds are all of class `ask`.

## 3. The feed

- File: `events` in the project's home (next to `dispatch.log`). Append only.
- Heartbeat: the file `heartbeat` in the same place, touched on every pass.
- One line per event, fields separated by one tab, no tab or newline inside a field:

  `<time>	<id>	<owner>	<class>	<kind>	<unit>	<pr>	<url>	<text>`

| Field | Value |
|---|---|
| time | UTC, `2030-01-31T10:00:00Z` |
| id | a whole number, one higher than the line before; the first is 1 |
| owner | `po` or `leader`; for class `info` `-`, or `leader` on a line the leader must act on (`step-done` with `LEADER=on`, `reply`, `stall`) |
| class | section 2 |
| kind | the table below |
| unit | the unit's key (`86`, `pkg-…`), or `-` |
| pr | the PR number, or `-` |
| url | the issue or PR link, or `-` |
| text | one plain line, at most 200 characters |

| Kind | Class | Owner | Written when |
|---|---|---|---|
| `accept` | `ask` | §1 | a unit waits for its accept |
| `plan` | `ask` | §1 | a plan-tier plan waits for its OK |
| `question` | `ask` | §1 | a run stopped with a question |
| `needs-you` | `ask` | §1 (`po` for a step's needs-you and the brake) | a unit or a step needs a person |
| `run-ended` | `ask` | §1 | a run ended with nothing to show |
| `pr-needs-you` | `ask` | §1 | a PR of ours is labelled `needs-you`; none for a PR waiting for its accept (`accept_ny_pr`) |
| `idle` | `ask` | §1 | a unit sits in a phase with nothing running; unit `-`: nothing has run and nobody is asked about a unit |
| `checkpoint` | `ask` | `po` | a step's checkpoint waits |
| `queue-empty` | `ask` | `leader` with `LEADER=on`, else `po` | nothing runs, is ready or waits on anyone for `IDLE_ALARM_MIN`, or (text `queue low`) a step's wave has nothing ready behind it; once per spell |
| `intake` | `ask` | `po` | an intake run filed issues that wait for the owner's accept or drop (`intake: accept 3, drop 4` on the step's epic); closed with `closes <id>` when none is left; pushed with the default `NOTIFY_KINDS` |
| `wave-accept` | `ask` | `po` | a wave's user-visible changes wait for their one accept |
| `live-comment` | `ask` | `po` | a product owner's comment came while a run was alive and was not taken |
| `handover` | `ask` | `po` | §1 rule 7 |
| `dispatcher` | `ask` | `po` | the dispatcher started after a stop it did not plan |
| `hold` | `ask` or `info` | `po` or `-` | see Holds below |
| `step-done` | `info` | `leader` with `LEADER=on`, else `-` | a step is done |
| `reply` | `info` | `leader` | a reply to a Telegram message is kept |
| `stall` | `info` | `leader` | `watch` reports a stall (checked every 10 minutes) |
| `polish` | `info` | `-` | a step's deep review filed its polish issue |
| `step-reopened` | `info` | `-` | a done step with new ready work was reopened (not pushed) |
| `part-merged` | `info` | `-` | a merged part PR (`Part <n> of #<issue>` with `Refs`) queued its issue again |
| `closed` | `info` | `-` | see Settling below |

- **No repeats:** one line per unit for each change of state. "Still waiting" writes nothing.
- **Settling:** when an item no longer waits, one line of kind `closed` whose text starts with
  `closes <id>`.
- **Holds:** when nothing new of the project can start, one line of kind `hold` says why, and a
  `closed` line ends it. Class `ask`, owner `po`, when a person must act (disk below
  `DISK_MIN_MB`, `STEP_BUDGET` reached); class `info` when a timer ends it (the usage stop or
  back-off, a GitHub rate limit), with the time it ends in the text.
- **One writer at a time:** a line is appended under the feed file's own `kv_lock`, so two
  writers never give the same id.
- **Not in the feed:** started, reviewer started, worker done, the usage slow mode, planned
  restarts.
- `canccu-dispatcher wait [--owner po|leader] [--ack <id>] [--timeout <s>]` blocks until a new
  line for that owner or until the heartbeat is older than 10 minutes, prints the line and exits.
  A stale heartbeat exits 3 (`heartbeat stale: …`); with `--timeout <s>` (a whole number above 0),
  no line within `<s>` seconds also exits 3 and prints `wait: nothing within <s>s`.

## 4. The ask form

One renderer builds every ask. The GitHub mention, the block at the top of the PR body and (from
0.3) the notifier all show this text, in this order:

```
For the product owner: <what it is, one plain line>
Why you: <the owner reason from section 1>
Change (reviewer's summary):
  - <line 1>
  - <line 2>
  - <line 3>
Review: <pass|changes> on <short sha> · CI: <green|red|running|none>
Recommended: <accept | do not accept | answer needed>, <one-line reason>
If you accept: <what happens>
No answer: this waits.
<link> · head <short sha>
```

Rules:
- The facts (paths, size, risk, verdict, CI, the reason) come from the dispatcher's own shell code.
- The three change lines come from the independent reviewer's file, from a section the review
  prompt asks for. They never come from the worker or the PR body. Each is cut at 160 characters
  and stripped of links, mentions and markup.
- In the PR body the block sits between the markers `<!-- canccu:ask -->` and
  `<!-- /canccu:ask -->`; the dispatcher replaces what is between them when the head changes.
- One message per item: a changed state edits the message, a settled item marks it closed.
- With `NOTIFY_CONTENT=link` only the first line, the last line and the link leave the host.

## 5. New settings

A package adds its setting with the name and default below (rule 5 of the plan applies).
"Locked" settings cannot be changed by the leader or by a run.

| Setting | Default | Meaning | Package | Locked |
|---|---|---|---|---|
| `REVIEW_EFFORT_MAX` | empty | caps the review effort on this machine, gated paths and agent config included | E1 | no |
| `FIXCHECK_FULL_LINES` | 100 | a change after a pass above this many changed lines gets a full review; checked first, `FIXCHECK_BIG` still picks the fix-check's effort | M1 | yes |
| `KEEP_ACCEPT_ON_MAIN_MERGE` | 0 | 1 keeps the accept when the only change is a merge of main | M1 | yes |
| `FINDINGS_RECUR` | 3 | merged PRs with findings of the same key (§8) before the dispatcher files one recurring-finding issue; 0: never | Q1 | no |
| `FINDINGS_RECUR_DAYS` | 30 | the window, in days, `FINDINGS_RECUR` counts over | Q1 | no |
| `CRASH_RETRY` | 1 | fresh retries with a handoff after a crash or a killed window | R1 | no |
| `DISK_MIN_MB` | 200 | below this free space a pass starts nothing and says so | R1 | no |
| `IDLE_ALARM_MIN` | 60 | minutes a unit may fit none of the three states of rule 1 before it writes a feed line (not `STALL_MIN`, which kills a silent run) | F1 | no |
| `LEADER` | off | `on`: a leader runs for this project | F1 | yes |
| `USER_VISIBLE_PATHS` | empty | grep -E on the PR's paths; a match waits for the product owner: for its own accept with `VISIBLE_ACCEPT=pr`, for the wave accept with `wave` | F1 | yes |
| `VISIBLE_ACCEPT` | wave | `pr` or `wave`: what users see is accepted per PR or once per wave | #433 | yes |
| `PREVIEW_CMD` | empty | per repo: the command that writes the before and after captures | N1 | no |
| `NOTIFY_CONTENT` | full | `full` or `link` | N1 | yes |
| `ALLOW_DEFAULT_GH_LOGIN` | 0 | 1 lets a project run on the broad default gh login | S1 | yes |
| `ACCEPT_CHANNELS` | all | which accept channels count: `label`, `ship`, `reply`, `leader`, or `all` | S2 | yes |
| `LEADER_ACCEPTS` | none | `technical` or `none`; read by the owner rule from F1, acted on from L1 | F1 | yes |
| `LEADER_ACCEPTS_HIGH_RISK` | 0 | 1 lets the leader accept high-risk technical PRs (hardened level only) | F1 | yes |
| `INTAKE` | on | `on`: when a step's queue runs low one intake run drafts the next issues; `off`: only `canccu-dispatcher intake` starts one | #471 | no |
| `INTAKE_MODEL` | opus | the intake run's model; empty: `MODEL` | #471 | no |
| `BUDGET_INTAKE` | `60 10 30` | turns, USD, minutes: the cap of one intake run (it counts toward `STEP_BUDGET`) | #471 | no |
| `INTAKE_READY_MAX` | 5 | issues one intake run may label `ready` on its own | #471 | no |
| `INTAKE_ISSUES_MAX` | 8 | issues one intake run may file | #471 | no |
| `REVIEW_BRAKE` | auto | `auto`: the brake (§8) engages on its triggers; `off`: never | L1 | yes |
| `BRAKE_WINDOW` | 20 | merged PRs the review measurement and the brake's escaped-defect trigger count over | L1 | yes |
| `WORKER_WATCHES_CI` | 1 | 0: workers stop at "PR ready" and the dispatcher watches CI | P2 | no |
| `NOTIFY` | github | `github`, `telegram`, both, or `off` | 0.3 | yes |
| `NOTIFY_KINDS` | `accept plan question needs-you checkpoint step-done wave-accept queue-empty intake` | the feed kinds pushed to the product owner; class `interrupt` is always pushed whatever this list says; `pr-needs-you` and `run-ended` count as `needs-you`; `idle` and `hold` are off unless named, and `idle` is never pushed while the unit has an open item | 0.3 | no |
| `NOTIFY_BATCH_MIN` | 10 | items that come within this many minutes go as one message; 0 sends each at once | 0.3 | no |
| `NOTIFY_MAX_PER_DAY` | 12 | pushed messages above this go to the digest; `interrupt` is never capped | 0.3 | no |
| `NOTIFY_REMIND_H` | 0 | an item open longer than this many hours is listed again in the next digest, never as a message of its own; 0: none | 0.3 | no |
| `NOTIFY_DIGEST_HOUR` | empty | the hour (`QUIET_TZ`'s clock) the day's digest goes to Telegram, as its own topic; empty: never | 0.3 | no |
| `QUIET_HOURS` | empty | for example `22-07`; empty switches quiet hours off | 0.3 | no |
| `QUIET_TZ` | empty | the clock `QUIET_HOURS` uses; empty: the host's | 0.3 | no |

Existing settings that are locked in the same way: `USER_LOGIN`, `REVIEWER_LOGIN`, `GATED_PATHS`,
`RISKY_PATHS`, `FIXCHECK_RISKY`, `HIGH_RISK_PATHS`, `HIGH_RISK_TEXT`, `SECURITY_REVIEW_WHEN`,
`REVIEW_CHECKS`, `REVIEW_EXTRA`, `AUTO_MERGE_UNTIL`, `PING`, `PING_KINDS`.

`REVIEWER_TOKEN_FILE` and `GH_CONFIG_DIR` are not settable through `config set`.

## 6. New state fields

| Field | Set by | Meaning | Package |
|---|---|---|---|
| `gone_at` | `merged_left` | when a merged PR was first seen with its issue still open | P1 |
| `branch` | `start_issue` | the branch of a single issue (packages have it already) | P1 |
| `body_fix` | `check_pr` | the contract PR whose body the worker was asked to correct once | P1 |
| `owner` | the owner rule | `po` or `leader` while the unit waits; empty otherwise | F1 |
| `ev_id` | the feed | the id of the unit's open feed line, for `closed` | F1 |
| `body_lines` | `check_pr` | the PR whose body the worker was asked once to complete with `Testing:` and `Revert:` | Q1 |

R1 adds a state format version and a migration step at start; every package after R1 that adds a
field adds its migration and a test that upgrades with units in flight.

## 7. The actions log

From L1: `actions.log` in the project's home, one line per command a person or the leader ran,
tab-separated: `<time>	<actor>	<command>	<unit or ->	<result>`. The actor is `po`,
`leader` or `dispatcher`.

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
  (data lost that the issue does not ask to remove), `test` (a behaviour change without a test that failed before it). Never blocking: `style`,
  `docs`, `simplify`, `test-gap` (a test that could be better), `other`. A finding under
  `Blocking:` with a never-blocking class, no class, or no `Evidence:` line counts as
  non-blocking; the verdict is `changes` only when at least one blocking finding is left.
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
