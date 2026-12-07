<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Work packages

Part of the reference; the index is [`README.md`](README.md). A step's lifecycle (the current
step, the health pass, the checkpoint, the budget) is in [`steps.md`](steps.md).

## Work packages per step

Each roadmap step is a GitHub milestone. Its issues run as **work packages**: a planner bundles
the step's ready issues, each package runs through the pipeline as one unit (one worker, one PR,
one review, one fix, one fix-check, the merge), its accept follows its risk class, and the step
ends with a health pass and a checkpoint pause. An issue with no milestone, or labelled `fast`,
runs alone in the **fast lane**: one issue, one PR, any time, in any step.

### Units

The pipeline runs on a unit key K: `<n>` for an issue (the fast lane, and a package of one),
`pkg-<m>-<name>` for a package of several issues, `pkg-<m>-health` for the health pass (m: the
milestone number). A package's labels, comments and your answers live on its **lead issue** (its
first open issue; for the health pass, the step's epic, else its checkpoint); every issue of the
package carries `in-progress`. A package of several issues runs in `worktrees/<repo>/<K>` with
its session kept for a follow-up that `RESUME_ON` resumes; a package of one runs as its issue.

### The planner

It starts when the step has issues to plan and no plan, when a wave is over (or rolls on:
`WAVE_ROLLING`, below), or when new ready issues joined an idle step. **The dispatcher alone decides which issues are eligible**: open, in
the step's milestone, `ready`, not `epic`, `checkpoint`, `fast`, `in-progress` or `needs-you`,
not managed, in no package, with no open blocker. It hands the planner exactly those numbers,
with the earlier waves' packages (the running ones with their `areas`) and the leader's comments on
the epic.

