<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Labels and whose PRs

Part of the reference; the index is [`README.md`](README.md). The commands are in [`commands.md`](commands.md).

## Labels

The dispatcher creates any that are missing (`canccu-init` does too):

| Label | On | Means |
|---|---|---|
| `ready` | issue | You agreed the spec: the dispatcher may start it. It goes when a worker starts. Remove it to hold an issue |
| `needs-you` | issue, PR | Waits for you: the latest comments say why. A PR that waits for your accept has it too |
| `accepted` | PR, issue | Your accept of a PR (or its issue), of a plan-tier plan (on the issue, while it waits) and of a step's checkpoint. The newest such label event must be by `USER_LOGIN` |
| `security` | issue | The issue of a pre-existing `security` review finding ([`findings.md`](findings.md)) |

The rest is state (`canccu-status`) or a line:

| Line | Where | Means |
|---|---|---|
| `Type: epic`, `Type: checkpoint`, `Type: follow-up` | issue body | What the issue is; none is ever started as work. Counts only on an issue by `USER_LOGIN` |
| `Accept: po` | issue body | This issue's PR waits for the product owner's accept |
| `Blocked by: #n` | issue body | Held until #n closes (a GitHub blocked-by link does the same) |
| `needs work` | your comment on the issue or PR, alone on its line | Resume the worker with your comments since the verdict or accept request |

An issue with no milestone runs alone, in the fast lane. Labels of earlier releases:
[`../upgrading.md`](../upgrading.md#the-old-labels).

Every comment the dispatcher posts as you carries `<!-- canccu-dispatch -->`, so it never takes
its own comments for yours. Reviews posted as `REVIEWER_LOGIN` do not: their verdict must stay the
last line.

## Whose PRs

The dispatcher acts only on **our** PRs: from a branch in `REPO` (not a fork), authored by
`USER_LOGIN`, on the branch the worker prompt names (`<n>-<slug>`; `issue-<n>-…` counts too),
closing an issue the dispatcher manages. An open PR of ours that closes a `ready` issue
it does not manage yet is adopted. Every other open PR is listed by `canccu-status` and
`--dry-run` as "not ours" with the reason, and is never reviewed, merged or commented on:
`canccu-review` and `canccu-ship` refuse it, and `canccu-classify` prints `manual: not ours: …`.
When several of our PRs close an issue, the newest counts.
