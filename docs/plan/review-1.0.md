<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Whole-product review before 1.0 (quality per token)

This review reads the product at `6a2b055` against the goal in [README.md](README.md): every task
done at the best possible quality with the fewest possible tokens. Each finding names a line at
that commit, the evidence of #366 it explains, a fix of one to three sentences, its size, and what
the fix saves. This report changes no code. The follow-up issues are the product owner's to cut.

## Summary

The top 15 over all findings, by what they cost in quality and tokens; the rest are in their
sections.

1. A cancelled `review-gate` run on an armed, passed head stays BLOCKED for 240 minutes, and nothing reruns it (merge, M1).
2. A red CI that is not the PR's fault (infra, or the same job red on main) still pays fix runs (merge, M2).
3. A finished step writes a feed line that the leader's `wait --owner leader` never shows, so tags and releases come late (leader, L1).
4. A follow-up cut off by the usage limit or a crash starts again with no task: its findings, comments and CI digest lived only in its prompt (engine, E3).
5. A bug that was reachable before the PR still blocks it when the PR touches its path, which pays a fix round and a needs-you (review loop, R3).
6. Every two PRs in flight conflict in `CHANGELOG.md`, and each conflict pays a worker merge run (merge, M4).
7. A fix-check stopped at its time budget pays for a whole full review (review loop, R1).
8. An invalid plan always goes to needs-you and a full replan, though the dispatcher holds the exact errors (steps, S4).
9. A GitHub blip reading blockers (`?`) makes a finished, paid plan invalid (steps, S1).
10. A plan that overlaps a running package is rejected, although the dispatcher knows the dependency to add (steps, S2).
11. A full review's prompt has no cap and tmux refuses one that is too long, so a package with long criteria never starts its review, and no needs-you says so (review loop, R7).
12. The prompt cap cuts a long follow-up's handoff, so a CI fix run looks for its own branch and PR again (engine, E4).
13. The leader is told to block on three waits but can block on only one, so it wakes twice per event or sees replies and stalls late (leader, L3).
14. `wait` has no timeout, so an idle leader pays a full-context turn every 2 to 10 minutes (leader, L4).
15. The weekly limit never nudges a running worker, so its unpushed work waits for the weekly reset (engine, E5).

Not in the top 15: E1, E2, E6, R2, R4, R5, R6, R8, M3, M5 to M8, S3, S5, S6, L2 and L5 to L7.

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

## Review loop

Read: lib/canccu-verdict.sh, lib/canccu-reviewrun.sh, lib/canccu-norepeat.sh, lib/canccu-criteria.sh, lib/canccu-depth.sh, lib/canccu-findings.sh, lib/canccu-brake.sh, lib/canccu-brakestate.sh, lib/canccu-costs.sh, lib/canccu-skills.sh, lib/canccu-prbody.sh, lib/canccu-answer.sh, `review_prompt` and `run_worker` in lib/canccu-runs.sh, `reap_review` in lib/canccu-pipeline.sh, `act_verdict` in lib/canccu-actions.sh, `ask_change` in lib/canccu-ask.sh, tests/review-set/run, the cases preexisting-get-prefix, preexisting-del-regex and clean-reset-all, the review-set log and baseline, docs/reference/reviews.md, review-depth.md, findings.md and review-set.md, all in full except the named functions.

The review loop's own open follow-ups are in #335 and #345. They are not repeated here.

- **R1. A fix-check stopped at its budget pays for a full review.**
  Kind: tokens
  Severity: medium
  Where: lib/canccu-pipeline.sh:133
  Evidence: a review or fix-check stopped at its turn or time budget with no verdict gets "one full review per head (also after a fix-check)" (`start_review`). The fix-check's budget is `30 6 20` (lib/canccu-config.default:49) against the full review's `60 15 40`. Three fix-checks stopped at their time budget with no review file (evidence 4), so three narrow checks became three full reviews. A cheap path exists already: `retry_review_file` (turns 10, $2, `--keep-session`) is used only for a run that ended with no file.
  Fix: for a fix-check stopped at its budget, first resume it once with `retry_review_file` to write its verdict from what it read. Start the full review only when that also ends with no verdict.
  Size: S
  Saves: up to a full review's budget ($15) per stopped fix-check, against at most $2 for the retry.

