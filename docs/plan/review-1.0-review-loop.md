<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Review before 1.0: review loop

Part of [`review-1.0.md`](review-1.0.md), read at the commit it names.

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
