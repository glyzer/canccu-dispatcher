<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Review before 1.0: install, docs and the leader

Part of [`review-1.0.md`](review-1.0.md), read at the commit it names.

## Install, docs and the leader

Read: templates/leader/CLAUDE.leader.md, templates/leader/settings.json, lib/canccu-feed.sh, lib/canccu-leadtools.sh, lib/canccu-brief.sh, libexec/canccu-brief, bin/canccu-dispatcher, lib/canccu-notify.sh, bin/canccu-notify, lib/canccu-notifyq.sh, lib/canccu-ping.sh, install.sh, bin/canccu-up, lib/canccu-install-cmds.sh, bin/canccu-init, lib/canccu-doctor.sh, lib/canccu-doctor-host.sh, lib/canccu-install.sh, docs/reference/leader.md, docs/reference/lead-tools.md, docs/getting-started.md, docs/kickoff.md, docs/install-with-ai.md, .github/workflows/review-gate.yml, .github/workflows/ci.yml, all in full; lib/canccu-snapshot.sh, lib/canccu-snapshot-steps.sh, bin/canccu-status, lib/canccu-telegram.sh and lib/canccu-notifyimg.sh skimmed (display, or the Telegram transport).

- **L1. A finished step's feed line never reaches the leader.**
  Kind: quality
  Severity: high
  Where: lib/canccu-feed.sh:208
  Evidence: evidence 7 says a finished step adds no feed line. The code disagrees in part: `step_done` writes `info step-done` (lib/canccu-checkpoint.sh:109) with owner `-`. But the leader waits with `canccu-dispatcher wait --owner leader` (templates/leader/CLAUDE.leader.md:90), and `feed_wait` with an owner shows only that owner's lines. So the leader never wakes for the step's end. The 0.4.0 tag and the 0.5.0 release came about 2 hours late.
  Fix: give the step-done line the leader as owner when `LEADER=on`, since the release work that follows a step is the leader's. Or let `wait --owner leader` also show owner-less `step-done` lines.
  Size: S
  Saves: the hours between a step's end and its release.

- **L2. The leader's cost is not in the cost per merged unit.**
  Kind: tokens
  Severity: low
  Where: lib/canccu-spend.sh:153
  Evidence: the issue says the leader session's usage is not measured. The code disagrees in part: `kpi_report` reads the leader's transcripts (`leader_transcripts`) and reports its tokens per day. But only for a leader started in the project's `leader/` dir, and the cost per merged unit ($5.52 → $2.26) leaves it out. So the hand work of evidence 8 costs tokens that no unit shows.
  Fix: add the leader's cost per day as a line of the cost report, beside the cost per merged unit.
  Size: S
  Saves: nothing itself; it makes the leader's share visible, so cuts to it can be measured.

- **L3. The leader has three waits and can block on only one.**
  Kind: both
  Severity: medium
  Where: templates/leader/CLAUDE.leader.md:67
  Evidence: the leader is told to use `wait --owner leader --ack` for the feed (line 67), `watch` for log lines and stalls (line 69), and `watch --file <the inbox>` for the product owner's Telegram replies (line 76). A Bash call blocks on one of them. Replies go only to `$CANCCU_HOME/inbox` (lib/canccu-notify.sh:332), stalls only to `watch`, and `watch`'s default pattern (bin/canccu-dispatcher:142) repeats the feed's accept, needs-you, checkpoint and is-done events. So the leader either wakes twice for one event or misses a reply or a stall while it waits on the other source.
  Fix: write a feed line (owner leader, kind `reply`) for each kept Telegram reply and one for each stall, and tell the leader to use only `wait`. Keep `watch` for people at a terminal.
  Size: M
  Saves: the second wake for each event, and replies or stalls the leader sees late.

- **L4. `wait` has no timeout, so an idle leader pays a turn every few minutes.**
  Kind: tokens
  Severity: medium
  Where: lib/canccu-feed.sh:207
  Evidence: `feed_wait` loops (`while :; … sleep 5`) until a line comes. A Claude Code Bash call stops at its timeout (2 minutes by default, 10 at most), and the leader then takes a model turn with its whole context to start the wait again. templates/leader/settings.json sets no Bash timeout, and the template names none. On a quiet night that is one full-context turn every 2 to 10 minutes.
  Fix: `wait --timeout <s>` that exits with its own code when nothing came; set `BASH_DEFAULT_TIMEOUT_MS` and `BASH_MAX_TIMEOUT_MS` in the kit's settings.json `env`; and say in the template to pass the long timeout.
  Size: S
  Saves: most idle turns of a leader session (not measured today, see L2).

- **L5. The leader runs on the account's default model.**
  Kind: tokens
  Severity: low
  Where: bin/canccu-up:39
  Evidence: canccu-up starts the leader as `CANCCU_ACTOR=leader claude` with no `--model`, so it gets the account's default (Opus on a max plan). Its work is mostly mechanical: ack a line, read a brief, run `canccu-ship`, reply on Telegram. Every other run kind has a model setting and a profile value.
  Fix: a `LEADER_MODEL` setting passed as `--model`, with Sonnet in the profiles; the leader can still ask for more on a release.
  Size: S
  Saves: the price gap between the two models on every leader turn.

- **L6. The repo's setup PR is hand work.**
  Kind: quality
  Severity: low
  Where: bin/canccu-init:223
  Evidence: canccu-init prints seven hand steps. Step 3 is to copy templates/repo/.github into the repo through a PR. docs/getting-started.md:107 has the person do it, and docs/install-with-ai.md:131 (step 8) has an AI agent follow the doc to do it. canccu-init already has the clone and `gh`.
  Fix: `canccu-init --setup-pr` opens that PR (the gate files and the CLAUDE.md and AGENTS.md snippets); the person still reviews and merges it.
  Size: M
  Saves: a hand step per repo, and its mistakes (a missed file, an old copy).

- **L7. getting-started lists limits that are gone.**
  Kind: quality
  Severity: low
  Where: docs/getting-started.md:96
  Evidence: "Known limits" says to keep a test suite well under 10 minutes (#26) and never to run two dispatchers on one repo (#15). Both issues are closed, and the claim (lib/canccu-claim.sh) keeps one dispatcher per repo across hosts.
  Fix: remove the paragraph, or point it to the claim in docs/reference/hosts.md.
  Size: S
  Saves: a person working around a limit that is no longer there.

The docs make the leader or a person do this work, which the dispatcher could do:

- check that the polish issue holds every blocking item of the deep report (templates/leader/CLAUDE.leader.md:35). The dispatcher has both lists and could give the counts in the polish feed line;
- turn the `Follow-up:` and `Roadmap note:` lines into issues (docs/reference/leader.md:182). The dispatcher could file them as drafts for the leader to keep or close;
- close Telegram topics by hand when `LEADER=on` (lib/canccu-notify.sh:254). The dispatcher could close them when the item is acked;
- open the setup PR (L6), and set the repo variable `REVIEWER_LOGIN` (bin/canccu-init:221), whose value canccu-init already has from the config and could set with `gh variable set`;
- pick up replies and stalls from separate waits (L3).

The rest is sound because: the install stages the new version and switches it in one rename, refuses to switch while a run uses the old one, prunes old versions and keeps the venv's owner; notify and ping write a record before they send, count a timeout as sent so nothing is sent twice, and queue under a cap with a digest; the feed hands out ids under a lock, and `feed_ack` acks only lines up to the given id; doctor only reads; CI cancels only older runs of the same ref, and the oldstable job runs the short set.
