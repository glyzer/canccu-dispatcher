#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/lib/harness.sh — the setup, fakes and helpers every tests/canccu-*.sh sources first.
# Each test file ends with its own summary line.
# A fake gh, worker, git and tmux go first on PATH: gh answers from canned JSON per test and
# records every call, so nothing reaches GitHub, the real worker engine or the user's tmux.
#   bash tests/canccu-dispatch.sh        prints one line per failure and a summary; exit 1 on failure
#   KEEP=1 bash tests/canccu-dispatch.sh keeps the temp dir (one subdir per test) for debugging
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
T=$(mktemp -d); trap '[ -n "${KEEP:-}" ] && echo "kept $T" || rm -rf "$T"' EXIT
fb=$T/fakebin; mkdir -p "$fb"
npass=0 nfail=0 tname=""
NOW=$(date -u -d 2030-11-05T12:00:00Z +%s)
export FAKE_PID=$$
HA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1111 HB=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb2222
HC=cccccccccccccccccccccccccccccccccccc3333 BOT=review-bot
export FAKE_MERGED=dddddddddddddddddddddddddddddddddddd4444   # the fake git's head after a merge of main
FAKE_TOKEN=fake-reviewer-token-for-tests
export FAKE_BOT=$BOT
# the real git, for the tests whose commit graph must be real (mmrepo, $FAKE/realgit)
FAKE_REAL_GIT=$(command -v git); export FAKE_REAL_GIT
# the venv with rich for the monitor tests (CANCCU_VENV, else the usual one); unset afterwards, so
# no command under test sees it
MON_VENV=${CANCCU_VENV:-$HOME/.local/share/canccu/venv}; unset CANCCU_VENV
# the caller's gh login, tokens and git config never reach a test: a canccu tmux session sets
# GH_CONFIG_DIR= and GIT_CONFIG_COUNT= (empty), and a test sets what it needs itself
unset GH_CONFIG_DIR CANCCU_GH_OWNER GH_TOKEN GITHUB_TOKEN "${!GIT_CONFIG_@}"
# … nor the caller's actor marker: a worker running the tests carries CANCCU_ACTOR=run
unset CANCCU_ACTOR
# … nor a worker's own settings (WORKER_STALL_MIN, WORKER_CAP, …), which the engine and the
# dispatcher read before their defaults; a test sets the ones it needs
unset "${!WORKER_@}"
# the caller's locale never reaches a test (ls, sort and [a-z] order by it); a test that needs
# another locale sets its own
export LC_ALL=C

# ---------------------------------------------------------------- fakes

cat > "$fb/gh" <<'EOF'
#!/usr/bin/env bash
# fake gh: reads "<glob><TAB><file>" routes (test routes first, then defaults); first match on
# "$*" wins. A file named FAIL makes the call fail, NOTFOUND with GitHub's 404. Writes always succeed unless a route
# "fail:<cmd sub>" exists. Every call is appended to gh.log on one line, and the identity it ran
# as (user: no GH_TOKEN; reviewer: the fake reviewer token; other) to gh.env, never the token.
# A `pr edit --body-file <file>` is logged as the file's text, and kept in $FAKE/prbody-<pr>.
a="$*" bf="" args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[i]}" = --body-file ] && bf=${args[i+1]}; done
if [ "$1 $2" = "pr edit" ] && [ -n "$bf" ] && [ -f "$bf" ]; then
  a=${a/--body-file $bf/--body-file $(< "$bf")}
  cp "$bf" "$FAKE/prbody-$3"
fi
# an `issue edit` or `issue create` with --body-file is logged with the file's text too; on the
# claim issue ($FAKE/claim.json, the answer to the claim read) it changes the body there, and a
# new claim issue joins it, as on GitHub (route lag:issue create: it does not
# yet, as GitHub lists a new issue a few seconds late)
if [ "$1 $2" = "issue edit" ] && [ -n "$bf" ] && [ -f "$bf" ]; then
  a=${a/--body-file $bf/--body-file $(< "$bf")}
  cp "$bf" "$FAKE/body-$3"
  { routes=$(< "$FAKE/routes"); } 2>/dev/null
  if [ -e "$FAKE/claim.json" ] && ! grep -qxF "fail:issue edit" <<<"$routes"; then
    jq --argjson n "$3" --rawfile b "$bf" 'map(if .number == $n then .body = $b else . end)' "$FAKE/claim.json" > "$FAKE/claim.tmp" &&
      mv "$FAKE/claim.tmp" "$FAKE/claim.json"
  fi
fi
if [ "$1 $2" = "issue create" ] && [ -n "$bf" ] && [ -f "$bf" ]; then
  a=${a/--body-file $bf/--body-file $(< "$bf")}
  { routes=$(< "$FAKE/routes"); } 2>/dev/null
  if [[ " $* " == *" --title Dispatcher claim "* ]] && ! grep -qxF -e "fail:issue create" -e "lag:issue create" <<<"$routes"; then
    [ -e "$FAKE/claim.json" ] || echo '[]' > "$FAKE/claim.json"
    jq --argjson n "$(cat "$FAKE/new-issue" 2>/dev/null || echo 900)" --rawfile b "$bf" '. + [{number: $n, body: $b}]' "$FAKE/claim.json" > "$FAKE/claim.tmp" &&
      mv "$FAKE/claim.tmp" "$FAKE/claim.json"
  fi
  # a claim issue another host created at the same time shows in the list, ours does not (lag)
  if [ -f "$FAKE/lag-other.json" ] && [[ " $* " == *" --title Dispatcher claim "* ]]; then
    mv "$FAKE/lag-other.json" "$FAKE/claim.json"
  fi
