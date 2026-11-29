<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Roles

Who does what once canccu-dispatcher runs, which of them is an AI, which credential each holds
and what each may never do. The credentials in detail: [`security.md`](security.md#who-holds-which-credential);
how the roles work together: [`how-it-works.md`](how-it-works.md).

Every run below (worker to health pass) is a headless `claude -p` the dispatcher starts in a
worktree, with the project's narrow `gh` login as a path to its config dir, never the token
itself ([`reference/engine.md`](reference/engine.md)).

| Role | What it does | AI | Holds | Never | Where |
|---|---|---|---|---|---|
| **Product owner** | You: decides the scope, writes or agrees the issues, accepts what users see, gated paths, high-risk work and plans, and clears checkpoints; sets the locked settings | no | Your own `gh` login (the repo's admin), the project's token until step 10 of the install, the bot's account | Hands a token or a `gh` config dir to an AI session | [`how-it-works.md`](how-it-works.md#who-accepts) |
| **Leader** | With `LEADER=on`, an interactive Claude session: turns ideas into issues, clears failed runs and red CI, accepts a technical PR with `LEADER_ACCEPTS=technical` (`canccu-ship`), passes the rest to you | yes | The project's narrow `gh` login | Reads the reviewer token, changes a locked setting, force-pushes, rebases or runs `gh pr merge` (its kit denies them); accepts what is the product owner's | [`reference/leader.md`](reference/leader.md) |
| **Dispatcher** | `canccu-dispatch`, a bash loop: picks the ready issues, starts every run below, posts the reviews and pings as the bot, merges a passing PR | no | The project's narrow `gh` login; the reviewer token, read in a subshell for one `gh` call at a time | Merges without a passing review on the current head and green CI; changes a ruleset, secret, variable or collaborator; creates a token | [`reference/pipeline.md`](reference/pipeline.md) |
| **Worker** | Implements an issue or a work package and opens its PR; fixes CI and review findings when resumed | yes | The project's narrow `gh` login | Merges, enables auto-merge, adds or removes `accepted`, rebases or force-pushes; holds the reviewer token, its path, `GH_TOKEN` or `GITHUB_TOKEN` | [`reference/reviews.md`](reference/reviews.md#worker-prompt) |
| **Reviewer** | A fresh session per PR head, `--untrusted`: reviews the diff against the issue and `AGENTS.md`, writes its verdict to a file the dispatcher posts | yes | The project's narrow `gh` login | Edits, pushes, comments, labels or merges; loads the checkout's `.claude/`, hooks or `.mcp.json`; holds the reviewer token | [`reference/reviews.md`](reference/reviews.md#reviewer) |
| **Fix-checker** | After a fix, checks each blocking finding of the full review against the fix's diff only | yes | The project's narrow `gh` login | Looks for new findings beyond a bug the fix introduced; edits, pushes, comments, labels or merges; holds the reviewer token | [`reference/reviews.md`](reference/reviews.md#fix-check) |
| **Answerer** | Answers a worker's question from the issue and the repo's docs, or escalates it to you | yes | The project's narrow `gh` login | Answers what changes the scope or the criteria, picks between user-visible behaviours, or decides something irreversible, security, money or personal data: those it escalates; holds the reviewer token | [`reference/reviews.md`](reference/reviews.md#answerer) |
| **Planner** | Bundles a step's ready issues into work packages; its plan is its final message, which the dispatcher validates | yes | The project's narrow `gh` login | Chooses which issues are eligible (the dispatcher does); writes a file or path the dispatcher reads; holds the reviewer token | [`reference/packages.md`](reference/packages.md#the-planner) |
| **Health pass** | Once per step, a package that splits big files, removes dead code and fixes comments in the files the step touched | yes | The project's narrow `gh` login | Changes behaviour or closes an issue; holds the reviewer token | [`reference/steps.md`](reference/steps.md#health-pass) |
| **Reviewer bot account** | A second GitHub account, `REVIEWER_LOGIN`, a collaborator of each repo: only its verdicts pass `review-gate` | no (an account) | Write access to the repo; its token, in `~/.canccu/reviewer-token`, mode 600 | Pushes, labels or merges (the dispatcher only comments as it); reaches a Claude session | [`getting-started.md`](getting-started.md#2-the-reviewer-bot) |
