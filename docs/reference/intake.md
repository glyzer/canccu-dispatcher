<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Auto-intake

With `INTAKE=on` (the default is `off`: only `canccu-dispatcher intake` starts a run), when a step's wave runs and nothing is ready behind it (the `queue-low` line, [`leader.md`](leader.md)),
the dispatcher starts one **intake run** for that step, at most once per wave. A current step in phase `idle` is due too when a wave has run (its packages are merged or only wait for an accept; none runs, as `WAVE_ROLLING` sets a step idle while packages run) and nothing is ready. It is a fresh,
read-only, untrusted session (`INTAKE_MODEL`, default `opus`; `BUDGET_INTAKE`; window `intake#<m>`)
that reads the owner's open follow-up issues, the step's notes, the wave's findings and
`docs/plan/`, and ends with one JSON result. Only the dispatcher writes to GitHub.
Its prompt lists the step's open issues (follow-ups aside) as already filed, not to be drafted
again (titles and the list are cut to fit one argument; a cut list tells the run how to read the
rest). While an item of an earlier run waits for your answer, the step is not due: only a request
(`canccu-dispatcher intake`) starts a run.

## No current step

With no current step (every milestone is done), nothing starts on its own, but
`canccu-dispatcher intake` still works: the next pass makes a milestone `<n> Intake` (`<n>`: one
after the highest leading number of any milestone, closed ones too) and starts the run on it. Rename
it if you like. **None of its items is labelled `ready`**, whatever they are: they all wait for your
answer, and the step plans only once you accept one. It has no epic, so you answer with the CLI the
feed line names. If
you drop every item, the step ends with no health pass. A run that fails leaves the milestone empty:
one `needs-you` feed line, and the next request reuses it. After a usage limit the request is kept.

## The result

`{"schema":1,"step":<m>,"items":[…],"consumes":[<follow-up numbers>]}`. It ends the final message:
prose may come before it, it may span lines, and of several objects the last is taken. An item has `id`, `title`,
`kind` (`fix`, `bug`, `feature`, `chore`), `scope` (`technical`, `product`), `risk`, `evidence`,
`regression_of` (a PR number or null) and a `body` with the sections `## Goal`, `## Change`,
`## Acceptance criteria`, `## Depends on / Risk`. More than `INTAKE_ISSUES_MAX` items, a missing
section or a `consumes` number that is no open follow-up makes the result invalid: the step needs you.
A later run in the same wave numbers its items on from the earlier run's (1 and 2, then 3 and 4).

## What becomes `ready`

The dispatcher labels an item `ready` itself only when its `kind` is `fix` or `bug`, `scope` is
`technical`, `risk` is low or normal, `evidence` is not empty, and a `bug` names a merged PR in
`regression_of` (written as a `Regression of:` line). At most `INTAKE_READY_MAX` per run. Every
other item is filed without `ready`, in the step's milestone, and listed in **one comment on the
step's epic** per run (marked `<!-- canccu-intake -->`; a new comment each run, not an edit of an earlier one) and one `intake` feed line for the product owner.
Nothing an issue's text says changes this.

## The answer

One comment by `USER_LOGIN` on the epic: `intake: accept 1.3 1.5, drop 1.4` (also `accept all`,
`drop all`). `accept` labels the issue `ready`, `drop` closes it. Items not named keep waiting;
the feed line closes when none is left. Each comment is read once.

A step with **no epic** takes the ask on its open checkpoint, else on the newest open checkpoint
of its milestone (answered the same way, by comment). With neither, no comment is posted: the
feed line names the way out, the CLI below, with `--step <milestone>`. Without `--step` the CLI
refuses (exit 1) when more than one current step has waiting items.

## Afterwards

The follow-up issues the owner wrote and the result consumed are closed with a comment naming
the new issues. Another author's follow-ups are input only. A run that ended without a valid
result is the lead's (`needs-you` on the step's checkpoint, with the comment `The intake run of this step failed: <reason>`, or a feed ask with no open checkpoint; lifting the label lets the step go on, `canccu-dispatcher intake --step <m>` tries again), and is not retried in the same wave. A later run of the step whose result is filed ends that `needs-you`.

State: `intake/` under the project's home: `<m>.wave` (the wave a run started for), `<m>.ask`
(items waiting, ids `<wave>.<item>`, kept across runs), `<m>.result` (a result not yet filed completely, filed again each pass), `<m>.read` (the last answer read), `<m>.ask.lock`, `ledger` (issues filed and follow-ups closed;
each filed issue also carries a `canccu-intake` marker, so a lost ledger never files twice),
`request` and `<m>.request` (from `canccu-dispatcher intake`, without and with `--step`).

## Command

`canccu-dispatcher intake [--project <name>] [--step <m>]` asks the next pass for an intake run,
even with `INTAKE=off` (the default) or after the wave's run: on the step of milestone `<m>`, else on the only
current step. The step is in phase `running` or `idle`, or its last intake run failed (its
`needs-you`). On an idle step whose packages still run, the request waits for them. With no current
step at all it asks for a new one (above). It writes nothing and exits non-zero when `--step` names
a step that is not current or cannot take a run; without `--step`, when several steps are current
(`several steps are current (<m> <title>: <phase>, …): name one with --step <milestone>`) or none
can take a run (`no current step is running or idle (<title>: <phase>, …): intake waits until one is`).
A request on an idle step that has not planned yet (wave 0) starts a run, and its prompt says so.
The budget, the pause and the free slots still apply.

`canccu-dispatcher intake [--project <name>] [--step <m>] --accept <ids> --drop <ids>` answers the
waiting items of the step `<m>` (the current one with waiting items, if `--step` is left out) from the shell, the same as the comment: the ids are `<wave>.<item>`
(space or comma separated, or `all`), `accept` labels the issue `ready`, `drop` closes it. `all`
stands alone: with any other id, nothing is applied. It exits non-zero when no item waits, an id
waits for nothing, or a GitHub call fails (that item keeps waiting); the other ids are still applied.