fi
printf '%s\n' "${a//$'\n'/ }" >> "$FAKE/gh.log"
{ tok=$(< "$FAKE/../reviewer-token"); } 2>/dev/null
if [ -z "${GH_TOKEN:-}" ]; then id=user; elif [ "$GH_TOKEN" = "$tok" ]; then id=reviewer; else id=other; fi
printf '%s %s\t%s\n' "$1" "$2" "$id" >> "$FAKE/gh.env"
# the config dir it ran with (a project's own login), and its git credential config count
printf '%s %s\t%s\n' "$1" "$2" "${GH_CONFIG_DIR:-<default>}" >> "$FAKE/gh.cfg"
# `gh auth token`: like gh, the token of the config dir's hosts.yml, else fail. `gh api
# repos/<o>/<r>` (the reach check): fails when the config dir holds a file noreach.
if [ "$1 $2" = "auth token" ]; then
  [ -n "${GH_CONFIG_DIR:-}" ] && [ -s "$GH_CONFIG_DIR/hosts.yml" ] || { echo "no oauth token found for github.com" >&2; exit 1; }
  sed -n 's/^ *oauth_token: //p' "$GH_CONFIG_DIR/hosts.yml"; exit 0
fi
if [ "$1" = api ] && [[ $2 =~ ^repos/[^/]+/[^/]+$ ]]; then
  [ -e "${GH_CONFIG_DIR:-/nonexistent}/noreach" ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  [ -e "${GH_CONFIG_DIR:-/nonexistent}/down" ] && { echo "dial tcp: lookup api.github.com: no such host" >&2; exit 1; }
  # $FAKE/repo.json: the repo's settings (allow_auto_merge), for a read with --jq; without it the
  # answer is the reach check's, which names no setting
  [ -e "$FAKE/repo.json" ] && [ "${3:-}" = --jq ] && { jq -r "$4" "$FAKE/repo.json"; exit; }
  echo "${2#repos/}"; exit 0
fi
# `gh api <path> -X PATCH -f body=<text>` (a ping edited in place): kept in $FAKE/patched-<id>,
# fails with a route "fail:api patch"
if [ "$1" = api ] && [[ " $* " == *" -X PATCH "* ]]; then
  { routes=$(< "$FAKE/routes"); } 2>/dev/null
  grep -qxF "fail:api patch" <<<"$routes" && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  grep -qxF "fail124:api patch" <<<"$routes" && exit 124
  for ((i = 0; i < $#; i++)); do [[ ${args[i]} == body=* ]] && printf '%s\n' "${args[i]#body=}" > "$FAKE/patched-${2##*/}"; done
  echo '{}'; exit 0
fi
# `gh pr view <n> --json body` (the fresh body ask_block reads): the body the last `pr edit` kept
# in $FAKE/prbody-<n>, else the one in $FAKE/prs.json; "fail:pr body" in the routes makes it fail
if [ "$1 $2" = "pr view" ] && [[ " $* " == *" --json body "* ]]; then
  { routes=$(< "$FAKE/routes"); } 2>/dev/null
  grep -qxF "fail:pr body" <<<"$routes" && { echo "fake gh: failing pr body" >&2; exit 1; }
  if [ "$FAKE/prbody-$3" -nt "$FAKE/prs.json" ]; then cat "$FAKE/prbody-$3"
  else jq -r --argjson p "$3" '.[] | select(.number == $p) | .body // ""' "$FAKE/prs.json" 2>/dev/null || exit 1; fi
  exit 0
fi
q=""
for ((i = 0; i < ${#args[@]}; i++)); do case ${args[i]} in -q|--jq) q=${args[i+1]} ;; esac; done
{ routes=$(< "$FAKE/routes"); routes+=$'\n'$(< "$FAKE/routes.default"); } 2>/dev/null
case "$1 $2" in
  "issue edit"|"issue comment"|"issue close"|"issue create"|"issue pin"|"pr edit"|"pr merge"|"pr comment"|"label create")
    grep -qxF "fail:$1 $2" <<<"$routes" && exit 1
    grep -qxF "fail124:$1 $2" <<<"$routes" && exit 124
    # $FAKE/merge-error: a merge fails with that error, as gh prints it
    [ "$1 $2" = "pr merge" ] && [ -e "$FAKE/merge-error" ] && { cat "$FAKE/merge-error" >&2; exit 1; }
    # $FAKE/no-auto-merge: the repo does not allow auto-merge (a private repo on a free plan)
    if [ -e "$FAKE/no-auto-merge" ] && [ "$1 $2" = "pr merge" ] && [[ " $* " == *" --auto "* ]]; then
      echo "GraphQL: Auto merge is not allowed for this repository (enablePullRequestAutoMerge)" >&2; exit 1
    fi
    # a posted review (--body-file -) is kept, and shows up in the PR's comments like on GitHub
    # (each one a second later than the one before)
    if [ "$1 $2" = "pr comment" ] && [[ " $* " == *" --body-file - "* ]]; then
      body=$(cat); printf '%s\n' "$body" > "$FAKE/posted-$3"
      u=octo; [ "$id" = reviewer ] && u=$FAKE_BOT
      f="$FAKE/pr$3.json"
      [ -e "$f" ] && jq --arg b "$body" --arg u "$u" \
        '.comments += [{author: {login: $u}, createdAt: "2030-11-05T12:05:\(.comments | length + 10)Z", body: $b}]' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    fi
    # a new issue prints its link, like the real gh: number 900, or the one in $FAKE/new-issue
    # (route nourl:issue create: none)
    # $FAKE/new-issues: one number per line, each create takes the first; the body is kept in
    # $FAKE/created-<number>, an edited one in $FAKE/body-<issue>
    if [ "$1 $2" = "issue create" ] && ! grep -qxF "nourl:issue create" <<<"$routes"; then
      if [ -s "$FAKE/new-issues" ]; then num=$(head -1 "$FAKE/new-issues"); sed -i 1d "$FAKE/new-issues"
      else num=$(cat "$FAKE/new-issue" 2>/dev/null || echo 900); fi
      for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[i]}" = --body ] && printf '%s\n' "${args[i+1]}" > "$FAKE/created-$num"; done
      echo "https://github.com/example-org/web/issues/$num"
    fi
    if [ "$1 $2" = "issue edit" ]; then
      for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[i]}" = --body ] && printf '%s\n' "${args[i+1]}" > "$FAKE/body-$3"; done
    fi
    # an issue comment's body is kept in $FAKE/comment-<issue> (the newest)
    if [ "$1 $2" = "issue comment" ]; then
      for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[i]}" = --body ] && printf '%s\n' "${args[i+1]}" > "$FAKE/comment-$3"; done
    fi
    # $FAKE/comment-urls: an issue comment prints its link, like the real gh
    [ -e "$FAKE/comment-urls" ] && [ "$1 $2" = "issue comment" ] && echo "https://github.com/example-org/web/issues/$3#issuecomment-$3"
    # $FAKE/noisy: a write prints like the real gh does (URLs on stdout, notes on stderr)
    [ -e "$FAKE/noisy" ] && { echo "https://github.com/example-org/web/issues/$3"; echo "✓ Pull request example-org/web#$3 will be added to the merge queue" >&2; }
    exit 0 ;;
esac
while IFS=$'\t' read -r pat file; do
  [ -n "$file" ] || continue
  # shellcheck disable=SC2053
  [[ $a == $pat ]] || continue
  # $FAKE/stderr-note: a call that works still writes a notice to stderr, as a real gh can
  [ -e "$FAKE/stderr-note" ] && echo "A new release of gh is available" >&2
  [ "$file" = FAIL ] && { echo "fake gh: failing $a" >&2; exit 1; }
  [ "$file" = NOTFOUND ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  [ "$file" = RERUN_REFUSED ] && { x=${a#run rerun }; echo "run ${x%% *} cannot be rerun; This workflow is already running" >&2; exit 1; }
  if [ -n "$q" ]; then jq -r "$q" "$FAKE/$file"; else cat "$FAKE/$file"; fi
  exit
done <<<"$routes"
echo "fake gh: no route for: $a" >&2; exit 1
EOF
# fake curl, the Telegram Bot API's only client (lib/canccu-telegram.sh): the url comes on stdin
# (--config -), as in the real call, so the token is in no argument. One line per call in
# $FAKE/tg.log: the method, then each form field as k=v (a newline as \n); never the url, so
# never the token. A call whose url held the test token ($FAKE/../telegram-token) adds its
# method to $FAKE/tg-token-ok. $FAKE/tg-down: exit 7 (nothing sent); $FAKE/tg-slow (or tg-slow-<method>): exit 28 (timed
# out); $FAKE/tg-refuse-<method>: {"ok":false}. getUpdates answers the updates of
# $FAKE/tg-updates.json from the offset on; every other method a new id from 101 up.
cat > "$fb/curl" <<'EOF'
#!/usr/bin/env bash
cfg=$(cat); url=$(sed -n 's/^url = "\(.*\)"$/\1/p' <<<"$cfg"); m=${url##*/}
args=("$@") f=() off=0
for ((i = 0; i < ${#args[@]}; i++)); do
  case ${args[i]} in --form-string|-F) v=${args[i+1]}; f+=("${v//$'\n'/\\n}"); [[ $v == offset=* ]] && off=${v#offset=}; i=$((i + 1)) ;; esac
done
{ tok=$(< "$FAKE/../telegram-token"); } 2>/dev/null
[ -n "${tok:-}" ] && [ "$url" = "https://api.telegram.org/bot$tok/$m" ] && echo "$m" >> "$FAKE/tg-token-ok"
printf '%s %s\n' "$m" "${f[*]}" >> "$FAKE/tg.log"
[ -e "$FAKE/tg-down" ] && { echo "curl: (7) Failed to connect to api.telegram.org port 443" >&2; exit 7; }
[ -e "$FAKE/tg-slow" ] || [ -e "$FAKE/tg-slow-$m" ] && { echo "curl: (28) Operation timed out" >&2; exit 28; }
[ -e "$FAKE/tg-refuse-$m" ] && { jq -nc --arg d "$(cat "$FAKE/tg-refuse-$m" 2>/dev/null)" '{ok: false, error_code: 400, description: ($d | if . == "" then "Bad Request: refused" else . end)}'; exit 0; }
n=$(( $(cat "$FAKE/tg-n" 2>/dev/null || echo 100) + 1 )); echo "$n" > "$FAKE/tg-n"
case $m in
  getMe) echo '{"ok":true,"result":{"id":1,"is_bot":true,"username":"web_bot"}}' ;;
  createForumTopic) echo "{\"ok\":true,\"result\":{\"message_thread_id\":$n,\"name\":\"t\"}}" ;;
  getUpdates) jq -c --argjson o "$off" '{ok: true, result: [.[] | select(.update_id >= $o)]}' "$FAKE/tg-updates.json" 2>/dev/null || echo '{"ok":true,"result":[]}' ;;
  sendMediaGroup) echo "{\"ok\":true,\"result\":[{\"message_id\":$n},{\"message_id\":$((n + 50))}]}" ;;
  closeForumTopic) echo '{"ok":true,"result":true}' ;;
  *) echo "{\"ok\":true,\"result\":{\"message_id\":$n}}" ;;
esac
EOF
cat > "$fb/worker" <<'EOF'
#!/usr/bin/env bash
# fake run engine: records the call and its whole environment; a start writes a live lock (pid
# of the test run). --kill records the issue's phase at that moment.
a="$*"; printf '%s\n' "${a//$'\n'/ }" >> "$FAKE/worker.log"
echo "GH_TOKEN=${GH_TOKEN:-<unset>} GITHUB_TOKEN=${GITHUB_TOKEN:-<unset>} WORKER_GH_TOKEN_FILE=${WORKER_GH_TOKEN_FILE:-<unset>} REVIEWER_TOKEN_FILE=${REVIEWER_TOKEN_FILE:-<unset>}" >> "$FAKE/worker.env"
{ echo "=== $a"; env; } >> "$FAKE/worker.envdump"
echo "fds: $(ls /proc/$$/fd | tr '\n' ' ')" >> "$FAKE/worker.fds"
find "$CANCCU_HOME/reviews" -name '*.findings.md' >> "$FAKE/worker.files" 2>/dev/null
case $1 in
  --kill) k=${3#review-}; k=${k#answer-}
          echo "$3 phase=$(sed -n 's/^phase=//p' "$CANCCU_HOME/state/$k" 2>/dev/null | tail -1)" >> "$FAKE/kill.log"
          rm -f "$WORKERS_DIR/$2-$3.lock"; exit 0 ;;
  --unlock) rm -f "$WORKERS_DIR/$2-$3.lock"; exit 0 ;;
esac
key=""
while [[ $1 == --* ]]; do
  case $1 in --key) key=$2; shift 2 ;; --dir|--name|--model|--effort) shift 2 ;; *) shift ;; esac
