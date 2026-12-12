<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Review before 1.0: engine and state

Part of [`review-1.0.md`](review-1.0.md), read at the commit it names.

## Engine and state

Read: bin/canccu-dispatch, bin/canccu-run, bin/canccu-stop, bin/canccu-pause, bin/canccu-resume, libexec/canccu-worker, libexec/canccu-nudge-hook, libexec/canccu-guard-hook, libexec/canccu-pre-push, libexec/canccu-brief, lib/canccu-common.sh, lib/canccu-engine.sh, lib/canccu-kv.sh, lib/canccu-claim.sh, lib/canccu-upgrade.sh, lib/canccu-units.sh, lib/canccu-stateformat.sh, lib/canccu-holds.sh, lib/canccu-runs.sh, lib/canccu-continue.sh, lib/canccu-resume.sh, lib/canccu-exits.sh, lib/canccu-followup.sh, lib/canccu-actions.sh, lib/canccu-pipeline.sh, lib/canccu-usage.sh, lib/canccu-pace.sh, lib/canccu-share.sh, lib/canccu-containers.sh, lib/canccu-config.sh, lib/canccu-config.default, lib/canccu-fixbudget.sh, lib/canccu-version.sh, lib/canccu-stream.py, lib/canccu-actionslog.sh, lib/canccu-deps.sh, lib/canccu-projects.sh, lib/canccu-pack.sh, hosts/max.conf, hosts/pro.conf, docs/reference/engine.md, docs/reference/state.md, docs/reference/usage.md, all in full.

- **E1. A failed cleanup writes one log line per file (#320).**
  Kind: quality
  Severity: low
  Where: lib/canccu-engine.sh:134
  Evidence: `rm_tree` runs `rm -rf` with its stderr going to the log. A review whose container probe left root-owned files wrote about 27,000 `Permission denied` lines, and the directories stay on disk (evidence 8, #320).
  Fix: count rm's errors and log one line per tree; the container's own user fix is #320's.
  Size: S
  Saves: log noise and disk. No tokens, but a leader that reads the log reads less.

- **E2. The hand resume's missing functions are fixed at the base; #324 still lacks its test.**
  Kind: quality
  Severity: low
  Where: bin/canccu-run:29
  Evidence: evidence 8 names the hand resume failing with `resume_budget`/`run_mark` not found (#309, then #324). The code disagrees for the base: `lib/canccu-runs.sh:367` sources `lib/canccu-continue.sh` since #311 (2026-11-25), and #324 was seen on an earlier build. #324's other asks are still open: a test through `canccu-run`'s own entry point, and the misleading `usage` reason.
  Fix: do the rest of #324 (the entry-point test and the reason text), then close it.
  Size: S
  Saves: a hand fix by the leader when the command path breaks again.

- **E3. A follow-up cut off by the usage limit or a crash loses its task.**
  Kind: both
  Severity: high
  Where: lib/canccu-followup.sh:95
  Evidence: a fresh follow-up's task (the `needs-work` comments, the findings, the CI digest) lives only in that run's prompt. Cut off by the hard limit, `reap_worker` keeps an empty handoff (lib/canccu-pipeline.sh:63) and the next run gets `limited_task`: "check git status … then continue the task", with no task (lib/canccu-resume.sh:103). `crash_task` (lib/canccu-exits.sh:49) says the same after a crash, and the handoff carries the crashed run's report, not its task. This is what happened to this PR: the first deep round was cut off before a push, the resumed run did not know about it, and the product owner wrote the whole task again into the issue and paid a second `needs-work` round. The prompt is in the cut-off run's `.last`, so nothing new has to be fetched.
  Fix: `resume` saves the task of a follow-up that is not itself `limited`, `crash` or `continue` beside the handoff (`handoffs/<K>.task`); `limited_task` and `crash_task` put it in when there is no handoff, and it goes with the handoff file once the next run is done.
  Size: S
  Saves: a whole lost follow-up run and a round of the product owner each time a follow-up is cut off.

- **E4. The prompt cap cuts the handoff of a long follow-up.**
  Kind: both
  Severity: medium
  Where: lib/canccu-runs.sh:344
  Evidence: `resume` builds `SAFETY_BLOCK`, the task cut to 14,000 characters, then the handoff (lib/canccu-actions.sh:90); `run_worker` cuts the whole prompt to 8,000 (`oneline 8000`). A red CI's digest alone may hold 12,000 (lib/canccu-cidigest.sh:103), so the run loses the digest's end, the whole handoff (the PR link, the branch, "never create the branch again or open a second PR", the test rule) and the closing "Do not review your own work". docs/reference/engine.md:110 says only the end of the handoff can be cut. The prompt reaches the run as an argument of `tmux new-window` (lib/canccu-engine.sh:307), whose message size tmux limits, so raising the cap is no fix.
  Fix: give each part its share in `resume`: the task gets 8,000 less the block and the handoff, and the CI digest goes to the run as a file (`workers/<repo>-<K>.ci.md`) with its first 3,000 characters inline, as `findings_inline` does for review findings.
  Size: S
  Saves: the turns a CI fix run spends finding its branch and PR again, and the digest characters that are paid for and then cut.

- **E5. The weekly limit never nudges a running worker.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-usage.sh:74
  Evidence: `usage_tick` nudges only at the 5-hour `USAGE_STOP`. From `USAGE_WEEKLY_DRAIN` (90 %) nothing new starts, but a running worker goes on until the hard weekly limit stops it mid-step: no WIP commit, no push, no handoff, and with E3 no task either. The back-off then lasts until the weekly reset, so the unpushed work waits days in the worktree.
  Fix: nudge running workers from a weekly share near the end too (`USAGE_WEEKLY_STOP`, default 97), with the same hook and handoff.
  Size: S
  Saves: the unpushed tail of each run the weekly limit stops, and E3's lost round.

- **E6. A fix run cut off or crashed continues on the build model.**
  Kind: tokens
  Severity: low
  Where: lib/canccu-actions.sh:94
  Evidence: only the kinds `fix`, `ci` and `needs-work` get `FIX_MODEL` and `FIX_EFFORT` (`fix_kind`). Their `limited`, `crash` and `continue` follow-ups are other kinds, so they run on `MODEL` with no effort and are logged as `build`. On a host with a cheaper `FIX_MODEL` than `MODEL` the rest of the fix costs the build's price, and `--costs` counts it as building.
  Fix: save the interrupted kind with E3's task and use it for the model, the effort and the run type.
  Size: S
  Saves: the difference between the two models on each continued fix, and a true split of fix and build cost.
