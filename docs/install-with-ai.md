<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Install with an AI session

A Claude Code session (the agent) installs canccu-dispatcher on a clean Linux host and sets up
your first project. You do only the steps an AI must not do: logins, tokens, and the repo's
settings. The agent is never given a token, and the deny rules of step 2 keep Claude's own file
tools off the token files and `gh` logins; that is not a hard boundary
([`security.md`](security.md#who-holds-which-credential)). The step by step guide for a person
alone is [`getting-started.md`](getting-started.md); who does what once it runs:
[`roles.md`](roles.md).

**What you do:** steps 1, 2, 3, 9, 10 and 14, each marked `(you)`. **What the agent does:** the
steps marked `(agent)`. Each step ends with a `Check:` command and what it should print
(`Expect:`); the agent stops at the first check that differs and says which step failed.

The examples use the project `web`, the repo `example-org/web`, your login `octo`, the bot
`review-bot` and the Max plan; use your own. After step 3, start `claude` in an empty dir and
paste:

```text
Install canccu-dispatcher for me by following
https://github.com/glyzer/canccu-dispatcher/blob/main/docs/install-with-ai.md, steps 4 to 13.
Project web, repo example-org/web, my login octo, the bot review-bot, host profile max.
Read "Rules for the agent" first and keep to them. At a step marked (you), stop and tell me.
```

## 1. Claude Code and gh (you)

Install Claude Code 2.1.319 or newer and log it in to your Claude subscription (`claude`, then
`/login`). Install `gh`, the GitHub CLI, and log it in as yourself: `gh auth login`.

Check:
```sh
claude --version && gh api user -q .login
```
Expect: a version of 2.1.319 or newer, then your login, `octo`.

## 2. The deny rules and the reviewer bot (you)

First keep every Claude session away from the token files and the `gh` logins. In
`~/.claude/settings.json`, add to `permissions.deny`:

```json
"Read(~/.canccu/*-token)", "Edit(~/.canccu/*-token)",
"Read(~/.canccu/projects/*/gh/**)", "Read(~/.config/gh/**)"
```

Then make the reviewer bot: its account, its token and the token file
`~/.canccu/reviewer-token`, mode 600, as [`getting-started.md`](getting-started.md#2-the-reviewer-bot)
says in its section 2.

Check:
```sh
stat -c %a ~/.canccu/reviewer-token
```
Expect: `600`.

## 3. The project's token (you)

Create the project's fine-grained token: github.com → Settings → Developer settings → Personal
access tokens → Fine-grained tokens. Resource owner: `example-org`; repository access: only
`example-org/web`; permissions as
[`reference/projects.md`](reference/projects.md#a-narrow-token-per-project) lists them. Keep it
yourself, in the file `~/.canccu/web-token` (one line, mode 600), which the deny rules of step 2
cover. You log it in at step 10; the agent never uses it.

Check:
```sh
stat -c %a ~/.canccu/web-token
```
Expect: `600`.

## 4. The tools (agent)

In a new empty dir, download the newest release (`vX.Y.Z`), verify it, unpack it and check the
host's tools:

```sh
gh release download vX.Y.Z -R glyzer/canccu-dispatcher
sha256sum -c SHA256SUMS && tar xzf canccu-dispatcher-X.Y.Z.tar.gz && cd canccu-dispatcher-X.Y.Z
```

A missing tool: tell the person the line the check prints for it (it may need `sudo`), wait.

Check:
```sh
./install.sh --check
```
Expect: `all dependencies found`.

## 5. Install (agent)

From the same dir, install it with the host profile the person named,
`./install.sh --host-profile max` ([`install.md`](install.md)); `~/.local/bin` must be on `PATH`.

Check:
```sh
canccu-dispatcher --version
```
Expect: `canccu-dispatcher X.Y.Z`, the release you verified.

## 6. The logins and the host profile (agent)

In `~/.canccu/config`, which the installer wrote, set `USER_LOGIN=octo`,
`REVIEWER_LOGIN=review-bot` and, if it is not there yet, `HOST_PROFILE=max`.

Check:
```sh
canccu-dispatcher doctor --json | jq -c '{ok, problems}'
```
Expect: `{"ok":true,"problems":[]}`. A problem names its fix; one about the token file or the
deny rule is the person's (step 2).

## 7. The project (agent)

Clone the repo, then add the project ([`reference/projects.md`](reference/projects.md)):

```sh
git clone https://github.com/example-org/web ~/code/web
canccu-init web example-org/web
```

It writes the project's config and rules, creates the labels and prints a checklist: steps 8 to 10.

Check:
```sh
grep -E '^(REPO|CLONE|USER_LOGIN|BASE_BRANCH)=' ~/.canccu/projects/web/config
```
Expect: `REPO=example-org/web`, the clone's path, `USER_LOGIN=octo` and the default branch.

## 8. The repo's PR (agent)

In the clone, on a new branch `canccu-setup`, add what the repo needs from this tool
([`repo-contract.md`](repo-contract.md)): the review gate, copied from
`~/.local/lib/canccu-dispatcher/current/templates/repo/.github/` to the same paths, and the
sections of `CLAUDE.snippet.md` and `AGENTS.snippet.md` merged into the repo's `CLAUDE.md` and
`AGENTS.md` as that page says. Push the branch and open the PR; never merge it.

Check:
```sh
gh pr view canccu-setup -R example-org/web --json state,files -q '.state, .files[].path'
```
Expect: `OPEN`, then `.github/scripts/review-gate`, `.github/workflows/review-gate.yml`,
`AGENTS.md` and `CLAUDE.md`.

## 9. Merge it, and the repo's settings (you)

Read and merge the PR of step 8: it is the last PR you merge by hand. Then, in the repo's
settings, as [`repo-contract.md`](repo-contract.md#on-github) describes:

1. add `review-bot` as a collaborator with write access; as the bot, accept the invitation;
2. set the repo variable `REVIEWER_LOGIN` to `review-bot`;
3. add a ruleset on the default branch that requires the checks `CI` and `review-gate`.
4. allow auto-merge (Settings → General) if your plan offers it; without it the dispatcher merges
   directly.

Check:
```sh
gh variable get REVIEWER_LOGIN -R example-org/web
```
Expect: `review-bot`.

## 10. The project's gh login (you)

Log the project's own `gh` dir in with the token of step 3, then delete the file:

```sh
install -d -m 700 ~/.canccu/projects/web/gh
GH_CONFIG_DIR=~/.canccu/projects/web/gh gh auth login --with-token --insecure-storage < ~/.canccu/web-token
rm ~/.canccu/web-token
```

Check:
```sh
GH_CONFIG_DIR=~/.canccu/projects/web/gh gh api repos/example-org/web -q .full_name
```
Expect: `example-org/web`.

## 11. Check the project (agent)

Run both checks; while one is not `ok`, fix what is yours and tell the person what is theirs (a
missing setting is step 9, a login step 10), then run them again
([`reference/projects.md`](reference/projects.md#the---json-forms)).

Check:
```sh
canccu-init --check --json web | jq -c '{ok}'; canccu-dispatcher doctor --json --project web | jq -c '{ok}'
```
Expect: `{"ok":true}` twice. An `unknown` finding is no failure: the narrow token cannot read
every setting.

## 12. A dry run (agent)

Nothing to do but the check.

Check:
```sh
canccu-dispatch --project web --dry-run
```
Expect: exit 0, with a line `runnable queue (in order):`; it changes nothing.

## 13. The first issue (agent)

Write one small issue with the person, in the shape of
[`reference/leader.md`](reference/leader.md#writing-issues): a Goal, Acceptance criteria, Out of
scope and a `Risk:` line. Create it with `gh issue create -R example-org/web`, without a label:
the person starts it.

Check:
```sh
gh issue view <n> -R example-org/web --json labels -q '.labels | length'
```
Expect: `0`.

## 14. Start it (you)

Run `canccu-up --project web`, then label the issue of step 13 `ready`
([`getting-started.md`](getting-started.md#7-without-a-leader) says what follows).

Check:
```sh
canccu-status --project web
```
Expect: within a minute, a line `#<n> …` under `running:`.

## Optional: Telegram

You: make the bot with @BotFather and put its token in `~/.config/canccu/telegram-token` (one
line, mode 600; add `"Read(~/.config/canccu/**)"` to the deny rules of step 2), then set
`NOTIFY=telegram`, `TELEGRAM_CHAT_ID` and `TELEGRAM_USER_ID` as
[`reference/notify.md`](reference/notify.md#setting-it-up) says. Agent: run the check.

Check:
```sh
canccu-init --check --json web | jq -c '.telegram | {checked, ok}'
```
Expect: `{"checked":true,"ok":true}`, and a test message in the chat.

## Rules for the agent

- Never open, print, copy or ask for a token, a token file or a `gh` config dir; never run
  `gh auth token`. A step that needs a token is the person's.
- Never change a ruleset, a repo variable, a collaborator or a locked setting
  ([`reference/config.md`](reference/config.md)). You write only `USER_LOGIN` and `REVIEWER_LOGIN`
  (locked, step 6, the person's values), the host profile and what `canccu-init` writes (step
  7). Your `gh` login could do more: the ruleset stops an AI session from merging its own work.
- Never merge a PR and never add or remove a label on an issue or a PR (`canccu-init` creates the
  repo's labels; that is all).
- When a check prints something other than its `Expect:`, stop and say which step failed and
  what it printed. Do not work around it.