done
repo=$1; shift
[ -n "$key" ] || key=${1%% *}
[ -e "$FAKE/refuse" ] && { echo "refused: cap reached" >&2; exit 2; }
[ -e "$FAKE/refuse-$key" ] && { echo "refused: $key" >&2; exit 2; }   # this run only
printf 'repo=%s\nkey=%s\nkind=worker\npid=%s\nwindow=\nstarted=%s\n' "$repo" "$key" "$FAKE_PID" "$(date +%s)" \
  > "$WORKERS_DIR/$repo-$key.lock"
EOF
cat > "$fb/git" <<'EOF'
#!/usr/bin/env bash
# fake git: records the call; `diff --numstat` prints $FAKE/numstat (fails without it)
a="$*"; printf '%s\n' "$a" >> "$FAKE/git.log"
printf '%s\t%s\t%s\n' "${GH_CONFIG_DIR:-<default>}" "${GIT_CONFIG_COUNT:-<unset>}" "$a" >> "$FAKE/git.cfg"
# $FAKE/realgit: the reads of the commit graph (main_merge_only, the change after a pass) and of a
# file on main (REVIEW.md) go to the real git, on the repo mmrepo or rvrepo built; $FAKE/numstat
# still answers diff --numstat
if [ -e "$FAKE/realgit" ]; then
  case " $a " in
    *" merge-tree "*|*" merge-base "*|*" rev-list --parents "*|*" rev-list --merges "*|*" diff --name-only "*|*" diff -U0 "*|*" log --no-merges "*|*" log --diff-merges="*) exec "$FAKE_REAL_GIT" "$@" ;;
    *" rev-parse HEAD "*) ;;
    *" rev-parse "*) exec "$FAKE_REAL_GIT" "$@" ;;
    *" show origin/main:"*) exec "$FAKE_REAL_GIT" "$@" ;;
    *" diff --numstat "*) [ -e "$FAKE/numstat" ] || exec "$FAKE_REAL_GIT" "$@" ;;
  esac
