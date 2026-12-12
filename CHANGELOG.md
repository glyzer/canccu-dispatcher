<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Changelog

Every release of canccu-dispatcher, newest first. The version is in `VERSION`;
`canccu-dispatcher --version` prints it.

## Unreleased

- The look-ahead gate (`LOOKAHEAD_WAVES`) counts per track: the main track's waiting waves never
  hold back a Parallel tracks step.
- `NOTIFY_KINDS` now also defaults to `intake`, so the owner's intake ask is pushed: add `intake`
  to a `NOTIFY_KINDS` you set yourself, and `wave-accept queue-empty` too if they are missing.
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
  finding:` issue with a `Regression of:` line is not counted. A baseline of 0.00 escaped defects
  per PR engages the brake from 2 escaped defects in the window, not the first (#451).
  `canccu-dispatcher regressions` lists what the brake counts.
- A step's needs-you with no epic or checkpoint issue reaches the product owner (#401, #409): the
  ask goes to the feed, and `canccu-status` shows the step with a `needs you:` line.
- A failed run on main files one `Main: CI failed` issue (or comments on the open one) naming the
  merged PR in a `Regression of:` line (#469, #484).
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

## [0.5.0] — 2026-11-27

Release 0.5: step 7's token cost work, the rest (CI digest, cheaper narrow runs, review checklist).

**Upgrade:**

- Narrow runs default to the cheaper model (#329): your comment on a `needs-you` from CI, a
  review or a fix-check now resumes the worker on `FIX_MODEL` and `FIX_EFFORT` (was `MODEL` and
  its effort); a plan, a question or a refused accept stay on `MODEL`. A line `opus` or
  `model: <id>` in the comment picks the model. Merge runs (main merged into a PR, a contract
  merged) use the new `MERGE_MODEL` (default empty: `FIX_MODEL`, then `MODEL`; was `MODEL`), the
  answerer the new `ANSWER_MODEL` (default empty: `MODEL`, as before). To keep 0.4.0's models,
  set `MERGE_MODEL` to your `MODEL` and answer with `opus` or `model: <id>`.
- A release-red issue is rerun before it is work (#332): `RELEASE_RED_LABEL` (new, default
  `release-red`; empty turns it off), `FLAKY_FILE_AFTER` (`2`) and `CI_INFRA_PATTERN`. A project
  whose release workflow files such issues gets the rerun with the update.
- The fix-check or full review count after a merge of main (#336): a merge of main counts no line
  toward `FIXCHECK_FULL_LINES`, its conflicts resolved by hand or not, so fewer full reviews.
  `FIXCHECK_COUNT_RESOLVED` now sets only the fix-check's effort.
- Other new settings, all project keys: `CI_DIGEST_PATTERN`, `CI_DIGEST_LINES` (`120`, #327);
  `CONTEXT_PACK_MODEL` (empty: off) and `BUDGET_PACK` (`30 1 15`, #333); `PRE_PUSH_CMD` (empty:
  off) and `PRE_PUSH_MAX_SEC` (`600`, #328). Review effort defaults are unchanged.
- The state format stays `5`: no migration.
- Going back to 0.4.0: run `canccu-dispatcher rollback` in
  [the sequence](docs/upgrading.md#going-back); the state needs no change. 0.4.0 ignores the new
  keys, so its comment resumes and merge runs use `MODEL` again. If you set `PRE_PUSH_CMD`, unset
  it and let each open worker run once first: a 0.4.0 run leaves a worktree's pre-push hook in
  place.

**New:**

- The full review gets a numbered acceptance checklist built by script (#330): the items under an
  Acceptance heading and every `- [ ]` line of the issue, and for a package its plan's tasks. The
  reviewer answers each in a `Criteria:` block (met with evidence, not met, or not this part); a
  `pass` with an item not met or unanswered becomes `changes`, with that item as a blocking
  `[criterion]` finding. No criteria: no change.
- A red-CI fix run gets a failure digest of every failing job, built by script, instead of the
  last 60 lines of the first one's log (#327): the lines `CI_DIGEST_PATTERN` matches with their
  next 8 lines, and the test and lint summaries, each job under its name; no ANSI codes,
  timestamps, compose output or teardown; at most `CI_DIGEST_LINES` (default `120`) lines. A log
  with no match still gives its tail (`CI_LOG_LINES`).
- A release-red issue (`RELEASE_RED_LABEL`, default `release-red`) is not work until the
  dispatcher reran the failed jobs at its commit once (#332). Green closes it: each failed check
  gets one `flaky: <check>` issue that counts its failures and is `ready`, last in the queue, from
  `FLAKY_FILE_AFTER` (default `2`); an infrastructure error (`CI_INFRA_PATTERN`) files nothing. Red
  leaves it as work, with the failure digest. `RELEASE_RED_LABEL=` turns it off.
- After a contract PR merges, a draft whose worker reported `Package work: done` gets main merged
  in by script and is marked ready, with no run (#331). Unfinished work, no such line or a merge
  conflict resumes the worker on `MERGE_MODEL`. The contract rule asks for the line.
- An experiment, off by default: `CONTEXT_PACK_MODEL` (#333). Set, a package's first build starts
  with a short run on that model (`BUDGET_PACK`, default `30 1 15`) that writes
  `.canccu/context.md` in the worktree (never committed); the build prompt says to read it before
  exploring. spend.log type `pack`; once per package; a failed pack is logged and the build goes on
  without it.
- A pre-push check in worker worktrees, off by default: `PRE_PUSH_CMD` (#328), under
  `PRE_PUSH_MAX_SEC` (600). Set, each worker worktree gets a `pre-push` hook that runs it on the
  changed files; a failure refuses the push with the last 80 lines of its output, and a tool
  guard refuses `--no-verify` (logged as a warning). The doctor shows the command and flags one
  it cannot find.

**Fixed:**

- A CI digest of a job whose failure prints only under a compose prefix falls back to the log's
  tail again; a flaky check's failing lines are its own job's block only; a `needs-work`
  comment's model line holds on an owed or extra fix round (#348).

## [0.4.0] — 2026-11-26

Release 0.4: step 5's fixes after 0.3 and step 6's token cost work (the review fix loop).

**Upgrade:**

- Review fixes have their own budget, and a full review runs once per PR cycle (#325, #326):
  - the new `REVIEW_FIX_ATTEMPTS` (default `1`, `0`–`10`, project setting) counts the automatic
    review fix runs per PR (state key `rfixes`, the extra round of `FIX_EXTRA_IF_FEWER` too);
  - review fix rounds no longer use `FIX_ATTEMPTS`: it now counts only red-CI fixes, so red CI
    before the review never takes the review's fix round;
  - a full review's `changes` with no review fix run left now keeps its round open for your
    comment (`fix_owed`, a `needs-you`) instead of ending it. Set `REVIEW_FIX_ATTEMPTS` in the
    project's `config` to give a PR more automatic review fix runs;
  - the extra round of `FIX_EXTRA_IF_FEWER` runs past both caps, even with `FIX_ATTEMPTS=0` and
    `REVIEW_FIX_ATTEMPTS=0`; `FIX_EXTRA_IF_FEWER=0` is its only off switch (#340).
- The state format is now `5` (#277). The upgrade marks each step that may be finished (idle or
  health-due, no deep review or health pass yet, no cadence round, no unit of its own) with
  `pre5=1`. On its next pass, a marked step that is current with its work done is not owed a deep
  review or health pass (`deep=skipped health=skipped`): it goes on to its checkpoint, or ends,
  and the next step starts. A marked step with open work loses the marker and keeps its end
  passes, so a step between waves is not cut short. The weekly drain holds a deep
  review like a health pass, but a usage reading older than the dispatcher's start counts as
  unknown, so right after an upgrade restart nothing is draining until a run reports usage
  again.
- An ended step is never asked about its budget (#307): a step with no open work that is at its
  checkpoint, done, or past its health pass opens no `hold-budget-<m>` and gets no `needs-you`,
  so a step finished before the upgrade with its spend over `STEP_BUDGET` just ends. A hold
  already open stays. `canccu-dispatch --dry-run` now applies the migrations in memory (it still
  writes nothing), so it shows what the first real pass after an upgrade would do.
- Run tags keep a project's `_` (#317): before, `web_x` and `web--x` shared a tag and each
  one's sweep removed the other's containers, networks and volumes, and `web`'s sweep could reach
  `web_x`'s. A unit open since before the change still has objects under the old tag
  (`canccu_web-x_<key>` for `web_x`): its end removes them too, unless a project `web-x` exists.
  A run resumed after the change gets the new `COMPOSE_PROJECT_NAME`, so its Compose stack
  starts again beside the old one, which goes at the unit's end.
- `MERGE_TRIES` is no longer read (#313, #323): the scripted merge of main gives up after 3
  errors in a row, fixed.
- Going back to 0.3.0: stop the dispatcher, write `4` to the project's `state.format`, then roll
  back ([`docs/upgrading.md`](docs/upgrading.md#going-back)). 0.3.0 does not read
  `REVIEW_FIX_ATTEMPTS`: its review fixes count in `FIX_ATTEMPTS` again.

**New:**

- One full review per PR cycle (#325): your comment on a kept round, or `needs-work`, resumes
  the worker as that fix run (`FIX_MODEL`) on the saved findings plus your comment's items, and
  its push gets a fix-check of `<reviewed head>..<new head>`. A new full review only with a
  `full review` line, on a refused accept, or when the PR's own files changed more than
  `FIXCHECK_FULL_LINES` (lines merged from main never count). That run counts in no fix budget.
  `canccu-status` lists `fix runs:` (`#5 · PR #50 · fixes: ci 2/2 · review 0/1`); the
  snapshot's `running[]` items get `fixes` (#326).
