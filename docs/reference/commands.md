<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Commands, labels and whose PRs

Part of the reference; the index is [`README.md`](README.md).

## Roles

| Who | Where | Does |
|---|---|---|
| You | a terminal (ssh into tmux) and GitHub | Decide scope and design, mark issues `ready`, accept the PRs that need you |
| Leader | window `main`, left pane: an interactive `claude` (the leader's kit with `LEADER=on`) | Writes issues, epics, milestones and blocked-by links with you ([`leader.md`](leader.md)) |
| Monitor | window `main`, right pane: `canccu-monitor` | What needs you, what runs, the roadmap, recent events ([`monitor.md`](monitor.md)) |
| Dispatcher | window `dispatch`: `canccu-dispatch` | Polls GitHub every `INTERVAL`, starts runs, records outcomes as labels, merges. Plain bash: no AI runs in it |
| Workers | window `#<n>` each: headless `claude -p` | One issue (or one work package) each, in its own git worktree; stop at a green PR or a question |
| Reviewers | window `review#<pr>` or `fixcheck#<pr>` | A fresh session per PR head, without the PR's project settings and never with the bot's token; writes its review to a file the dispatcher posts as `REVIEWER_LOGIN` |
| Planner | window `plan#<m>` | Bundles a step's ready issues into work packages; writes a JSON plan, never code |
| Answerers | window `answer#<n>` | Answers a worker's question from the repo's docs, or escalates to you |

## Commands

Every command but `canccu-init` and `canccu-dispatcher` takes `--project <name>` first (or
`CANCCU_PROJECT`; [`projects.md`](projects.md)).

| Command | What it does |
|---|---|
| `canccu-init [--profile <t>] <name> <owner/repo> [clone]` | Adds a project; `--check [--json] <name>` checks it ([`projects.md`](projects.md#the---json-forms)) |
| `canccu-init --leader <name>` | Writes the project's leader kit and sets `LEADER=on` ([`leader.md`](leader.md#the-leader-kit)) |
| `canccu-up` | Creates the project's tmux session if it is missing: window `main` with `claude` (the leader in its kit with `LEADER=on`; without the kit, your own session) and the monitor, window `dispatch` with `canccu-dispatch`, window `shell`; then attaches. Never kills or rearranges a session that exists |
| `canccu-dispatch` | The loop: one pass every `INTERVAL` seconds, one instance per project ([`pipeline.md`](pipeline.md)) |
| `canccu-dispatch --once` | One pass |
| `canccu-dispatch --dry-run` | The runnable queue, every open PR's classification and what one pass would do. Writes nothing: no labels, comments, merges, state, log or snapshot |
| `canccu-dispatch --take-over` | Prints whose the repo's dispatcher claim is, then takes it for this host ([`../hosts.md`](../hosts.md#the-dispatcher-claim)) |
| `canccu-status` | The credential, pause or back-off, the usage, running runs (a review: effort, model), runs it did not start, PRs awaiting accept, issues that need you, each PR's fix runs (`fixes: ci 2/2 · review 0/1`), a `check` unit whose PR conflicts with main, auto-merge off (and what follows), foreign open PRs (with the reason), the next runnable issues, each step and the latest digest. `--spend`: the cost of every merged PR, grouped by model and run type ([`state.md`](state.md#the-spend-log)). `--costs [--since DATE] [--top N]`: the cost by run type, the dearest issues with their fix rounds, the cost by kind ([`costs.md`](costs.md)). `--findings`: the most common review findings and the files cited most ([`reviews.md`](reviews.md)). `--kpi`: four blocks, one line per day of the last 7 (UTC), newest first: the leader's tokens (input, output, cache read, cache write, summed from its Claude transcripts under `~/.claude/projects/` or `CLAUDE_CONFIG_DIR`), the runs' test runs (`TEST_CMD` calls from the spend log's `tests=`, `test_secs=`: count, median, longest; each call counts as its run's mean), the pings posted and the feed lines by owner and class (`po ask`, `po interrupt`, `leader ask`, `info`). `--pace`: the weekly usage against the week gone, what `PACE` does, and the spend per day of the last 7 ([`lead-tools.md`](lead-tools.md#canccu-status---pace)). `--kpi-review`: the review rounds, blocking classes, demoted findings and escaped defects per merged PR, for the last `BRAKE_WINDOW` merged PRs, since the baseline and at it; the header shows `brake: on since …` while the review brake is on ([`review-depth.md`](review-depth.md#the-review-brake)) |
| `canccu-monitor` | The live view, from the status snapshots only ([`monitor.md`](monitor.md)) |
| `canccu-run <n> [message]` | Starts or resumes the worker for issue n by hand (for an issue of a work package: the package). On a resume the message is the follow-up (default `continue`). Refuses while the issue's worker, reviewer or answerer runs |
| `canccu-review <pr>` | Starts the independent reviewer for a PR of ours at its current head. Refuses without the reviewer token and for a PR that is not ours |
| `canccu-classify <pr>` | Prints `auto` or `manual: <first reason>` ([`merging.md`](merging.md)) |
| `canccu-ship <n>` | Your accept: arms auto-merge for our PR closing issue n, pinned to its head, with the repo's merge method. Without auto-merge in the repo it merges directly once CI is green. As the leader (`CANCCU_ACTOR=leader`) it ships only a unit in `accept` whose stored owner is `leader`, under `LEADER=on` and `LEADER_ACCEPTS=technical`; else `refused: #<n> is the product owner's (<reason>)`, `refused: LEADER is off` or `refused: LEADER_ACCEPTS is none`. A run (`CANCCU_ACTOR=run`): `refused: a run never accepts`. `--wave [--no <pr> [why]]`: the [wave accept](merging.md#the-wave-accept) |
| `canccu-notify <command>` | The leader's side of the Telegram topics: `reply`, `note`, `close`, `topics`, `photos`, `ids`, `test` ([`notify.md`](notify.md)). A run is refused: `refused: a run never notifies` |
| `canccu-stop <n>` | Stops the worker, reviewer and answerer of issue n (or of its package): sets the phase to `stopped` first, then kills their process trees and windows. Keeps the worktree and the session; `canccu-run <n>` continues it |
| `canccu-stop --forget <n>` | Does what `canccu-stop <n>` does, then the dispatcher lets go of the unit (issue n's package, if it has one): removes its worktree, its run locks, `.id` and `.nudge` files and its state, and removes `needs-you` from each of its issues. The PR, the branch and `ready` stay. An old `in-progress` stays, but no longer gets the PR adopted again; a fresh `ready` does. No confirmation; with no state it says `nothing to forget for #<n>` |
| `canccu-pause` / `canccu-resume` | While paused no new run starts, a resume, review, fix or answer included; running runs finish and a passed review still merges. `canccu-pause --finish`: only new issues, packages, planners and health passes wait, work in flight goes on (a host move). `canccu-resume --usage` clears the usage-limit wait after an early reset |
| `canccu-dispatcher --version`, `doctor [--json]`, `rollback`, `uninstall` | The installed tool itself ([`../install.md`](../install.md)) |
| `canccu-dispatcher config show [--project <name>] [--global] [--origin] [KEY…]` | Every setting, its default and where it comes from (below) |
| `canccu-dispatcher config set [--project <name> \| --global] KEY=VALUE [--why <text>]` | Checks one setting and writes it to the file it belongs in, with a history line (below) |
| `canccu-dispatcher config unset [--project <name> \| --global] KEY [--why <text>]` | Removes that file's line for one setting, with a history line (below) |
| `canccu-dispatcher brake [release] [--project <name>]` | The review brake's state: `brake: on since <time> (<trigger>)` or `brake: off`. `release`, the product owner's only (the leader and runs are refused, exit 3), removes it ([`review-depth.md`](review-depth.md#the-review-brake)) |
| `canccu-dispatcher leader brief [--project <name>]` | The leader's first command, read only: the `canccu-status` header lines; `open for the leader:` and `open for the product owner:`, each owner's open feed lines; `next:` the current step lines and the next 5 runnable issues; `actions (last 10):` the last lines of `actions.log` ([`leader.md`](leader.md#the-leaders-brief)) |
| `canccu-dispatcher wait [--project <name>] [--owner po\|leader] [--ack <id>] [--timeout <s>]` | Blocks until the feed has a line with an id above `--ack` (default: with `--owner leader` the leader's stored acknowledgement, else the last id at start) for that owner, prints it and exits 0; exits 3 when the heartbeat is 10 minutes old, or when `--timeout <s>` passed with no line, each with its line ([`leader.md`](leader.md#the-feed)) |
| `canccu-dispatcher watch [--project <name>] [--settle <sec>] [--match <regex>] [--file <path>]...` | Prints the next log line the leader acts on, `--file` line or stall line; exit 3 on a stale heartbeat ([`lead-tools.md`](lead-tools.md#watch)) |
| `canccu-dispatcher plan [--project <name>] <milestone>` | A step waiting for a plan plans again ([`lead-tools.md`](lead-tools.md#plan)) |
| `canccu-dispatcher stall [--project <name>]` | One line per conflicting PR, CI run over 60 minutes or silent `dispatch.log` of a running step; each once per 3 hours ([`lead-tools.md`](lead-tools.md#stall)) |
| `canccu-dispatcher intake [--project <name>]` | Asks the next pass for an intake run on the current step, even with `INTAKE=off` or after the wave's run ([`intake.md`](intake.md)); the budget, the pause and the free slots still apply |
| `canccu-dispatcher regressions [--project <name>] [--days <n>]` | The escaped defects of the last `--days` (default 14) and the brake's state ([`review-depth.md`](review-depth.md#the-review-brake)) |

### config show

`canccu-dispatcher config show` prints every setting of a project as the commands read it, one
`KEY=value` line each, in the order of `lib/canccu-config.default`. Without `--project` it shows
the only project; with several it asks for one (status 2). `--global` shows the defaults, the
host profile and `~/.canccu/config` only, and needs no project. `--origin` prints a
tab-separated table with a header: the value, the default, the layer it comes from (`default`,
`host:<profile>`, `global`, `rules` or `project`) and `locked` for a setting a run or the leader
cannot change ([`config.md`](config.md#the-settings-table)). Keys after the options show only
those; an unknown key ends with status 2. The reviewer token and the gh login are shown as paths:
their files are never opened. A layer that is not valid shell ends it with status 1 and a line
naming the file.

```
canccu-dispatcher config show                          # every setting of the only project
canccu-dispatcher config show --project web CAP MODEL  # two settings of project web
canccu-dispatcher config show --global                 # what every project starts from
canccu-dispatcher config show --origin GATED_PATHS     # KEY VALUE DEFAULT ORIGIN LOCKED
```

### config set and config unset

`canccu-dispatcher config set KEY=VALUE` checks the key, its type and its range
([`config.md`](config.md#the-settings-table)) and writes `KEY='VALUE'` to the file the key belongs
in: the project's `rules` or `config`, or with `--global` `~/.canccu/config` (the default for
every project). `config unset KEY` removes that file's line for the key, so the layer before it
applies again. The project is chosen as in `config show`. Both write one line to
`config.history` ([`config.md`](config.md#changing-a-setting)); `--why` puts a reason in it. The
output names the file and ends with `now: <value> (from <origin>)`: what the commands read after
the write, where a later layer may still win. A set to the value the file already has, or an
unset of a key the file does not set, changes nothing and records nothing (status 0).

- Status 2: an unknown key, a value that fails the check (the message says what fits), a key
  the command does not change (`REPO`, `CLONE`, `HOST_PROFILE`, `REVIEWER_TOKEN_FILE`,
  `GH_CONFIG_DIR`: edit the file and restart the dispatcher), or `TOTAL_CAP` without `--global`.
- Status 3: a locked key, when the leader or a run calls (`CANCCU_ACTOR=leader` or `run`): it is
  refused, nothing is written, and the history records the refusal
  ([`../security.md`](../security.md#known-limits)).
- Status 1: the file would not be valid shell after the change; nothing is changed.

```
canccu-dispatcher config set CAP=2 --why "less load"   # the project's config
canccu-dispatcher config unset --project web CAP       # back to the global or default value
```

`canccu-ship`, `canccu-pause`, `canccu-resume`, `canccu-stop`, `canccu-run`, `canccu-notify`, `config set` and
`config unset` each write one line to the project's `actions.log` per call, with the result `ok`
or the first line of the refusal or error (`exit <status>` when there is none); a failed write
never fails the command ([`state.md`](state.md#a-projects-dir)). A `--global` config write goes
to every project's log.

## Labels

The dispatcher creates any that are missing (`canccu-init` does too):

| Label | On | Means |
|---|---|---|
| `ready` | issue | You agreed the spec: the dispatcher may start it. It goes when a worker starts. Remove it to hold an issue |
| `needs-you` | issue, PR | Waits for you: the latest comments say why. A PR that waits for your accept has it too |
| `accepted` | PR, issue | Your accept of a PR (or its issue), of a plan-tier plan (on the issue, while it waits) and of a step's checkpoint. The newest such label event must be by `USER_LOGIN` |
| `security` | issue | The issue of a pre-existing `security` review finding ([`findings.md`](findings.md)) |

The rest is state (`canccu-status`) or a line:

| Line | Where | Means |
|---|---|---|
| `Type: epic`, `Type: checkpoint`, `Type: follow-up` | issue body | What the issue is; none is ever started as work. Counts only on an issue by `USER_LOGIN` |
| `Accept: po` | issue body | This issue's PR waits for the product owner's accept |
| `Blocked by: #n` | issue body | Held until #n closes (a GitHub blocked-by link does the same) |
| `needs work` | your comment on the issue or PR, alone on its line | Resume the worker with your comments since the verdict or accept request |

An issue with no milestone runs alone, in the fast lane. Labels of earlier releases:
[`../upgrading.md`](../upgrading.md#the-old-labels).

Every comment the dispatcher posts as you carries `<!-- canccu-dispatch -->`, so it never takes
its own comments for yours. Reviews posted as `REVIEWER_LOGIN` do not: their verdict must stay the
last line.

## Whose PRs

The dispatcher acts only on **our** PRs: from a branch in `REPO` (not a fork), authored by
`USER_LOGIN`, on the branch the worker prompt names (`<n>-<slug>`; `issue-<n>-…` counts too),
closing an issue the dispatcher manages. An open PR of ours that closes a `ready` issue
it does not manage yet is adopted. Every other open PR is listed by `canccu-status` and
`--dry-run` as "not ours" with the reason, and is never reviewed, merged or commented on:
`canccu-review` and `canccu-ship` refuse it, and `canccu-classify` prints `manual: not ours: …`.
When several of our PRs close an issue, the newest counts.
