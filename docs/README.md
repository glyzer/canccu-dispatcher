<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# canccu-dispatcher docs

## Guides

| Guide | For |
|---|---|
| [`getting-started.md`](getting-started.md) | From nothing to a first merged PR, without or with a leader, step by step |
| [`how-it-works.md`](how-it-works.md) | One issue, what needs someone, steps and pacing; with or without a leader, and who accepts |
| [`install-with-ai.md`](install-with-ai.md) | Install with an AI session: the agent's steps, the ones only you do, a check after each |
| [`roles.md`](roles.md) | Who does what: each role, whether it is an AI, what it holds and may never do |
| [`install.md`](install.md) | Requirements, the installer, releases, rollback, uninstall, `doctor` |
| [`repo-contract.md`](repo-contract.md) | What a target repo needs: the bot, the variable, CI, the review gate, the ruleset, the `CLAUDE.md` and `AGENTS.md` snippets |
| [`upgrading.md`](upgrading.md) | The pause → stop → wait → install → restart → resume sequence |
| [`hosts.md`](hosts.md) | Several hosts: one repo per host, one Claude account, host profiles |
| [`troubleshooting.md`](troubleshooting.md) | What each message means and what to do |
| [`security.md`](security.md) | Reviewer token isolation, untrusted checkouts, prompt injection, posted paths, known limits |
| [`kickoff.md`](kickoff.md) | The planning session of a new project: vision, users, quality bar, constraints, the step ladder, a question bank |
| [`gates.md`](gates.md) | What proves a step done: the functional gate, and the UX, API, CLI, performance, security, operations and data gates |
| [`canccu-dispatch.md`](canccu-dispatch.md) | Where the sections the code cites went |
| [`changelog-1.0.md`](changelog-1.0.md) | The 1.0.0 release's changelog (the newer ones: [`CHANGELOG.md`](../CHANGELOG.md)) |
| [`changelog-0.5.md`](changelog-0.5.md) | The 0.5.0 release's changelog (the newer ones: [`CHANGELOG.md`](../CHANGELOG.md)) |
| [`changelog-0.4.md`](changelog-0.4.md) | The 0.4.0 release's changelog (the newer ones: [`CHANGELOG.md`](../CHANGELOG.md)) |
| [`changelog-0.3.md`](changelog-0.3.md) | The 0.3.0 release's changelog (the newer ones: [`CHANGELOG.md`](../CHANGELOG.md)) |
| [`changelog-0.2.md`](changelog-0.2.md) | The 0.2.0 release's changelog (the newer ones: [`CHANGELOG.md`](../CHANGELOG.md)) |
| [`changelog-0.1.md`](changelog-0.1.md) | The 0.1 releases' changelog (the newer ones: [`CHANGELOG.md`](../CHANGELOG.md)) |

## Plan

[`plan/README.md`](plan/README.md): the plan to release 1.0, the shared formats and the issue
template. The baseline for all work on this repo.

## Reference

[`reference/README.md`](reference/README.md): every setting and behaviour, one short file per
topic (config and rules, projects, the pipeline, merging, reviews, packages and steps, the usage
throttle, pings, the run engine, state, the snapshot, the monitor). Read only the topic you need.