- Cost report (#270): `canccu-status --costs [--since DATE] [--top N]` shows the cost by run
  type, the most expensive issues with their fix rounds, and the cost by kind. The daily digest
  gets a `Cost today` line and a line for each issue with more fix runs than
  `COST_ROUNDS_ALERT` (rules, default `5`, `0` off). The rules key `COST_KINDS`
  (`<name>=<regex>;…`) groups costs into kinds by the merged PR's title; the rest is `other`.
- The monitor's Queue view (#293): key `5` or `--view queue` lists a project's open issues once
  each in take order under Running, Needs you, Queue. The snapshot gets `unscheduled[]` (issues
  waiting for the ready label), and `step_overview[].issues[]` is filled for later steps too.
- Runs clean up their containers (#238): a run's tag (`canccu_<project>_<key>`) reaches it as
  `CANCCU_RUN` and `COMPOSE_PROJECT_NAME`, and its rules say to label containers with it and to
  use `$TMPDIR`, not `/tmp`. The tagged containers, networks and volumes of a unit go when it
  merges, closes or is forgotten; each pass sweeps those no unit or live run holds, and the stale
  run temp dirs (before: only at the dispatcher's start). `doctor` warns when `/tmp` or memory
  has under 10% free, and names untagged containers running for over 2 days
  ([`engine.md`](docs/reference/engine.md)).
- CI (#301): `CI (oldstable)` runs `tests/run --short` (a fixed set of 29 parts, every shell file
  linted) within 20 minutes. The whole suite runs on Debian 12 in the new `Nightly` workflow (a
  red night opens or updates the issue "Nightly: the full check on Debian 12 failed") and before
  `release.yml` publishes.

**Fixed:**

- Pipeline and monitor fixes (#296, #298): a review budget stop retries instead of parking; a
  `ci_rerun` that never starts is given up after a bound; a recurring finding is recorded once per
  PR and its `@` is defanged; `merge_method` answers are validated; the merge waits for the PR's
  head not to move; the monitor keeps its last view-bar hint at 81 to 84 columns, `a` closes the
  help overlay, and `--rotate 0` is refused with a reason. `TEST_TIER` is named in the repo
  snippets and the reviews reference.
- Messages and engine fixes (#295, #297): an accept is kept after a refused merge; a timed-out
  ping adopts only its own comment; a permanent Telegram refusal is given up, not retried; the
  ask form shows the summary of the last verdict that passed; Telegram replies read by a killed
  pass do not reach the inbox twice; a failed claim issue create makes its label and retries.
- Telegram and review fixes (#317): a refused Closed: edit or topic close no longer holds up the
  lines behind it (only Telegram not reached ends the loop), and "message can't be edited" is
  given up; an SVG whose fetch fails with a 404 in its path or error text is tried again (only
  gh's `(HTTP 404)` skips it); a finding written `* Change: …` counts as a finding.
- Review effort (#269, #280): a docs-only diff (`^docs/` or `.md`) is reviewed at `medium` even
  when a path matches `RISKY_PATHS`, and `EFFORT_DOCS_PATHS` filters on the path, so a
  `$`-anchored pattern works.
- A refused CI rerun (the workflow is still running) waits for a later pass instead of spending a
  fix run (#246).
- A step without a checkpoint issue gets its deep review and health pass (#278); before, the
  next step was planned.
- `canccu-status --findings` counts a finding, not its leading `[class]` tag (#284).
- `canccu-run` starts and resumes a worker by hand again (#309): `lib/canccu-continue.sh` is now
  sourced by `lib/canccu-runs.sh`, so the budget and the progress mark exist outside the dispatcher.

## 0.3

The 0.3.0 release is in [`docs/changelog-0.3.md`](docs/changelog-0.3.md).

## 0.2

The 0.2.0 release is in [`docs/changelog-0.2.md`](docs/changelog-0.2.md).

## 0.1

The 0.1 releases (0.1.0 to 0.1.4) are in [`docs/changelog-0.1.md`](docs/changelog-0.1.md).
