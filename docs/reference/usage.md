<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# The usage throttle

Part of the reference; the index is [`README.md`](README.md).

## Usage throttle

Every `claude -p` run's output stream carries a `rate_limit_event` with the account's usage
shares: the 5-hour and the weekly window, each with its use (0–1) and its reset time.
`lib/canccu-stream.py` writes the newest one of each run to `workers/usage.json`. One account
serves every project on the host, so the newest reading of all projects counts, and a window whose
reset has passed counts as 0 %. With no reading at all nothing is throttled, and the usage-limit
back-off below stays the fallback. No AI runs to probe the usage.

- **5-hour share ≥ `USAGE_SLOW`** (60 %): at most one run at a time over all projects; the fast
  lane counts too.
- **≥ `USAGE_STOP`** (90 %): no run starts. Each running worker is nudged: every worker run has a
  `PostToolUse` hook (`libexec/canccu-nudge-hook`) that, while `workers/<repo>-<K>.nudge` exists,
  tells it to stop at a safe point with a handoff (below). A nudged worker that ends is `limited`
  and continues after the 5-hour reset in a fresh session from its handoff
  ([After the reset](#after-the-reset)). Reviewers, fix-checks, answerers and planners are short:
  they finish. A context pack ([`packages.md`](packages.md#the-context-pack)) runs in its build's
  slot and counts as that build.
- **Weekly share ≥ `USAGE_WEEKLY_DRAIN`** (90 %): **drain mode**. No new package, planner wave,
  health pass or fast-lane issue starts; work already started finishes its whole pipeline (the
  worker, the review, the fix, the fix-check, the merge) under the 5-hour caps. It ends when the
  weekly share drops below the threshold.
- **Weekly share ≥ `USAGE_WEEKLY_STOP`** (97 %): each running worker is nudged as at `USAGE_STOP`,
  so the hard weekly limit does not cut it off mid-step; a nudged worker that ends is `limited` and
  continues after the weekly reset (plus `USAGE_MARGIN`).

**A stale reading** counts as no reading: one older than `USAGE_MAX_AGE_MIN` (6 hours; `0`: no
limit), or older than the dispatcher's start (the modification time of `dispatch.pid`). In drain
mode nothing new starts, so no run would replace it: a reading of another account, or of before a
long pause, would hold the dispatcher for good. Unknown, nothing is throttled; the first run writes
a fresh reading within seconds. After switching the Claude account, restart the dispatcher.

`canccu-status` (its `usage:` line), the snapshot (`usage`) and the monitor's header show the
shares, the throttle state and the reading's age, for example `draining (weekly 92%) (12 min
old)`; a stale reading shows `usage unknown (last reading 7 h old)`.

## Usage-limit back-off

When a run ends in an error or a crash and its output says the account hit its limit ("usage
limit reached", "You've hit your limit", "5-hour limit · resets 11:30pm (UTC)", "weekly
limit", …): the issue stays managed, its phase becomes `limited`, and `~/.canccu/backoff`
stops every project until the reset time the message names plus 120 s, or for 30 minutes when it
names none. The reset is read as an epoch after a `|` ("Claude AI usage limit reached|<epoch>"),
else as a time of day with an optional zone ("resets 3pm (Europe/Helsinki)", "resets at 15:30").
A longer back-off already running is kept.
`canccu-status` shows "usage limit until <time>". No `needs-you`, no comment.

After the back-off a worker continues in a fresh session ([After the reset](#after-the-reset)), a
review or fix-check runs again at the same head, and an answerer or planner asks again (the round
does not count). Reviewers, fix-checks, answerers and planners always start a fresh session: the
engine never keeps their session id. A run that hits the limit again backs off again: never a
failure, never a new fix round.

After an early reset (a reset the account owner used, or a wrong reading), run canccu-resume --usage:
it clears the back-off and the usage reading of every project, and the next run reads the real usage.

## After the reset

By the reset the prompt cache of the stopped session has long expired, so resuming it would read
the whole old conversation again at full price. A `limited` worker therefore starts a **fresh**
session (never `--resume`) in the same worktree and branch, unless `RESUME_ON` names `limited`
(then it resumes with "Continue where you stopped", as before).

**The nudge** (the hook's text, added after each tool call while the `.nudge` file exists): stop
now, without running tests; commit the work in progress (a WIP commit is fine) and push the
branch; end with a handoff as the final message.

**The handoff**: the run's final message, at most 40 lines, in this order:

```
Done: what is finished
Left: what is not
Next step: the first thing to do
Decisions made: the choices so far
Test state: which tests pass or fail
Head: <sha> (the pushed commit)
```

The dispatcher keeps it (the run's final message, from `.last`) in
`~/.canccu/projects/<name>/handoffs/<K>.md`; nothing is written to the repo.

**The fresh session's prompt**: "the usage limit has reset", the handoff, then the follow-up
handoff of [`engine.md`](engine.md#follow-up-runs) with `git log origin/main..HEAD --oneline` and
`git diff --stat origin/main...HEAD`. A run cut off by the hard limit before any nudge (an error
saying the limit was hit) has no handoff: its fresh session gets the same commit log and diff stat
and is told to check `git status` for uncommitted work, with the task of the follow-up it was
cut off in (`handoffs/<K>.task`). The handoff file goes once the fresh run has started.

Its budget is what the unit's work budget (`BUDGET_WORK`, a package's scaled by size) has left
after the runs so far (state `used`), each part at least `BUDGET_RESUME`: a long build cut off by
the limit picks up with room to finish, not with a small follow-up budget.

The throttle and the back-off are per host: two hosts on one Claude account each read only their
own runs ([`../hosts.md`](../hosts.md)).

## Continuations

A worker that stops at its turn or time budget (`stopped: turn budget …`, `stopped: time budget
…`) while it makes progress continues on its own (#127): a big build can need several runs, and
a `needs-you` between each would wait for a person. Progress means its PR's head moved, the PR
left draft, or the unit's branch on origin moved, since the run started (state `run_head`,
`run_draft`, `run_branch_head`, read when it starts). Then the
unit goes to phase `continue` and the next resume (step 4 of the pass, under `CAP`) starts a fresh
session with the run's handoff: "this is continuation N of `CONTINUE_MAX`", the handoff, and "push
at least every 30 turns". Its budget: a run's turns and minutes afresh (the budget it stopped at
is per run) and only the USD the unit's work budget has left. A paused dispatcher (or
`PACE=pause`) holds it. The log says `#<n> stopped at its turn budget with progress (PR #<p> at
<sha>); continuation N of M`; the spend log marks the run with `cont=N`.

A continuation of a unit with no PR yet is told to open it (a draft is fine) before anything else;
from then on progress is measured on the PR. A package's prompt asks for a draft PR right after
its first pushed task, so a time-budget stop has a PR.

Otherwise `needs-you`, saying which: no PR and a branch that did not move, no new pushed commits on the PR, the
`CONTINUE_MAX` continuations used (`0`: never continue), the work budget's USD used, a cost-budget
stop, or a deep review's run. A checklist that advanced is not a signal. A run that finishes ends the chain (`cont` is cleared). The worker's
rules ask it, on a long task, to push at least every 30 turns and to end with a short handoff when
the budget nears.

## Pacing

A week's limit runs out early when the work spends it faster than the week goes by. With `PACE`
on (project config, open: `notify`, `cap` or `pause`; default `cap`; `off`: none) each pass compares the weekly
share of the newest reading with the share of the week gone since its weekly window started
(its reset minus 7 days, rounded): `gone = 100 × (now − (reset − 604800)) / 604800`. The project is
**ahead** when the weekly share is more than `PACE_MARGIN` points (10) above that. An unknown or
stale reading is never ahead: no limit, and an ahead state ends with it (below); a fresh reading
still ahead starts it again.

While ahead: `notify` limits nothing; `cap` holds the runs over all projects to `PACE_CAP` (1), as
the slow cap does; `pause` starts no new issue or package, as the weekly drain does; the resumes of
stopped runs (step 4: a `needs work`, an answer, a retry) and the fix runs of work already
started (a review's `changes`, red CI, a conflict merge) go on, so started work finishes. Pacing never writes `CAP` or `TOTAL_CAP`: it ends by itself once
the week catches up.

`pace` in the project's dir holds `since=<epoch>` and `mode=<PACE>` while ahead. Each transition
is logged once:

- `pace: weekly usage <w>% is <d> points ahead of the week (<g>% gone, PACE_MARGIN <m>); PACE=<mode>: <effect>`,
  the effect `notice only`, `at most <c> run(s) at once over all projects` or `nothing new starts`;
- `pace: PACE is now <mode> while <d> points ahead: <effect>` (`PACE` changed while ahead);
- `pace: back on pace (weekly <w>%, <g>% of the week gone); PACE=<mode> no longer limits runs`;
- `pace: the weekly reading is stale or unknown; PACE=<mode> limits nothing until a fresh one`.

`PACE=pause` also writes a `hold` line (class `info`) in the feed,
`pace: weekly usage <w>% is ahead of the week; nothing new starts until it is back on pace`, and
its `closed` line when it ends (or `PACE` changes from `pause`; `reading stale` when the reading
goes stale or unknown). The daily digest has a `**Pace:**` section while `PACE` is on:
`on pace` or `ahead by <d> points since <time> (PACE=<mode>)`, then `weekly <w>%, <g>% of the week
gone`.

