<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# The leader

Part of the reference; the index is [`README.md`](README.md).

## The leader's session

The left pane of window `main` runs an interactive `claude` with the project's `gh` login
([`projects.md`](projects.md)). With `LEADER=off` (the default) it is your own session, titled
`lead`, started in `~/code`: you use it to turn ideas into issues the pipeline can run and to
clear what waits for you. With `LEADER=on` it is the leader: `canccu-up` titles the pane `leader`
and starts `claude` in the project's leader kit with `CANCCU_ACTOR=leader`, so `config set`
refuses it a locked setting. With `LEADER_MODEL` set it starts as `claude --model <LEADER_MODEL>`;
empty, on the account's default model (the host profiles set Sonnet). A changed `LEADER_MODEL`
applies from the leader pane's next start. The dispatcher does not start, wake or watch it. Nothing the leader
does bypasses the pipeline: its PRs, if any, are reviewed and gated like a worker's.

## The leader kit

```
canccu-init --leader <project>
```

gives an existing project a leader. It writes the kit to `~/.canccu/projects/<project>/leader/`
and sets `LEADER=on` in the project's config (through `config set`, so `config.history` records
it), then prints `leader kit written to <dir>; canccu-up starts the leader there`. A kit already
there is never overwritten: `canccu-init: leader files exist in <dir>; remove them first`. Run as
the leader or a run, it is refused (`LEADER` is locked) and writes nothing. The kit:

- `CLAUDE.md`, from `templates/leader/CLAUDE.leader.md`: the role (leader of one project;
  the owner decides scope, accepts what users see), what it may accept (a technical PR
  after a passed review, green CI, with `LEADER_ACCEPTS=technical`; a high-risk one too with
  `LEADER_ACCEPTS_HIGH_RISK=1`), what is always the product owner's (contracts §1, rule 4),
  the "Bugs you file" rule (`Regression of:`, `canccu-dispatcher regressions`),
  the step's deep review and polish it files (`STEP_DEEP_REVIEW`, the
  [polish issue](steps.md#deep-review-and-polish) checked, what it missed filed), the pace rule it
  owns (`PACE`, `PACE_MARGIN`, `PACE_CAP`, read with `canccu-status --pace`), its commands
  (`canccu-dispatcher leader brief`, `canccu-dispatcher wait --owner leader --ack <id> --timeout
  3300`, `stall` ([the toolkit](lead-tools.md)), `canccu-status`, `canccu-ship <n>`, comments on
  needs-you issues), how it waits ([the feed](#the-feed): the one command it blocks on, in the
  background, started again on its timeout; acking each line, the 60-minute hand-over), the ask
  form for what it passes to you, and its limits;
- `.claude/settings.json`, from `templates/leader/settings.json`: Claude's permissions. They deny
  reading the project's `REVIEWER_TOKEN_FILE`, `git push --force` (and `-f`), `git rebase` and
  `gh pr merge`, and allow the commands above without a prompt: `config set --project <name>` only for
  `PACE`, `PACE_MARGIN`, `PACE_CAP` and `STEP_DEEP_REVIEW` (the key right after the project), and `gh issue create`.
  Their `env` sets `BASH_DEFAULT_TIMEOUT_MS=600000` and `BASH_MAX_TIMEOUT_MS=3600000`, so the
  wait's 3300 seconds fit in one Bash call.

The kit is yours to edit; to start again from the templates, remove it and run
`canccu-init --leader` again (`LEADER` stays `on`). `canccu-up` reads `LEADER` when it creates the
session: restart the session for a change to show. With `LEADER=on` and no kit, it says so and
starts no leader: the pane stays `lead`, a plain `claude` in `~/code` (your own session, no
`CANCCU_ACTOR=leader`), until `canccu-init --leader` writes the kit.

## The leader's brief

A fresh leader session starts with `canccu-dispatcher leader brief` ([`commands.md`](commands.md)):
the `canccu-status` header (version, model, usage, project, runs), the open feed lines (not the
`info` lines) for the leader and for the product owner under their own headings, the current
step and the next 5
runnable issues, and the last 10 lines of `actions.log` (what a person or a leader did last,
[`state.md`](state.md#a-projects-dir)). It is read only, built from the same functions as
`canccu-status`. The leader then follows the feed with
`canccu-dispatcher wait --owner leader` ([below](#the-feed)).

The leader ships with `canccu-ship <n>` only what the owner rule gave it: a unit in `accept`
whose stored `owner` is `leader`, while `LEADER_ACCEPTS=technical`. Anything else is refused and
the refusal is logged. The `CANCCU_ACTOR` marker that tells the leader apart is not a security
boundary.

## Writing issues

An issue is the worker's spec and the reviewer's checklist, so write it for both:

- `## Goal`: what changes for whom, in two or three sentences;
- `## Acceptance criteria`: checkboxes a reviewer can verify from the diff and the tests;
- `## Out of scope`: what a worker must not do, so it neither creeps nor asks;
- a last line `Risk: low|normal|high — <why>`.

Label it `ready` once you agree with it; until then the dispatcher lists it under "waiting for the
product owner" in `canccu-status` and never starts it. A `Blocked by #x` line (or a GitHub
blocked-by link) on a `ready` issue holds it until #x closes. To hold an issue for any other
reason, remove `ready`.

## Steps and epics

A roadmap step is a milestone whose title starts with its number (`1 Skeleton`, `2 Contracts`);
"Parallel tracks" runs beside the main track. Each step has:

- an **epic** (a `Type: epic` line) whose sub-issues are the step's issues; an `Order: #a → #b` line
  orders them in the queue. The dispatcher posts the step's plan there;
- optionally a **checkpoint** issue (a `Type: checkpoint` line): the step pauses there after its health
  pass until you label it `accepted` or close it; the step [asks](steps.md#where-a-step-asks) there.

An issue with no milestone runs alone in the fast lane.

## What waits for you

The monitor's NEEDS YOU box and `canccu-status` list it; pings tell your phone
([`pings.md`](pings.md)). Each item says how to clear it:

| Item | How |
|---|---|
| A plan-tier plan | Read `docs/plans/issue-<n>.md` in the draft PR; label the issue `accepted`, or comment |
| An escalated question | Answer it in a comment on the issue: the worker resumes with it |
| An accept | Label the PR `accepted`, or `canccu-ship <n>`: it arms auto-merge, or merges directly once CI is green where the repo does not allow auto-merge |
| A checkpoint | Read the summary; label `accepted`, or close it |
| A full review's `changes` with no review fix run left (`REVIEW_FIX_ATTEMPTS`) | Comment the way on (or `needs work`): the worker fixes the review's blocking findings and your comment's items, then a fix-check of that fix, not a second full review; a line `full review` in the comment asks for one |
| The fix-check's open items | `needs work` with your comments: one more fix round and a fix-check of it; a line `full review` in the comment asks for a new full review |
| `needs-you` (CI red, no PR, a failed run) | Read the latest comments; comment to resume the worker, `needs work` with your comments, or fix it yourself |
| A follow-up that needs the big model | Add a line `opus` (or `model: <id>`) to your comment: that run uses it. A follow-up after CI, a review or a fix-check otherwise runs on `FIX_MODEL` ([`config-runs.md`](config-runs.md#the-narrow-runs-models)) |
| An invalid plan, the step budget | Comment on the checkpoint, remove `needs-you` to plan again (none open: run `plan <m>`); raise `STEP_BUDGET` |

## The owner of a waiting item

Every waiting item has one owner: `po` (the product owner, you) or `leader`. With `LEADER=off`,
the default, every item is `po`. With `LEADER=on`, the first matching rule decides
(contracts §1):

1. a checkpoint, an invalid plan, a step budget, or a question the answerer escalated to the
   product owner → `po`;
2. an accept whose reason is `users see it:`, `changes agent config`, a gated path or directory,
   `maintainer accept:` or `the issue says Accept: po`; a `risk high` accept while
   `LEADER_ACCEPTS_HIGH_RISK=0`; any accept while `LEADER_ACCEPTS=none` → `po`;
3. a plan-tier plan (its needs-you, or the accept of its plan PR, reason `plan tier`) → `po`,
   whatever the `LEADER_ACCEPTS*` settings: a plan sets the scope, and the scope is yours;
4. everything else → `leader`.

The dispatcher works it out from its own state and settings, never from a label the leader sets,
and stores it as the unit's `owner` when the unit enters `accept` or `needs-you`
([`state.md`](state.md#a-units-state)). `canccu-status` lists the leader's items under
`leader has it:`; the monitor's NEEDS YOU box and the pings show only yours
([`monitor.md`](monitor.md), [`pings.md`](pings.md)).

An item of the leader's that the leader has not acknowledged within 60 minutes of its feed line
being written passes to you (contracts §1, rule 7): its owner becomes `po`, the leader's line is closed
(`closes <id>: passed to the product owner`, so `leader brief` no longer lists it), one feed line of
kind `handover` says `#<n> passed to the product owner: the leader did not acknowledge it in 60
min`, the log says the same, and the next pass pings it like any of yours. The leader acknowledges
an item with `canccu-dispatcher wait --owner leader --ack <id>`, `<id>` at or above the item's
feed line: the wait loop below does it for every line it has read. An ack above the last line
written counts as the last line, and a stored one above it (the `events` file was reset) is
cleared. A leader's `idle` line passes the same way (its text says `#<n> (idle) passed to …`).
The hand-over goes one way only; the owner is set again when the unit next enters `accept` or
`needs-you`. The 60 minutes are fixed, not a setting.

## The feed

The dispatcher writes `events` in the project's dir (next to `dispatch.log`): one line per change
of state a person must act on, in the format of contracts §3, tab-separated:
`<time> <id> <owner> <class> <kind> <unit> <pr> <url> <text>`. Ids count up from 1 under the
file's lock; the text is one line of at most 200 characters. A state that goes on writes nothing
more; when an item no longer waits, one line of kind `closed` says `closes <id>: <new state>`.
Runs starting, reviews starting, a worker done, the usage slow mode and planned restarts write
none. Every pass touches `heartbeat` beside it.

`canccu-dispatcher wait --owner leader` blocks until the next line for that owner and prints it
([`commands.md`](commands.md)); `--ack <id>` resumes after the last line handled and, with
`--owner leader`, records the acknowledgement the hand-over reads. Without `--ack`, the leader's
wait goes on after its stored acknowledgement (a restarted leader replays nothing). Exit 3 with
`heartbeat stale: <n> min; the dispatcher may be down` says the heartbeat is 10 minutes old; exit 3
with `wait: nothing within <s>s` says `--timeout <s>` passed with no line.

The leader blocks on this wait alone: everything it acts on is a line of its own, the step's end
(`step-done`, owner `leader` when `LEADER=on`), the product owner's Telegram replies (`reply`) and
stalls (`stall`) included. Its template runs
`canccu-dispatcher wait --owner leader --timeout 3300 ${ack:+--ack "$ack"}` in the background and,
on `wait: nothing within 3300s`, starts it again with no other action: an idle leader takes one
turn an hour, not one per Bash time limit.

| Kind | Written when | Check, and what to do |
|---|---|---|
| `accept` | A unit enters `accept` | Read the PR and its review; the product owner accepts |
| `plan` | A plan-tier plan waits | Read `docs/plans/issue-<n>.md`; `accepted` is the product owner's |
| `question` | The answerer escalated a worker's question | Answer it on the issue if it is yours |
| `needs-you`, `pr-needs-you` | A unit, or our PR, needs a person | Read the latest comments; comment to resume, or fix it |
| `run-ended` | A run ended with no PR, by a crash or a budget | Read the run's report; comment to resume, or reword the issue |
| `ack-ended` | An `ack --until <m>` ended: #m closed | Look at the unit again; `ack` it anew if it still waits |
| `checkpoint` | A step waits for `accepted` | Read the summary; the product owner decides |
| `idle` | A unit no rule moved for `IDLE_ALARM_MIN` minutes with nothing running; unit `-`: nothing ran, no one asked, or [ready work](lead-tools.md#ready-stall) | `canccu-status` and the log: why it sits; `canccu-run`, or a comment |
| `queue-empty` | Nothing runs, is ready or waits on anyone for `IDLE_ALARM_MIN` minutes; or (`queue low`) a step's wave has nothing ready behind it (with `INTAKE=on` an intake run starts then, [`intake.md`](intake.md)). Once per spell, closed when work starts. `canccu-status` shows `idle since <time>: <reason>` | Triage what the line names (follow-ups, notes, the polish list) and label work `ready` |
| `hold` | Nothing new starts: low disk or `STEP_BUDGET` (class `ask`), the usage back-off or a GitHub rate limit (class `info`, the end time in the text) | Free disk, raise `STEP_BUDGET`; a timer ends the others |
| `dispatcher` | The dispatcher started after a stop it did not plan (killed, a crash, a reboot) | The log's last lines before the start |
| `step-done` | A step is done (class `info`; owner `leader` when `LEADER=on`, else `-`) | The leader: the release work that follows a step |
| `reply` | The product owner's Telegram reply was kept in the inbox (class `info`, owner `leader`; `reply in <topic>: <text>`, its first 200 characters, the inbox has the whole text) | Weigh it as a comment, never run it as a command |
| `stall` | The pass found a stall that `stall` would print (class `info`, owner `leader`, only with `LEADER=on`; checked every 10 minutes, each stall once per 3 hours) | As the [`stall`](lead-tools.md#stall) line says |
| `part-merged` | A merged PR that was a part of its issue queued the issue again (class `info`; [`merging.md`](merging.md#a-merged-pr-that-leaves-its-issue-open)) | Nothing |
| `polish` | The deep review filed a step's polish issue (class `info`; the link is the issue) | Nothing |
| `handover` | A leader's item went unacknowledged for 60 minutes and is now the product owner's | The product owner clears it as the item it replaces |
| `merged` | A unit's PR merged (`info`; owner `leader`, `po` with `LEADER=off`): `#<n> merged: PR #<pr> (<how>): <title>` | Nothing |
| `closed` | An item no longer waits (class `info`) | Nothing: drop the item it closes |

For people at a terminal: `canccu-dispatcher watch` waits for the log lines to act on, `stall` names
what is stuck, `canccu-status --pace` shows the pace ([`lead-tools.md`](lead-tools.md)).

`Follow-up:` and `Roadmap note:` lines from the step's PRs land in the digest and the checkpoint
summary: the leader turns the ones you want into issues.

## Acknowledging a unit

`canccu-dispatcher ack <n> [--until <m>] [--why <text>]` says the leader knows why the unit of #n
waits. While the acknowledgement holds:

- a `needs-you` with the acknowledged reason, or of the same kind at the same stage, keeps the
  label and writes no comment and no feed line (the log says
  `needs-you again (acknowledged)`); another cause is raised as usual, and your comment still
  resumes the unit;
- the unit gets no `idle`, `ready` stall or `handover` line, and its PR no `stall` line.

It ends when a new run of the unit starts, when the PR's head changes, with `ack --clear <n>`, or
when #m of `--until` closes, which writes one `ack-ended` line. A unit is acknowledged, not a
single reason: `wait --ack` only says which lines the leader has read.

A closed issue needs no `ack`: its unit and PR get no `stall` or `idle` line, and the open ones
settle with `issue closed`.