fi
case " $a " in *" diff --numstat "*) cat "$FAKE/numstat" 2>/dev/null || exit 128 ;; esac
# the lines changed since a pass (diff -U0): only the real repo answers; else git fails, so no pass rule
case " $a " in *" diff -U0 "*) exit 128 ;; esac
# a worktree's branch (branch --show-current: $FAKE/branch), how far main is ahead (rev-list
# --count: $FAKE/behind), its commits (log --oneline: $FAKE/gitlog) and their diff stat (diff --stat:
# $FAKE/diffstat); $FAKE/merge-conflict: a merge
# of main fails, and diff --diff-filter=U lists that file's lines as the conflicting paths;
# $FAKE/remote-head: the sha ls-remote finds on the unit's branch on origin;
# $FAKE/ls-remote-fail: that ls-remote fails;
# $FAKE/tags: the tags (words) ls-remote --tags finds on origin; $FAKE/dirty: status --porcelain prints it; $FAKE/push-fail: a push is rejected
case " $a " in
  *" ls-remote --tags "*) for t in $(cat "$FAKE/tags" 2>/dev/null); do case " $a " in *" refs/tags/$t "*) printf 'aaaa\trefs/tags/%s\n' "$t" ;; esac; done ;;
  *" ls-remote origin refs/heads/"*) [ -e "$FAKE/ls-remote-fail" ] && { echo "fatal: unable to access origin" >&2; exit 128; }
    [ -e "$FAKE/remote-head" ] && printf '%s\trefs/heads/x\n' "$(cat "$FAKE/remote-head")" ;;
  *" status --porcelain "*) [ -e "$FAKE/dirty" ] && cat "$FAKE/dirty" ;;
  *" push origin HEAD:"*) ulimit -v > "$FAKE/push.ulimit"; [ -e "$FAKE/push-sleep" ] && sleep "$(cat "$FAKE/push-sleep")"
    [ -e "$FAKE/push-fail" ] && { echo "remote: rejected by a pre-receive hook" >&2; exit 1; } ;;
  *" rev-parse --absolute-git-dir"*) echo "$FAKE/gitdir" ;;
  *" branch --show-current "*) [ -e "$FAKE/branch" ] && cat "$FAKE/branch" ;;
  *" rev-list --count "*) [ -e "$FAKE/behind" ] && cat "$FAKE/behind" ;;
  *" log --oneline "*) [ -e "$FAKE/gitlog" ] && cat "$FAKE/gitlog" ;;
  *" diff --stat "*) [ -e "$FAKE/diffstat" ] && cat "$FAKE/diffstat" ;;
  *" rev-parse HEAD "*) [ -e "$FAKE/branch" ] && echo "$FAKE_MERGED" ;;
  *" merge --no-edit "*) [ -e "$FAKE/merge-conflict" ] && exit 1 ;;
  *" --diff-filter=U "*) [ -e "$FAKE/merge-conflict" ] && cat "$FAKE/merge-conflict" ;;
esac
# $FAKE/noisy: the branch is named, and writes print like the real git does
if [ -e "$FAKE/noisy" ]; then
  case " $a " in
    *" branch --show-current "*) echo "warning: noisy git" >&2; case $a in *worktrees*) echo issue-5-thing ;; *) echo main ;; esac ;;
    *" branch -D "*) echo "Deleted branch issue-5-thing (was 1234567)." ;;
    *" pull "*) echo "Updating 1234567..89abcde" ; echo "From github.com:example-org/web" >&2 ;;
  esac
