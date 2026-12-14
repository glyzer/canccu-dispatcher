<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Steps

Part of the reference; the index is [`README.md`](README.md). How a step's issues become
packages is in [`packages.md`](packages.md).

## The current step

A step is a milestone; its work issues are the ones that are neither an epic (`Type: epic`) nor a checkpoint (`Type: checkpoint`).
The **current step** is the first *pending* milestone in milestone order (the leading number of
its title): it has open work issues, or an open checkpoint, or its step is planning, running,
in its deep review, at its checkpoint, or needs the leader.
Earlier steps are done. A step whose milestone was closed is set to `done` once (log: `step
<title>: milestone closed, state set to done`), whatever its phase was, and a done step's leftover
phase never holds back the idle alarm ([`leader.md`](leader.md#the-feed)).
A milestone named "Parallel tracks" is a second current step whenever it is pending; its
checkpoint gates nothing else. Only current steps run packages. An empty step with an open
checkpoint is current and idle: later steps wait. An idle step with closed work issues and no
end passes yet is current until they have run, whether or not it has a checkpoint
issue (#278): its deep review never depends on one. A step with no state and only
a closed checkpoint issue is done.

**Cross-step blockers.** An open work issue of the current step blocked by an open issue of a
later step would stall it: the step's checkpoint gets `needs-you` with one comment per pair (`step
<title> waits on #x in step <title>`), so the leader can move the issue.

## Look-ahead

With `LOOKAHEAD_WAVES` above 0 (default 1) a wave that only waits does not stop the next one. A
wave is over once every unit of it is merged or waits only on an accept, CI or the gate (phases
`accept`, `check`, `merging`), and its milestone's next wave may be planned. The next numbered
milestone starts too, once nothing of the current one is left to build, no checkpoint issue of it
is open and the next one has a `ready` issue; the step field `ahead` names the step it passed, and
both stay current. A step with an open `checkpoint` issue is never passed.

At most `LOOKAHEAD_WAVES` waves wait behind the one being planned, counted per track (the main
track shares one count; a Parallel tracks step has its own). When a unit has waited on the
product owner for longer than its wave took to build (step fields `w<n>_start`, `w<n>_end`), no
further wave is planned past it, and the feed gets one `hold` line (`hold-lookahead`).

A step's deep review still waits for all of the step's own merges. When a later step has started
past it, the review reads up to the merge commit of the step's newest PR, and its prompt names the
step's PRs: other merges are out of scope. Conflicts with the later work go through the scripted
merge of main and the accept carry-over as before. `LOOKAHEAD_WAVES=0`: waves wait only as before
(an accept lets the wave end, CI and the gate do not), and one milestone at a time.

## Wave accept

What users see is accepted once per wave, or at the step's checkpoint
([`merging.md`](merging.md#the-wave-accept)). A step tag waits for it.

## Health checklist

The checklist (`HEALTH_CHECKLIST`) has no run or PR of its own: the step's deep review walks it
over the files the step changed (the diff from the step's start tag to main, else the files of the
step's merged PRs). Its items become one cleanup issue, `Step <title>: cleanup (health
checklist)`, labelled `ready` and non-blocking, in the next wave: the step's own milestone when the
review also files a polish issue, else the open milestone with the next higher number, else no
milestone (the fast lane). Nothing to clean: the report says `Health: nothing to do` and no issue
is filed. With `STEP_DEEP_REVIEW=0` the checklist is not walked. A `pkg-<m>-health` run started
before the upgrade finishes as it began. The planner runs once per wave start; inside a wave
(`WAVE_ROLLING=1`) it runs again only for an issue the last run was not given.

## Deep review and polish

With `STEP_DEEP_REVIEW=1` (the default), a step whose work issues are all closed gets a deep review before its
checkpoint: one worker run (`pkg-<m>-deep`, window `deep#<m>`, a fresh session on
`DEEP_REVIEW_MODEL`, else `REVIEW_MODEL`, else `MODEL`, at `DEEP_REVIEW_EFFORT` (`medium`, capped by `REVIEW_EFFORT_MAX`), budget
`BUDGET_DEEP_REVIEW`), charged to the step. The step's phase is `deep`: it stays current. The step field `deep` is `running`, `read`, `merged`, `closed` or `skipped` (a step finished before the upgrade that owes no deep review; `state.md`). The log
says `#pkg-<m>-deep started: the deep review of step <title>`. Its prompt names the base (the
tag matching `STEP_TAG` exactly, `{n}` as digits only, so no round tag, with the highest `{n}`
below the step's own number, since with parallel tracks a later step's tag can be newer; with none
below it, the step's merged PRs from `steps/<m>.packages`, since any other such tag is the step's
own or a later step's), the head it reads (`origin/main`'s sha, the step field `deep_head`), the
step's issues and its follow-up tickets (the `followups` key `step-<m>`, and the older `step-<m>-*`).

The run changes no file and opens no PR. Its final message is the report: the sections
Architecture, Security, Contracts, Test quality and Cleanup, then the finding block of contracts §8
ending in `Review verdict: pass|changes <deep_head>`. A message without that line: `needs-you`.
The dispatcher keeps the report in `steps/<m>.deep.md` (a round's in `steps/<m>.deep-r<r>.md`) and
posts it as a comment on the polish issue, else the step's follow-up issue, else the cleanup issue,
checkpoint or epic. Then it reads it with the review parsers (the package names `deep`,
`deep-r<r>` and `health` stay reserved):

- blocking items left: one issue in the step's milestone, labelled `ready`, titled
  `Step <title>: polish (deep review)`, with the items. Its first fix PR commits the report as
  `docs/reports/step-<n>-deep-review.md` (`<n>`: the leading number of the milestone's title, else
  the milestone number). The step goes back to `idle` and the planner plans it like any issue.
  Logged as `step <title>: the deep review found <b> blocking finding(s); polish issue #<i> filed`.
  A create that prints no link: the issue is the newest open one with that exact title; none found
  is logged (`the polish issue was filed but gh printed no link …`) and the summary says `none`;
- none: `step <title>: the deep review found nothing blocking; the checkpoint follows`.

A deep review started before the upgrade opens its report PR: it is reviewed and merged like any
other and read from `origin/main`; closed without merging, the checkpoint follows.

Once the step's work issues (the polish issue too) are closed again, the checkpoint follows.

## Checkpoint

After the deep review, the step's checkpoint issue (a `Type: checkpoint` line) gets `needs-you` and
one summary comment: the packages with their risk classes and PRs, the cleanup issue, the spend
against `STEP_BUDGET`, with `STEP_DEEP_REVIEW=1` the deep review
(`**Deep review:** PR #<pr>, <b> blocking (polish #<i> | none)`), the roadmap notes and follow-ups. The step stays current, so no package of
the next step starts, until you label the checkpoint `accepted` (the newest such label
event must be by `USER_LOGIN`, after the summary) or close it; the dispatcher then closes it and
the step is done. The fast lane runs on during the pause. A step without an open checkpoint
skips the pause. The step's epic closes once the step is done and its sub-issues are closed.

**New work at the checkpoint** (#243). An open work issue in the step while it waits (your "not
yet, polish these first") takes it back to `idle`: the checkpoint's `needs-you` goes and the
planner plans that work like any. Once it is closed, the checkpoint comes
again, with a fresh summary; the deep review is not redone. Logged: `step <title>: new open work
at its checkpoint (#a, #b); back to planning`.

**New work in a done step** (#440). An open `ready` work issue added to a step that is done
(Parallel tracks too) reopens it: `done_at` and the health pass go, the step is `idle` and the
planner plans the work like any. Logged, with an `info` feed line (`step-reopened`): `step <title>:
reopened for new work (#a, #b)`. Once that work is merged, the health pass and the checkpoint (if it
has one) come again, and the deep review reads only the new range, from the head the last one read.
Not `ready`: no stop and no planning; the issue waits under "Waiting for the product owner". Still a
stop: an open checkpoint, and a step whose tag (`STEP_TAG`) is on origin: the work waits under
`needs-you` with "use a new milestone".

**Step tag.** With `STEP_TAG` set (locked: a tag push can start a release workflow; the default
`step-{n}`, `{n}` as above), the checkpoint OK fetches, tags `origin/main`'s head and pushes the
tag with the project's own login, as a merge of main is pushed. An existing tag is never moved.
Logged: `step <title>: tagged <tag> at <sha7>`, `step <title>: tag <tag> exists already; not
moved`, or `step <title>: tagging <tag> failed (<why>); tag it by hand`. A value without `{n}`, or
no valid tag name after it (`git check-ref-format`): no tag, one warning.

## Cadence rounds

A long-running step can be checked while it runs. With `CADENCE_DAYS` above 0 (project config; default 14),
a step whose milestone description has the line `Cadence: on` (any case; the title keeps its
ordering number) starts a **round** every `CADENCE_DAYS` days, counted from the end of the last
round (step field `cadence_at`), else from the step's start, while the step runs or is idle with
work open. Logged: `step <title>: cadence round <r> starts (every <D> days)`. A round:

1. with `STEP_DEEP_REVIEW=1`, the deep review of the section above, from the head of the last
   round whose report merged (a round whose PR closed unmerged keeps its own base; else the step
   tag below the step's, else the step's PRs) to `origin/main`, then its polish
   issue until that is closed. Its prompt says the step's work goes on: only merged work is
   reviewed, and open issues are no finding. A round whose PR closed unmerged goes on to its
   summary, which says `closed without merging`. Each round has its own branch `pkg-<m>-deep-r<r>` and report
   `docs/reports/step-<n>-r<r>-deep-review.md`, so its PR adds only its own report (the step's
   end keeps `pkg-<m>-deep` and `step-<n>-deep-review.md`);
2. the round's summary on the step's open checkpoint, with `needs-you` and a `checkpoint` line in
   the feed;
3. `accepted` by `USER_LOGIN` after the summary ends it: the label and `needs-you` go, the
   checkpoint stays open, the comment `Cadence round <r> OK.`, the tag `<STEP_TAG name>-r<r>`
   when `STEP_TAG` is set, `cadence_at` now; logged `step <title>: cadence round <r> OK`. Closing
   the checkpoint ends the round too, and no further round starts until one is open. A
   checkpoint that is gone (its label removed, the issue transferred or deleted) ends the round
   as a close does, with one warning: `step <title>: cadence round <r>'s checkpoint #<c> is gone;
   the round ends`. The open checkpoints are read on their own (up to 500), apart from the
   newest 200 closed ones, so an old open checkpoint is never taken as gone.

The step's waves go on during a round; a round has no health pass. A round due while the step has
no open checkpoint is skipped (one warning) and starts once one is open. Once every work issue is
closed no round starts; one in progress ends first (also once `CADENCE_DAYS` is 0 or the
`Cadence: on` line is gone), then the step ends like any step (deep
review, health pass, checkpoint). Step fields: `round`, `round_phase` (`deep`, `read`, `polish`,
`checkpoint`), `round_head`, `round_from` (the head of the last round whose report merged: the next round reads from it), `round_pr`, `round_blocking`, `round_polish`, `round_cp`,
`round_cp_at`, `cadence_at`.

## Stops

What the dispatcher does not handle on its own stops the step: a done step's checkpoint
reopened, new open work in a done step whose tag (`STEP_TAG`) is on origin, or its epic closed
while it runs (see "New work in a done step"). Nothing of the step
starts; its checkpoint gets `needs-you` and one comment with what it found. The
step goes on by itself once the leader sorted it out (closed or moved the issue, closed the
checkpoint, reopened the epic).

A step with no open epic or checkpoint has nothing to label. A stop, or a wait on a later step's
issue, then writes one `needs-you` feed ask for the product owner, settled once it is resolved.
`canccu-status` lists everything such a step waits on a person for (a stop, its plan, the wait,
the step budget) under `needs you:`.

A finished package's issue that is open again (reopened, or left open by its merged PR) does not
stop the step. To build it again, give it `ready` (and remove `needs-you`): the planner plans it
in the next wave like any other issue of the step. Without `ready` it waits for you.

## Where a step asks

A step asks for you (a stop, an invalid plan, a failed intake run, a wait on a later step, the
step budget) on its open checkpoint: `needs-you` and a comment. With no open checkpoint it is a
`needs-you` feed ask for the product owner with the milestone's URL; after a plan failure it names
`canccu-dispatcher plan --project <p> <m>`, which plans again. The epic is never labelled or
commented for an ask: it holds the sub-issues and the plan comment. A `needs-you` an earlier
release put on a current step's epic is removed once, and the ask is made again as above.

## Notes

`Follow-up:` and `Roadmap note:` lines of the step's package PRs are kept once per text in
`steps/<m>.notes`, and listed in the digest, the checkpoint summary, the snapshot and
`canccu-status`. The dispatcher never creates issues from them: the leader does, with you. Put
follow-ups and review leftovers in the step's milestone, not the fast lane: the planner then
bundles them with the step's other issues of their area, where each one alone would pay a
package's review, CI, accept and merge.

## Step budget

`STEP_BUDGET` (USD) covers the exact costs (`workers/spend.log`) of the step's planner, package,
review, fix-check, answerer and health runs since the step became current. Runs without a
reported cost (stopped at a budget, stalled or crashed) are counted apart. At the limit no new
worker, resume or answer of the step starts (running ones finish; a fix run after a `changes`
verdict is a resume and waits too), and the checkpoint gets `needs-you` once (a step that has ended
gets none). Reviews, fix-checks and
merges of the step's open PRs go on, so the work already paid for is not left unreviewed. Raising
`STEP_BUDGET` clears it on the next pass, without a restart. The fast lane is not charged.
