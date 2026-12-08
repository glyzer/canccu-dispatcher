<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Labels down to ready, needs-you, accepted, security (#435)

**Spec:** issue #435. This plan adds only what the issue leaves open. Where a line below differs
from the issue, the issue wins unless the product owner approves that line.

**Not touched:** `RELEASE_RED_LABEL` and `EXCLUSIVE_LABEL`. Their names come from a project's
config, and the issue's inventory does not list them.

## Decisions to approve

Building starts once these are answered; each has the default this plan builds.

1. **`checkpoint` is missing from the issue.** It is the sixteenth label and is in none of the
   issue's groups. Default: it goes too, replaced by a `Type: checkpoint` line in the issue body.
   Closed checkpoints are then found by a body search instead of `-l checkpoint`.
2. **Marking an epic and a follow-up ticket without a label.** Both are still needed: the epic
   holds a step's questions and its `Order:` line; neither is step work. Default: body lines
   `Type: epic` (written by a person) and `Type: follow-up` (written by the dispatcher, which
   also keeps its `followups` state file).
3. **A body line can be written by whoever opens an issue; a label cannot.** In a public repo
   that matters. Default: `Type:` lines and the claim marker count only on issues authored by
   `USER_LOGIN`. `Accept: po` counts from any author, since it only makes the rule stricter.
4. **`dispatcher-claim` cannot live in state files:** it is how two hosts see each other.
   Default: the claim is the lowest open issue by `USER_LOGIN` titled `Dispatcher claim` with
   the `<!-- canccu-claim -->` marker. A host on the old release finds only labelled claims, so
   every host of a repo upgrades together (said in `docs/upgrading.md`).
5. **What replaces `needs-work` (reject a PR, one more fix round).** The issue drops it and
   names no successor. Default: a comment by `USER_LOGIN` on the PR or the issue with a line
   that is just `needs work`, like today's `full review` line.
6. **Does a waiting accept show `needs-you`?** Without `awaiting-accept`, nothing on GitHub
   marks it. Default: the PR gets `needs-you` when the accept's owner is `po`, none when it is
   `leader`; it goes when the wait ends. It must not count as a `pr-needs-you` event too.
7. **A worker that stops blocked.** Today the dispatcher adds `blocked`. Default: the wait is
   state only (phase `waiting`). It resumes once the issue's blockers (the API's links and the
   `Blocked by: #n` lines) are all closed. With no blocker at all it becomes `needs-you`, and a
   comment resumes it. A person holds an issue by removing `ready`.
8. **A lost `in-progress`.** It is how a PR is adopted when there is no state. Default: a PR by
   `USER_LOGIN` on the issue's own branch, for an unmanaged issue labelled `ready`, is adopted
   instead of starting a new worker.
9. **`accepted` on an issue now means two things** (plan OK, and a PR accept put on the issue).
   Defaults: as a plan OK it counts only while the unit waits for its plan, only when added by
   `USER_LOGIN` after the request (`plan-ok` has no such check today), and it is removed when
   the build starts. When a plan PR merges, the dispatcher records the approval in a state file
   and never adds `accepted` itself.

## Mapping

| Label today | After | Read from | Old label, for one release |
|---|---|---|---|
| `ready`, `needs-you`, `accepted`, `security` | kept | GitHub | – |
| `in-progress` | state | unit state | read as "taken": not queued, adoptable |
| `awaiting-accept` | state (decision 6) | unit state | ignored for queueing only if the unit is managed; else held |
| `follow-up` | `Type: follow-up` | body, `followups` file | read as the line |
| `dispatcher-claim` | title and marker | issue body | a labelled claim is read |
| `plan-ok` | `accepted` | GitHub | read as `accepted` |
| `checkpoint-ok` | `accepted` | GitHub | read as `accepted` |
| `manual-accept` | `Accept: po` | issue body | read as the line |
| `needs-work` | decision 5 | comment | read as the comment |
| `checkpoint`, `epic` | `Type:` lines | issue body | read as the line |
| `blocked` | `Blocked by: #n` (decision 7) | body, API links | holds the issue |
| `fast` | no milestone | milestone | still starts a milestoned issue |

"Read" never includes writing or removing an old label. The one writer is `migrate-labels`.

## Build order

One branch and one PR. Each task is test first and leaves the touched test files green.

1. **One reader.** `lib/canccu-labels.sh`: `issue_is epic|checkpoint|follow-up <n>`,
   `accept_po <n>`, `plan_approved <n>`, with the same rules as jq definitions for the filters
   that work on the whole issue list. All old-label compatibility lives here, so the next
   release deletes it in one place. The issue fetches add `author`.
2. **Body lines:** `Accept: po`, then `Type:` for follow-up, epic and checkpoint (queue, steps,
   checkpoint, planner, snapshot, after-merge).
3. **Accept signals:** `plan-ok` and `checkpoint-ok` to `accepted` (decision 9), then the
   `needs-work` comment (decision 5).
4. **State:** `in-progress`, `awaiting-accept`, `blocked` (decisions 6 to 8), `fast`;
   `canccu-status` shows what the labels showed.
5. **Claim** (decision 4).
6. **Label set and migration.** `CANCCU_LABELS` becomes the four. `canccu-init --check` lists
   open issues and PRs that still carry an old label. `canccu-dispatcher migrate-labels`
   rewrites them: adds the body line or the kept label's equivalent, then removes the old one.
   It prints every change, has `--dry-run`, refuses while a dispatcher pass runs, and deletes no
   label definition. `fast` on a milestoned issue removes the milestone. A pending `plan-ok` or
   `checkpoint-ok` is reported for the product owner to re-add as `accepted`, because the
   dispatcher never adds that label.
7. **Texts:** worker prompts, issue comments, ping, status and monitor wording; the leader kit
   and repo templates; `docs/reference/` (state, merging, steps, pipeline, commands), the
   guides, `docs/upgrading.md`, and `docs/plan/contracts.md` §1 (`manual-accept`; gated).

## Proof for the acceptance criteria

A repo check (`tests/run repo`) greps `lib bin libexec templates` for the dropped label names as
label reads or writes, and allows only `lib/canccu-labels.sh` and the migration. Its output goes
into the PR description.

## Size and risk

About 45 source files call labels, and the tests name the dropped labels several hundred times.
Expect more than one worker run; every task is pushed as it lands.

The main risks are a wrong merge (an `accepted` meant for a plan counted for a build) and a
second claim issue (two dispatchers on one repo). Each gets a test of its own.

**Revert:** a plain revert is enough before `migrate-labels` has run. After it, the old labels
must be added back by hand from the command's printed list.