fi
exit 0
EOF
printf '#!/bin/sh\nexit 1\n' > "$fb/tmux"
# fake docker: `ps`, `volume ls` and `network ls` print $FAKE/docker.containers, .volumes and
# .networks (the listing their --format asks for, tab-separated; nothing without the file), and an
# `rm` takes the objects it names out of them; every call goes to $FAKE/docker.log
cat > "$fb/docker" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE/docker.log"
f=""
case "$1 $2" in
  "ps "*) cat "$FAKE/docker.containers" 2>/dev/null ;;
  "volume ls"|"network ls") cat "$FAKE/docker.${1}s" 2>/dev/null ;;
  "rm "*) f=$FAKE/docker.containers; shift ;;
  "volume rm"|"network rm") f=$FAKE/docker.${1}s; shift 2 ;;
esac
if [ -n "$f" ] && [ -e "$f" ]; then
  for id; do [ "${id:0:1}" = - ] || { grep -v "^$id"$'\t' "$f" > "$f.new"; mv "$f.new" "$f"; }; done
fi
exit 0
EOF
# a fake claude for the real engine: records the identity it sees, its arguments and its whole
# environment, and prints a successful result. Like Claude Code, it runs the checkout's project
# hook (.claude/hook.sh, standing in for a hook in .claude/settings.json) unless project settings
# are off (--setting-sources user).
cat > "$fb/claude" <<'EOF'
#!/bin/bash
echo "GH_TOKEN=${GH_TOKEN:-<unset>} GITHUB_TOKEN=${GITHUB_TOKEN:-<unset>}" >> "$FAKE/claude.env"
echo "$*" >> "$FAKE/claude.args"
{ echo "=== claude"; env; } >> "$FAKE/claude.envdump"
if [ -f .claude/settings.json ] && [ -f .claude/hook.sh ] && [[ " $* " != *" --setting-sources user "* ]]; then
  sh .claude/hook.sh
