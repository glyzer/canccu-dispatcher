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

## The findings by section

- [Engine and state](review-1.0-engine.md)
- [Review loop](review-1.0-review-loop.md)
- [Merge and accept](review-1.0-merge.md)
- [Steps and packages](review-1.0-steps.md)
- [Install, docs and the leader](review-1.0-leader.md)
- [Coverage](review-1.0-coverage.md)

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
