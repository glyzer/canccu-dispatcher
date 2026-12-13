<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# A project's dir

Part of the reference; the index is [`README.md`](README.md). The state's format and a unit's
fields are in [`state.md`](state.md). Every file in `~/.canccu/projects/<name>/`:

| Path | What |
|---|---|
| `config`, `rules` | [`config.md`](config.md), [`rules.md`](rules.md) |
| `gh/` | The project's own `gh` login (`hosts.yml`, mode 600) ([`projects.md`](projects.md)) |
| `state/<K>` | One file per unit the dispatcher manages (`<n>`, `pkg-<m>-<name>`, `pkg-<m>-health`), `key=value` lines ([`state.md`](state.md#a-units-state)) |
| `steps/<m>` | A step's state, with `steps/<m>.keys` (its run keys, for its budget), `.packages` (one line per finished package), `.notes` (follow-ups and roadmap notes), `.plan-<w>.json` (each wave's plan) and `.plan-<w>.rejected.json` |
| `workers/` | The run engine's state: locks, logs, `.last` reports, session ids, worktrees, `usage.json`, `spend.log`, `.nudge` files ([`engine.md`](engine.md)) |
| `reviews/<pr>/<sha>.md` | A reviewer's review of that head, which the dispatcher posts; `<sha>.findings.md` the full review's findings for the fix-check (or, after your `needs work` on a fix-check's open items, those items and your comments, rebuilt each time from `<sha>.open.md`, the open items that fix-check left); `reviews/<pr>.sha`, `.mode`, `.effort` and `.model` what the PR's latest reviewer works on, at which effort and on which model, and `.light` the head its light review ran on ([`review-depth.md`](review-depth.md#the-light-review)) |
| `reviews/<pr>/<sha>.criteria` | The numbered acceptance checklist the full review of that head was given; none for a light review, a fix-check or a unit with no criteria |
| `reviews/<pr>/history` | The PR's blocking findings, one tab-separated line per finding left after the dispatcher's demotions, for each verdict acted on: `<sha> <class> <file> <line or a-b> <open\|fixed\|answered>`. A fix-check marks each `open` line it does not raise again `fixed`; an accept, or a `needs work` that starts a new cycle, marks every `open` line `answered`. Rewritten whole, never half ([`findings.md`](findings.md#no-repeats)) |
| `reviews.log` | One tab-separated line per posted verdict (contracts §8), append only: `<time> <pr> <sha> <full\|fixcheck> <pass\|changes> <b> <n> <p> <demoted> <classes> <kept>`: UTC time, the kind (a post-pass check is `fixcheck`), the effective verdict, the blocking findings left, the count line's non-blocking and pre-existing numbers, the findings moved out of `Blocking:`, the blocking classes left (comma-separated, or `-`), the `Pre-existing:` items the review brake kept blocking (absent in older lines: 0; `--kpi-review` does not count them as demoted) ([`findings.md`](findings.md)) |
| `followups` | Tab-separated `<key> <issue> <part>` lines, one per follow-up ticket made (`step-<m>`, `fast`; the last line of a key is the one filed into); the `step-<m>-wave-<w>`, `-health` and `-deep` keys of before #223 are read by the deep review only ([`reviews.md`](reviews.md)) |
| `handoffs/<K>.md` | The handoff a run stopped by the usage limit ended with, for the fresh session after the reset ([`usage.md`](usage.md#after-the-reset)) |
| `handoffs/<K>.task` | The task of the unit's last follow-up, its kind on the first line, for a run that goes on after a cut or a crash ([`engine.md`](engine.md#follow-up-runs)) |
| `questions/<K>.txt` | The question a worker stopped with, for its answerer |
| `pings/<n>` | The state issue n was last pinged for ([`pings.md`](pings.md)) |
| `notify/`, `inbox` | The Telegram records, and the product owner's replies for the leader ([`notify.md`](notify.md)) |
| `digest/<date>.md` | The daily digest |
| `findings.log` | One tab-separated line per key (class + file) of a merged PR's posted verdicts, written once per PR when it merges, append only: `<time> <pr> <class> <file>` (epoch seconds); `FINDINGS_RECUR=0` writes nothing ([`findings.md`](findings.md#recurring-findings)) |
| `findings.checked` | One PR number per line: the PRs whose keys were checked against `FINDINGS_RECUR`; a pass killed before this line retries the check on the PR's next merge pass without writing its `findings.log` rows twice |
| `merged.log` | One line per merged PR of a managed issue: time, issue, PR, how (`auto`, `accepted`, or `by hand` when the dispatcher did not arm it), title |
| `recurring` | One tab-separated line per key with a recurring-finding issue: `<class> <file> <issue>` ([`findings.md`](findings.md#recurring-findings)) |
| `brake` | While the review brake is on: `<time> <trigger>` ([`reviews.md`](review-depth.md#the-review-brake)); removed only by `canccu-dispatcher brake release` |
| `brake-baseline` | The brake's baseline, written once: `<time> <escaped/PR> <rounds/PR> <PRs counted>` |
| `brake-released` | Written by `brake release`: the newest merged PR then; the trigger waits for a later one ([`review-depth.md`](review-depth.md#the-review-brake)) |
| `regressions` | The brake's cache of escaped defects, rewritten at most once an hour: `at <epoch>`, then one tab-separated `<issue or PR> <the PR it names>` line per `Regression of:` |
| `workers/spend.log` | One tab-separated line per run, written when it ends ([`state.md`](state.md#the-spend-log)) |
| `accepts.log` | One tab-separated line per `canccu-ship` accept, written before it merges: the epoch, the unit (`<n>` or `pkg-<m>-<name>`), the PR, the head sha it accepts, the actor (`po`, or `leader` with `CANCCU_ACTOR=leader`) ([`merging.md`](merging.md#the-accept-channels)) |
| `answers.log` | One line per question an answerer answered, with the link to its comment |
| `flakes.log` | One line per check that turned green on a rerun (`rerun-green`) or that was enqueued again after it dropped a PR from the merge queue (`requeued`): epoch, PR, sha, check, which, tab-separated ([`engine.md`](engine.md#red-ci-and-flaky-checks)) |
| `want` | The project's wait for a shared slot, rewritten by every pass: `n` (the runs it could not start for want of a slot of `TOTAL_CAP`; 0: none), `cap` (its `CAP`), `until` (the epoch the wait holds to); removed when the dispatcher exits ([`projects.md`](projects.md#fair-share-of-total_cap)) |
| `last_start` | When the project's engine last started a run (ns since the epoch): the fair share's tie rule |
| `state.format` | The format of `state/` and `steps/`: one number ([`state.md`](state.md#the-state-format)) |
| `dispatch.log` | One line per action, each starting with its UTC time (`2030-11-05T12:00:00Z`; lines written by an earlier release have the host's local time, `2030-11-05 12:00:00`, and readers accept both), plus the raw output of the commands (prefixed `  │ `) |
| `events`, `heartbeat` | The feed, one line per event a person must act on, and the file every pass touches ([`leader.md`](leader.md#the-feed)) |
| `watch.offsets`, `stall.seen`, `stall.fed` | Where `canccu-dispatcher watch` stopped reading each file, when `stall` last printed each item, and when the pass last wrote each one as a leader `stall` line ([`lead-tools.md`](lead-tools.md)) |
| `actions.log` | One line per command a person or the leader ran (contracts §7), tab-separated: `<time> <actor> <command> <unit or -> <result>`. The actor is `po`, `leader` or `run` (the `CANCCU_ACTOR` marker; not a boundary); the command is `canccu-ship`, `canccu-pause [--finish]`, `canccu-resume [--usage]`, `canccu-stop [--forget]`, `canccu-run`, `canccu-notify`, or `config set <KEY>` / `config unset <KEY>` (the key, never the value); the result is `ok` or the refusal's first line. Append only; `canccu-dispatcher leader brief` shows the last 10 ([`commands.md`](commands.md#commands)) |
| `feed.open` | `<key>=<id>` of the open feed items no unit's state holds (holds, checkpoints, PRs labelled `needs-you`), and `leader_ack=<id>`: the highest line the leader acknowledged |
| `.running` | Present while the dispatcher loops; one left at its start means a stop it did not plan |
| `dispatch.pid`, `.dispatch.lock` | The running dispatcher and its lock |
| `paused` | Present while paused: empty for `canccu-pause` (no new run at all), `finish` for `canccu-pause --finish` (work in flight goes on) ([`pipeline.md`](pipeline.md#one-pass)) |
| `gh_limit` | The epoch until which passes pause for a GitHub rate limit ([`pipeline.md`](pipeline.md#one-pass)); removed when it has passed |
| `pace` | `since=<epoch>` while the project is ahead of the week with `PACE` on ([`usage.md`](usage.md#pacing)) |
| `.disk-low` | Present while free space is below `DISK_MIN_MB`, so the hold is logged once |
| `status.json` | The status snapshot, written after every pass ([`snapshot.md`](snapshot.md)) |
| `.warned-*` | The last recurring warning of a kind, so it is logged once |
| `blocked/<n>` | Issue `n`'s old `blocked` label was set by an earlier release (a `waiting` run): the only kind that stops holding by itself |
| `planok/<n>` | Issue `n`'s plan was OK'd and its plan PR merged: the next start builds it |
| `forgot/<n>` | Issue `n` was let go with `canccu-stop --forget`: an old `in-progress` label does not get its PR adopted. Removed when `ready` brings the issue back |