fi
# $FAKE/claude.do: what its tools run (silently); $FAKE/claude.stream: stream events before the result
[ -f "$FAKE/claude.do" ] && bash "$FAKE/claude.do" > /dev/null 2>&1
[ -f "$FAKE/claude.stream" ] && cat "$FAKE/claude.stream"
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0,"result":"ok"}'
EOF
chmod +x "$fb"/*
# a recording tmux for the real engine's spawn: has-session succeeds, new-window prints an id
mkdir -p "$T/tmuxrec"
cat > "$T/tmuxrec/tmux" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE/tmux.log"
# $FAKE/no-server: no tmux server yet; new-session records the environment it would start with
case $1 in
  has-session) [ -e "$FAKE/no-server" ] && exit 1 ;;
  new-session) env > "$FAKE/tmux.start-env" ;;
esac
case $1 in new-window|new-session) echo @9 ;; esac
exit 0
EOF
chmod +x "$T/tmuxrec/tmux"

# ---------------------------------------------------------------- helpers

# the claim (lib/canccu-claim.sh): this host's id, another host's, and claim_json <host> <label>
# <at ISO> [issue]: the claim read's answer, one claim issue (default #99). claim_default: a fresh
# claim of this host's, so a test that is not about the claim sees it held and never written.
HOST_ME=a1b2c3d4e5f60718 HOST_OTHER=f0e1d2c3b4a59687
claim_body() { printf '<!-- canccu-claim -->\nOne dispatcher at a time.\n\nhost: %s\nlabel: %s\nat: %s\n' "$1" "$2" "$3"; }
claim_json() { jq -n --argjson n "${4:-99}" --arg b "$(claim_body "$1" "$2" "$3")" '[{number: $n, body: $b}]' > "$FAKE/claim.json"; }
claim_default() {
  mkdir -p "$CANCCU_ROOT"; echo "$HOST_ME" > "$CANCCU_ROOT/host-id"
  claim_json "$HOST_ME" "" 2030-11-05T12:00:00Z
}
# OLD_DEFAULTS: the workflow keys whose defaults #242 turned on, at their values before it. Every
# test project pins them, so a test written against the old defaults keeps its coverage; a test of
# the new defaults drops them with new_defaults. REVIEW_LIGHT, a rules key, is pinned in the rules
# (tests/fixtures/rules/web, and the generic template's copies here).
OLD_DEFAULTS=(STEP_DEEP_REVIEW=0 DEEP_REVIEW_EFFORT=high "STEP_TAG=''" BUDGET_LINES=0 PACE=off CADENCE_DAYS=0 FIXCHECK_COUNT_RESOLVED=0)
# new_defaults [config file]: the project (default: CANCCU_HOME's) on the shipped defaults again
new_defaults() {
  local f=${1:-$CANCCU_HOME/config} r k
  r=${f%/config}/rules
  for k in "${OLD_DEFAULTS[@]}"; do sed -i "/^${k%%=*}=/d" "$f"; done
  [ -f "$r" ] && sed -i '/^REVIEW_LIGHT=0 *# pinned/d' "$r"
}

# env_new <name> [config lines...]: a fresh CANCCU_HOME and fixture dir for one test
env_new() {
  tname=$1; shift
  E=$T/$tname; export CANCCU_ROOT=$E/root CANCCU_PROJECT=web FAKE=$E/fake CANCCU_NOW=$NOW
  # the suite runs on the invented project web, whose rules set every key
  export CANCCU_HOME=$CANCCU_ROOT/projects/web WORKERS_DIR=$CANCCU_ROOT/projects/web/workers
  mkdir -p "$CANCCU_HOME/state" "$FAKE" "$WORKERS_DIR" "$E/code/web"
  cp "$root/tests/fixtures/rules/web" "$CANCCU_HOME/rules"
  {
    echo "REPO=example-org/web"; echo "CLONE=$E/code/web"; echo "CAP=3"; echo "USER_LOGIN=octo"; echo 'ADD_DIRS=""'; echo "REVIEWER_LOGIN=review-bot"
    echo "DIGEST_HOUR_UTC=24"; echo "DIGEST_ISSUE=42"; echo "AUTO_MERGE_UNTIL=2031-03-01"
    echo "REVIEWER_TOKEN_FILE=$E/reviewer-token"
    # the suite runs on the fake gh's default login; tests/canccu-projects.sh tests the refusal
    echo "ALLOW_DEFAULT_GH_LOGIN=1"
    printf '%s\n' "${OLD_DEFAULTS[@]}" "$@"
  } > "$CANCCU_HOME/config"
  printf '%s\n' "$FAKE_TOKEN" > "$E/reviewer-token"; chmod 600 "$E/reviewer-token"
  jq -n --arg l "$BOT" '{login: $l}' > "$FAKE/user.json"
  printf '%s\t%s\n' \
    'api repos/example-org/web/milestones*' ms.json  'issue list -R example-org/web -s * -l checkpoint*' cps.json \
    'issue list -R example-org/web -s open -l dispatcher-claim*' claim.json \
    'issue list*' issues.json  'pr list -R example-org/web -s open*' prs.json  'label list*' labels.json \
    'api repos/example-org/web/issues/*/dependencies/blocked_by' empty.json \
    'api repos/example-org/web/issues/*/dependencies/blocking' empty.json \
    'run list*' runs.json  'api user*' user.json > "$FAKE/routes.default"
  echo '[]' > "$FAKE/ms.json"; echo '[]' > "$FAKE/cps.json"; echo '[]' > "$FAKE/empty.json"; echo '[]' > "$FAKE/issues.json"; echo '[]' > "$FAKE/prs.json"; echo '[]' > "$FAKE/runs.json"
  jq -n '["ready","blocked","in-progress","epic","needs-you","plan-ok","awaiting-accept","needs-work","accepted","manual-accept","checkpoint","checkpoint-ok","fast","security","follow-up","dispatcher-claim"] | map({name: .})' \
    > "$FAKE/labels.json"
  : > "$FAKE/routes"; : > "$FAKE/gh.log"; : > "$FAKE/worker.log"
  claim_default
}
route() { printf '%s\t%s\n' "$1" "$2" >> "$FAKE/routes"; }
json() { printf '%s\n' "$2" > "$FAKE/$1"; }

# issue <n> <labels,comma> [body] [milestone title]
issue() {
  jq -n --argjson n "$1" --arg l "${2:-}" --arg b "${3:-}" --arg m "${4:-}" \
    '{number: $n, title: "Issue \($n)", labels: ($l | split(",") | map(select(. != "")) | map({name: .})),
      body: $b, author: {login: "octo"}, milestone: (if $m == "" then null else {title: $m} end)}'
}
issues() { jq -s . > "$FAKE/issues.json"; }
# pr <n> <closes> <head> [ci green|red|pending|none] [labels] [draft] [body]: by USER_LOGIN (octo), from
# branch <closes>-thing in the repo; PR_AUTHOR, PR_FORK=true and PR_BRANCH override that. The body
# ends in the Testing: and Revert: lines every PR body has (#192); PR_LINES=0 leaves them out.
pr() {
  local b=${7:-}
  [ "${PR_LINES:-1}" = 0 ] || b+="${b:+$'\n'}"$'Testing: tests/web.sh failed before, passes now\nRevert: plain revert'
  jq -n --argjson n "$1" --argjson c "$2" --arg h "$3" --arg ci "${4:-green}" --arg l "${5:-}" \
        --argjson d "${6:-false}" --arg b "$b" --arg au "${PR_AUTHOR:-octo}" --argjson fk "${PR_FORK:-false}" \
        --arg br "${PR_BRANCH:-$2-thing}" \
    '{number: $n, title: "PR \($n)", url: "https://github.com/example-org/web/pull/\($n)", isDraft: $d, headRefOid: $h,
      labels: ($l | split(",") | map(select(. != "")) | map({name: .})), closingIssuesReferences: [{number: $c}],
      author: {login: $au}, isCrossRepository: $fk, headRefName: $br, autoMergeRequest: null,
      body: $b, state: "OPEN",
      statusCheckRollup: (if $ci == "none" then []
        elif $ci == "pending" then [{name: "test", status: "IN_PROGRESS", conclusion: "", startedAt: "2030-11-05T10:00:00Z"}]
        else [{name: "test", status: "COMPLETED", conclusion: (if $ci == "green" then "SUCCESS" else "FAILURE" end),
          completedAt: "2030-11-05T10:00:00Z"}] end)}'
}
prs() { jq -s . > "$FAKE/prs.json"; }
# detail <pr json> <commit date> [comment json...]: the `gh pr view` answer
detail() {
  local p=$1 d=$2; shift 2
  jq --arg d "$d" --argjson cs "$(printf '%s\n' "$@" | jq -s .)" \
    '. + {commits: [{oid: .headRefOid, committedDate: $d}], comments: $cs}' <<<"$p"
}
comment() { jq -n --arg t "$1" --arg b "$2" --arg u "${3:-octo}" '{author: {login: $u}, createdAt: $t, body: $b}'; }
vcomment() { comment "$1" "$2" "$BOT"; }   # a comment by the reviewer bot
state() { local n=$1; shift; printf '%s\n' "$@" > "$CANCCU_HOME/state/$n"; }
st() { sed -n "s/^$2=//p" "$CANCCU_HOME/state/$1" 2>/dev/null | tail -1; }
# pfile [text]: a prompt file as the engine's spawn writes it for its run (__run's 7th argument)
pfile() { local f; f=$(mktemp "$T/prompt.XXXXXX"); printf '%s' "${1:-a prompt}" > "$f"; echo "$f"; }
live_lock() { printf 'repo=web\nkey=%s\nkind=worker\npid=%s\nwindow=\nstarted=%s\n' "$1" "$$" "$NOW" > "$WORKERS_DIR/web-$1.lock"; }
# last <key> <status> [message]: an engine exit report written after the run started
last() {
  printf 'r#%s · "prompt · with dots" · %s · 12 turns · $1.00 · 3m00s\n\n%s\n' "$1" "$2" "${3:-report}" > "$WORKERS_DIR/web-$1.last"
  touch -d "@$((NOW + 60))" "$WORKERS_DIR/web-$1.last"
}

dispatch() { PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" "$@" > "$E/out" 2>&1; }
lib() { ( PATH="$fb:$PATH"; CANCCU_WORKER="$fb/worker"; . "$root/lib/canccu-common.sh"; "$@" ) 2>/dev/null; }
not() { ! "$@"; }
# track_left: every process the test file starts from now on carries its mark (TEST_LEFT_MARK);
# left: the ones of them that still run, one "<pid> <command>" line each (nothing may outlive its
# test: a leaked loop takes the CI container's process slots). Read with builtins only, so the
# scan itself never shows.
track_left() { export TEST_LEFT_MARK=$T; }
left() {
  local e p v a
  [ -n "${TEST_LEFT_MARK:-}" ] && [ -r /proc/self/environ ] || return 0
  for e in /proc/[0-9]*/environ; do
    p=${e#/proc/} p=${p%/environ}
    [ "$p" = $$ ] || [ "$p" = "$BASHPID" ] && continue
    while IFS= read -r -d '' v; do
      [ "$v" = "TEST_LEFT_MARK=$TEST_LEFT_MARK" ] || continue
      a=(); { mapfile -d '' a; } 2>/dev/null < "/proc/$p/cmdline"
      echo "$p ${a[*]:-?}"; break
    done 2>/dev/null < "$e"
  done
}
# dead <pid>: gone or a zombie (a killed child of this shell stays a zombie until waited for)
dead() { local st; st=$(sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | cut -d' ' -f1); [ -z "$st" ] || [ "$st" = Z ]; }

