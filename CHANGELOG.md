<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Changelog

Every release of canccu-dispatcher, newest first. The version is in `VERSION`;
`canccu-dispatcher --version` prints it.

## Unreleased

## [1.2.0] — 2026-12-15

Release 1.2.0: the VM-friction work since 1.1.3, so hosts run a tagged build.

**Upgrade:**

- The usual upgrade ([`docs/upgrading.md`](docs/upgrading.md)): `./install.sh`, then restart the
  dispatcher and the monitor.
- Removed keys: `CONTEXT_PACK_MODEL`, `BUDGET_PACK` and `REVIEW_BRAKE`. `canccu-dispatcher doctor`
  warns while a config still sets one.
- New defaults: `INTAKE=off` and `DIGEST=off`. Set them `on` to keep the old behaviour.
- The review brake is now a manual switch only: `canccu-dispatcher brake on|off`.
- See [upgrading 1.1 → 1.2](docs/upgrading.md#11--12).

**Fixed:**

- A plan naming an issue the planner was not given no longer rejects the valid packages with it:
  the issue is left out and logged. `wave <w> is over` now says why a package never started (#583).
- A high-risk fast-lane issue no longer merges by itself: every unit with risk `high` (from an
  issue, the PR or the review) waits for the accept, unless `LEADER_ACCEPTS_HIGH_RISK=1` (#581).
- A stray claim label's log line no longer lands in the claim list's JSON, and `canccu-init`
  prints it (#585).
- A round started by a queued comment no longer chains into more: one per PR until you answer,
  say `needs work` or OK a plan (#598).

**Added:**

- `canccu-dispatcher ack <n> [--until <m>] [--why <text>]` and `ack --clear <n>`: an acknowledged
  unit posts no comment and writes no feed line for the same cause; a closed issue's unit or PR
  gets no stall or idle line, and the open ones settle (#564).
- Every merged unit writes one `merged` info line to the feed (owner `leader` with `LEADER=on`,
  else `po`), so `canccu-dispatcher wait --owner leader|po` delivers each merge (#565).
- A config file that still sets a removed key gets one warning: in `canccu-dispatcher doctor`
  (never a failure) and once in the dispatcher's log (#567).

- `DIGEST` (default `off`): the daily digest is written, posted and sent only with `DIGEST=on`;
  the doctor warns when `DIGEST_ISSUE` or `NOTIFY_DIGEST_HOUR` is set without it (#570).
- `canccu-dispatcher brake on [--why <text>]` and `brake off` (the same as `release`) (#571).
- A finding classed `regression` (behaviour that works on main breaks with the PR) blocks with
  its `Evidence:` line wherever the reviewer lists it, `Non-blocking:` included (#566).

**Removed:**

- The context pack and its keys `CONTEXT_PACK_MODEL` and `BUDGET_PACK` (#567,
  [upgrading](docs/upgrading.md#11--12)).
- The step notes store (`steps/<m>.notes`) and every place that listed it: the digest, the
  checkpoint summary, `canccu-status`, the snapshot (`steps[].notes` is now empty), the idle line
  and the intake prompt. `Follow-up:` and `Roadmap note:` lines stay on the PR; files already on
  disk are left (#572).
- The monitor's reading of the step notes, empty since #572 (#597).
- The review brake's automatic triggers and `REVIEW_BRAKE` (#571). A red review set writes a
  `review-set-red` feed line; a brake that is on stays on until released.

**Changed:**

- `INTAKE` is `off` by default: intake no longer runs by itself. `INTAKE=on` keeps it (#569).
- The daily digest is off by default. `DIGEST=on` keeps it (#570).
- A comment you post while a run is alive is no longer dropped with a "post it again": the unit's
  next run gets it, and where the unit would stop with a question or unfinished work, or wait for
  your accept, a needs-work round starts instead while a fix run is left (#562). It is round text
  only, never an accept, a plan's OK or a verdict. A run holds your login, so its own comments are
  taken this way too. The `live-comment` feed kind is gone.
- Before the `PR is still a draft` needs-you, the PR is read live: one the worker marked ready since
  the pass started goes on at once, and one still a draft less than 120 s after its run ended waits
  a pass (#563).
- A PR the merge queue drops for failed checks goes back into the queue once per head, without a
  `needs-you`, when every failed job of its merge group is a known flaky check or the red is not
  the PR's (#561). Anything else is `needs-you` as before.
- A red CI head's whole workflow is rerun before any fix run, no longer only its failed jobs: a
  job fed by a job that was not rerun stayed red (#560). This costs more CI minutes.
- A known flaky check never costs a fix run (#560): when every failed check is one, the head gets a
  second whole rerun, then `needs-you`. Known: `CI_FLAKY_CHECKS` (new, default empty) matches its
  name, or it turned green on a rerun at least twice in 14 days (the new `flakes.log`).
- A step asks (`needs-you`) on its open checkpoint, else as a feed ask, never on its epic (#568).
  A `needs-you` an earlier release put on a current step's epic is removed once and the ask is
  made again.

## [1.1.3] — 2026-12-13

Release 1.1.3: the intake fixes since 1.1.2, so hosts run a tagged build. A request can name its
step, and the idle alarm says why ready work does not start.

**Upgrade:**

- The usual upgrade ([`docs/upgrading.md`](docs/upgrading.md)). No new settings, and the state
  format stays `6`: no migration.
- `NOTIFY_KINDS` includes `intake` by default since 1.1.2. A host that sets its own `NOTIFY_KINDS`
  adds `intake` to it to get the intake ask pushed.
- `canccu-dispatcher intake` with no current step opens a new milestone (since 1.1.2).
- Going back to 1.1.2: run `canccu-dispatcher rollback` in
  [the sequence](docs/upgrading.md#going-back); the state needs no change. A step set to `done`
  stays done, and a `--step` request no run has started for is ignored: ask again.

**New:**

- `canccu-dispatcher intake --step <milestone>` asks for a run on that step, also on one whose last
  intake run failed (#547). Without `--step`, several current steps are refused and named. A
  result that is filed ends the failed run's `needs-you`.
- `ready` work not started for `IDLE_ALARM_MIN` minutes with no run writes one `ready-stall` feed
  line, which says why (#556, [`docs/reference/lead-tools.md`](docs/reference/lead-tools.md)).

**Fixed:**

- The default of `BUDGET_INTAKE` is now `120 10 30` (turns, USD, minutes), up from `60 10 30`:
  intake runs were cut off at 60 turns, with money and time to spare, and left no result (#546).
  A host that sets its own `BUDGET_INTAKE` keeps its value.
- A queue-low intake run no longer drafts again what waits for your answer: the step is not due
  while an item of an earlier run waits, and the run is told the step's open issues (#542). An item
  you close or label `ready` by hand still counts as waiting until you answer it with `--accept`
  or `--drop`.
- A second intake run in the same wave files its own items: their ids continue after those already
  used (#525).
- `canccu-dispatcher intake --accept`/`--drop` exits 1 and names every id it could not apply, also
  after a failed GitHub call, and refuses `all` together with other ids. An answer given while a
  dispatch pass files items no longer brings answered items back (#526).
- An intake result over several lines after a line of prose is read whole (#527).
- An intake request on an idle step waits while its packages still run. The `needs-you` ask of a
  failed run on a step with no epic names the commands that fit, and a stray claim label is logged
  once per process (#529).
- An intake run shows as `intake: <step>` in `canccu-status`, the digest, run alerts and the
  snapshot, no longer under "other runs", and causes no `jq` errors (#545).
- The idle alarm is no longer silenced by a done step or a closed milestone, and a step whose
  milestone was closed is set to `done` (#556).

## [1.1.2] — 2026-12-12

Release 1.1.2: the step 17 work since 1.1.1. Intake can open a new step, with fixes to intake,
notifications and the look-ahead gate.

**Upgrade:**

- The usual upgrade ([`docs/upgrading.md`](docs/upgrading.md)). No new settings, and the state
  format stays `6`: no migration.
- `NOTIFY_KINDS` now includes `intake` by default (#499). A host that sets its own `NOTIFY_KINDS`
  adds `intake` to it to get the intake ask pushed.
- `canccu-dispatcher intake` with no current step now opens a new milestone (#502).
- Going back to 1.1.1: run `canccu-dispatcher rollback` in
  [the sequence](docs/upgrading.md#going-back); the state needs no change. Milestones and issues
  intake opened stay: close by hand those you do not want.

**New:**

- `canccu-dispatcher intake` with no current step no longer refuses: it opens a milestone
  `<n> Intake` for the run (#502). None of its items is `ready`: they all wait for your accept,
  and the step plans only after you accept one. Only the command does this; `queue low` still
  starts runs on current steps only.

**Fixed:**

- A failed intake run asks with its own text, not the planner's `plan again` (#497).
- `canccu-dispatcher intake` refuses when the current step is neither running nor idle, and an
  idle step is not due for intake while packages of its plan still run. A run on a step that has
  not planned yet says so in its prompt (#497).
- An intake result with a line of prose before the JSON is read, not sent to `needs-you` (#516).
- `LOOKAHEAD_WAVES` counts per track: the main track's waiting waves never hold back a Parallel
  tracks step. A unit whose step is no longer current keeps its track (#498).
- A continued run of a single issue is told to mark its PR ready even when its handoff has those
  words, and a stray claim label is no longer ignored without a log line (#498).
- Docs: the labels moved to [`docs/reference/labels.md`](docs/reference/labels.md), the command
  table has the `intake` command, and the plan's contract lists the intake settings (#499, #503).

## [1.1.1] — 2026-12-12

Release 1.1.1: the intake fixes since 1.1.0, so a tagged build has a working intake.

**Upgrade:**

- The usual upgrade ([`docs/upgrading.md`](docs/upgrading.md)). No new settings, and the state
  format stays `5`: no migration.
- A new answer command for an intake ask: `canccu-dispatcher intake --step <milestone> --accept
  <ids> --drop <ids>` (#505). Nothing to change in a project that answers in the epic's comment.
- Going back to 1.1.0: run `canccu-dispatcher rollback` in
  [the sequence](docs/upgrading.md#going-back); the state needs no change.

**Fixed:**

- Intake runs on an idle step once a wave has run, and the `intake` command is loaded (#491).
  With no current step it prints `no current step in project <p>` and exits 1.
- The intake prompt carries the step's milestone number as `step`, and the error for a wrong
  `step` names both numbers (#493).
- Intake result checks: a repeated item id is one error per id, and the intake worktree is
  removed once the run ends (#496). The scenario reset checks are stricter (#500).
- The CI workflow files are checked to parse, the fake `gh` in the CI-report tests stops
  instead of looping, and the CI texts say what they do (#501).

**New:**

- A step with no epic or checkpoint can be answered (#505): its intake ask goes to the owner as
  a feed line that names the step, and `canccu-dispatcher intake --step <milestone> --accept
  <ids> --drop <ids>` answers the waiting items of that step. Without `--step` it answers the
  only current step with waiting items, and exits 1 when more than one waits.

## [1.1.0] — 2026-12-11

Release 1.1: steps 13 to 16 (gate and stop fixes, follow-up cleanup, steps and merging fixes,
autonomy and waves) and the Parallel tracks step.

**Upgrade:**

- **Four labels** (#435): `ready`, `needs-you`, `accepted`, `security`. `in-progress`,
  `awaiting-accept`, `follow-up` and `dispatcher-claim` are state; `plan-ok` and `checkpoint-ok`
  are `accepted`; `manual-accept` is an `Accept: po` body line; `epic` and `checkpoint` are
  `Type:` lines; `blocked` is a `Blocked by: #n` line; `needs-work` is a `needs work` comment; the
  fast lane is no milestone. Old labels are read for this one release and never written. Upgrade
  every host first, then run `canccu-dispatcher migrate-labels`
  ([`docs/upgrading.md`](docs/upgrading.md#the-old-labels)).
- **The review gate's event policy.** `review-gate` runs on `pull_request_target` (#410), so its
  workflow file, like its script, is never the PR's copy. On a public repo `canccu-init` sets the
  Actions event policy for that workflow (`pull_request_target`, `issue_comment`, `merge_group`),
  or prints the command for an admin; `canccu-init --check` fails when it is missing. Copy
  `.github/workflows/review-gate.yml` and `.github/scripts/review-gate` from
  `templates/repo/.github/` again to get the new gate in your repo. The PR that makes the change
  gets no `review-gate` check: merge it with a ruleset bypass. A PR already open gets its first
  run of the new gate on its next push or body edit.
- New settings and changed defaults (a key you left commented out takes the new default):
  - `VISIBLE_ACCEPT` (new, default `wave`, locked, #433): a step's user-visible PRs merge without
    a per-PR accept and are listed in one `ask wave-accept`; `VISIBLE_ACCEPT=pr` keeps the 1.0
    rules.
  - `NOTIFY_KINDS` now defaults to `accept plan question needs-you checkpoint step-done
    wave-accept queue-empty`: add `wave-accept` and `queue-empty` to a value you set yourself.
  - `IDLE_ALARM_MIN` (default `60`, #430): minutes without a move before an `idle` or
    `queue-empty` line.
  - `LOOKAHEAD_WAVES` (default `1`, locked, #434): `0` keeps the old waits.
  - `REVIEW_BRAKE` (default `auto`, locked, #451): `off` never lets the escaped-defect trigger
    engage the review brake.
  - `INTAKE` (default `on`), `INTAKE_MODEL` (`opus`), `BUDGET_INTAKE` (`60 10 30`),
    `INTAKE_READY_MAX` (`5`) and `INTAKE_ISSUES_MAX` (`8`) (#471): `INTAKE=off` keeps the intake
    run to `canccu-dispatcher intake`.
  - `LEADER_MODEL` (empty: the account's default): both host profiles set `claude-sonnet-5-5`;
    `hosts/max.conf` also sets `MERGE_MODEL=claude-sonnet-5-5`. A host that sets its own keeps it.
  - `BUDGET_HEALTH`, `HEALTH_MODEL` and `HEALTH_EFFORT` are deprecated (#431).
  - `CANCCU_AFFECTED_MAX` (default `12`, an environment variable, #459): the most test files
    `tests/run --pr` adds to the short set on a pull request.
- The state format stays `5`: no migration.
- Going back to 1.0.0: run `canccu-dispatcher rollback` in
  [the sequence](docs/upgrading.md#going-back); the state needs no change. 1.0.0 reads only the
  old labels, so add back by hand the ones `migrate-labels` removed (keep its list), and it
  ignores the new keys.

**New:**

- What users see is accepted once per wave (#433): a step's user-visible PRs are listed in one
  `ask wave-accept`, answered with `canccu-ship --wave` or the checkpoint's `accepted` label; no
  step tag is made before. `hosts/` and extra `Closes` lines become leader accepts.
- The next wave builds while the current one waits on accepts, CI or the gate, in the same
  milestone or the next one (#434). A step with an open checkpoint is never passed.
- An idle project says so (#430): a `queue-empty` feed line when nothing runs, is ready or waits
  on anyone for `IDLE_ALARM_MIN`, a `queue low` line when a step's wave has nothing ready behind
  it, an `idle` line for a unit nobody is asked about, and `idle since` in `canccu-status`.
- Auto-intake (#471, [`docs/reference/intake.md`](docs/reference/intake.md)): on `queue low`, one
  read-only intake run drafts the next issues. Only low-risk technical fixes with evidence become
  `ready`; the rest are filed and listed in one comment on the step's epic and one `intake` line.
- Less work per step (#431). The health pass (`pkg-<m>-health`, its PR and review) and the review
  of the deep review's report PR are gone. The report is an issue comment, the deep review walks
  the health checklist and its items become one cleanup issue in the next wave. With
  `STEP_DEEP_REVIEW=0` the checklist is not walked. With `WAVE_ROLLING=1` the planner runs again
  inside a wave only for issues added since its last run.
- A done step with new `ready` work reopens itself instead of stopping (#440): it plans the work,
  and its deep review covers only the new range. A step with its tag pushed still stops
  (`needs-you`: use a new milestone); not-ready work is no stop.
- A budget stop with pushed commits but no PR counts as progress (#442): the unit's branch moving
  on origin continues the run, told to open the PR (draft is fine) first; a package's prompt asks
  for a draft PR after its first pushed task. A branch that did not move is still `needs-you`.
- The review brake counts recurring findings as no escaped defect (#451, #468): a `Recurring
  finding:` issue with a `Regression of:` line is not counted; a 0.00 baseline engages the brake
  from 2 escaped defects, not 1. `canccu-dispatcher regressions` lists what it counts.
- A step's needs-you with no epic or checkpoint reaches the owner: a feed ask, and a
  `needs you:` line in `canccu-status` (#401, #409). A red main files one issue (#469, #484).
- A merged `Part <n> of #<issue>` PR with `Refs #<issue>` queues the issue again (`ready`) instead
  of `needs-you`; the feed gets a `part-merged` line (#318).
- Cost report (#390): `canccu-status --costs` ends with the cost per merged unit by run type, with
  reviews split by mode (`full`, `light`, `fix-check`; a review's spend line now has `mode=`, an
  old one counts as `full`) and the leader's cost per day from its transcripts.
- CI split (#459): on a pull request, job `CI` runs `tests/run --pr` (lint, the leak check, the
  monitor's self-test, the `--short` set and the test files the PR's diff affects, at most
  `CANCCU_AFFECTED_MAX` of them), not the whole suite. A push to main and the merge queue still
  run the whole suite, limited to 45 minutes; a red main run opens an issue `Main: CI failed` (or
  comments on the open one) with a `Regression of: #<pr>` line, for a person to decide on.
  Nightly and release keep the whole suite; the check names are unchanged.
- `LEADER_MODEL`: `canccu-up` starts the leader with `--model`; the leader kit says to ask for
  Opus on a release (#389).

**Fixed:**

- A failed read of an issue's blockers no longer releases a step package's held issues to the
  planner: the package is `blocked` and no planner starts in that pass (#312).
- `review-gate`: it has no concurrency group, so a body edit or a verdict's rerun no longer leaves
  `cancelled` as the newest result of a head (#417); it runs the base branch's copy of its script
  (#405); it passes a head that only adds clean merges of the base branch to a passed one, so an
  accept carried over a merge of main can merge (#396); a cancelled run on an accepted head is
  rerun again, `gate_rerun` picking the newest run by run id, as GitHub does (#388).
- A stray `dispatcher-claim` label is ignored and logged, and a continue run no longer lists the
  remote for a unit with a PR (#468).

## [1.0.0] — 2026-12-02

Release 1.0: step 8's fixes from the whole-product review, the install and how-it-works docs, and
the optional superpowers plugin.

**Upgrade:**

- Reviews block only on what the PR broke (#371). A blocking `correctness`, `data-loss` or
  `contract` finding whose `Reached by:` line does not land on a line the PR changed (the cited
  line may be 3 lines off) is moved to the follow-ups as pre-existing, in full, light and
  fix-check reviews alike; `security`, `test` and `criterion` findings are never moved. A
  fix-check that stops on its budget gets one retry of its file before the full review. A
  review-set run that writes a new baseline is red when a clean case is blocked.
- New settings: `USAGE_WEEKLY_STOP` (default `97`, a project key, `1`–`100`): from that share of
  the week's usage, running workers are nudged to stop, as at `USAGE_STOP` (#370). `HEALTH_MODEL`
  is set to `claude-sonnet-5-5` in `hosts/max.conf` (#372): a Max host's health pass runs on
  Sonnet; a host that sets its own `HEALTH_MODEL` keeps it. `RELEASE_RED_LABEL` is as in 0.5.0.
- `WORKER_SKILLS` empty (the default) now puts the worker method in plain words into the worker,
  package and plan-OK prompts, and no prompt names a superpowers skill (#43). Set `WORKER_SKILLS`
  to keep a skills plugin's sentence ([`docs/hosts.md`](docs/hosts.md#skills)).
- `canccu-init --check <name>` exits 1 when a piece of the target repo is missing (#17).
- A leader kit made before this release keeps the old three-wait instructions, and
  `canccu-init --leader <name>` refuses to overwrite it: move the old kit
  (`~/.canccu/projects/<name>/leader`) away, then run `canccu-init --leader <name>` (#382).
- The state format stays `5`: no migration. The new state keys (`fc_stop`, `plan_fix` and the
  feed's `stall.fed`) are read only when set.
- Going back to 0.5.0: run `canccu-dispatcher rollback` in
  [the sequence](docs/upgrading.md#going-back); the state needs no change. 0.5.0 ignores the
  new keys and the new feed lines. A leader kit written by 1.0 asks for `wait --timeout`, which
  0.5.0 lacks: move it away and run `canccu-init --leader <name>` again.

**New:**

- The leader hears of step ends, the product owner's kept Telegram replies and stalls from its
  own feed lines (kinds `step-done`, `reply`, `stall`, #373). `canccu-dispatcher wait --timeout
  <s>` exits 3 with `wait: nothing within <s>s` when no line came, and the leader kit sets the
  Bash time limits for it. A comment dropped because a run was alive gets a comment on the issue
  and a `live-comment` feed ask.
- Plans fix themselves (#372). A plan with an error goes back to the planner once with its
  errors; an overlap with a running package becomes a dependency; a blockers read that fails
  waits for the next pass. A step that needs the lead but has no epic or checkpoint writes a feed
  ask, and `canccu-dispatcher plan --project <p> <milestone>` frees it. The health prompt lists
  the files the step changed. Deep review looks up an existing polish issue before filing one.
- A worker's task arrives as a prompt file (no 8,000-character cut), and a follow-up that was cut
  off keeps its task and kind (#370, #320). A CI digest over 3,000 characters is saved whole in
  `workers/<repo>-<K>.ci.md` and its first 3,000 are inlined. `rm_tree` logs files it could not
  remove, and the run rules tell containers to run with `--user "$(id -u):$(id -g)"`. The
  engine's usage refusal names its numbers (#324).
- A plan-tier plan is always the product owner's (#361): with `LEADER=on`, its `plan` item and
  the accept of its plan PR (reason `plan tier`) go to `po` whatever `LEADER_ACCEPTS*` say.
- The superpowers plugin is optional (#43); `canccu-dispatcher doctor` prints a `host: skills:`
  line. A host that sets the old Max preset can append the new sentence from
  [`docs/hosts.md`](docs/hosts.md#a-max-host).
- `canccu-init --check <name>` checks the target repo too, read-only (#17): the repo's reach, the
  bot's write access, the variable `REVIEWER_LOGIN`, the review-gate files, CI, the required
  checks, auto-merge and the labels, each missing piece with its fix.
  `canccu-dispatcher doctor --project <name>` shows the missing pieces as problems.
- Guides: [`docs/how-it-works.md`](docs/how-it-works.md) (#40), one issue, what needs someone and
  who accepts what; [`docs/getting-started.md`](docs/getting-started.md) with two paths, without
  and with a leader; install with an AI session
  ([`docs/install-with-ai.md`](docs/install-with-ai.md), [`docs/roles.md`](docs/roles.md),
  [`llms.txt`](llms.txt), #303). `canccu-dispatcher doctor --json` and `canccu-init --check
  --json <name>` print their checks as JSON.

**Fixed:**

- Merge and CI snags (#369). An armed, passed PR whose newest review-gate run was cancelled gets
  that run rerun once per head, and the gate's concurrency group is per head. A red CI that
  looks like no fault of the PR (only timed-out or cancelled jobs, the same job red on main, an
  infra line in the log) gets a second rerun per head before any fix run. A rerun GitHub refuses
  as already running waits on the run, up to `CI_WAIT_MIN`. `CHANGELOG.md` merges as a union
  (`.gitattributes`, in the repo template too, #322). A merged PR that leaves an issue open
  writes a feed ask (#319).
- A worker run gets a tmux server of its own (#355).
- The review parser keeps a blocking finding whose `Evidence:` line is empty and whose evidence
  follows on the next indented line (#359). Such findings were left out of the findings file, the
  fix run and the fix-check.
- Docs (#363): the leader accepts a high-risk PR with `LEADER_ACCEPTS=technical` and
  `LEADER_ACCEPTS_HIGH_RISK=1`; the ping's `Why you:` for a plan is in
  [`docs/reference/pings.md`](docs/reference/pings.md); `canccu-ship <n>` merges directly once CI
  is green where the repo does not allow auto-merge.

## 0.5

The 0.5.0 release is in [`docs/changelog-0.5.md`](docs/changelog-0.5.md).

## 0.4

The 0.4.0 release is in [`docs/changelog-0.4.md`](docs/changelog-0.4.md).

## 0.3

The 0.3.0 release is in [`docs/changelog-0.3.md`](docs/changelog-0.3.md).

## 0.2

The 0.2.0 release is in [`docs/changelog-0.2.md`](docs/changelog-0.2.md).

## 0.1

The 0.1 releases (0.1.0 to 0.1.4) are in [`docs/changelog-0.1.md`](docs/changelog-0.1.md).
