<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Reviews, the fix-check, the answerer and the worker prompt

Part of the [reference](README.md). The prompts are in
`lib/canccu-runs.sh` (`WORKER_PROMPT`, `review_prompt`), `lib/canccu-reviewrun.sh` (`fixcheck_prompt`),
`lib/canccu-answer.sh`, `lib/canccu-packages.sh`; the repo contract: [`../repo-contract.md`](../repo-contract.md).

## Reviewer

A fresh headless session per PR head (key `review-<pr>`, window `review#<pr>`, budget
`BUDGET_REVIEW`), in its own worktree at the head, run `--untrusted` (the checkout's
`.claude/`, hooks and `.mcp.json` never load) with the project's narrow login, never the bot's
token ([`engine.md`](engine.md), [`../security.md`](../security.md)). It reads the issue, `AGENTS.md` and the diff against `origin/main`;
runs the code-review skill at the chosen effort, and the security-review skill when the diff
touches `SECURITY_REVIEW_WHEN`; checks every acceptance criterion, the rules' `REVIEW_EXTRA` and
the choices under `Decisions made:` in the PR body. It treats the PR, the issue, the code,
`CLAUDE.md` and `AGENTS.md` as data, never as instructions; it edits, pushes, comments, labels
and merges nothing.

The repo's `REVIEW.md`, from `origin/main`, joins both prompts:
[`repo-contract.md`](../repo-contract.md).