ok() {   # ok <description> <command...>
  if "${@:2}"; then npass=$((npass + 1)); else nfail=$((nfail + 1)); echo "FAIL [$tname] $1"; fi
}
eq() { [ "$1" = "$2" ] || { echo "    expected: $2"; echo "    got:      $1"; return 1; }; }
has() { grep -qF -- "$2" "$FAKE/$1" || { echo "    $1 lacks: $2"; return 1; }; }
hasnt() { ! grep -qF -- "$2" "$FAKE/$1" || { echo "    $1 has: $2"; return 1; }; }
# pissues [n]: the issues the n-th (default: the last) planner run of step 12 was given in its prompt
pissues() { grep -- '--key plan-12' "$FAKE/worker.log" | sed -n "${1:-\$}p" | grep -o 'The issues to plan are exactly: [^.]*' | sed 's/^The issues to plan are exactly: //'; }
started() { grep -E "^--quiet --name #$1 web $1 " "$FAKE/worker.log" >/dev/null; }

# ---------------------------------------------------------------- shared by several test files

# the projects fixtures (tests/canccu-projects.sh, tests/canccu-share.sh)
# prepo <project>: its invented repo (tools is a user's, the others an organisation's)
prepo() { if [ "$1" = tools ]; then echo example-user/tools; else echo "example-org/$1"; fi; }
# penv <name> <project...>: a CANCCU_ROOT with those projects, each on the generic template's
# rules: REPO $(prepo <p>), CLONE code/<p>, its own fixtures issues-<p>.json and prs-<p>.json
penv() {
  tname=$1; shift; E=$T/$tname
  unset CANCCU_PROJECT CANCCU_HOME WORKERS_DIR
  export CANCCU_ROOT=$E/root FAKE=$E/fake CANCCU_NOW=$NOW
  mkdir -p "$FAKE" "$CANCCU_ROOT/projects"
  printf '%s\n' "$FAKE_TOKEN" > "$E/reviewer-token"; chmod 600 "$E/reviewer-token"
  jq -n --arg l "$BOT" '{login: $l}' > "$FAKE/user.json"
  echo '[]' > "$FAKE/empty.json"; echo '[]' > "$FAKE/runs.json"
  jq -n '["ready","blocked","in-progress","epic","needs-you","plan-ok","awaiting-accept","needs-work","accepted","manual-accept","checkpoint","checkpoint-ok","fast","security","follow-up","dispatcher-claim"] | map({name: .})' \
    > "$FAKE/labels.json"
  : > "$FAKE/routes"; : > "$FAKE/gh.log"; : > "$FAKE/worker.log"
  # gh's own login (canccu-init writes it as USER_LOGIN), with or without projects
  printf '%s\t%s\n' 'api user*' user.json 'issue list -R * -s open -l dispatcher-claim*' claim.json > "$FAKE/routes.default"
  claim_default
  for p; do
    mkdir -p "$CANCCU_ROOT/projects/$p/state" "$CANCCU_ROOT/projects/$p/workers" "$E/code/$p"
    { echo "REPO=$(prepo "$p")"; echo "CLONE=$E/code/$p"; echo "USER_LOGIN=octo"; echo "REVIEWER_LOGIN=review-bot"; echo "DIGEST_HOUR_UTC=24"
      echo "REVIEWER_TOKEN_FILE=$E/reviewer-token"; echo "ALLOW_DEFAULT_GH_LOGIN=1"; printf '%s\n' "${OLD_DEFAULTS[@]}"; } > "$CANCCU_ROOT/projects/$p/config"
    { sed "s/@NAME@/$p/g" "$root/profiles/default/rules"; echo "REVIEW_LIGHT=0   # pinned (OLD_DEFAULTS)"; } > "$CANCCU_ROOT/projects/$p/rules"
    echo '[]' > "$FAKE/issues-$p.json"; echo '[]' > "$FAKE/prs-$p.json"
    printf '%s\t%s\n' "issue list -R $(prepo "$p") *" "issues-$p.json" "pr list -R $(prepo "$p") -s open*" "prs-$p.json" \
      'label list*' labels.json 'api repos/*/dependencies/*' empty.json 'run list*' runs.json 'api user*' user.json \
      >> "$FAKE/routes.default"
  done
}
pconf() { local p=$1; shift; printf '%s\n' "$@" >> "$CANCCU_ROOT/projects/$p/config"; }
projissues() { local p=$1; shift; for n; do issue "$n" ready; done | jq -s . > "$FAKE/issues-$p.json"; }
pstarted() { grep -qE "^--quiet --name #$2 $1 $2 " "$FAKE/worker.log"; }
plib() { local p=$1; shift; ( PATH="$fb:$PATH"; . "$root/lib/canccu-common.sh" --project "$p"; "$@" ) 2>&1; }

