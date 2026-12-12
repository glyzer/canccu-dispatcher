<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Reference

Every setting and behaviour of canccu-dispatcher, one short file per topic. **Read only the topic
your question or change touches**, and when a change alters a behaviour, update only that topic.
The guides (getting started, install, upgrading, security, …) are in [`../README.md`](../README.md).

| Topic | Covers |
|---|---|
| [`commands.md`](commands.md) | Roles and every command |
| [`labels.md`](labels.md) | The labels, whose PRs the dispatcher acts on |
| [`config.md`](config.md) | Every config key with its default, changing a setting, the settings table |
| [`config-steps.md`](config-steps.md) | The keys of steps, packages, reviews, usage and pacing |
| [`config-runs.md`](config-runs.md) | The keys of CI and its fix runs, release-reds and the narrow runs' models |
| [`release-reds.md`](release-reds.md) | A red CI on the base branch: the one rerun, flaky checks and their issues, infrastructure errors |
| [`config-files.md`](config-files.md) | Where the values come from, when a change applies |
| [`hosts.md`](hosts.md) | Host profiles, environment variables |
| [`rules.md`](rules.md) | A project's rules: risky and gated paths, extra prompt text, the freeze, the one-at-a-time lock, pings |
| [`projects.md`](projects.md) | Projects, adding one, a narrow token per project |
| [`leader.md`](leader.md) | The leader's session and kit, how to write issues, steps and epics, clearing what waits for you |
| [`lead-tools.md`](lead-tools.md) | The leader's toolkit: `watch`, `stall`, `canccu-status --pace` |
| [`pipeline.md`](pipeline.md) | One pass of the dispatcher, the phases |
| [`merging.md`](merging.md) | The merge policy (auto or manual), your accept, the guards |
| [`conflicts.md`](conflicts.md) | A PR that conflicts with main: the merge by script, the merge run |
| [`reviews.md`](reviews.md) | The reviewer, the fix-check, the verdict line, the answerer, the worker prompt |
| [`intake.md`](intake.md) | Auto-intake: the run that drafts the next issues when a step's queue runs low, which of them become `ready`, the batched ask and its answer |
| [`review-depth.md`](review-depth.md) | A head reviewed once, the light review and its high-risk upgrade, the count after a merge of main, the review brake |
| [`findings.md`](findings.md) | The finding block: classes, Evidence:, Pre-existing:, the count line, what the dispatcher demotes, recurring findings |
| [`packages.md`](packages.md) | Work packages per step: units, the planner and its plan, package runs, risk classes, waves |
| [`steps.md`](steps.md) | The current step, the deep review and polish, the health checklist, the checkpoint and step tag, cadence rounds, stops, notes, the step budget |
| [`usage.md`](usage.md) | The usage throttle, the usage-limit back-off, weekly pacing |
| [`pings.md`](pings.md) | The @mentions that tell your phone something needs you |
| [`notify.md`](notify.md) | `NOTIFY`: the Telegram messages, their topics, the replies' inbox, `canccu-notify`, the setup |
| [`engine.md`](engine.md) | The run engine, untrusted runs, locks |
| [`state.md`](state.md) | Where the state lives, the state format, a unit's state, colours, the spend log |
| [`costs.md`](costs.md) | The cost report: by run type, per issue, by kind, per merged unit with reviews by mode, the leader per day |
| [`project-dir.md`](project-dir.md) | Every file in a project's dir |
| [`snapshot.md`](snapshot.md) | The status snapshot's schema |
| [`monitor.md`](monitor.md) | canccu-monitor's layout and self-test |
| [`review-set.md`](review-set.md) | The reviewer's test set: the cases, running it, the log and baseline, the brake, the release gate |
| [`scenarios.md`](scenarios.md) | The scenario suite: the sandbox, running it, what a FAIL prints, the release gate |
| [`release.md`](release.md) | The release steps and their checks |

## Sections

The code's comments cite sections as `docs/canccu-dispatch.md, "<section>"`. Each lives here:

| Section | Topic |
|---|---|
| Projects | [`projects.md`](projects.md#projects) |
| Adding a project | [`projects.md`](projects.md#adding-a-project) |
| A narrow token per project | [`projects.md`](projects.md#a-narrow-token-per-project) |
| Fair share of TOTAL_CAP | [`projects.md`](projects.md#fair-share-of-total_cap) |
| Rules | [`rules.md`](rules.md#rules) |
| Merge policy | [`merging.md`](merging.md#merge-policy) |
| Work packages per step | [`packages.md`](packages.md#work-packages-per-step) |
| Usage throttle | [`usage.md`](usage.md#usage-throttle) |
| Pings | [`pings.md`](pings.md#pings) |
| Status snapshot | [`snapshot.md`](snapshot.md#status-snapshot) |
| Moving to the command-center layout | [`monitor.md`](monitor.md#moving-to-the-command-center-layout) |
| One pass | [`pipeline.md`](pipeline.md#one-pass) |
| Run engine | [`engine.md`](engine.md#run-engine) |
| Reviewer | [`reviews.md`](reviews.md#reviewer) |
| Fix-check | [`reviews.md`](reviews.md#fix-check) |
| Answerer | [`reviews.md`](reviews.md#answerer) |
| Worker prompt | [`reviews.md`](reviews.md#worker-prompt) |
| Colour per issue | [`state.md`](state.md#colour-per-issue) |
| Guards | [`merging.md`](merging.md#guards) |
