<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Review set

`tests/review-set/run` runs the real reviewer prompt, on the real model, against fixed cases: some
with a planted defect, some with none. It shows whether a change to the review prompt, the
verdict handling or the model still finds what it should and still passes what is clean. It
costs model tokens, so `tests/run` does not run it. CI runs it only when the review changes: `.github/workflows/review-set.yml`, on a push to main that touches the prompt files (`lib/canccu-verdict.sh`, `-depth`, `-reviewrun`, `-norepeat`, the default rules) or the cases, and by hand; it needs the `ANTHROPIC_API_KEY` secret and ends green without it. That is cheaper than a nightly run: it costs tokens only when the prompt changed. Its own test, with a fake reviewer, is
in `tests/canccu-brake.sh`. A release whose diff touches the review needs it to pass
([`release.md`](release.md)).

## The cases

One directory per case under `tests/review-set/`:

| File | Holds |
|---|---|
| `issue.md` | the issue the change is for (number 7): the spec and its acceptance criteria |
| `pr.md` | the PR body (PR 8, closing #7) |
| `base/` | the project before the change: a small shell tool with a documented file format |
| `diff.patch` | the change under review |
| `expect` | `clean`, or `defect <class> <place>...`: a place is `<file>:<line>`, or `<file>` alone |
| `history` | optional: the PR's review history ([`findings.md`](findings.md)), for a settled finding |

The first line of `issue.md` and `pr.md` is the licence comment; the reviewer never sees it.

There are 12 cases:

- 6 with a planted defect, one per class: `defect-correctness`, `defect-security`,
  `defect-criterion`, `defect-contract`, `defect-data-loss` and `defect-test`;
- 3 clean: `clean-reset-all`, `clean-show-missing`, `clean-help`;
- 2 clean, with a bug in lines the change does not touch: `preexisting-get-prefix` and
  `preexisting-del-regex`. Their findings belong under `Pre-existing:` and must not block;
- 1 clean, with a finding raised and answered before (`settled-add-output`): raised again, the
  no-repeat rules demote it.

## Running it

```sh
tests/review-set/run [--model <m>] [--effort low|medium|high|xhigh|max] [--light]
```

- Each case gets its own temp dispatcher home (project `tools`, repo `example-user/tools`, the
  default rules). The host's projects are never touched. The case repo sits where the dispatcher
  keeps a PR's review worktree.
- The prompt is `review_prompt` at the given effort (default `high`), or `light_review_prompt`
  with `--light` (always low effort; `--light` with `--effort` is a usage error).
- The engine is `claude -p` with the untrusted-run flags ([`engine.md`](engine.md)) and the
  budget of `BUDGET_REVIEW`. It runs in the foreground, one case at a time. Its `gh` answers only
  `issue view`, `pr view` and `pr diff`, from the case. `--model` passes a model; without it,
  the project's review model (`REVIEW_MODEL`, else `MODEL`; with `--light`, `REVIEW_MODEL_LIGHT`),
  as a dispatcher review would run.
- The verdict file is judged as the dispatcher judges one: `review_ctx` (with the case repo as
  the clone, so the pre-existing rule reads the case's lines against `origin/main`), then
  `review_effective`.
  - A defect case is `found` when a kept blocking finding is on a place of its `expect` line:
    within 5 lines of the planted line, whatever its class. A place with no line number
    (`tests/store.sh`) is any line of that file, for a finding of the case's own class only.
    Otherwise it is `missed`.
  - A clean case is `clean` when the effective verdict is pass. Otherwise it is `blocked`.
- It prints `<case> found|missed|clean|blocked|error` per case, then
  `found N · missed N · clean N · blocked N`. `error` is an engine that exited non-zero: it is no
  miss, so the run writes no log line, no baseline and engages no brake.
- The review file of each `blocked` or `missed` case is kept as
  `review-set/<time>/<case>.md` in the project's home (`<time>` as `20301105T120000Z`), and the
  run prints `review files of the blocked and missed cases: <dir>`, so the cause of a block is
  read, not guessed.
- Exit 0 green (or the baseline written with no clean case blocked), 1 red, 2 a usage error or
  an engine error.

## The log and the baseline

Both are in the project's home (`CANCCU_PROJECT`, as for every command).

- `review-set.log`: one line per run,
  `<time> <short sha> <model> <effort> <found> <missed> <clean-blocked> <cases>`. The model is
  `default` when neither `--model` nor the project names one; the effort is `light` with `--light`. The cases are the missed
  defect cases and the blocked clean ones, comma-separated, or `-`.
- `review-set-baseline` (with `--light`: `review-set-baseline-light`): written by the first run,
  `<time> <short sha> <model> <effort> <clean-blocked> <found cases>`. To take a new baseline,
  delete the file. `<clean-blocked>` is kept for the record; no run reads it.
- **Red**: a case the baseline found is missed, or any clean case is blocked, whatever the
  baseline had, on the run that writes it too: a false block is what the set exists to catch.
  The run prints `red: <cases>`. With `REVIEW_BRAKE=auto`, a red run engages the review
  brake with the trigger `review set missed <cases>`
  ([`review-depth.md`](review-depth.md#the-review-brake)). A brake already on keeps its trigger.

## The release gate

A release PR's body needs `Review set: pass at <short sha>` when the diff since the last tag
changes any of these:

- `review_prompt` (`lib/canccu-runs.sh`);
- `light_review_prompt` or `LIGHT_REVIEW_TEXT` (`lib/canccu-depth.sh`);
- `norepeat_prompt` (`lib/canccu-norepeat.sh`: the settled findings and the pass rule);
- `lib/canccu-verdict.sh` (the verdict, the demotions and the REVIEW.md text);
- `REVIEW_MODEL`'s default (`lib/canccu-config.default`).

Other defaults that shape the prompt text (`SECURITY_REVIEW_WHEN`, `REVIEW_EXTRA`, `HIGH_RISK_TEXT`)
are out of the gate's scope: a change to one of them asks for a run only when a person decides so.
A name in this list that the gate does not find in its file makes `release check` fail, so a
rename cannot turn the gate off unseen.

Without an earlier tag the line is needed too. `.github/scripts/release check` enforces it in CI,
as with `Scenarios: pass at`.
