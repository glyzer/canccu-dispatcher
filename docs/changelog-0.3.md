<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Changelog: 0.3

The 0.3.0 release; the newer ones are in [`CHANGELOG.md`](../CHANGELOG.md).

## 0.3.0 — 2026-11-22

Release 0.3: step 4's packages and the follow-ups of the 0.2 and 0.3 reviews.

**Upgrade:**

- The state format is now `4` and is upgraded at start; the upgrade changes no field (the step
  field `round_from` starts empty, #218). 0.2.0 refuses the upgraded state: to go back, stop the
  dispatcher and write `3` to the project's `state.format` before the rollback
  ([`docs/upgrading.md`](upgrading.md#going-back)).
- A 0.2.0 dispatcher does not watch for a new release: upgrade to 0.3.0 with
  [the sequence](upgrading.md#the-sequence). From 0.3.0 on, the loop moves to a newly
  installed release by itself between passes (#20): `UPGRADE` (`auto`, or `manual` to only show
  it) ([`docs/upgrading.md`](upgrading.md#between-passes)).
- The v2 workflow is on by default (#242): light package reviews, the step deep review at
  `medium` effort (capped by `REVIEW_EFFORT_MAX` now, like every review), step tags, budgets by
  size, weekly pacing and cadence rounds. A project that sets none of these keys changes with the
  update. To keep the old value, set it in the project's `config` (rules key: its `rules`):
  - `REVIEW_LIGHT=0` (rules; was `0`, now `1`);
  - `STEP_DEEP_REVIEW=0` (now `1`);
  - `DEEP_REVIEW_EFFORT=high` (now `medium`; the `max` host profile keeps `high`);
  - `STEP_TAG=''` (now `step-{n}`);
  - `BUDGET_LINES=0` (now `300`);
  - `PACE=off` (now `cap`);
  - `CADENCE_DAYS=0` (now `14`; a round runs only in a milestone marked `Cadence: on`);
  - `FIXCHECK_COUNT_RESOLVED=0` (now `1`).
- A worker's test runs stay small by default (#209, #250): the new `TEST_TIER` (`targeted` by
  default and in both host profiles) tells every worker, fix round and fix-check to run only the
  test files of the areas it touched plus `tests/run repo`; `full` has it run the full suite once
  before the PR is ready. CI runs the full suite either way; `doctor` prints the tier
  ([`hosts.md`](reference/hosts.md#the-test-tier)).
- The dispatcher claim (#15, #271): one dispatcher per repo across hosts. A pinned issue labelled
  `dispatcher-claim` names the host that runs the repo; the first pass that finds none creates it,
  and keeps it while GitHub does not list it yet. Another host's dispatcher does nothing while the
  claim is fresh, and `canccu-dispatch --take-over` takes it
  ([`docs/hosts.md`](hosts.md#the-dispatcher-claim)). Leave the claim issue open. New keys:
  `HOST_LABEL`, `CLAIM_RENEW_MIN`, `CLAIM_EXPIRY_MIN`. New file: `~/.canccu/host-id`.
- An accept survives the dispatcher's merges of main (#244): `KEEP_ACCEPT_ON_MAIN_MERGE` now
  defaults to `1`. An accept by the label or by `canccu-ship` carries over clean merges of main,
  and merges whose conflicts were resolved inside the PR's own files once their fix-check passes.
  Set it to `0` in the project's config to be asked after every push, as before. `canccu-ship` on
  a head with no review pass records the accept and arms nothing: the head gets its fix-check
  first.
- Host settings (#14), for a 0.2.0 host:
  - the `max` profile's `CAP` is now `2` (was `3`); set `CAP=3` in `~/.canccu/config` to keep it;
  - the prompts name no superpowers skill unless the host sets it: to keep today's sentence, set
    `WORKER_SKILLS` as the Max example in `docs/hosts.md` does;
  - `~/.local/bin` and `~/.bun/bin` are no longer put on `PATH` by themselves: set
    `EXTRA_PATH=$HOME/.local/bin:$HOME/.bun/bin` to keep them;
  - `BASE_BRANCH` defaults to `main` and `MERGE_METHOD` to `squash`, as before.
- The review brake is on by default (`REVIEW_BRAKE=auto`, #195): when escaped defects rise above
  the baseline, reviews block as before Q1 until the product owner runs
  `canccu-dispatcher brake release`. Set `REVIEW_BRAKE=off` to never engage it by itself.
- One follow-up ticket per step (#223): the per-wave follow-up issues get nothing new; close them
  when they are triaged. An open fast-lane issue recorded before gets the new sections in its body.
- **Contract:** each `reviews.log` line gets an 11th field, `<kept>`: the pre-existing items the
  review brake kept. Lines written before read as `0` (#222).
- A managed PR (not a plan or contract PR) needs the lines `Testing:` and `Revert:` in its body
  (#192): one without them sends its worker back once to add them before the review.

**New:**

- Host settings (#14): one release runs on a Max and a Pro host, and what differs is a setting
  ([`docs/hosts.md`](hosts.md#what-a-host-decides)). New keys: `BASE_BRANCH`, `CLONE_ROOT`,
  `EXTRA_PATH`, `GUARD_VMEM_KB`, `WORKER_SKILLS`, `REVIEW_SKILLS`, `HEALTH_CHECKLIST` and
  `MERGE_METHOD`. A merge queue is optional: without one an accepted PR merges with
  `MERGE_METHOD`. `canccu-init` writes `USER_LOGIN` (from gh's login; it refuses without one)
  and `BASE_BRANCH` (the repo's default branch). `canccu-dispatcher doctor` adds the host report:
  the profile, the keys the host's config overrides, and the last day's runs per issue with their
  cost. The profiles: v2 models, and review effort by plan (Max high, Pro medium); Pro keeps the
  budgets and usage thresholds of #168.
- Notifications on Telegram (#39): `NOTIFY` (`github`, the default, `telegram`, `both`, `off`)
  sends each ask of the product owner, a step done, a hold and a polish issue as one Telegram
  message at the change of state, in a forum topic per item (a reply chain in a private chat).
  The product owner's replies in an open topic land in `$CANCCU_HOME/inbox` for the leader;
  `canccu-notify` answers, notes, closes topics and sends images; `canccu-init --check <project>`
  checks the setup. New settings `TELEGRAM_CHAT_ID`, `TELEGRAM_USER_ID`, `TELEGRAM_TOKEN_FILE`;
  new feed kind `polish` ([`docs/reference/notify.md`](reference/notify.md)).
- Telegram stays quiet (#252): only the kinds in `NOTIFY_KINDS` are sent (`idle` and `hold` are
  off by default, and an `idle` never goes while its unit has an open item); items within
  `NOTIFY_BATCH_MIN` minutes go as one message with one line each and the reply that settles them
  all; nothing but an interrupt goes in `QUIET_HOURS`; `NOTIFY_MAX_PER_DAY` caps the messages that
  ring; `NOTIFY_DIGEST_HOUR` sends a daily digest in a topic of its own, where `NOTIFY_REMIND_H`
  lists the items open too long. `canccu-notify listen` reads replies as they come (`canccu-up`
  starts it in the window `listen`); the doctor and `canccu-status` say when it is down
  ([`docs/reference/notify.md`](reference/notify.md#when-it-is-sent)). New keys:
  `NOTIFY_KINDS`, `NOTIFY_BATCH_MIN`, `QUIET_HOURS`, `QUIET_TZ`, `NOTIFY_MAX_PER_DAY`,
  `NOTIFY_DIGEST_HOUR`, `NOTIFY_REMIND_H`.
- One ask form for every ask (#181): a ping is one comment per issue, edited in place, and an
  accept's PR body carries the same form, with three change lines from the reviewer's `Change:`
  section ([`pings.md`](reference/pings.md#the-ask-form)). `NOTIFY_CONTENT=link` (default
  `full`) cuts an ask to its first line, last line and link; under it a passed PR's SVGs are not
  sent to Telegram (#264).
- The leader (#187, #186): `canccu-init --leader <project>` writes a leader kit (`CLAUDE.md` and
  `.claude/settings.json`) to `~/.canccu/projects/<project>/leader/` and sets `LEADER=on`; with
  `LEADER=on`, `canccu-up` starts the left pane's `claude` there, titled `leader`, with
  `CANCCU_ACTOR=leader`. The reference topic of the role is now `leader.md`, and the docs call it
  the leader. `canccu-dispatcher leader brief` is its first command, read only. `canccu-ship`,
  `canccu-pause`, `canccu-resume`, `canccu-stop`, `canccu-run`, `canccu-notify` and
  `config set`/`unset` write one line per call to the project's `actions.log`.
- The monitor has four views (#37): Summary (the default), Projects, Roadmap and Activity, with a
  one-line strip on top, a view bar at the bottom and keys (`1`–`4`, `Tab`, the arrows, `j`/`k`,
  `PgUp`/`PgDn`, `Home`/`End`, `p`, `a`, `r`, `?`, `q`) read in cbreak mode when stdin is a
  terminal. `--view <name>` picks the start view, also with `--once`; `--rotate [secs]` cycles
  them.
- A worker that stops at its turn or time budget while its PR moves on continues on its own
  (#127): up to `CONTINUE_MAX` (default `3`, `0` turns it off) fresh runs with its handoff, each
  with a run's turns and minutes and the USD the unit's work budget has left; `needs-you` only
  without progress (no PR, no new pushed commits) or once those are used. A resume after the
  usage limit gets the rest of the work budget, never less than `BUDGET_RESUME`
  ([`usage.md`](reference/usage.md#continuations)).
- A worker that pushed its branch but could not open the PR (its `gh pr create` denied, or a
  finish run spent) no longer ends in `needs-you` (#237): the dispatcher opens the PR itself, from
  the worker's body file inside its worktree or a body built from the issue and the run's
  Testing:/Revert: lines, as a draft if the worker asked for one, and says so in the PR and the
  log. `needs-you` stays without a pushed branch of the issue with commits ahead of main.
- The review brake (#195): an escaped defect is an issue or PR with a `Regression of: #<pr>`
  line. Above the baseline, or on a red run of the reviewer's test set, the brake engages: no
  demotions, no no-repeat rules, no light reviews, the full review one effort step higher
  ([`review-depth.md`](reference/review-depth.md#the-review-brake)). New keys:
  `REVIEW_BRAKE`, `BRAKE_WINDOW`; `canccu-status --kpi-review` lists the last merged PRs.
- Recurring findings (#194): findings of the same class and file on `FINDINGS_RECUR` (3) merged
  PRs within `FINDINGS_RECUR_DAYS` (30) days file one issue `Recurring finding: <class> in
  <file>`, not `ready`; a later PR comments on it
  ([`findings.md`](reference/findings.md#recurring-findings)).
- An optional `REVIEW.md` at the repo root, read from `origin/main` (#193): its sections
  `Also check`, `Never blocks` and `Known false positives` (4000 characters at most) go into the
  review and fix-check prompts; it can add checks, never make a blocking class non-blocking.
  The file is a gated path ([`docs/repo-contract.md`](repo-contract.md)).
- One follow-up ticket per step (#223): non-blocking findings go into the body of
  `Follow-ups: step <title>` (in the step's milestone) or `Follow-ups: fast lane`, one
  `### PR #<pr> (…)` section per verdict, one `- [ ]` line per finding; a body past 60000
  characters opens `(part 2)`. A pre-existing security finding gets an issue of its own, labelled
  `security`, instead of labelling the ticket.
- Fix-check by number (#229): the fix run and the fix-check get the blocking findings as
  `Finding 1:` to `Finding <c>:`, and the fix-check answers each on its own line. A `pass` that
  leaves one out, or calls one not fixed or broken, is `needs-you`, not a pass.
- A ready step issue outside the running wave no longer waits unseen (#236): `canccu-status`, the
  brief and the monitor list it as `waiting for the next wave of step <n> (label fast to run it
  now)`. It is not added to the running wave; the next wave plans it
  ([`packages.md`](reference/packages.md#the-planner)).
- The scenario suite (#189, #271): `tests/scenarios/run --repo <owner/sandbox>` runs the real
  dispatcher against a sandbox repo with a fake engine (no model tokens); `tests/scenarios/setup
  --repo <owner/sandbox>` gives a sandbox its standing setup (safe to run again). `queue-removal`
  is skipped on a sandbox without a merge queue ([`scenarios.md`](reference/scenarios.md)).
  A release PR (one that changes `VERSION`) needs the body line `Scenarios: pass at <short sha>`.
- The reviewer's test set (#196): `tests/review-set/run [--model m] [--effort e] [--light]` runs
  the real review prompt on 12 fixed cases and logs the result to `review-set.log`. A red run
  against its baseline engages the review brake. A release PR whose diff since the last tag
  touches the review prompt or the verdict handling needs `Review set: pass at <short sha>`.

**Fixed:**

- A step whose last work issue closes after its wave ended (a polish PR still merging) keeps its
  turn (#239): it gets its health pass and checkpoint pause before the next step starts, with or
  without a checkpoint issue.
- A step at its checkpoint with new open work in its milestone goes back to planning (#243): the
  work no longer waits for the `checkpoint-ok` it is meant to earn; the health pass and a fresh
  summary follow once it is closed.
- CI red (#256): a job cancelled at its own time limit is rerun once and named `CI (timed out)`;
  a check green on its newest run is no longer named red.
- Merge (#213): GitHub's "clean status" refusal of auto-merge merges the PR directly at the same
  head; with auto-merge off, a PR that conflicts with main gets the merge of main, not `needs-you`.
- `canccu-review` on a PR that closes several issues takes the issue its branch names (#220).
- Workflow v2's leftovers (#218): an `&` in `HIGH_RISK_TEXT` stays an `&` in the light prompt; a
  cadence round whose checkpoint is gone ends; a round keeps its base unless the last round's
  report merged; the package names `deep` and `deep-r<n>` are reserved.
- The follow-ups of the 0.2 reviews (#222, with #226, #233 and #235):
  - Merge and accept: gh timeouts are retried, an armed merge is seen as one, and an issue's accept
    is kept until the merge. A merge by script that is skipped (a dirty worktree) is needs-you at
    once; only git errors are retried. `canccu-ship` refuses the leader with `LEADER=off`.
  - Gating and retries: any pass leaves the fix round; review checks are no CI failure; a rerun
    waits for running jobs; a refused close is not waited out.
  - Holds: a low disk and `PACE=pause` hold new work only, so resumes of started work go on. Body
    send-backs wait out the back-off and the pause, and read a plan PR by its body.
  - A needs-you lifted from a red CI goes back to check once CI is green.
  - `canccu-status` shows a unit in check whose PR conflicts with main while auto-merge is off.
  - `REVIEW.md` skips fenced blocks, CRLF and HTML comment lines. A git error reading it is logged.
  - Steps read open and closed checkpoints separately, so an old open checkpoint behind 200 closed
    ones is never lost.
  - The review brake's release holds until the window moves. The baseline's rounds skip runs with
    no verdict.
  - `tests/review-set/run`: without `--model`, it uses the project's review model. An engine
    failure is `error` (exit 2) and writes no log line, baseline or brake. The release gate fails
    when a name it lists is gone. CI's tag fetch works in a repo with no tag yet.
  - Config: `PING_KINDS` reads commas; a config change in the same second reloads; a broken layer
    is named; `USAGE_MAX_AGE_MIN` takes `0`.
  - `canccu-resume --usage` clears the nudge reset and exits 0. Every command answers `--help`.
  - The leader's wait without `--ack` goes on from its stored ack. `canccu-up` starts no leader
    without its kit.
  - A worker stopped by TERM, HUP or INT stops `claude` and its tools first.
  - The planner checks carried packages and the root area for overlaps, and a rejected next-wave
    plan holds no started wave.
  - A deep review's polish issue that prints no link is looked up by its title.
- This repo's CI: the `CI` job's time limit is 20 minutes, not 12 (the suite takes about 12
  minutes on `ubuntu-latest`); `CLAUDE.md`'s finish runs `tests/run repo`, not the full suite.
