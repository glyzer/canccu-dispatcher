<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# The run engine

Part of the reference; the index is [`README.md`](README.md).

## Run engine

`canccu-dispatch` does not run Claude itself. It calls `libexec/canccu-worker`, the run engine,
which runs one headless `claude -p` session in its own tmux window, with a budget, and records
how it ended. It refuses to run unless a `canccu-*` command started it (they set `CANCCU_HOME`,
`WORKERS_DIR` and `CODE_ROOT`).

```
canccu-worker [--key K] [--dir D] [--name N] [--model M] [--effort E] [--untrusted] [--keep-session]
              [--fresh] [--quiet] <repo> "<prompt>" turns=<n> cost=<usd> min=<n>
canccu-worker --unlock <repo> <key>
canccu-worker --kill <repo> <key>
```

- **The key**: `--key K`, else the issue number the prompt starts with. A numeric key (an issue)
  and `--keep-session` (a package) keep the session id in `workers/<repo>-<key>.id`, so every
  later run resumes it; any other key (a review, an answerer, a planner) starts fresh, so a
  reviewer never resumes the worker's session or an older review. `--fresh` starts a new session
  even for those (a follow-up run with a handoff, below).
- **`--effort E`**: passed to `claude` as `--effort` (`low`, `medium`, `high`, `xhigh`, `max`);
  without it, none: the account's.
- **Where**: an issue runs in its own worktree, `workers/worktrees/<repo>/issue-<n>`; `--dir D`
  runs in an existing worktree instead (the reviewer's at the PR head, a package's).
- **Worker**: `--name '#<n>' <repo> "<n> <prompt>"`. **Reviewer**: `--key review-<pr> --dir
  …/review-<pr> --name 'review#<pr>' --untrusted`. **Answerer**: `--key answer-<n> --untrusted`
  in the issue's worktree, or the main clone when there is none. **Planner**: `--key plan-<m> --untrusted` in a fresh worktree.
- **`--untrusted`**: `claude` runs with `--setting-sources user --strict-mcp-config`, so the
  checkout's `.claude/settings*.json` (hooks, `env`, `apiKeyHelper`) and `.mcp.json` servers
  never load: a PR cannot add a hook that runs during its own review. The flag reaches the run
  as an argument, never through the environment, so it cannot leak into later windows. Workers
  keep their project settings: they work on our own branch.
- **Budgets**: `turns=`, `cost=` (USD) and `min=` are required; the run is stopped at any of
  them. A run whose log is silent for `STALL_MIN` minutes, while no process its tools started
  (the tree below `claude`) is new or spends CPU, is killed as stalled: a long test run with
  short output is not a stall, a hung command waiting idle is. Claude's own CPU does not count.
- **Temp dir**: with `RUN_TMPDIR=disk` (the default) a run's `TMPDIR`, `TMP` and `TEMP` are a
  dir of its own, `workers/tmp/<repo>-<key>.<pid>` (mode 700), on disk and outside the worktree,
  so venvs, builds and compiler caches never fill a RAM `/tmp` nor show as untracked files. The
  run removes it when it ends, also when it is stopped or killed (read-only dirs, such as a Go
  module cache, included). Each pass of `canccu-dispatch` removes the dirs whose run is gone
  (its lock does not name that pid alive) and that are over an hour old, and logs `removed <n>
  stale run temp dirs`; `canccu-dispatcher doctor` warns when `workers/tmp` holds over 5 GB.
  `RUN_TMPDIR=system`: the run keeps the inherited `TMPDIR`. Caches a tool keeps in the home
  directory are not cleaned. The run's rules tell it to use `$TMPDIR`, never `/tmp`.
- **tmux**: every run (worker, reviewer, fix-check, answerer) has a tmux server of its own: its
  `TMUX_TMPDIR` is a new dir `/tmp/canccu-tmux.<random>` (short, since a socket path holds 107
  bytes at most) and `TMUX`/`TMUX_PANE` are unset, so a `tmux new-session` a tool of the run
  calls never lands on the host's server. When the run ends, also when it is stopped, every
  server with a socket in that dir is killed and the dir removed. A run killed before it could
  clean up leaves the dir's path in its temp dir (`.tmux`): the sweep above ends its servers
  and removes the dir with it. With `RUN_TMPDIR=system` there is no run temp dir, so a hard-killed
  run's tmux server and its `/tmp/canccu-tmux.*` dir stay.