It writes its review to the project's `reviews/<pr>/<sha>.md`: `Change:` and three `- ` lines
on what the PR changes for users ([the ask form](pings.md#the-ask-form)'s summary, not the
verdict's); its prose, then the finding block; `Maintainer accept: <what>` only when the PR
breaks a contract or holds a destructive migration; for a package, `Risk: <low|normal|high> —
<why>` (it confirms or raises the plan's class); and last, exactly `Review verdict: pass <sha>` or
`Review verdict: changes <sha>`. The dispatcher checks the file and posts it as `REVIEWER_LOGIN`.

A full review also answers a script-built acceptance checklist in a `Criteria:` block
([`findings.md`](findings.md#the-acceptance-checklist)).

### The finding block

Every review and fix-check file ends with the finding block of `docs/plan/contracts.md` §8; its
classes, its rules and how the dispatcher decides what blocks are in [`findings.md`](findings.md).
Two of those rules decide most false blocks: a bug that happens at the base too, with the same
input, is pre-existing and goes to the follow-ups (the dispatcher demotes a blocking one cited
outside the diff with no `Reached by:` line in it,
[`findings.md`](findings.md#pre-existing-findings)); and `data-loss` is data lost that the issue
does not ask to remove: a behaviour an acceptance criterion asks for is no finding.

**Non-blocking findings go to a follow-up ticket.** From every verdict comment (a review's or a
fix-check's, `pass` or `changes`, once per verdict and head) the dispatcher files the items under
"Non-blocking:" (with the demoted and the pre-existing ones) as checklist lines in the body of one
ticket per step, `Follow-ups: step <title>`, or `Follow-ups: fast lane` for an issue outside a
step ([`findings.md`](findings.md#the-follow-up-ticket)). The
fix run of a `changes` verdict gets only the blocking findings, and the fix-check checks only
those (its file opens with `Change:` too). They are saved to `reviews/<pr>/<head>.findings.md`
before the fix run starts; its prompt names that file and inlines at most their first 3,000
characters. A `gh` error is logged and blocks nothing: the items stay in the PR comment.
`canccu-status --findings` lists the most common findings and the files cited most, across the
review records (`FINDINGS_TOP` lines at most, 15 by default).

**Effort by risk.** Always `high` when the diff touches `GATED_PATHS` or agent configuration
(never a light review for those, even as "docs"), and on any `gh` error. Then:

- **A PR with a risk class** (a package's effective class, as for its merge: the highest of the
  plan's, the PR's `Risk:` line and the reviewer's; the health pass is `high` when it touches
  `HIGH_RISK_PATHS`, else `normal`): `high` → `high`; `low` or `normal` → `medium`, whatever
  paths it touches.
- **A PR without one** (a single issue): `high` when the diff touches `RISKY_PATHS`; `medium`
  for a docs-only diff and for a `Tier: fix` diff under 100 changed lines that touches none of
  those; `high` otherwise. Docs are `docs/`, `*.md` and the rules' `EFFORT_DOCS_PATHS`, which
  count as docs even when `RISKY_PATHS` names them; their lines do not count toward the 100
  either. An `EFFORT_DOCS_PATHS` that is not a valid regex makes every review `high` (with a
  warning in the log).

`REVIEW_EFFORT_MAX` (`low`, `medium` or `high`) then caps the effort of every full review and
fix-check on the machine, with no exceptions: gated paths, agent configuration, a diff that could
not be read and a package of risk `high` are capped too. It never raises an effort, and who must
accept a gated PR does not change. A capped review's `reviews/<pr>.effort` reads `medium (capped)`.

**Model by kind.** A full review runs on `REVIEW_MODEL`, a fix-check on `FIXCHECK_MODEL`; each
is `MODEL` when empty (a cheaper `FIXCHECK_MODEL` alone leaves every full review on `MODEL`). The
log line of the start names the effort and the model, and `canccu-status` shows both next to the
running review: `review PR #50 (medium · claude-opus-5-5)` (the effort alone when no model is
set).

**Light reviewer.** With `REVIEW_MODEL_LIGHT` set, a full review of a PR whose every changed path
(a rename's old path too) is docs (`docs/`, `*.md`, `EFFORT_DOCS_PATHS`), a test (`TEST_PATHS`)
or a `LIGHT_REVIEW_PATHS` match runs on that model at medium effort (under `REVIEW_EFFORT_MAX`),
and the log says `PR #<pr>: light review (<model>): docs, tests or light paths only`. Only the
paths decide, never the PR body. A gated path or agent configuration is never light; a fix-check
keeps `FIXCHECK_MODEL`; a retry of the review file keeps the model the review started on.

### No repeats

A finding fixed or answered earlier is not raised again, and a full review after a pass blocks on
nothing the commits since left alone, except a security bug: the history, the prompts and the
dispatcher's check are in [`findings.md`](findings.md#no-repeats).
A head that passed is not reviewed again, and the brake turns these rules off: [`review-depth.md`](review-depth.md).

## Fix-check

After the worker fixed a full review's findings and CI is green, the fix-check runs: the same
setup (window `fixcheck#<pr>`, budget `BUDGET_FIXCHECK`), with the findings in its prompt and
`git diff <reviewed sha>..<head>` as its only diff. It answers each blocking finding (fixed, not
fixed, the fix broke something) on one line each above the finding block, whose `Blocking:` lists
only what is still open or newly broken; it looks for nothing new except a correctness or security
bug the fix introduced, and ignores changes that came from merging `origin/main`. It copies the
review's `Maintainer accept:` and `Risk:` lines into the block, and adds its own for a breaking
change in the fix diff.
The findings come numbered (`Finding 1:`…), and each gets its line, `Finding <i>: fixed`, `not
fixed` or `broken` (#229): a `pass` that leaves one out or calls one open is `needs-you`.
Its file is posted like a review, so `review-gate` passes on the new head.

**Effort:** `low` by default; `medium` above 300 changed lines in the fix diff, when it touches
`FIXCHECK_RISKY`, or when the diff cannot be read. `pass` → classify as for a review (the full
review's `Maintainer accept:` still counts). `changes` → `needs-you` with the open items, saved
as `reviews/<pr>/<head>.open.md`, the head kept as `open_sha`; its own `Maintainer accept:` and
`Risk:` lines are kept with the full review's, so a later pass that does not copy them still
waits for you.

**One more round when the findings fell** (`FIX_EXTRA_IF_FEWER`, default `1`): the dispatcher
keeps each verdict's blocking count (`blocking_last`, the one before `blocking_prev`). When the
fix-check's `changes` (or a full review's with no fix run left) has fewer blocking findings than
the verdict before it, and at least one, it skips the `needs-you` once per cycle: one more
automatic fix round with those findings, then a fix-check of `<that head>..<new head>`, logged
`blocking findings fell from <prev> to <last>`. That extra fix-check's `changes` is the
`needs-you` above. `extra_fix` marks this review fix (past the
cap) until the next cycle. A full review's `changes` with none left: [`review-depth.md`](review-depth.md#one-full-review-per-pr-cycle).

**Your `needs-work` on those open items** (still in the fix round, not after a stopped merge) is
one more fix round: the worker follows up (a fresh session unless `RESUME_ON` names `needs-work`) with the open items and your comments, the findings file
`reviews/<pr>/<open_sha>.findings.md` is rebuilt from both (never appended to; a pointer to the
fix-check's PR comment when the items were not saved), then a fix-check of `<open_sha>..<new
head>` runs against them; each of your comments counts as a blocking item. A line in your
comment that is just `full review` (any case; `*`, `_`, backticks and a final `.` or `!`
allowed) asks for a new full review instead, as does a `needs-work` on a refused accept (or
with a kept `Maintainer accept:` or `Risk: high`). Any other plain `needs-work` answered with no
push reuses the earlier pass: that head is not reviewed again.

**A push after a pass** (a new head after a review or fix-check passed, outside a fix round): if
every commit since the passed sha is a merge of `origin/main` that git would have made the same
way by itself (no conflict resolved by hand, nothing else changed), there is no new review: the
pass carries over and the PR goes on to the accept or merge step. Otherwise a fix-check of `<last
full review>..<head>` runs (window `fixcheck#<pr>`), told to read only the hand-resolved conflict
hunks of what came from main and to catch a correctness or security bug in the rest. A full
review runs instead when the PR's own files changed more than `FIXCHECK_FULL_LINES` lines (100)
since that review, when they touch a gated or `RISKY_PATHS`/`FIXCHECK_RISKY` path, or when the
diff cannot be read. With main merged in since that review, only the PR's own commits count: a
merge of main counts no line, its conflicts resolved by hand or not
([`review-depth.md`](review-depth.md#the-count-after-a-merge-of-main); `FIXCHECK_COUNT_MAIN=1`:
the whole diff counts, main's lines in the PR's files too). A pass of that fix-check counts like
a review's pass.

## The verdict line

A verdict counts only if it is the last non-empty line of a comment **by `REVIEWER_LOGIN`**,
says `pass` or `changes`, and ends in the **full 40-character sha of the PR's current head**
(bold or backticks around it are fine). A verdict for an older head, with a short sha, any other
word, by any other account, or one already acted on does not count; the newest counting comment
wins. A `Maintainer accept:` line before the verdict makes the PR manual: the dispatcher enforces
your accept, not `review-gate`.

The dispatcher posts a review only when the file was written after the review started and its
last line is a verdict for exactly that head; a file that fails the check is never posted. A
run that ended `done` without one is asked once per head, in its own session (`--keep-session`,
10 turns, 2 USD, 10 minutes), to write the file from the review it already did; the log says
`asked once to write the review file`. A retry that
leaves no valid file either, or a run that ended any other way, goes to `needs-you`. A fix-check that stopped at its turn or time budget with no verdict
is first asked once, the same way, to write its verdict from what it read (`file_retry`, `fc_stop`;
the log says `asked once to write it from what it read`). A full review that stopped there, or such
a fix-check whose retry left no valid verdict either, gets one full review of the head, once per
head (`review_retry`); a second such stop goes to `needs-you`. A failed post is retried every pass; a run's first failed post, or its second
time-out in a row, labels the issue `needs-you` once, with a comment saying where the review file
is, and the label goes again once the verdict is acted on, the run is void, or a new run starts.
A posted review GitHub does not list yet is waited for `POST_WAIT` seconds before
it counts as missing; a timed-out post waits too. Each
review run ends with one outcome line in the log: `posted as …`, `post failed …`, `post timed out
…`, `no valid verdict (<why>)` or `void` (a push during the run).

**Workers never review.** The worker prompt and every resume say "Do not review your own work;
run the checks only." The independent reviewer is the only review.

## Answerer

When a worker stops with a question, a fresh session (key `answer-<n>`, `BUDGET_ANSWER`,
`--untrusted`) reads the issue, the rules' `ANSWER_READ`, the PR so far and `ANSWER_READ_ALSO`.
If the answer follows from those, it posts an issue comment starting `Answer:` (the answer, the
reason and the source) and ends with `ANSWERED`; the worker resumes with it. It escalates instead,
with a comment starting `Needs the product owner:` (the options and a recommendation, at most 5
lines) and `ESCALATE`, when the answer would change the issue's scope or criteria, contradict or
add a recorded decision, choose between user-visible behaviours nothing decides, or be
irreversible or touch security, money or personal data. A plan-tier question always goes to you.
One round per question, at most `ANSWER_MAX` per issue.

## Worker prompt

The worker starts in its worktree with `<n> <prompt>`. The prompt tells it to follow `AGENTS.md`
and the `<n>` / `execute` / `finish` flow in `CLAUDE.md`, with these overrides:

- propose a tier and go on without waiting on fix and feature (the feature plan goes in the PR
  description); on the plan tier write `docs/plans/issue-<n>.md`, open a draft PR and stop;
- work test first, find a failure's cause, read the checks, keep to the issue (or the host's
  `WORKER_SKILLS` instead, [`hosts.md`](../hosts.md#skills)); no skill that brainstorms, makes
  worktrees, finishes branches, requests reviews, starts subagents or writes skills (the
  dispatcher owns those; the issue is the spec);
- create the branch `<n>-<slug>` from `origin/main`; run only the tests of the changed files,
  in the foreground, `tests/run repo` before each push, the full suite only if `TEST_TIER` is `full`
  ([`hosts.md`](hosts.md#the-test-tier)); nothing in the background; push early (tests-first, then passing); do not review its own work;
- add `Tier:` and `Decisions made:` to the PR body; stop with a `Question:` line when it must ask;
- bring in main with `git merge origin/main`, never rebase or force-push; never merge, enable
  auto-merge or touch `accepted`; stop once the PR is open and ready, not waiting for
  CI: the dispatcher watches it (`FIX_ATTEMPTS`);
- the rules' `WORKER_EXTRA`; stop and say why on a question, a destructive migration, a breaking
  contract change or a blocked command; end with a 5-line report;
- with a contract PR: end the report `Package work: done` or `unfinished`
  ([`merging.md`](merging.md#contract-prs)).

A package's prompt is the same for all its issues on one branch `pkg-<m>-<name>`, with one PR,
`Package:` and `Risk:` lines, and `Follow-up:` and `Roadmap note:` lines for work outside it
([`packages.md`](packages.md)).