A ready issue that joins the step while a wave runs is not added to that wave (#236): a wave is
planned as a whole, and the next one takes it. Until then `canccu-status`, the brief and the
monitor list it as `waiting for the next wave of step <n> (label fast to run it now)`; the `fast`
label runs it alone in the fast lane at once.

The planner is a fresh session (window `plan#<m>`, `--untrusted`, `PLAN_MODEL`, `BUDGET_PLAN`)
in a fresh worktree at `origin/main`. It gets no directory the dispatcher reads: its plan is its
final message, which the dispatcher parses as JSON, validates (`lib/canccu-plan.jq`) and writes
itself to `steps/<m>.plan-<w>.json` (a rejected plan is kept as `….rejected.json` for the leader).
The dispatcher never follows a link or reads a path the planner chose.

The plan:

```json
{"schema": 1, "step": 12, "wave": 1,
 "packages": [{"name": "auth", "issues": [41, 42], "risk": "high",
               "risk_reason": "sign-in", "areas": ["src/auth/"], "depends_on": []}]}
```

Its rules: issues that touch the same files go in one package; high-risk issues
(`HIGH_RISK_TEXT`) are kept apart from normal and low ones, and the high-risk issues of one area
go together in one package (not one package per issue: every package pays a review, CI, an
accept and a merge); about `PACKAGE_LINES` changed lines at most per package (and at least
`PACKAGE_MIN_ISSUES` issues where they fit, three by default); with `PACKAGE_HOLD_SMALL=1`, a
lone small leftover (under about 300 lines) that fits no package of the wave is left out while an
earlier package of its area runs or other issues of its area wait, so it joins a later package;
never split or create issues; the rules' `PLANNER_EXTRA`. With `BUDGET_LINES` above 0 the planner
also gives each package `"lines"`, its estimate of the changed lines (optional; a whole number of
1 or more). The check: valid JSON and schema, the right step and wave,
names `[a-z0-9-]` of at most 30 characters, unique, not `health`, not used earlier in the step;
every issue at most once and only handed issues that are still eligible; a risk class with a
reason; known dependencies, none on itself, no cycle. A new package whose `areas` overlap a
running package's and that does not depend on it is no error: the dispatcher adds the dependency
and says so in the plan's `notes` and the log (`wave <w>: <x> overlaps running <r> in <area>;
depends on it now`). A planned issue whose blockers cannot be read (a `gh` error) holds the plan:
it is checked again next pass, never handed to the leader. Issues the plan leaves out join the
next wave. The first invalid plan of a wave (or a final message that is not JSON) goes back to
the planner once, with its plan and the errors (kept as `steps/<m>.plan-<w>.rejected.json`); a
second, or none at all: the step goes to `needs-you` (its epic is labelled with the reason);
removing the label plans again. With no epic or checkpoint to label, the product owner gets a
feed ask (kind `needs-you`, the milestone's URL) naming `canccu-dispatcher plan --project <p> <m>`,
which plans again ([`lead-tools.md`](lead-tools.md#plan)). The plan is shown in one comment on the epic, edited
in place each wave, and in the snapshot and `canccu-status`.

### Package runs

A package whose dependencies are all merged starts while a slot is free, in plan order, after
the fast lane (`CAP` counts packages, one run each). Every issue is checked again right before
the start: a package with an issue that is no longer eligible is `refused`. An issue whose
blockers could not be read (a failed GitHub read) is no refusal: its package is `blocked`, its
issues stay held, and no planner starts from that pass. Branch
`pkg-<m>-<name>` (a package of one keeps `<n>-<slug>`). A contract-first PR is on the branch
plus `-contract`, for a package and a single issue alike; once it merged, a draft whose report said `Package work: done` is marked ready by script, with no run ([`merging.md`](merging.md#contract-prs)). Its budget is the issue's times its issue
count, capped by `BUDGET_PACKAGE_MAX`; with `BUDGET_LINES=<N>` above 0, times its planned `lines`
over N (rounded up; kept as `plan_lines` in its state) when that is more: the work, resume and
review budgets alike. A missing or invalid `lines` means the issue count. The worker may use subagents for the package's issues, but
none of their review steps. The PR has a `Closes #<n>` line per issue, `Package:` and `Risk:`
lines, and must close exactly the package's issues (else manual). The reviewer reads every
linked issue and writes `Risk:` before its verdict. A package is finished when all its issues
are closed: one line goes to `steps/<m>.packages`.

### The context pack

An experiment, off by default (#333). With `CONTEXT_PACK_MODEL` set, a package's first build
starts with a short run on that model (budget `BUDGET_PACK`, `30 1 15`) in the same window and
slot: it reads the issues, the package's plan, `AGENTS.md`, `CLAUDE.md` and the code they touch,
and writes `.canccu/context.md` in the worktree: the files to touch and their key functions, the
helpers and tests to reuse, the contract excerpts, the checks to run. `.canccu/` is in the
clone's `info/exclude`, so the build never commits it. The build prompt says ``Read
`.canccu/context.md` before exploring``. The pack has its own session and its own spend.log line,
type `pack`. It runs once per package: a resume, a fix or a merge run never reruns it. A pack that
fails, stops at its budget or writes no file is logged (`dispatch.log` and the run's log) and the
build starts without it.

### Risk classes

`low`, `normal` or `high`: the highest of the plan's, the PR's `Risk:` line and the reviewer's
(the full review's still counts after the fix-check). `high` makes the PR manual (`manual: risk
high (<source>)`) and the review high effort; a `low` or `normal` package is reviewed at
medium effort ([`reviews.md`](reviews.md)); the other manual rules apply as always
([`merging.md`](merging.md)).

### Waves

A wave is over when every package of its plan is merged, closed, refused, waiting for your accept
or `needs-you`, or blocked behind one; then the planner plans what is left. Issues that join the
step mid-wave wait for the next wave.

**A waiting package holds only its dependants**: one that waits for an accept or `needs-you`
blocks the packages that `depends_on` it, never the rest of the step. The issues of the plan's
*live* packages (running, waiting, could start, or blocked only behind live ones) are held: no
planner gets them. The next wave's plan **carries** the last wave's live packages (with
`carried_from`; the plan comment shows "(from wave N)"), so a later accept merges the package and
its dependants start then. A package blocked behind a closed, refused or unknown one is not live:
its issues go back to the next planner. The health pass and the checkpoint still wait for every
package.

**Rolling waves** (`WAVE_ROLLING=1`; off by default): the next wave is planned while this one's
packages still run, as soon as none of them waits to start (a blocked one is fine) and a run slot
is free under `CAP`. The log says `step <title>: wave <w> rolls on; planning the next one`, and
the planner starts as for a wave that is over; its plan carries the running packages as above.

**The overlap rule**: a new package (one the plan does not carry) whose `areas` entry equals a
running package's (running, waiting for an accept or `needs-you`), or is a path prefix of it or
the other way round (`lib/a` holds `lib/a/b.sh`, not `lib/ab`), must name that package in
`depends_on`. The planner is told so, and the dispatcher checks it itself: a plan that breaks it
is invalid (`<name> overlaps running <name> in <path>`), like any other. Areas are compared as
paths only, never by the files a change touches.
