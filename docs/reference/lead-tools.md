<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# The leader's toolkit

Part of the reference; the index is [`README.md`](README.md). Commands for the leader's
session ([`leader.md`](leader.md)) and the person beside it: one waits for what a person at a
terminal acts on, one names what is stuck, one shows the pace, one acknowledges a unit, one frees
a step waiting for a plan. The first three only read: none writes the log, the feed or GitHub;
`ack` writes the unit's state and one log line; `plan` writes the step's state, one log line and
the feed line that settles its ask.

## watch

`canccu-dispatcher watch [--project <name>] [--settle <sec>] [--match <regex>] [--file <path>]...`
is for a person at a terminal: the leader blocks on `wait` alone, whose feed carries the same
events as its own lines ([`leader.md`](leader.md#the-feed)). It waits for the next event and exits
0 once it prints it:

- the new lines of the project's `dispatch.log` that match `--match` (an extended regex). The
  default: `awaiting accept|needs-you:|checkpoint #[0-9]+ waits for accepted|is done: |usage at stopping|waits \(no PR\)|stopped, needs-you|Z pace: `
  (a log line starts with its ISO time, so `Z pace: ` is a pacing line);
- every new line of each `--file` (a leader's own notes, a test's output);
- the [`stall`](#stall) lines, checked at the start and every 10 minutes.

A `--file` line exits at once. Any other hit waits `--settle` seconds (default 180), so a burst of
lines comes as one, collects again and prints them all. Only whole lines count: a line without its
newline yet is read once it has one. It polls every 20 seconds. Exit 3, saying
`heartbeat stale: <n> min; the dispatcher may be down`, when the heartbeat is 10 minutes old, as
[`wait`](commands.md) does.

Where it stopped reading each file is kept in `<project home>/watch.offsets` (`<path>`, a tab,
`<bytes>`), so the next run starts there and misses nothing between two runs. The first run
starts at each file's end: no old line. A file shorter than its offset (rotated or truncated) is
read from its start.

## stall

`canccu-dispatcher stall [--project <name>]` prints one line per stuck item and exits 0:

| Line | When |
|---|---|
| `stall: PR #<n> conflicts with main (no CI runs until it merges main)` | An open PR by `USER_LOGIN` that GitHub calls conflicting |
| `stall: CI run <id> (<workflow>) in progress for <min> min` | A CI run in progress for over 60 minutes |
| `stall: dispatch.log silent for <h> h while step <title> is running` | No log line for over 3 hours while a step's phase is `running` |

Each item prints at most once per 3 hours: `<project home>/stall.seen` holds its key (`pr-<n>`,
`ci-<id>`, `log-<step>`) and when it last printed. The thresholds are fixed. A `gh` error skips
that kind; the others still print. A PR gets no line when its unit is acknowledged
([`ack`](#ack)) or the issues it belongs to are closed. With `LEADER=on` the pass runs the same check every 10 minutes
and writes each item as a leader feed line of kind `stall`, keeping its own record in
`stall.fed`: a person's `stall` or `watch` still prints what the leader was told.

## ready-stall

`ready` work not started for `IDLE_ALARM_MIN` minutes with no run writes one `idle` feed line
([`leader.md`](leader.md#the-feed)) per spell, and the same into `dispatch.log`:
`ready work has not started for <n> min: #a, #b; <why>`. It closes when a run starts or no `ready`
work is left. `<why>` is the first that holds of `paused`, `backing off`, `upgrade pending`,
`disk low`, `usage hold`, `worker cap`, `blocked` (every issue), `waiting for a wave or plan`
(every issue is blocked, or has a milestone and no `fast` label), else `no reason found`.

## ack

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

## review --despite

`canccu-dispatcher review [--project <name>] <n> --despite "<check regex>" --why "<text>"` lets
the leader (or the product owner) review the PR of #n despite a red check that is a known flake.
For the PR's current head only:

- the checks whose name matches the ERE count as passed: the review starts on the next pass, with
  no rerun and no fix run, and a matching check that is still running does not hold it;
- a check the base branch requires (a ruleset or the classic protection) is refused, with the
  check named: the merge would block on it anyway. When the requirements cannot be read, it is
  refused too;
- one line goes to `dispatch.log` (`#<n> review despite <regex> on PR #<pr> head <sha>: <why>`),
  and the review prompt says which checks were skipped and why;
- a new head ends it (the log says so), as does `review <n> --clear`.

## plan

`canccu-dispatcher plan [--project <name>] <milestone>` frees a step that waits for a plan
(`needs-you` after its planner failed) when it has no open checkpoint whose label could be
removed: the step goes to `idle` and the next pass plans again (without the leader's comments:
there is no issue to read them from). The step's feed ask settles (`planning again`). A stopped
step that also waits for its plan keeps its stop and plans once the stop is resolved. Exit 1 with
one line when the milestone has no step or the step does not wait for a plan; 2 without a
milestone.

## canccu-status --pace

`canccu-status [--project <name>] --pace` prints three blocks:

```
weekly <w>% · <g>% of the week gone · <d> points ahead|behind · resets <time>
PACE=<mode> · margin <m> · ahead since <time>: <effect>   (or: on pace)
spend of this project's runs, last 7 days (UTC), newest first:
  <YYYY-MM-DD> $<usd> (<n> runs)
```

The first line compares the newest usage reading with the share of the week gone; without a fresh
reading it is `weekly usage unknown (no fresh reading)`. The second says what `PACE` does while the
project is ahead ([`usage.md`](usage.md#pacing)). The spend comes from the spend log
([`state.md`](state.md#the-spend-log)): one line per day, the exact costs summed, every run
counted (a run with no reported cost adds nothing to the sum).
