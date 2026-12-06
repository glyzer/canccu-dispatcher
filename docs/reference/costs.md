<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# The cost report

What `canccu-status --costs` and the daily digest print. They read `workers/spend.log` (its
columns: [`state.md`](state.md#the-spend-log)) and `merged.log`, and keep no state of their own.

`canccu-status --costs [--since DATE] [--top N]` sums the same logs without any state of its own:
the cost by run type, the `N` (default 5) most expensive issues with their fix rounds, and the
cost by kind (`COST_KINDS` in the rules, [`rules.md`](rules.md)). A review or fix-check counts for
the issue whose PR merged; one for a PR not merged yet is listed as `PR <n>`. A unit not merged
yet has no PR title in the logs, so its kind is `other`. The daily digest has a `Cost today` line
with the last 24 h by kind, and a line for each issue over `COST_ROUNDS_ALERT` fix rounds.

After those, the report ends with the cost per merged unit: the cost of each run type divided by
the merged units that have runs in the period, with the reviews split by their `mode`
(`review:full`, `review:light`, `review:fix-check`; the step's `deep` review has its own run type). A review line
with no `mode=` (written before it existed) counts as `full`, and the report says how many there
were. Its last line is the leader's cost per day, the sum of the `costUSD` of the transcripts
`canccu-status --kpi` reads, newest first, for the days since `--since`. It says so when there are
no transcripts (a leader not started in the project's `leader/` dir has none there), or when they
hold no cost; the tokens are in `--kpi`.