- **Containers**: a run's tag, `canccu_<project>_<key>` (lowercased; any other character but
  `a-z0-9_-` in the project, and but `a-z0-9-` in the key, a `-`, so `web`, `web_x` and `web-x`
  never share a tag), reaches it as `CANCCU_RUN` and as `COMPOSE_PROJECT_NAME`; its rules tell it to
  start every container with `--label canccu.run=$CANCCU_RUN` and to run `docker compose` without
  `-p`. A container, network or volume with the label, or of a Compose project with that name,
  is the run's. It outlives the run while its unit is open (a test database the next run reuses)
  and goes, with its volumes, when the unit merges or closes and at `canccu-stop --forget`
  (`#<K>: removed container <name> …` in the log). Each pass also removes the tagged objects of
  this project that no unit (its worker, answerer and PR reviewer), no live run and no planner's
  worktree holds: `sweep (no unit or run holds them): removed …`. An untagged container is never
  touched; `canccu-dispatcher doctor` names those running for over 2 days, and warns when `/tmp`
  or memory has under 10% free.
- **Background work**: a headless run exits when its turn ends, so a command or subagent it
  left running in the background is lost. The stream reader counts each one started with
  `run_in_background` until a later event names its id as done; a run that ends with one still
  pending gets the status `error: ended with background work pending`, never `done`.
- **The exit report** is `workers/<repo>-<key>.last`; its first line carries the status (`done`,
  `error: …` (`error: ended with background work pending` among them), `blocked`, `stopped: <which budget>`, `stalled: …`, `crashed (exit N)`), and just
  before it `fresh` or `resume`: how the run's session started. Each finished or killed run adds one line to
  `workers/spend.log` (the format: [`state.md`](state.md#the-spend-log)). `WORKER_EFFORT` (the
  dispatcher sets it from `HEALTH_EFFORT` for the health pass) becomes `--effort`, as does the flag `--effort`.
- `ADD_DIRS` become `--add-dir` flags; the rules' `EXCLUSIVE_WORKER_RE` stops two matching issues
  from running at once in a repo.
- **No run holds a GitHub token**: `GH_TOKEN`, `GITHUB_TOKEN` and `REVIEWER_TOKEN_FILE` are removed
  before the engine starts, sent empty into every window (overriding what the tmux server
  inherited), and unset again before `claude` starts. Runs use the project's `gh` config dir
  ([`projects.md`](projects.md)).

### The pre-push check

With `PRE_PUSH_CMD` set (#328; off by default), every worker run installs a `pre-push` hook in its
own linked worktree (a per-worktree `core.hooksPath` under its git dir, through
`extensions.worktreeConfig`; the clone and other worktrees keep theirs). The hook runs the command
under `PRE_PUSH_MAX_SEC` with the files changed against `origin/<base>` (deleted ones left out) as
its arguments and in `CANCCU_CHANGED_FILES`, one per line; a failure or a timeout refuses the push
with the last 80 lines of its output. The dispatcher's push of a merge of main runs it with no `ulimit -v`, under `PRE_PUSH_MAX_SEC` + 120 s (#617). A run without the setting removes the hook. The run's Claude
session also gets a `PreToolUse` guard on Bash that refuses `git push`/`git commit` with
`--no-verify` (or `commit -n`) or a `-c core.hooksPath=` override, also inside a `bash -c` string
or `$(…)`, and logs `#<n>: warning: the worker tried git --no-verify; refused` (or
`git -c core.hooksPath`) to `dispatch.log`. The guard is best-effort, not a shell parser; the worker prompt says a refused push means fix first, then push again. The
doctor shows the command per project and flags one that is not on `PATH` nor in the clone.

## Follow-up runs

A resumed session reloads the whole earlier conversation and re-reads it on every turn: measured,
about 8× the cost per turn of a fresh run. So a worker's follow-up (a review fix round, a red-CI
fix, `needs work`, a merge of main that conflicts, a comment, after a usage stop) starts a fresh
session (`--fresh`) in the same worktree and branch, unless `RESUME_ON` names its kind (default
`answer,plan`: the answer to its `Question:` and a plan's OK, where the conversation itself matters).
The fresh session's prompt is the safety block (`SAFETY_BLOCK`: stop on a question with
`Question:`, never merge, rebase, force-push or touch `accepted`, no self-review, no subagents or
background commands, the 5-line report), then the task, then a short handoff: the PR's link and
body (`Decisions made:`, `Follow-up:`), `git log origin/main..HEAD --oneline`, uncommitted files,
the worker's last report (`.last`), and the unit and its branch, with the repo's AGENTS.md and
CLAUDE.md named as the full rules. Only the task is cut, at 14,000 characters; the rest goes whole.
A red CI's failure digest over 3,000 characters goes to `workers/<repo>-<K>.ci.md`, with its start
in the task and the file named.

Each follow-up but a continuation (`limited`, `crash`, `continue`) saves its task beside the handoff
(`handoffs/<K>.task`, `kind: <kind>` on its first line). A run cut off by the usage limit or a crash
with no handoff gets it again ("The task of the run that was cut off: …"), and its kind picks the
model, the effort and the run type: a cut fix goes on as a fix. The next follow-up overwrites the
file; a run that ends `done` removes it.

**The prompt as a file.** The engine writes every run's prompt to `workers/<repo>-<K>.prompt` (mode
600) and hands the run that path, not the text: tmux refuses an argument over 16 KB. The run reads
the file and removes it.

