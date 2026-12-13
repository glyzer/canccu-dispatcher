<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Config: CI, release-reds and the narrow runs

Part of the reference; the index is [`README.md`](README.md). The other project keys, how to
change a setting and the settings table are in [`config.md`](config.md); the rules keys in
[`rules.md`](rules.md).

## Keys

| Key | Default | Meaning |
|---|---|---|
| `CI_WAIT_MIN` | `90` | A finished worker's PR whose CI is still pending after this many minutes goes to `needs-you` |
| `NO_CHECKS_MIN` | `10` | A finished worker's PR with no CI check reported at all after this many minutes goes to `needs-you` ("is CI set up for this repo, or did a path filter skip it?"; for a PR that conflicts with main, which GitHub runs no CI on: "it conflicts with main, so GitHub runs no CI on it; merge main into it or say how") |
| `CI_DIGEST_PATTERN` | `FAIL\|✗\|×\|AssertionError\|Error:\|error TS[0-9]+\|##\[error\]\|^[[:space:]]+[0-9]+:[0-9]+[[:space:]]+error` | What a red CI's fix run is given ([`pipeline.md`](pipeline.md)): a digest of every failing job's log, built by script, each job under its name and link. It has each line this pattern (`grep -E`) matches with its next 8 lines (up to where the next step starts), and the test and lint summary lines (`Tests … failed`, `✖ N problems`) first. ANSI codes, timestamps, compose output, container teardown and Actions' `##[error]Process completed with exit code` line are left out. A job whose log has no match gives its last `CI_LOG_LINES` (default `60`) lines, as before the digest (compose output included: a runner run under compose prints its failure there); empty: the tails only |
| `CI_DIGEST_LINES` | `120` | At most this many lines in that digest, over all its failing jobs: each job gets its share, its summaries and first failures first |
| `RELEASE_RED_LABEL` | `release-red` | An open issue with this label ("release red at <sha7>", filed by the project's release workflow) is not work until the dispatcher reran the failed jobs at that commit once ([`release-reds.md`](release-reds.md)). Empty: no rerun, such an issue is ordinary work |
| `CI_INFRA_PATTERN` | `toomanyrequests\|pull rate limit\|error pulling image\|failed to pull\|manifest unknown\|TLS handshake timeout\|i/o timeout\|connection reset by peer\|ETIMEDOUT\|ECONNRESET\|EAI_AGAIN\|Could not resolve host\|The runner has received a shutdown signal\|lost communication with the server` | A failed job's log line (`grep -iE`) that names an infrastructure error (a registry pull, a lost runner, a network timeout), not the code: a release-red green on its rerun is closed and nothing is filed |
| `CI_FLAKY_CHECKS` | empty | Check names known to flake (`grep -E`, anchor it yourself): a head whose failed checks are all known flaky is rerun a second time, then goes to `needs-you`, never to a fix run. A check with at least 2 rerun-greens in 14 days (`flakes.log`) is known without it ([`engine.md`](engine.md#red-ci-and-flaky-checks)) |
| `FLAKY_FILE_AFTER` | `2` | A `flaky: <check>` issue gets `ready`, at the end of the queue, from this many failures of that check |
| `MERGE_MODEL` | empty | A merge run's model (the worker merges main into its PR, or goes on after a contract PR merged); empty: `FIX_MODEL`, then `MODEL` |
| `ANSWER_MODEL` | empty | The answerer's model ([`reviews.md`](reviews.md)); empty: `MODEL` |

## The narrow runs' models

A run that only follows up on a narrow task is cheaper on the fix model:

| Run | Model |
|---|---|
| A fix run (a review's fix round, a red CI, `needs work`) | `FIX_MODEL`, `FIX_EFFORT` |
| Your comment on a `needs-you` that came from CI, a review, its fix round or a fix-check | `FIX_MODEL`, `FIX_EFFORT` (spend.log still says `build`) |
| Your comment on a plan, a question, a refused accept, a stopped worker | `MODEL` |
| A merge run | `MERGE_MODEL` |
| The answerer | `ANSWER_MODEL` |

A line `opus` or `model: <id>` alone in your comment (or `needs work` comment) runs that follow-up
on that model instead ([`leader.md`](leader.md)). The spend log's model column shows the model used.