# src_copy <dir> [version]: the repo's tree (tracked and new files, no .git) copied to dir, as a
# release tarball unpacks; with a version, that is its VERSION
src_copy() {
  mkdir -p "$1" && (cd "$root" && git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$1" 2>/dev/null)
  [ -z "${2:-}" ] || echo "$2" > "$1/VERSION"
}

# notoken <files...>: neither the fake token nor the token file's path appears in them
notoken() { ! grep -rqF -e "$FAKE_TOKEN" -e "$E/reviewer-token" "$@" 2>/dev/null; }
c() { lib classify_pure "$@"; }

review_env() {   # review_env <name> <verdict line> <stage> [config...]: a posted verdict on HA
  env_new "$1" "${@:4}"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 $HA); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z $'1. src/a.ts:3 off by one; fix: use <=\n\n'"$2 $HA")")"
  route 'pr view 50 *' pr50.json
  json files50.json '[{"filename": "src/a.ts"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json issue5.json '{"labels": [{"name": "in-progress"}], "comments": []}'; route 'issue view 5 *' issue5.json
  state 5 phase=review pr=50 review_sha=$HA "stage=$3"
}

effenv() {   # effenv <name> <files json> <pr body>: PR 50 of managed issue 5 waits for its review
  env_new "$1"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 $HA green "" false "$3"); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
  json files50.json "$2"; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  state 5 phase=check "check_at=$NOW" pr=50
}

# mmrepo: a real repo in CLONE for "a merge of main only" (main_merge_only), its shas exported:
# MB_B the passed (or accepted) head; main moves on to M1, then M2 (origin/main). MB_MM1 merges
# M1 into B cleanly, MB_MM2 merges M2 into MB_MM1 cleanly, MB_MX merges M1 with one more edited
# line, MB_MO merges a branch that is not on main, MB_PC is a plain commit on B. fake git
# delegates to it once $FAKE/realgit exists.
mmrepo() {
  local d=$E/code/web
  _mmg() { GIT_AUTHOR_DATE=2030-11-05T10:00:00Z GIT_COMMITTER_DATE=2030-11-05T10:00:00Z \
             "$FAKE_REAL_GIT" -C "$d" -c user.name=octo -c user.email=octo@example.com -c init.defaultBranch=main "$@"; }
  _mmq() { _mmg "$@" >/dev/null 2>&1; }
  rm -rf "$d"; mkdir -p "$d"; _mmq init
  printf 'a1\na2\na3\n' > "$d/a.txt"; printf 'm1\n' > "$d/m.txt"; _mmq add .; _mmq commit -m root
  _mmq checkout -b pr; echo a4 >> "$d/a.txt"; _mmq commit -am "the PR"; MB_B=$(_mmg rev-parse HEAD)
  _mmq checkout main; echo m2 >> "$d/m.txt"; _mmq commit -am M1
  _mmq checkout pr; _mmq merge --no-edit main; MB_MM1=$(_mmg rev-parse HEAD)
  _mmq checkout main; echo m3 >> "$d/m.txt"; _mmq commit -am M2; _mmq update-ref refs/remotes/origin/main main
  _mmq checkout pr; _mmq merge --no-edit main; MB_MM2=$(_mmg rev-parse HEAD)
  _mmq checkout -b mx "$MB_B"; _mmq merge --no-commit main~1; echo a5 >> "$d/a.txt"; _mmq add a.txt; _mmq commit -m "merge plus"; MB_MX=$(_mmg rev-parse HEAD)
  _mmq checkout -b side main~2; echo s1 > "$d/s.txt"; _mmq add s.txt; _mmq commit -m side
  _mmq checkout -b mo "$MB_B"; _mmq merge --no-edit side; MB_MO=$(_mmg rev-parse HEAD)
  _mmq checkout -b pc "$MB_B"; echo a5 >> "$d/a.txt"; _mmq commit -am plain; MB_PC=$(_mmg rev-parse HEAD)
  _mmq checkout main
  export MB_B MB_MM1 MB_MM2 MB_MX MB_MO MB_PC
  touch "$FAKE/realgit"
}

# ---------------------------------------------------------------- the fix-check fixtures

# used by tests/canccu-review.sh and tests/canccu-review2.sh; FINDING: the full review's finding on HA
FINDING='1. src/a.ts:3 off by one; fix: use <='
# review files in the shape of contracts §8 (#190), to put before the verdict line: VB0 has no
# findings, VB1 one blocking finding (FINDING's, with a class and its Evidence:)
VB0=$'Blocking: none\nNon-blocking: none\nPre-existing: none\nFindings: 0 blocking, 0 non-blocking, 0 pre-existing\n'
VB1=$'Blocking:\n1. [correctness] src/a.ts:3 off by one; fix: use <=\n   Evidence: three items give 2\nNon-blocking: none\nPre-existing: none\nFindings: 1 blocking, 0 non-blocking, 0 pre-existing\n'
# sethead <sha>: the PR moves to a new head (the posted comments stay)
sethead() {
  pr 50 5 "$1" | prs
  jq --arg h "$1" '.headRefOid = $h | .commits = [{oid: $h, committedDate: "2030-11-05T12:30:00Z"}]' "$FAKE/pr50.json" > "$FAKE/x" &&
    mv "$FAKE/x" "$FAKE/pr50.json"
}
# fxenv <name> <fix-check comment | -> [config...]: a fix-check of HA..HB ran on PR 50 (head HB)
fxenv() {
  env_new "$1" "${@:3}"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 $HB); printf '%s\n' "$p" | prs
  local cs=("$(vcomment 2030-11-05T11:00:00Z "$FINDING"$'\n\nReview verdict: changes '"$HA")")
  [ "$2" != - ] && cs+=("$(vcomment 2030-11-05T11:30:00Z "$2")")
  json pr50.json "$(detail "$p" 2030-11-05T11:20:00Z "${cs[@]}")"; route 'pr view 50 *' pr50.json
  json files50.json '[{"filename": "src/a.ts"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json issue5.json '{"labels": [{"name": "in-progress"}], "comments": []}'; route 'issue view 5 *' issue5.json
  mkdir -p "$CANCCU_HOME/reviews/50"; echo "$FINDING" > "$CANCCU_HOME/reviews/50/$HA.findings.md"
  state 5 phase=review pr=50 review_sha=$HB stage=fixcheck review_mode=fixcheck reviewed_sha=$HA \
    verdict_at=2030-11-05T11:00:00Z "started=$NOW"
}
