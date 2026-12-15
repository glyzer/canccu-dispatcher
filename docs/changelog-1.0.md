<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Changelog: 1.0

The 1.0.0 release; the newer ones are in [`CHANGELOG.md`](../CHANGELOG.md).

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
  to keep a skills plugin's sentence ([`docs/hosts.md`](hosts.md#skills)).
- `canccu-init --check <name>` exits 1 when a piece of the target repo is missing (#17).
- A leader kit made before this release keeps the old three-wait instructions, and
  `canccu-init --leader <name>` refuses to overwrite it: move the old kit
  (`~/.canccu/projects/<name>/leader`) away, then run `canccu-init --leader <name>` (#382).
- The state format stays `5`: no migration. The new state keys (`fc_stop`, `plan_fix` and the
  feed's `stall.fed`) are read only when set.
- Going back to 0.5.0: run `canccu-dispatcher rollback` in
  [the sequence](upgrading.md#going-back); the state needs no change. 0.5.0 ignores the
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
  [`docs/hosts.md`](hosts.md#a-max-host).
- `canccu-init --check <name>` checks the target repo too, read-only (#17): the repo's reach, the
  bot's write access, the variable `REVIEWER_LOGIN`, the review-gate files, CI, the required
  checks, auto-merge and the labels, each missing piece with its fix.
  `canccu-dispatcher doctor --project <name>` shows the missing pieces as problems.
- Guides: [`docs/how-it-works.md`](how-it-works.md) (#40), one issue, what needs someone and
  who accepts what; [`docs/getting-started.md`](getting-started.md) with two paths, without
  and with a leader; install with an AI session
  ([`docs/install-with-ai.md`](install-with-ai.md), [`docs/roles.md`](roles.md),
  [`llms.txt`](../llms.txt), #303). `canccu-dispatcher doctor --json` and `canccu-init --check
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
  [`docs/reference/pings.md`](reference/pings.md); `canccu-ship <n>` merges directly once CI
  is green where the repo does not allow auto-merge.