- **Merge of main**: by script, never an AI run, when git merges cleanly: `git merge --no-edit
  origin/main` in the worktree and a normal push to the PR's branch (never a rebase or a
  force-push). Only when the worktree has the PR's branch checked out and no uncommitted changes
  (untracked files do not count); else the fix run is told main is not in and to merge it first.
  A conflict aborts the merge, and a fresh session gets the conflicting paths: once per head, so
  a run that pushed no resolution leads to `needs-you`. A fetch or push that fails 3 passes in a
  row leads to `needs-you` with git's error.
- **Red CI**: main is merged in first and CI runs again (another merged PR may have caused it);
  still red with main in, each of its failed GitHub Actions runs is rerun whole, once per head
  (`gh run rerun <id>`), so a flaky check costs no AI run (a run with jobs still running is waited for at most `CI_WAIT_MIN` minutes from the check start; a rerun
  GitHub refuses as already running waits the same way while GitHub reports the run in progress
  or queued, else at most 10 minutes; then `needs-you`). Still red with only known flaky checks
  failed: one more rerun, then `needs-you`, never a fix run (Red CI and flaky checks, below). Else a red that looks like no fault
  of the PR gets one more rerun per head instead of a fix run, logged as `CI red on <sha7> looks
  like no fault of the PR (<reason>); rerun again before any fix run`: every failed job timed out
  or was cancelled, the same job is red on main's head too (its newest run there), or a failed
  job's log has a `CI_INFRA_PATTERN` line (`infra: <line>`). Still red after that, a fresh
  fix session gets the failing jobs' digest (`gh run view --job <id> --log-failed`, read once
  per job; [`config-runs.md`](config-runs.md)). Every
  `needs-you` of a red CI ends with `; failed: <the failed checks>`.
- **Caps**: two budgets per PR, so red CI never uses up the review's fix round: at most
  `FIX_ATTEMPTS` (default 2) automatic red-CI fix runs, and at most `REVIEW_FIX_ATTEMPTS`
  (default 1) automatic review fix runs (a full review's `changes`, and the extra round of
  `FIX_EXTRA_IF_FEWER`); past either, `needs-you`. `needs work` rounds and the fix round your
  comment continues are yours and never count.
- **Per machine**: a fix run (review fix, red CI, `needs work`) runs on `FIX_MODEL` and
  `FIX_EFFORT`. Their defaults are empty, as before (`MODEL`, no `--effort`); each machine sets
  its own in `~/.canccu/config`, so a release never changes another machine's models.

## Locks

A lock (`workers/<repo>-<key>.lock`) records the run's pid with its start time and its tmux window
id with the session and window name. It is alive only while that pid runs with the same start
time, or that window exists with the same session and name, so a pid or window id reused after a
reboot never counts. Processes and windows are only ever killed through `canccu-worker --kill`,
which kills a pid only if its command line is that run's, and a window only if it still matches:
the dispatcher never touches a process or window it did not create. When something lives but
nothing matched, the lock stays and `--kill` fails, so a second session never starts on the
issue. `--unlock` clears a stale lock (no process, no window); `canccu-dispatcher doctor` lists
them.

## Guards in the code

- Every `gh`, `jq` and `git` call runs under `timeout` (`guard`), so a hung call never hangs a
  pass.
- Never `pgrep -f` or `pkill -f` with the caller's own command line.
- Never kill a tmux session or window the dispatcher did not create.

## Red CI and flaky checks

Every check that was red and turns green on a head's rerun (the first or the second) is a flake,
recorded in `flakes.log` in the project's dir: `<epoch>\t<pr>\t<sha>\t<check>\trerun-green`. A
check that dropped a PR from the merge queue and was enqueued again (below) gets the same line
with `requeued` and the merge group's sha.

A check is **known flaky** when `CI_FLAKY_CHECKS` (`grep -E`, anchor it yourself) matches its name, or
`flakes.log` has at least 2 lines for it in the last 14 days. A head still red after the rerun with
every failed check known flaky gets one more whole rerun (the one a red that is not the PR's would
get), then `needs-you` ("known flaky check(s) … still red after two whole reruns"): never a fix run,
and nothing counts against `FIX_ATTEMPTS`. It is judged once no job of the failed runs still runs.

### Merge queue removals

A PR the queue removed for failed checks is enqueued again (`enqueuePullRequest`, pinned to the
passed head) once per head (`mq_requeue`), when every failed job of its newest merge group built
since the merge was armed is known flaky, or the red looks like no fault of the PR (as for a red
CI head). The log says `#<n> PR #<pr>: merge queue removed it on <checks> (known flaky|not its
own); enqueued again once`, each check gets its `flakes.log` line, and `MERGE_WAIT_MIN` starts
over. It is judged once no run of that group still goes. Else, and on a second removal of the same
head, `needs-you` names the failed runs; a failed enqueue adds `: enqueuing again failed (gh)`.