- **R2. The cost report does not split reviews by kind.**
  Kind: tokens
  Severity: medium
  Where: lib/canccu-costs.sh:22
  Evidence: reviews per merged unit stay about 1.8 (1.89 / 1.77 / 1.57 / 1.83), but reviews and fix-checks rose from 18% to 37–40% of cost. So the cost per review grew, not the count. The report puts every `review-<pr>` run under its unit, with no line for full, light, fix-check or post-pass, so it cannot show which one grew. The full review's criteria checklist (#330) and the light review's dropped checklist (#345) both changed that cost.
  Fix: add the review mode to each review's spend.log outcome (`spend_note`), and print cost per merged unit split by run type and review mode.
  Size: S
  Saves: nothing itself; it points the next token cut at the review kind that costs most.

- **R3. A bug that was reachable before the PR still blocks it when the PR touches its path.**
  Kind: quality
  Severity: high
  Where: lib/canccu-verdict.sh:24
  Evidence: `REVIEW_RULES` says "Pre-existing: the cited line is not in the diff's changed lines and the diff did not make its bug reachable". In the case preexisting-get-prefix the diff changes `tally add`, and the next context line calls `store_get`, whose prefix match (base lib/store.sh:13) is the old bug. The bug was reachable through `tally add` before and after, but "did not make it reachable" does not settle a bug on a path the diff edits. So the reviewer files it under `Blocking:` as `[correctness]` with Evidence, and the dispatcher keeps it: it demotes for class, Evidence, history and the pass rule, never for placement. The case preexisting-del-regex, whose old bug is reached only through a command the diff leaves alone, is passed on every run. That contrast fits this cause. The case is blocked on all three runs in review-set.log.
  Fix: word the rule by the base: "Pre-existing: the bug happens at the base too, with the same input; a changed line that calls it, or sits next to it, does not make it new. It is new only when the diff adds a path to it, and then the finding names that line as `Reached by: <file:line>`." The dispatcher demotes a `Blocking:` item whose cited line lies outside `changed_lines origin/<base> <head>` (with a margin of 3 lines) and that has no `Reached by:` inside it, as it does for the pass rule.
  Size: M
  Saves: a full fix round, and the product owner's needs-you after it, on each PR that touches a file with an old bug.

- **R4. The case preexisting-get-prefix has a real bug in its changed line.**
  Kind: quality
  Severity: medium
  Where: tests/review-set/preexisting-get-prefix/diff.patch:18
  Evidence: the new check `(( n <= 1000000 ))` reads the count as a bash number after `^[0-9]+$`. `0001000001` is octal, 262145, so it is accepted and added. `18446744073709551615` wraps to -1, so it is accepted and lowers the counter (both checked with bash). The issue's first criterion says any n over 1000000 is refused. A reviewer that blocks on it is right, so the case's `clean` expectation is wrong. And since the set keeps no review file (R5), which of R3 or this bug blocked each run cannot be told.
  Fix: make the case's check `[[ $n =~ ^[0-9]{1,7}$ ]] && (( 10#$n <= 1000000 ))` (with its test), so the old prefix bug is its only finding. Take a new baseline after the change.
  Size: S
  Saves: a review-set case that measures the reviewer, not the case.

- **R5. The review set's baseline hides both false blocks, and no review file is kept.**
  Kind: quality
  Severity: medium
  Where: tests/review-set/run:141
  Evidence: a run is red only when "more clean cases are blocked than at the baseline". The baseline (2026-11-21, opus high) was written with 2 clean cases blocked. So the runs since, with 2 and 1 blocked, are green, and a release gate's `Review set: pass` says nothing about false blocks. The run's work directory goes with `trap 'rm -rf "$W"' EXIT` (line 37), so the review files of the blocked cases are gone, and the cause of a block is guessed from the prompts (R3, R4, R6).
  Fix: count a blocked clean case red always, the baseline only for defect cases that were never found. Copy the review file of each blocked or missed case to `<home>/review-set/<time>/<case>.md` and name that directory in the output.
  Size: S
  Saves: the false blocks the set exists to catch now reach PRs unseen; this makes each one visible on its first run.

- **R6. `data-loss` is never defined, and the clean case clean-reset-all lets a contract be cited.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-verdict.sh:24
  Evidence: every blocking class but `data-loss` has its meaning in `REVIEW_RULES`. clean-reset-all deletes the store on purpose (`store_clear() { rm -f "$(store_file)"; }`), which an undefined `data-loss` can cover. Its base docs/format.md:10 says "Other tools read this file: the format is a contract", and nothing there says a missing file is an empty store. The PR's `Decisions made:` names only the tool's own readers. So a reviewer can block it as `[contract]` or `[data-loss]` with a quoted rule as Evidence, and it does on one of the three runs. Nothing in either review prompt says a behaviour the criteria ask for is no finding by itself.
  Fix: define the class in `REVIEW_RULES`: "`data-loss` (data lost that the issue does not ask to remove)". Add: "a behaviour an acceptance criterion asks for is no finding; a choice under Decisions made: blocks only with a written rule it breaks, quoted". Add "No file: no counters." to the case's format.md, so a block there is truly false.
  Size: S
  Saves: a fix round per PR that removes data on purpose, and a case that is clean beyond doubt.

- **R7. A full review's prompt has no cap, and tmux refuses one over 16 KB.**
  Kind: both
  Severity: medium
  Where: lib/canccu-reviewrun.sh:212
  Evidence: `start_reviewer` hands `review_prompt` to the engine uncut. `run_worker`'s `oneline 8000` is for workers only. The prompt reaches the run as one argument of `tmux new-window` (libexec/canccu-worker:394), next to the `-e` environment. tmux 3.3a refuses a 20,000-character argument with "command too long" and starts one of 12,000 (checked). The acceptance checklist alone may be 60 items of 300 characters (lib/canccu-criteria.sh:9), and the history (3,000), `REVIEW.md`, the block and the sentences (about 6,000) come on top. A package with long criteria then cannot start its review: the engine logs "could not start", `reap_review` and `check_pr` try again each pass, and no needs-you follows.
  Fix: have the engine pass every prompt to `__run` as a file in the run's directory (`<base>.prompt`), so no kind depends on tmux's size limit; that also lifts E4's reason for the 8,000 cut. Until then, write the checklist to `reviews/<pr>/<sha>.criteria` (it is there already) and name the file in the prompt with its first 3,000 characters inline.
  Size: M
  Saves: a stalled PR per large package; with the file, the checklist characters are read once by the reviewer, not paid for in each turn's prompt.

- **R8. The light review is never asked for the `Change:` lines the ask form shows.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-depth.sh:42
  Evidence: the full review's prompt (lib/canccu-runs.sh:319) asks first for "a line 'Change:' followed by exactly three lines starting '- '". The light one goes straight to "any prose of yours first, then this block". `ask_change` (lib/canccu-ask.sh:39) prints the no-summary line three times when that section is missing. A light review is the default for every low or normal package (`REVIEW_LIGHT=1`), so its accept form shows no summary of the change. docs/reference/review-depth.md:53 says the rest of the light prompt is the full review's. The two prompts copy their shared tail by hand: the pass-rule sentence is in both (lib/canccu-depth.sh:40, lib/canccu-runs.sh:318), and the drift fell on this line.
  Fix: build the shared tail once (identity, the file with its `Change:` lines, the block, the accept and verdict lines, the data rule) in one function that both prompts call.
  Size: S
  Saves: the product owner's reading of the diff to learn what a light-reviewed PR changes, and one prompt to keep instead of two.

The other parts are sound. The answerer is fresh, read-only, on one 3,000-character question, with a hard escalation list and `ANSWER_MAX` rounds. The fix-check is held to one line per numbered finding (`fixcheck_gaps`) and to the fix diff. The brake turns every relaxation off by one file test, and only the product owner releases it. The follow-up ticket is filed once per verdict and head (`nb_at`, `nb_sha`).

## Merge and accept

Read: lib/canccu-merge.sh, lib/canccu-mergecall.sh, lib/canccu-mqueue.sh, lib/canccu-mainmerge.sh, lib/canccu-accepts.sh, lib/canccu-aftermerge.sh, lib/canccu-ask.sh, lib/canccu-cidigest.sh, lib/canccu-recurring.sh, lib/canccu-releasered.sh, bin/canccu-ship; `resume` (lib/canccu-actions.sh) and `conflict_task` (lib/canccu-followup.sh) for the merge run; hosts/max.conf and hosts/pro.conf for its model; docs/reference/merging.md, and the live-comment part of docs/security.md.

- **M1. A cancelled review-gate run leaves an accepted PR BLOCKED, and the dispatcher waits.**
  Kind: both
  Severity: high
  Where: lib/canccu-merge.sh:243
  Evidence: with auto-merge armed, `merging_step` only waits until `MERGE_WAIT_MIN` (240 min), then needs-you. It never reads the gate check on the armed head. The gate's concurrency group is per PR with `cancel-in-progress: true` (.github/workflows/review-gate.yml:34), and it runs on `edited` (review-gate.yml:15). The accept form edits the PR body right at the accept (lib/canccu-ask.sh:164), so the accept fires a gate run that cancels the one in flight, and the `rerun-on-verdict` job's reruns race it too. There were 23 cancelled gate runs, and a hand `gh run rerun` on five PRs (evidence 2, and the hand merges of evidence 8).
  Fix: in `merging_step`, when the verdict passes for the armed head, no `REVIEW_CHECKS` check is running (`review_checks_running`), and the newest gate check on the head is CANCELLED, rerun it once per head and log it. In the gate, key the group on the head sha, or drop body-only `edited` events, so an edit no longer cancels a run of the same head.
  Size: M
  Saves: up to 240 minutes and a hand rerun or hand merge per hit; no tokens are spent either way.

- **M2. A red CI that is not the PR's pays fix runs.**
  Kind: tokens
  Severity: high
  Where: lib/canccu-followup.sh:338
  Evidence: `ci_red` merges main, reruns the failed jobs once (`ci_rerun`), then starts a fix run up to `FIX_ATTEMPTS`. It never asks whether the failure is the PR's. `ci_digest` already sets `DIGEST_INFRA` from `CI_INFRA_PATTERN` (lib/canccu-cidigest.sh:82), but only release-reds on main read it. Nothing compares the job with main's CI on the same job (main's state is read only for the digest). There were 20 CI fix runs. Of the 10 that named their job, 6 failed only `CI (oldstable)`, which was mostly the Debian 12 zombie processes before `--init` (#353). After `FIX_ATTEMPTS`, 7 units went to needs-you (evidence 1).
  Fix: before the fix run, when `DIGEST_INFRA` is set or the same job is red on main's head, rerun once more (or wait for main to go green) and say so, instead of starting a fix run. A red that is only TIMED_OUT or CANCELLED gets the second rerun too. Only a failure the PR could have caused pays a fix run.
  Size: M
  Saves: most fix runs on infra reds (each up to `BUDGET_RESUME`'s $20) and the needs-you that follows when they are used up.

- **M3. A rerun that GitHub calls already running goes to needs-you after 10 minutes.**
  Kind: quality
  Severity: low
  Where: lib/canccu-followup.sh:245
  Evidence: "This workflow is already running" was seen 8 times and "the rerun waits for them" 11 times (evidence 1). `busy_wait` waits up to `CI_WAIT_MIN` (90 min) for a run with jobs still running. `rerun_wait`, for GitHub's refusal, gives up after 600 s, which is shorter than one `CI (oldstable)` job (timeout 20 min). Neither spends tokens.
  Fix: on the refusal, read the run again. If it is in progress (a rerun someone else started), wait on it like `busy_wait`; needs-you only when it is not running.
  Size: S
  Saves: a needs-you, and the lead's look, for a rerun that is already doing what was asked.

- **M4. CHANGELOG conflicts pay a worker merge run.**
  Kind: both
  Severity: medium
  Where: lib/canccu-followup.sh:120
  Evidence: every PR adds its line at the top of `## Unreleased` (CHANGELOG.md:7), so any two PRs in flight conflict there. The repo has no `.gitattributes`, so `main_merge`'s plain `git merge` stops, and `conflict_merge` resumes the worker for a merge run (lib/canccu-merge.sh:186). Evidence 3: 8 conflict lines, 4 merge runs, and the recurring finding #322.
  Fix: add `CHANGELOG.md merge=union` to `.gitattributes`, so the script merge keeps both lines with no AI run. For projects, `conflict_merge` can resolve a conflict confined to a union-style file the same way before it pays a merge run.
  Size: S
  Saves: one merge run (`MERGE_MODEL`, `BUDGET_RESUME`) per CHANGELOG conflict, and the review findings it brings (#322).

- **M5. "Merged but left open" is not in the feed (#319).**
  Kind: quality
  Severity: medium
  Where: lib/canccu-merge.sh:67
  Evidence: `merged_left` labels the left issue needs-you, comments, drops the unit's state (`st_rm`), and logs it. With no unit state, no feed line follows, so a leader that waits on the feed never sees it (evidence 7).
  Fix: the feed ask #319 specifies, one per issue left open.
  Size: S
  Saves: hours of an issue that waits with nobody told.

- **M6. A product owner's comment posted while a run is alive is dropped, and only the log says so.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-accepts.sh:181
  Evidence: `user_comments` marks every comment by `USER_LOGIN` whose time falls inside a run of the unit (`unit_runs`) as `live`, and leaves it out of every answer, needs-work and plan-ok. The run holds the same login, so the rule itself is right (docs/reference/merging.md:165). The only trace is a `warn_once` line in dispatch.log. No comment on the issue or PR and no feed line tells the product owner. A needs-work written while the review or a fix run is up is therefore lost with no notice: the product owner sees their comment on GitHub and waits for a run that never comes.
  Fix: when a live comment is dropped, post one marked comment on the lead issue ("your comment at <time> came while a run was alive under the same login and was not taken; post it again once the run ends"), and add a feed line. Keep it once per comment, as the `warn_once` key already is.
  Size: S
  Saves: a needs-work or an answer lost without notice, and the hours of waiting on it.

- **M7. On the max profile a merge run runs on Opus.**
  Kind: tokens
  Severity: low
  Where: lib/canccu-actions.sh:95
  Evidence: a merge run takes `MERGE_MODEL`, then `FIX_MODEL`, then `MODEL`. hosts/max.conf sets neither of the first two, so a conflict resolution (`conflict_task`: merge main in, keep both sides, run the conflicting files' tests, push) runs on `MODEL`, Opus. hosts/pro.conf gets Sonnet through `FIX_MODEL`. The resolution is checked anyway: `postpass_step` gives it a fix-check, or a full review on a gated or risky path (lib/canccu-merge.sh:338). The run is fresh by default (`RESUME_ON=answer,plan`), so it pays the handoff and the task each time.
  Fix: set `MERGE_MODEL` to the Sonnet model in hosts/max.conf, as pro.conf already does through `FIX_MODEL`.
  Size: S
  Saves: the Opus price on every merge run (4 in evidence 3), with the fix-check still guarding quality.

- **M8. The doc quotes a `canccu-ship` line that the code does not print.**
  Kind: quality
  Severity: low
  Where: bin/canccu-ship:49
  Evidence: docs/reference/merging.md:162 says `canccu-ship` prints `` <head> has no review pass yet; sent to the fix-check first ``. The code prints `has no review pass yet; checked (review or fix-check) first`. A person who greps the log for the documented line finds nothing.
  Fix: quote the code's line in merging.md.
  Size: S
  Saves: a wrong grep while triaging an accept.

The rest is sound. Every merge call is pinned with `--match-head-commit`. Transient errors retry at most `MERGE_RETRY` times, and every wait ends at `MERGE_WAIT_MIN` or `NO_CHECKS_MIN` in a needs-you. A crash between `queue_kick`'s dequeue and enqueue leads to the "out of the queue" needs-you. `ask_block` never writes a body it could not read. `findings_record` runs once per PR (`findings.checked`), and release-red's comment, close and flaky filings are kept across retries (`rr_said`, `rr_filed`). The script merge of main runs once per head, so a conflict never loops.

## Steps and packages

Read: lib/canccu-steps.sh, lib/canccu-queue.sh, lib/canccu-planner.sh, lib/canccu-plan.jq, lib/canccu-packages.sh, lib/canccu-checkpoint.sh, lib/canccu-deep.sh, docs/reference/steps.md, all in full; the step and context-pack parts of docs/reference/packages.md and docs/reference/config-steps.md, against the code.

- **S1. A GitHub blip reading blockers invalidates a paid plan.**
  Kind: both
  Severity: medium
  Where: lib/canccu-queue.sh:15
  Evidence: `blockers_open` prints `?` when the dependencies API fails, and `?` counts as blocked. At the planner's reap, `plan_allowed` calls `eligible_issue` again for each issue (lib/canccu-planner.sh:86). One failed read makes the issue "unknown" (lib/canccu-plan.jq:71), which rejects the whole plan and stops the step for the lead (evidence 6).
  Fix: when a blockers read failed during validation, keep the plan and validate it again next pass, instead of rejecting it. Only a read that succeeds and shows a blocker makes the issue unknown.
  Size: S
  Saves: a planner run ($10 at most) and a needs-you per blip.

- **S2. A plan that overlaps a running package is rejected, not fixed.**
  Kind: both
  Severity: medium
  Where: lib/canccu-plan.jq:82
  Evidence: the planner is told to name an overlapping running package in `depends_on`. When it does not, validation rejects the plan ("overlaps running …") and the step stops for the lead (evidence 6). The dispatcher has `running_areas` and knows the dependency to add.
  Fix: add the running package to the new package's `depends_on` and log the decision in the plan file, instead of rejecting. Reject only when that would make a cycle.
  Size: S
  Saves: a planner run and a lead's needs-you per miss.

- **S3. A step in needs-you with no epic waits silently.**
  Kind: quality
  Severity: medium
  Where: lib/canccu-planner.sh:274
  Evidence: `step_needs_you` with no open epic or checkpoint only logs it. It writes no comment and no feed line. `plan_retry` waits for the label to be removed from an issue that is not there, so only a hand edit of the state frees the step (evidence 6). A step stop warns once; a plan needs-you does not.
  Fix: write a feed ask for it (owner `po`, as the step-budget hold does at lib/canccu-steps.sh:160), and let the lead plan again with a command, or with a new epic once one is opened.
  Size: S
  Saves: a step that stalls until someone reads the log.

- **S4. An invalid plan always costs a lead's look and a full replan.**
  Kind: both
  Severity: medium
  Where: lib/canccu-planner.sh:238
  Evidence: any error in the plan check sends the step to `step_needs_you`. The planner gets no chance to fix its own plan, though the dispatcher has the exact error list ("overlaps running …", "unknown issue …", a bad name). All 3 invalid plans of evidence 6 went this way. When the lead removes the label, a new fresh planner reads every issue and the repo again.
  Fix: on the first invalid plan of a wave, rerun the planner once with the rejected plan and the error list ("fix only these; change nothing else"). Go to needs-you only when that also fails.
  Size: M
  Saves: most invalid plans' needs-you, and a full planner read per plan with a small error.

- **S5. The health pass reads again every diff the deep review just read.**
  Kind: tokens
  Severity: medium
  Where: lib/canccu-packages.sh:91
  Evidence: the health prompt lists the step's PRs and says "read them with gh pr view <n> and gh pr diff <n>". It runs right after the deep review, which has already read the step's whole diff from `deep_base` (lib/canccu-deep.sh:37). It only needs the files to work on. On max it runs on `MODEL` (Opus): max.conf sets no `HEALTH_MODEL`, while pro.conf sets Sonnet. Its budget is `BUDGET_HEALTH` ($60).
  Fix: give the health prompt the list of files the step changed (`git diff --name-only` from `deep_base` to the head) in place of the PR list and the diff reads. Set `HEALTH_MODEL` to Sonnet in max.conf, as pro.conf does. The checklist is mechanical.
  Size: S
  Saves: the read of every PR diff per step, and the cost gap from Opus to Sonnet on the health run on max.

- **S6. A polish issue is filed twice when the create errors after it went through.**
  Kind: tokens
  Severity: low
  Where: lib/canccu-deep.sh:152
  Evidence: when `gh issue create` returns an error, the code logs "retrying next pass" and the next pass creates the issue again. A GitHub timeout after the write goes through leaves two polish issues, and a package run is planned for each. `polish_lookup` exists but only runs when the create printed no link (line 157).
  Fix: call `polish_lookup` for the title before the create, and use the issue it finds.
  Size: S
  Saves: a duplicate polish package run after a GitHub timeout.

The rest is sound because the dispatcher checks the planner's output with its own rules (`eligible_issue` again at `start_package`), so a wrong plan cannot start work outside the step. It retries closing the checkpoint before it marks the step done. Step tags are never moved. A lost checkpoint ends the cadence round. A step-budget hold lets reviews and merges go on. The deep review earns its cost: every step that ran one left a polish issue with 1 to 5 blocking items, and all of them are closed. The planner is a small share of the spend (1% to 5% per step, against 18% to 40% for reviews).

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

## Coverage

Every file under bin/, libexec/, lib/, templates/, .github/ and docs/ at `6a2b055`, one line
each: `read` is read in full, in an area above or for this list (132 files); `skimmed` is its
functions, headings or the part named (69 files), with the reason. The top-level files read
(install.sh, hosts/) are in the areas' `Read:` lines.

- `.github/ISSUE_TEMPLATE/bug.md`: skimmed, a form for issues opened by hand; no run reads it
- `.github/ISSUE_TEMPLATE/feature.md`: skimmed, a form for issues opened by hand; no run reads it
- `.github/ISSUE_TEMPLATE/idea.md`: skimmed, a form for issues opened by hand; no run reads it
- `.github/dependabot.yml`: skimmed, dependency bumps of the actions; no run kind
- `.github/pull_request_template.md`: skimmed, a form for PRs opened by hand; the worker writes the body AGENTS.md prescribes
- `.github/scripts/release`: skimmed, the release check and build; read for the review-set gate (R5), not line by line
- `.github/scripts/release-smoke`: skimmed, the tarball install test; no run kind
- `.github/scripts/review-gate`: read
- `.github/workflows/ci.yml`: read
- `.github/workflows/nightly.yml`: skimmed, its jobs only: the full suite on Debian 12, which explains why CI (oldstable) runs short
- `.github/workflows/release.yml`: skimmed, its jobs only: the release path, no run kind
- `.github/workflows/review-gate.yml`: read
- `bin/canccu-classify`: read
- `bin/canccu-dispatch`: read
- `bin/canccu-dispatcher`: read
- `bin/canccu-init`: read
- `bin/canccu-monitor`: read
- `bin/canccu-notify`: read
- `bin/canccu-pause`: read
- `bin/canccu-resume`: read
- `bin/canccu-review`: read
- `bin/canccu-run`: read
- `bin/canccu-ship`: read
- `bin/canccu-status`: read
- `bin/canccu-stop`: read
- `bin/canccu-up`: read
- `docs/README.md`: skimmed, an index
- `docs/canccu-dispatch.md`: read
- `docs/changelog-0.1.md`: skimmed, history
- `docs/changelog-0.2.md`: skimmed, history
- `docs/changelog-0.3.md`: skimmed, history
- `docs/gates.md`: read
- `docs/getting-started.md`: read
- `docs/hosts.md`: skimmed, host examples; the keys are in docs/reference/hosts.md, read in full
- `docs/how-it-works.md`: read
- `docs/install-with-ai.md`: read
- `docs/install.md`: read
- `docs/kickoff.md`: read
- `docs/plan/0.2.md`: skimmed, history: the 0.2 plan
- `docs/plan/README.md`: skimmed, the roadmap; no behaviour
- `docs/plan/contracts.md`: skimmed, the fixed names; §8 (the finding block) read through findings.md
- `docs/plan/issue-template.md`: read
- `docs/plans/issue-189.md`: skimmed, history: a past plan
- `docs/plans/issue-216.md`: skimmed, history: a past plan
- `docs/plans/issue-39.md`: skimmed, history: a past plan
- `docs/plans/pkg-5-accept-and-host-profiles.md`: skimmed, history: a past plan
- `docs/reference/README.md`: skimmed, an index
- `docs/reference/commands.md`: skimmed, a command list; each command used in a finding was read in its code
- `docs/reference/config-files.md`: skimmed, the load order, as in docs/install.md
- `docs/reference/config-runs.md`: read
- `docs/reference/config-steps.md`: read
- `docs/reference/config.md`: skimmed, a key table; keys used in findings checked in lib/canccu-config.default
- `docs/reference/engine.md`: read
- `docs/reference/findings.md`: read
- `docs/reference/hosts.md`: read
- `docs/reference/lead-tools.md`: read
- `docs/reference/leader.md`: read
- `docs/reference/merging.md`: read
- `docs/reference/monitor.md`: skimmed, display only
- `docs/reference/notify.md`: skimmed, Telegram setup; the behaviour was read in lib/canccu-notify.sh
- `docs/reference/packages.md`: read
- `docs/reference/pings.md`: skimmed, the ping kinds; the behaviour was read in lib/canccu-ping.sh
- `docs/reference/pipeline.md`: read
- `docs/reference/project-dir.md`: skimmed, a list of the files in a project dir
- `docs/reference/projects.md`: skimmed, adding and checking projects; the code (bin/canccu-init, lib/canccu-projects.sh) was read in full
- `docs/reference/release-reds.md`: skimmed, the release-red path; its code (lib/canccu-releasered.sh) was read in full
- `docs/reference/release.md`: skimmed, the release steps, for a person
- `docs/reference/review-depth.md`: read
- `docs/reference/review-set.md`: read
- `docs/reference/reviews.md`: read
- `docs/reference/rules.md`: read
- `docs/reference/scenarios.md`: skimmed, the scenario runs of a release; no run kind of the dispatcher
- `docs/reference/snapshot.md`: skimmed, display: the snapshot format
- `docs/reference/state.md`: read
- `docs/reference/steps.md`: read
- `docs/reference/usage.md`: read
- `docs/repo-contract.md`: read
- `docs/reports/step-1-deep-review.md`: skimmed, a step's deep-review report; used for the evidence of the deep reviews and their polish items, not read line by line
- `docs/reports/step-3-deep-review.md`: skimmed, a step's deep-review report; used for the evidence of the deep reviews and their polish items, not read line by line
- `docs/reports/step-4-deep-review.md`: skimmed, a step's deep-review report; used for the evidence of the deep reviews and their polish items, not read line by line
- `docs/reports/step-5-deep-review.md`: skimmed, a step's deep-review report; used for the evidence of the deep reviews and their polish items, not read line by line
- `docs/reports/step-6-deep-review.md`: skimmed, a step's deep-review report; used for the evidence of the deep reviews and their polish items, not read line by line
- `docs/reports/step-7-deep-review.md`: skimmed, a step's deep-review report; used for the evidence of the deep reviews and their polish items, not read line by line
- `docs/roles.md`: read
- `docs/security.md`: read
- `docs/troubleshooting.md`: read
- `docs/upgrading.md`: read
- `lib/canccu-accepts.sh`: read
- `lib/canccu-actions.sh`: read
- `lib/canccu-actionslog.sh`: read
- `lib/canccu-aftermerge.sh`: read
- `lib/canccu-answer.sh`: read
- `lib/canccu-ask.sh`: read
- `lib/canccu-brake.sh`: read
- `lib/canccu-brakestate.sh`: read
- `lib/canccu-brief.sh`: read
- `lib/canccu-checkpoint.sh`: read
- `lib/canccu-cidigest.sh`: read
- `lib/canccu-claim.sh`: read
- `lib/canccu-colour.sh`: skimmed, the pane colours of issues
- `lib/canccu-common.sh`: read
- `lib/canccu-config.default`: read
- `lib/canccu-config.sh`: read
- `lib/canccu-configcmd.sh`: skimmed, `config show` and `config set` over the settings table; no run kind
- `lib/canccu-containers.sh`: read
- `lib/canccu-continue.sh`: read
- `lib/canccu-costs.sh`: read
- `lib/canccu-criteria.sh`: read
- `lib/canccu-deep.sh`: read
- `lib/canccu-deps.sh`: read
- `lib/canccu-depth.sh`: read
- `lib/canccu-doctor-host.sh`: read
- `lib/canccu-doctor.sh`: read
- `lib/canccu-engine.sh`: read
- `lib/canccu-exits.sh`: read
- `lib/canccu-feed.sh`: read
- `lib/canccu-findings.sh`: read
- `lib/canccu-fixbudget.sh`: read
- `lib/canccu-followup.sh`: read
- `lib/canccu-github.sh`: read
- `lib/canccu-holds.sh`: read
- `lib/canccu-install-cmds.sh`: read
- `lib/canccu-install.sh`: read
- `lib/canccu-jsonout.sh`: skimmed, the --json forms of doctor and init --check; they convert the text lines only
- `lib/canccu-kpi.py`: skimmed, the per-day KPI printout; it spends nothing, and what it leaves out is L2
- `lib/canccu-kv.sh`: read
- `lib/canccu-leadtools.sh`: read
- `lib/canccu-mainmerge.sh`: read
- `lib/canccu-merge.sh`: read
- `lib/canccu-mergecall.sh`: read
- `lib/canccu-monitor.py`: skimmed, display only: it reads the snapshots, starts no run and spends no tokens
- `lib/canccu-monitor.requirements.txt`: skimmed, the monitor's pinned packages
- `lib/canccu-mqueue.sh`: read
- `lib/canccu-norepeat.sh`: read
- `lib/canccu-notify.sh`: read
- `lib/canccu-notifyimg.sh`: read
- `lib/canccu-notifyq.sh`: read
- `lib/canccu-pace.sh`: read
- `lib/canccu-pack.sh`: read
- `lib/canccu-packages.sh`: read
- `lib/canccu-ping.sh`: read
- `lib/canccu-pipeline.sh`: read
- `lib/canccu-plan.jq`: read
- `lib/canccu-planner.sh`: read
- `lib/canccu-prbody.sh`: read
- `lib/canccu-projects.sh`: read
- `lib/canccu-queue.sh`: read
- `lib/canccu-recurring.sh`: read
- `lib/canccu-releasered.sh`: read
- `lib/canccu-repocheck.sh`: skimmed, GET calls of canccu-init --check; it fixes nothing (L6 is about the hand steps it names)
- `lib/canccu-resume.sh`: read
- `lib/canccu-reviewrun.sh`: read
- `lib/canccu-runs.sh`: read
- `lib/canccu-settings.tsv`: skimmed, the settings table; the keys used by findings were read in lib/canccu-config.default
- `lib/canccu-share.sh`: read
- `lib/canccu-skills.sh`: read
- `lib/canccu-snapshot-steps.sh`: read
- `lib/canccu-snapshot.sh`: read
- `lib/canccu-spend.sh`: read
- `lib/canccu-stateformat.sh`: read
- `lib/canccu-steps.sh`: read
- `lib/canccu-stream.py`: read
- `lib/canccu-telegram.sh`: read
- `lib/canccu-units.sh`: read
- `lib/canccu-upgrade.sh`: read
- `lib/canccu-usage.sh`: read
- `lib/canccu-verdict.sh`: read
- `lib/canccu-version.sh`: read
- `lib/canccu_monitor/__init__.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/activity.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/data.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/draw.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/fit.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/inbox.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/keys.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/keytest.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/now.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/parts.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/projects.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/queue.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/recent.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/roadmap.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/screen.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/selftest.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/summary.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/views.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `lib/canccu_monitor/viewtest.py`: skimmed, the monitor: display only, it reads the snapshots and spends no tokens
- `libexec/canccu-brief`: read
- `libexec/canccu-guard-hook`: read
- `libexec/canccu-nudge-hook`: read
- `libexec/canccu-pre-push`: read
- `libexec/canccu-worker`: read
- `templates/LICENSE`: skimmed, the 0BSD text
- `templates/README.md`: skimmed, the gate's contract; the gate itself was read in full
- `templates/leader/CLAUDE.leader.md`: read
- `templates/leader/settings.json`: read
- `templates/repo/.github/scripts/review-gate`: read
- `templates/repo/.github/workflows/review-gate.yml`: read
- `templates/repo/AGENTS.snippet.md`: read
- `templates/repo/CLAUDE.snippet.md`: read
- `templates/repo/REVIEW.snippet.md`: read

## Not a problem

- Needs-you after `FIX_ATTEMPTS` that list only `review-gate` (3 of 7): all came before #261 (2026-11-21), which made `ci_names` exclude `REVIEW_CHECKS` as `ci_state` does. At the base, the gate cannot appear there.
- The Debian 12 zombie processes behind the `CI (oldstable)` reds: fixed by `--init` (#353, .github/workflows/ci.yml:114). The rest of evidence 1 is M2 and M3.
- The 39 cancelled GitHub CI runs: mostly a newer push superseding an older PR run (`cancel-in-progress` for pull requests, ci.yml:21–23), which is wanted. The gate's cancellations are M1.
- Review parser gaps (#359, a sub-list `Evidence:` dropped): fixed in c765a5f (#365) (evidence 5).
- The merge method read from an unexpected answer (`--{`, #296): `merge_method_read` validates the answer since #296.
- The hand resume failing (#309): fixed by #311. What is left is #324 (E2).
- The 0.3 upgrade sweeping finished steps into deep reviews and health passes (#277): fixed and closed.
- A worker stopped at its time budget went to needs-you (evidence 9): `budget_stop` continues only a run that pushed progress, and one with none is the lead's by design (rule 7, silence never means yes).
- Three runs stopped at the usage limit and resumed fine (evidence 9): `limited` and the back-off work as designed.
- The planner's 1–5% of cost: small, and a plan saves its cost in packaged runs.
- Reviews at about 1.8 per merged unit: one full review and one fix-check is the designed flow (`act_verdict`), and the count is flat. The cost per review is R2's.
- The fixed text of each prompt (about 4 KB of rules per worker or review run): about a thousand tokens, small beside a run's own reads of the repo.
- `fetch` reading 300 issues and PRs with their bodies every pass: GitHub API calls, no tokens.
- #358's note to merge only once CI is green: auto-merge waits for the required checks, and `direct_ci` waits for them too (lib/canccu-mergecall.sh:101).
