#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-merge.sh — offline tests for the merge method (the repo's allowed one, none with a
# merge queue), a merge found already done, and the plan-only PR ("Plan for #n"): found, reviewed,
# merged, then its issue back in the queue with plan_ok (the harness: tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# repo_settings <queue true|false> <squash> <merge> <rebase>: the repo's merge settings (GraphQL)
repo_settings() {
  jq -n --argjson q "$1" --argjson s "$2" --argjson m "$3" --argjson r "$4" \
    '{data: {repository: {mergeQueue: (if $q then {id: "MQ_1"} else null end),
      squashMergeAllowed: $s, mergeCommitAllowed: $m, rebaseMergeAllowed: $r}}}' > "$FAKE/settings.json"
  route 'api graphql *mergeQueue {*' settings.json
}

# ---------------------------------------------------------------- a gh error in classify (#94)

# a passed review whose classify cannot read the PR (the pass's third `pr view 50`, after the comments read) is retried
# next pass, never sent to the maintainer
review_env classify-retry 'Review verdict: pass' review
mkdir -p "$E/sbin"
cat > "$E/sbin/gh" <<SH
#!/usr/bin/env bash
if [ "\$1 \$2 \$3" = "pr view 50" ]; then
  n=\$(( \$(cat "$E/views" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "$E/views"
  [ "\$n" = 3 ] && { echo "fake gh: failing" >&2; exit 1; }
fi
exec "$fb/gh" "\$@"
SH
chmod +x "$E/sbin/gh"
PATH="$E/sbin:$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --once > "$E/out" 2>&1
ok "a passed review, gh error reading the PR in classify → no accept asked, verdict_at not set" \
  eq "$(grep -c 'awaiting-accept' "$FAKE/gh.log") $(grep -c '^pr merge' "$FAKE/gh.log") [$(st 5 verdict_at)]" "0 0 []"
ok "… logged, to be tried again" grep -q '#5 PR #50: review pass · retry: gh error reading PR #50; again next pass' "$CANCCU_HOME/dispatch.log"
dispatch --once
ok "… the next pass, the read working, merges it automatically" has gh.log "pr merge 50 -R example-org/web --auto"

# ---------------------------------------------------------------- the merge method

review_env method-squash-only 'Review verdict: pass' review
repo_settings false true false false
dispatch --once
ok "squash-only repo, no queue → --auto --squash pinned to the head: auto-merge without a merge queue (#14)" has gh.log "pr merge 50 -R example-org/web --auto --squash --match-head-commit $HA"
review_env method-queue 'Review verdict: pass' review
repo_settings true true false false
dispatch --once
ok "merge-queue repo → no method (the queue sets it)" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
review_env method-all 'Review verdict: pass' review
repo_settings false true true true
dispatch --once
ok "a repo that allows everything → squash" has gh.log "pr merge 50 -R example-org/web --auto --squash --match-head-commit $HA"
ok "… the settings are read once in the pass" eq "$(grep -c 'mergeQueue {' "$FAKE/gh.log")" 1
review_env method-setting 'Review verdict: pass' review MERGE_METHOD=rebase
repo_settings false true true true
dispatch --once
ok "MERGE_METHOD=rebase, allowed → --rebase (#14)" has gh.log "pr merge 50 -R example-org/web --auto --rebase --match-head-commit $HA"
ok "… no warning" not grep -q "MERGE_METHOD" "$CANCCU_HOME/dispatch.log"
review_env method-setting-refused 'Review verdict: pass' review MERGE_METHOD=merge
repo_settings false true false true
dispatch --once
ok "MERGE_METHOD=merge, not allowed → the repo's first allowed method (#14)" has gh.log "pr merge 50 -R example-org/web --auto --squash --match-head-commit $HA"
ok "… with a warning that names both" grep -qF "MERGE_METHOD=merge: example-org/web does not allow it; merging with --squash" "$CANCCU_HOME/dispatch.log"
review_env method-setting-queue 'Review verdict: pass' review MERGE_METHOD=rebase
repo_settings true true true true
dispatch --once
ok "a merge queue wins over MERGE_METHOD: no method passed (#14)" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
review_env method-merge-only 'Review verdict: pass' review
repo_settings false false true true
dispatch --once
ok "no squash → a merge commit" has gh.log "pr merge 50 -R example-org/web --auto --merge --match-head-commit $HA"
review_env method-direct 'Review verdict: pass' review
json repo.json '{"allow_auto_merge": false}'
repo_settings false false false true
dispatch --once
ok "a direct merge takes the method too" has gh.log "pr merge 50 -R example-org/web --rebase --match-head-commit $HA"
review_env method-error 'Review verdict: pass' review
repo_settings false true false false
echo 'GraphQL: Merge method merge commits are not allowed on this repository (mergePullRequest)' > "$FAKE/merge-error"
dispatch --once
ok "a failed merge: needs-you carries gh's own error" has gh.log "Merge method merge commits are not allowed on this repository"

# ---------------------------------------------------------------- auto-merge gone: merged already?

merging_off() {   # merging_off <name> <PR view json>: auto-merge off, not queued, 10 min after it was armed
  env_new "$1" "${@:3}"
  { issue 5 in-progress; } | issues
  pr 50 5 $HA green | prs
  state 5 phase=merging pr=50 merge_sha=$HA how=auto "merge_at=$((NOW - 600))"
  json mq.json '{"data": {"repository": {"pullRequest": {"mergeQueueEntry": null}}}}'
  route 'api graphql *mergeQueueEntry*' mq.json
  json pr50.json "$2"; route 'pr view 50 *' pr50.json
}
merging_off merged-already '{"state": "MERGED", "body": "Closes #5", "closingIssuesReferences": [{"number": 5}]}'
dispatch --once
ok "auto-merge off on a PR already merged → no needs-you" hasnt gh.log "needs-you"
ok "… recorded as merged" eq "$(st 5 phase) $(st 5 merge_mode)" "merging merged"
merging_off rejected '{"state": "OPEN", "body": "Closes #5", "closingIssuesReferences": [{"number": 5}]}'
dispatch --once
ok "auto-merge off on an open PR → needs-you, as before" has gh.log "auto-merge was disabled or the merge queue rejected PR #50"

# ---------------------------------------------------------------- a cancelled review-gate run on the armed head (#369)

# gatenv <name> <gate conclusion> [pass sha] [gate status]: auto-merge armed on PR 50 at HA 10 min
# ago; the gate's newest run (900) ended that way, after an older one that passed
gatenv() {
  env_new "$1"
  { issue 5 in-progress; } | issues
  pr 50 5 $HA green | jq --arg c "$2" --arg s "${4:-COMPLETED}" '.autoMergeRequest = {enabledAt: "2030-11-05T11:50:00Z"}
    | .statusCheckRollup += [
        {name: "review-gate", status: "COMPLETED", conclusion: "SUCCESS", completedAt: "2030-11-05T11:00:00Z",
         detailsUrl: "https://github.com/example-org/web/actions/runs/800/job/81"},
        {name: "review-gate", status: $s, conclusion: $c, completedAt: "2030-11-05T11:52:00Z",
         detailsUrl: "https://github.com/example-org/web/actions/runs/900/job/91"}]' | prs
  state 5 phase=merging pr=50 merge_sha=$HA "pass_sha=${3:-$HA}" how=auto "merge_at=$((NOW - 600))"
  json ok.json '{}'; route 'run rerun *' ok.json
}
gatenv gate-cancelled CANCELLED
dispatch --once
ok "armed, passed head, its newest gate run cancelled → that run rerun once" eq "$(grep -c '^run rerun' "$FAKE/gh.log")" 1
ok "… run 900" has gh.log "run rerun 900 -R example-org/web"
ok "… logged" grep -qF "#5 PR #50: the review gate's run on ${HA:0:7} was cancelled; rerun once" "$CANCCU_HOME/dispatch.log"
ok "… kept for the head" eq "$(st 5 gate_rerun)" "$HA"
dispatch --once
ok "… the same head, still cancelled → no second rerun, one log line" \
  eq "$(grep -c '^run rerun' "$FAKE/gh.log") $(grep -c "review gate's run on" "$CANCCU_HOME/dispatch.log")" "1 1"
gatenv gate-success SUCCESS
dispatch --once
ok "the newest gate run passed → no rerun" eq "$(grep -c '^run rerun' "$FAKE/gh.log")" 0
# PR #383's rollup (#388): the cancelled run (the higher run id: created last) ended before the
# passing one, which was a rerun of an older run; GitHub still counts the highest id, so the PR sat BLOCKED
env_new gate-replay383
{ issue 5 in-progress; } | issues
pr 50 5 $HA green | jq '.autoMergeRequest = {enabledAt: "2030-11-05T11:50:00Z"}
  | .statusCheckRollup += [
      {name: "review-gate", status: "COMPLETED", conclusion: "SUCCESS", startedAt: "2030-11-05T11:00:07Z", completedAt: "2030-11-05T11:00:24Z",
       detailsUrl: "https://github.com/example-org/web/actions/runs/46700264818/job/142844412270"},
      {name: "review-gate", status: "COMPLETED", conclusion: "CANCELLED", startedAt: "2030-11-05T11:00:00Z", completedAt: "2030-11-05T11:00:05Z",
       detailsUrl: "https://github.com/example-org/web/actions/runs/46703826227/job/143234235925"}]' | prs
state 5 phase=merging pr=50 merge_sha=$HA pass_sha=$HA how=accepted "merge_at=$((NOW - 600))"
json ok.json '{}'; route 'run rerun *' ok.json
dispatch --once
ok "#383's rollup: the highest-id gate run cancelled, a passing one completed later → the cancelled one rerun" \
  eq "$(grep -c '^run rerun' "$FAKE/gh.log") $(grep -c '^run rerun 46703826227 ' "$FAKE/gh.log")" "1 1"
gatenv gate-running "" "" IN_PROGRESS
dispatch --once
ok "a gate run still running → no rerun" eq "$(grep -c '^run rerun' "$FAKE/gh.log")" 0
gatenv gate-not-passed CANCELLED "$HB"
dispatch --once
ok "the verdict passed another head → no rerun" eq "$(grep -c '^run rerun' "$FAKE/gh.log")" 0

# ---------------------------------------------------------------- CHANGELOG.md merges as a union (#369)

# a real merge of main whose only conflict would be CHANGELOG.md: the repo's .gitattributes (and the
# template's) make git keep both lines, so main_merge pushes it and no worker merge run is needed
for ga in .gitattributes templates/repo/.gitattributes; do
  env_new "union-${ga//\//-}"
  mkdir -p "$E/rg"; ln -s "$FAKE_REAL_GIT" "$E/rg/git"
  _ug() { "$FAKE_REAL_GIT" -c user.name=octo -c user.email=octo@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
  o=$E/origin.git s=$E/seed w=$WORKERS_DIR/worktrees/web/issue-5
  _ug init --bare "$o"; _ug clone "$o" "$s"
  cp "$root/$ga" "$s/.gitattributes" 2>/dev/null
  printf '# Changelog\n\n## Unreleased\n\n- an older line\n' > "$s/CHANGELOG.md"
  _ug -C "$s" add -A; _ug -C "$s" commit -m root; _ug -C "$s" push origin HEAD:main
  _ug clone "$o" "$w"; _ug -C "$w" checkout -b 5-thing
  printf '# Changelog\n\n## Unreleased\n\n- the PR line\n- an older line\n' > "$w/CHANGELOG.md"
  _ug -C "$w" commit -am "the PR"; _ug -C "$w" push origin HEAD:5-thing
  printf '# Changelog\n\n## Unreleased\n\n- the main line\n- an older line\n' > "$s/CHANGELOG.md"
  _ug -C "$s" commit -am "main"; _ug -C "$s" push origin HEAD:main
  pr 50 5 $HA | prs
  r=$( export PATH="$E/rg:$fb:$PATH" GIT_AUTHOR_NAME=octo GIT_AUTHOR_EMAIL=octo@example.com GIT_COMMITTER_NAME=octo GIT_COMMITTER_EMAIL=octo@example.com
       . "$root/lib/canccu-common.sh"; PRS=$(cat "$FAKE/prs.json"); main_merge 5 50 >/dev/null; echo "$MERGED" ) 2>/dev/null
  ok "$ga: a main merge conflicting only in CHANGELOG.md → merged by script" eq "$r" merged
  ok "… both lines kept, pushed" eq "$("$FAKE_REAL_GIT" -C "$o" show 5-thing:CHANGELOG.md 2>/dev/null | grep -c -e '^- the PR line$' -e '^- the main line$')" 2
done

# ---------------------------------------------------------------- a merge group with no runs (#23)

# GitHub sometimes never starts the merge_group runs of a queue entry: it sits in AWAITING_CHECKS
# until the queue's timeout. A dequeue plus enqueue starts them.
# queued <name> <entry state> <enqueued at> <merge_group run count> [group committed at]: PR 50 armed
# 20 min ago, queued; the group's head commit has a date only when the fifth argument gives one
queued() {
  env_new "$1"
  { issue 5 in-progress; } | issues
  pr 50 5 $HA green | prs
  state 5 phase=merging pr=50 merge_sha=$HA how=auto "merge_at=$((NOW - 1200))"
  jq -n --arg s "$2" --arg t "$3" --arg d "${5:-}" '{data: {repository: {pullRequest: {id: "PR_50",
    mergeQueueEntry: {state: $s, enqueuedAt: $t, headCommit: ({oid: "mq50"} + (if $d == "" then {} else {committedDate: $d} end))}}}}}' > "$FAKE/mqe.json"
  route 'api graphql *enqueuedAt*' mqe.json
  json ok.json '{"data": {}}'; route 'api graphql *queuePullRequest*' ok.json
  json mq.json '{"data": {"repository": {"pullRequest": {"mergeQueueEntry": {"state": "QUEUED"}}}}}'
  route 'api graphql *mergeQueueEntry*' mq.json
  jq -n --argjson c "$4" '{total_count: $c}' > "$FAKE/mgruns.json"
  route 'api repos/example-org/web/actions/runs?event=merge_group&head_sha=mq50*' mgruns.json
}
old_t=$(date -u -d "@$((NOW - 900))" +%FT%TZ) new_t=$(date -u -d "@$((NOW - 120))" +%FT%TZ)
queued queue-stuck AWAITING_CHECKS "$old_t" 0
dispatch --once
ok "queue: an entry with no merge_group run after NO_CHECKS_MIN → dequeued" grep -q '^api graphql .*dequeuePullRequest' "$FAKE/gh.log"
ok "… and enqueued again" grep -q '^api graphql .*enqueuePullRequest' "$FAKE/gh.log"
ok "… reported" grep -q '#5 PR #50: the merge queue started no merge_group run in 10 min; dequeued and enqueued again' "$CANCCU_HOME/dispatch.log"
ok "… no needs-you" hasnt gh.log "needs-you"
: > "$FAKE/gh.log"; dispatch --once
ok "… once per head" not grep -q 'dequeuePullRequest' "$FAKE/gh.log"
queued queue-young AWAITING_CHECKS "$new_t" 0
dispatch --once
ok "queue: a young entry is left alone" not grep -q 'dequeuePullRequest' "$FAKE/gh.log"
# a rebuilt group (the head of the queue left): the entry is old, its group seconds old
queued queue-rebuilt AWAITING_CHECKS "$old_t" 0 "$new_t"
dispatch --once
ok "queue: an old entry whose group is young is left alone" not grep -q 'dequeuePullRequest' "$FAKE/gh.log"
queued queue-old-group AWAITING_CHECKS "$new_t" 0 "$old_t"
dispatch --once
ok "queue: a group older than NO_CHECKS_MIN with no run → dequeued" grep -q '^api graphql .*dequeuePullRequest' "$FAKE/gh.log"
queued queue-running AWAITING_CHECKS "$old_t" 2
dispatch --once
ok "queue: an entry whose runs started is left alone" not grep -q 'dequeuePullRequest' "$FAKE/gh.log"
queued queue-mergeable MERGEABLE "$old_t" 0
dispatch --once
ok "queue: an entry not waiting for checks is left alone" not grep -q 'dequeuePullRequest' "$FAKE/gh.log"
queued queue-enqueue-fails AWAITING_CHECKS "$old_t" 0
sed -i '1i api graphql *enqueuePullRequest(*\tFAIL' "$FAKE/routes"
dispatch --once
ok "queue: the enqueue fails → needs-you, the PR is out of the queue" has gh.log "was dequeued to restart its merge group, but could not be enqueued again"

# ---------------------------------------------------------------- the plan-only PR

PLAN_BODY=$'Plan for #5\n\nTier: plan\nRisk: low — a plan'
plan_pr() { pr 50 5 "$1" "${2:-green}" "" false "$PLAN_BODY" | jq '.closingIssuesReferences = []'; }

env_new plan-found
{ issue 5 in-progress; } | issues
p=$(plan_pr $HA); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
state 5 phase=work "started=$NOW" plan_ok=1; last 5 done 'Status: plan PR ready.'
dispatch --once
ok "a plan PR (Plan for #5, closes nothing) is found: no needs-you" hasnt gh.log "needs-you"
ok "… and reviewed" eq "$(st 5 phase) $(st 5 pr)" "review 50"
env_new plan-by-branch
{ issue 5 in-progress; } | issues
p=$(pr 50 5 $HA green "" false "A plan." | jq '.closingIssuesReferences = []'); printf '%s\n' "$p" | prs
ok "a PR on branch 5-… that names no issue is still #5's" eq "$(lib eval 'fetch; pr_for 5')" 50

env_new plan-classify
{ issue 5 in-progress; } | issues
p=$(plan_pr $HA); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
json files50.json '[{"filename": "docs/plans/issue-5.md"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
json issue5.json '{"labels": [{"name": "in-progress"}], "comments": []}'; route 'issue view 5 *' issue5.json
state 5 phase=check pr=50
ok "a plan PR before plan-ok → manual: plan tier (not 'closes no issue')" eq "$(lib eval 'fetch; classify 50')" "manual: plan tier"
state 5 phase=check pr=50 plan_ok=1
ok "… after plan-ok the build must close the issue: Plan for #5 alone → manual" eq "$(lib eval 'fetch; classify 50')" "manual: PR #50 closes no issue after plan-ok (the build must close #5)"
p2=$(pr 50 5 $HA green "" false $'Closes #5\n\nTier: feature'); printf '%s\n' "$p2" | prs
json pr50.json "$(detail "$p2" 2030-11-05T10:00:00Z)"
ok "… a build that closes it merges like any other" eq "$(lib eval 'fetch; classify 50')" auto
printf '%s\n' "$p" | prs; json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-review" 50 > "$E/out" 2>&1
ok "canccu-review accepts a plan PR" grep -q -- '--key review-50 ' "$FAKE/worker.log"

env_new plan-merged
{ issue 5 in-progress,awaiting-accept; } | issues
state 5 phase=merging pr=50 merge_sha=$HA how=accepted "merge_at=$((NOW - 600))"
json pr50.json "$(jq -n --arg b "$PLAN_BODY" '{state: "MERGED", body: $b, closingIssuesReferences: [], headRefName: "5-thing"}')"; route 'pr view 50 *' pr50.json
echo sid > "$WORKERS_DIR/web-5.id"
dispatch --once
ok "the plan PR merged, the issue still open → no needs-you" hasnt gh.log "needs-you"
ok "… back to the queue: ready, the approval kept; no label of the old ones" \
  eq "$(grep -c '^issue edit 5 -R example-org/web --add-label ready$' "$FAKE/gh.log") $(test -e "$CANCCU_HOME/planok/5" && echo kept)" "1 kept"
ok "… no longer managed, its session gone" eq "$(test -e "$CANCCU_HOME/state/5" && echo managed)$(test -e "$WORKERS_DIR/web-5.id" && echo sid)" ""
ok "… logged" grep -q '#5 PR #50: the plan merged; back to the queue, the plan approved' "$CANCCU_HOME/dispatch.log"
ok "… its head branch deleted on GitHub (the build reuses the name)" has gh.log "api -X DELETE repos/example-org/web/git/refs/heads/5-thing"
{ issue 5 ready; } | issues
: > "$FAKE/routes"; dispatch --once
ok "next pass: it starts again, told to execute the merged plan" grep -q '^--quiet --name #5 web 5 You are working on .*The plan docs/plans/issue-5.md is approved and merged' "$FAKE/worker.log"
ok "… plan_ok set, the kept approval used with the start" eq "$(st 5 plan_ok) $(test -e "$CANCCU_HOME/planok/5" || echo used)" "1 used"

merging_off plan-merged-off "$(jq -n --arg b "$PLAN_BODY" '{state: "MERGED", body: $b, closingIssuesReferences: []}')"
pr 50 5 $HA green "" false "$PLAN_BODY" | jq '.closingIssuesReferences = []' | jq -s . > "$FAKE/prs.json"
dispatch --once
ok "auto-merge off, the plan PR merged meanwhile → back to the queue, no needs-you" \
  eq "$(grep -c 'needs-you' "$FAKE/gh.log") $(test -e "$CANCCU_HOME/state/5" && echo managed)" "0 "

env_new built-after-plan-ok
{ issue 5 in-progress; } | issues
state 5 phase=merging pr=50 merge_sha=$HA how=auto "merge_at=$((NOW - 600))" plan_ok=1
json pr50.json "$(jq -n --arg b "$PLAN_BODY" '{state: "MERGED", body: $b, closingIssuesReferences: [], headRefName: "5-thing"}')"; route 'pr view 50 *' pr50.json
dispatch --once
ok "a PR merged after plan-ok is the build, never a plan sent back to the queue: released with needs-you (#86)" \
  eq "$(test -e "$CANCCU_HOME/state/5" && echo managed) $(grep -c 'add-label plan-ok' "$FAKE/gh.log") $(grep -c '^issue edit 5 .*--add-label needs-you' "$FAKE/gh.log")" " 0 1"

# ---------------------------------------------------------------- a merged PR that leaves its issue open (#86)

# gone_env <name> <unit key> <PR view json> <state lines...>: the unit is in merging with PR 50,
# which merged; its worktree and session id are there
gone_env() {
  local k=$2 wt
  env_new "$1"
  json pr50.json "$3"; route 'pr view 50 *' pr50.json
  shift 3
  state "$k" phase=merging pr=50 merge_sha=$HA how=auto "merge_at=$((NOW - 600))" "$@"
  if [[ $k == pkg-* ]]; then wt=$WORKERS_DIR/worktrees/web/$k; else wt=$WORKERS_DIR/worktrees/web/issue-$k; fi
  mkdir -p "$wt"; : > "$wt/.git"; echo sid > "$WORKERS_DIR/web-$k.id"
}
NOCLOSE='{"state": "MERGED", "title": "Add a thing", "body": "Tier: fix", "closingIssuesReferences": [], "headRefName": "5-thing"}'
CLOSES5='{"state": "MERGED", "title": "Add a thing", "body": "Closes #5", "closingIssuesReferences": [{"number": 5}], "headRefName": "5-thing"}'
NY5='^issue comment 5 .*PR #50 merged but did not close this issue. The dispatcher no longer manages it. If the work is done, close the issue. If work is left, remove `needs-you` and add `ready`: a new worker starts from main.'

gone_env merged-left 5 "$NOCLOSE"
{ issue 5 in-progress; } | issues
dispatch --once
ok "a merged PR that closes nothing → needs-you on the issue" \
  has gh.log "issue edit 5 -R example-org/web --add-label needs-you"
ok "… with the comment, once" eq "$(grep -c "$NY5" "$FAKE/gh.log")" 1
ok "… released: no state, no session id, its worktree removed" \
  eq "$(test -e "$CANCCU_HOME/state/5" && echo state)$(test -e "$WORKERS_DIR/web-5.id" && echo sid) $(grep -c "worktree remove --force $WORKERS_DIR/worktrees/web/issue-5$" "$FAKE/git.log")" " 1"
ok "… merged.log has the merge" grep -qE "^[0-9]+	5	50	auto	Add a thing$" "$CANCCU_HOME/merged.log"
ok "… logged" grep -qF '#5 needs-you: PR #50 merged but left #5 open; unit released' "$CANCCU_HOME/dispatch.log"
{ issue 5 ready; } | issues
: > "$FAKE/routes"; dispatch --once
ok "… with \`ready\` and without needs-you, the next pass starts it as a new unit" eq "$(started 5 && echo started) $(st 5 phase)" "started work"

# the wave accept list gets the PR's title on this path too (it had an empty one)
gone_env merged-left-wave 5 "$NOCLOSE" step=12 wave=1 visible=web/a.html
mkdir -p "$CANCCU_HOME/steps"; echo title=x > "$CANCCU_HOME/steps/12"
{ issue 5 in-progress; } | issues
dispatch --once
ok "a merged PR that closes nothing: the wave's list line has the PR title" \
  eq "$(cut -f2,4 "$CANCCU_HOME/steps/12.visible")" "$(printf '50\tAdd a thing')"

# #318: a merged "Part <n> of #<issue>" PR with `Refs #<issue>` queues the issue again
PART5='{"state": "MERGED", "title": "Add a thing", "body": "Part 1 of #5\r\nRefs #5", "closingIssuesReferences": [], "headRefName": "5-thing"}'
gone_env merged-part 5 "$PART5"
{ issue 5 in-progress,awaiting-accept,fast; } | issues
dispatch --once
ok "a merged part (#318) → \`ready\` again, no old label written" \
  has gh.log "issue edit 5 -R example-org/web --add-label ready"
ok "… no needs-you" eq "$(grep -c needs-you "$FAKE/gh.log")" 0
ok "… released, and its merged branch deleted on GitHub" \
  eq "$(test -e "$CANCCU_HOME/state/5" && echo state)$(test -e "$WORKERS_DIR/web-5.id" && echo sid) $(grep -c '^api -X DELETE repos/example-org/web/git/refs/heads/5-thing' "$FAKE/gh.log")" " 1"
ok "… the feed records it" grep -qF "	-	info	part-merged	5	50	https://github.com/example-org/web/issues/5	#5: part PR #50 merged; queued again" "$CANCCU_HOME/events"
ok "… and the feed contract lists the kind (#437)" \
  grep -qE '^\| *`part-merged` *\| *`info` *\|' "$(dirname "$0")/../docs/plan/contracts.md"
ok "… and the log" grep -qF '#5 PR #50: a part merged; #5 back to the queue' "$CANCCU_HOME/dispatch.log"
{ issue 5 ready,fast; } | issues
: > "$FAKE/routes"; dispatch --once
ok "… the next pass starts a new worker for it" eq "$(started 5 && echo started) $(st 5 phase)" "started work"

gone_env merged-part-norefs 5 '{"state": "MERGED", "title": "Add a thing", "body": "Part 1 of #5", "closingIssuesReferences": [], "headRefName": "5-thing"}'
{ issue 5 in-progress; } | issues
dispatch --once
ok "a part line without \`Refs\` (#318) → needs-you as before" eq "$(grep -c "$NY5" "$FAKE/gh.log")" 1

gone_env merged-part-other pkg-1-a '{"state": "MERGED", "title": "Package a", "body": "Part 2 of #5\nRefs #5, #6\nPart 1 of #60", "closingIssuesReferences": [], "headRefName": "pkg-1-a"}' pkg=a "members=5 6" branch=pkg-1-a
{ issue 5 in-progress; issue 6 in-progress; } | issues
dispatch --once
ok "in a package (#318) only the member the part names is queued; the other needs you" \
  eq "$(grep -c '^issue edit 5 .*--add-label ready' "$FAKE/gh.log") $(grep -c '^issue edit 5 .*needs-you' "$FAKE/gh.log") $(grep -c '^issue edit 6 .*--add-label needs-you' "$FAKE/gh.log") $(grep -c '^issue edit 6 .*--add-label ready' "$FAKE/gh.log")" "1 0 1 0"

gone_env merged-left-dry 5 "$NOCLOSE"
{ issue 5 in-progress; } | issues
dispatch --dry-run
ok "a dry run releases nothing" \
  eq "$(st 5 phase) $(grep -cE '^issue (edit|comment)' "$FAKE/gh.log") $(test -e "$CANCCU_HOME/merged.log" && echo log)$(test -e "$WORKERS_DIR/web-5.id" && echo sid)" "merging 0 sid"

gone_env merged-closes 5 "$CLOSES5"
{ issue 5 in-progress; } | issues
dispatch --once
ok "a merged PR whose Closes names the still open issue → no needs-you on the first pass, gone_at set" \
  eq "$(grep -c needs-you "$FAKE/gh.log") $(st 5 gone_at) $(st 5 phase)" "0 $NOW merging"
dispatch --once
ok "… nor on the next pass within MERGE_WAIT_MIN" eq "$(grep -c needs-you "$FAKE/gh.log") $(st 5 gone_at)" "0 $NOW"
sed -i "s/^gone_at=.*/gone_at=$((NOW - 241 * 60))/" "$CANCCU_HOME/state/5"
echo 'fail:issue close' >> "$FAKE/routes"
dispatch --once
ok "… still open after MERGE_WAIT_MIN, its close failing → released with needs-you" \
  eq "$(grep -c "$NY5" "$FAKE/gh.log") $(test -e "$CANCCU_HOME/state/5" && echo state)" "1 "

# #139: a named issue GitHub left open is closed by the dispatcher after MERGE_CLOSE_MIN
CLOSES56='{"state": "MERGED", "title": "Package a", "body": "Closes #5\nCloses #6", "closingIssuesReferences": [{"number": 5}, {"number": 6}], "headRefName": "pkg-1-a"}'
CL='Closed by canccu-dispatch: PR #50 merged and names this issue as closing, but GitHub left it open.'
gone_env merged-close-both pkg-1-a "$CLOSES56" pkg=a "members=5 6" branch=pkg-1-a "gone_at=$((NOW - 3 * 60))"
{ issue 5 in-progress; issue 6 in-progress; } | issues
dispatch --once
ok "both named members still open past MERGE_CLOSE_MIN → each closed with the comment" \
  eq "$(grep -c "^issue close 5 -R example-org/web --reason completed --comment $CL" "$FAKE/gh.log") $(grep -c "^issue close 6 -R example-org/web --reason completed --comment $CL" "$FAKE/gh.log")" "1 1"
ok "… no needs-you" eq "$(grep -c needs-you "$FAKE/gh.log")" 0
ok "… the close lines, then the merged line" eq "$(grep -oE '#pkg-1-a (PR #50 merged; closed #[56] \(GitHub left it open\)|merged \(PR #50, auto\))' "$CANCCU_HOME/dispatch.log" | tr '\n' '|')" \
  '#pkg-1-a PR #50 merged; closed #5 (GitHub left it open)|#pkg-1-a PR #50 merged; closed #6 (GitHub left it open)|#pkg-1-a merged (PR #50, auto)|'
ok "… released, both advanced, counted as merged" \
  eq "$(test -e "$CANCCU_HOME/state/pkg-1-a" && echo state) $(grep -c 'issues/[56]/dependencies/blocking' "$FAKE/gh.log")" " 2"
ok "… the old in-progress is left on the closed members" eq "$(grep -c 'remove-label in-progress' "$FAKE/gh.log")" 0

gone_env merged-close-early pkg-1-a "$CLOSES56" pkg=a "members=5 6" branch=pkg-1-a "gone_at=$((NOW - 60))"
{ issue 5 in-progress; issue 6 in-progress; } | issues
dispatch --once
ok "named members open within MERGE_CLOSE_MIN → nothing closed, the unit kept" \
  eq "$(grep -c '^issue close' "$FAKE/gh.log") $(st pkg-1-a phase)" "0 merging"

gone_env merged-close-fail pkg-1-a "$CLOSES56" pkg=a "members=5 6" branch=pkg-1-a "gone_at=$((NOW - 3 * 60))"
{ issue 5 in-progress; issue 6 in-progress; } | issues
echo 'fail124:issue close' >> "$FAKE/routes"
dispatch --once
ok "gh issue close timing out → logged to retry, the unit kept" \
  eq "$(grep -cF '#pkg-1-a: gh error closing issue #5; retrying next pass' "$CANCCU_HOME/dispatch.log") $(st pkg-1-a phase) $(grep -c needs-you "$FAKE/gh.log")" "1 merging 0"
: > "$FAKE/routes"; : > "$FAKE/gh.log"; route 'pr view 50 *' pr50.json
dispatch --once
ok "… the next pass, gh working, closes it and releases the unit" \
  eq "$(grep -c "^issue close 5 -R example-org/web --reason completed --comment $CL" "$FAKE/gh.log") $(test -e "$CANCCU_HOME/state/pkg-1-a" && echo state)" "1 "

gone_env merged-close-mixed pkg-1-a "$CLOSES5" pkg=a "members=5 6" branch=pkg-1-a "gone_at=$((NOW - 3 * 60))"
{ issue 5 in-progress; issue 6 in-progress; } | issues
dispatch --once
ok "one member named, one not → the named one closed, the other needs-you as before" \
  eq "$(grep -c '^issue close 5 ' "$FAKE/gh.log") $(grep -c '^issue close 6 ' "$FAKE/gh.log") $(grep -c '^issue edit 6 .*--add-label needs-you' "$FAKE/gh.log") $(grep -c '^issue edit 5 .*needs-you' "$FAKE/gh.log")" "1 0 1 0"
ok "… logged, the unit released" eq "$(grep -cF '#pkg-1-a needs-you: PR #50 merged but left #6 open; unit released' "$CANCCU_HOME/dispatch.log") $(test -e "$CANCCU_HOME/state/pkg-1-a" && echo state)" "1 "

gone_env merged-pkg pkg-1-a '{"state": "MERGED", "title": "Package a", "body": "Closes #6", "closingIssuesReferences": [{"number": 6}], "headRefName": "pkg-1-a"}' \
  pkg=a "members=5 6" branch=pkg-1-a
{ issue 5 in-progress; } | issues
json i6.json '{"state": "CLOSED"}'; route 'issue view 6 *' i6.json
dispatch --once
ok "a package PR that closes one of two members → only the open one gets needs-you" \
  eq "$(grep -c '^issue edit 5 .*--add-label needs-you' "$FAKE/gh.log") $(grep -c '^issue edit 6 .*needs-you' "$FAKE/gh.log") $(grep -c "$NY5" "$FAKE/gh.log")" "1 0 1"
ok "… the closed one is advanced (what it blocked is looked at)" has gh.log "api repos/example-org/web/issues/6/dependencies/blocking"
ok "… the open one is not" hasnt gh.log "api repos/example-org/web/issues/5/dependencies/blocking"
ok "… the package is released" eq "$(test -e "$CANCCU_HOME/state/pkg-1-a" && echo state)" ""

# the open list is capped: a member missing from it is confirmed with gh issue view
gone_env merged-pkg-cap pkg-1-a '{"state": "MERGED", "title": "Package a", "body": "Tier: fix", "closingIssuesReferences": [], "headRefName": "pkg-1-a"}' \
  pkg=a "members=5 6" branch=pkg-1-a
{ issue 5 in-progress; } | issues
json i6.json '{"state": "OPEN"}'; route 'issue view 6 *' i6.json
dispatch --once
ok "a package member missing from the issue list but OPEN on gh → needs-you on it too" \
  eq "$(grep -c '^issue edit 5 .*--add-label needs-you' "$FAKE/gh.log") $(grep -c '^issue edit 6 .*--add-label needs-you' "$FAKE/gh.log")" "1 1"
ok "… it is not advanced, nor are its epics closed" \
  eq "$(grep -c 'issues/6/dependencies/blocking' "$FAKE/gh.log") $(grep -c '^issue close' "$FAKE/gh.log")" "0 0"
ok "… logged with both" grep -qF '#pkg-1-a needs-you: PR #50 merged but left #5, #6 open; unit released' "$CANCCU_HOME/dispatch.log"

gone_env merged-pkg-cap-err pkg-1-a "$NOCLOSE" pkg=a "members=5 6" branch=pkg-1-a
{ issue 5 in-progress; } | issues
route 'issue view 6 *' FAIL
dispatch --once
ok "… a gh error reading it releases nothing: no needs-you, the state is kept" \
  eq "$(grep -c needs-you "$FAKE/gh.log") $(st pkg-1-a phase) $(test -e "$WORKERS_DIR/web-pkg-1-a.id" && echo sid)" "0 merging sid"
ok "… logged" grep -qF '#pkg-1-a: gh error reading issue #6; retrying next pass' "$CANCCU_HOME/dispatch.log"

# #87: a single issue's contract-first PR is known by its branch, as a package's is
gone_env contract-single 5 '{"state": "MERGED", "title": "The contract", "body": "Refs #5", "closingIssuesReferences": [], "headRefName": "5-issue-5-contract"}' \
  branch=5-issue-5
{ issue 5 in-progress; } | issues
dispatch --once
ok "a single issue's contract PR merged, closing nothing → contract_back: still managed, back in check, no needs-you" \
  eq "$(st 5 phase) $(st 5 contract_merged) $(grep -c needs-you "$FAKE/gh.log")" "check 50 0"

# #98: a contract PR that GitHub links as closing an issue never reaches a review or an accept
# cfix <name> <unit> <members> <branch> <closes> [comment]: the unit in check on its draft PR 50
# and its contract PR 51 (CI green), whose closingIssuesReferences is <closes>
cfix() {
  local k=$2 c p
  env_new "$1"
  if [ "${k#pkg-}" != "$k" ]; then
    { issue 101 in-progress "" "3 Events"; issue 103 in-progress "" "3 Events"; } | issues
    state "$k" pkg=auth step=12 "members=$3" "branch=$4" risk=normal phase=check pr=50 "check_at=$NOW"
  else
    { issue "$k" in-progress; } | issues
    state "$k" "branch=$4" phase=check pr=50 "check_at=$NOW"
  fi
  p=$(PR_BRANCH=$4 pr 50 0 "$HA" green "" true "" | jq --arg c "$3" '.closingIssuesReferences = ($c | split(" ") | map({number: tonumber}))')
  c=$(PR_BRANCH=$4-contract pr 51 0 "$HB" green "" false $'Refs #101\nthe package PR, which closes #101' |
    jq --arg c "$5" '.closingIssuesReferences = ($c | split(" ") | map(select(. != "") | {number: tonumber}))')
  printf '%s\n' "$p" "$c" | prs
  json pr51.json "$(detail "$c" 2030-11-05T10:00:00Z ${6:+"$6"})"; route 'pr view 51 *' pr51.json
  json files51.json '[{"filename": "contracts/a.yaml"}]'; route 'api --paginate repos/example-org/web/pulls/51/files*' files51.json
  json i101.json '{"labels": [{"name": "in-progress"}]}'; route 'issue view 101 *' i101.json
  json i103.json '{"labels": [{"name": "in-progress"}]}'; route 'issue view 103 *' i103.json
  echo sid > "$WORKERS_DIR/web-$k.id"
}
CFIX="PR #51 is the contract PR, but GitHub links it as closing #101: its merge would close the issue with only the contract done."
cfix contract-closes pkg-12-auth "101 103" pkg-12-auth 101
dispatch --once
ok "contract closes: a package's contract PR linked as closing a member → its worker is resumed with the text" \
  grep -qF -- "--key pkg-12-auth --dir" "$FAKE/worker.log" && grep -qF "web pkg-12-auth $CFIX" "$FAKE/worker.log"
ok "… told to write Refs and change only the body" grep -qF 'write `Refs #101` and "the unit'"'"'s own PR implements #101". Change no file and push nothing. Then stop.' "$FAKE/worker.log"
ok "… body_fix is set" eq "$(st pkg-12-auth body_fix)" 51
ok "… no reviewer starts, no accept is asked" eq "$(grep -c -- '--key review-' "$FAKE/worker.log") $(grep -c 'awaiting-accept\|needs-you' "$FAKE/gh.log")" "0 0"
ok "… logged" grep -q 'pkg-12-auth PR #51: the contract PR would close #101; the worker corrects the body' "$CANCCU_HOME/dispatch.log"
: > "$FAKE/worker.log"; sed -i '/^phase=/d' "$CANCCU_HOME/state/pkg-12-auth"; echo phase=check >> "$CANCCU_HOME/state/pkg-12-auth"
rm -f "$WORKERS_DIR"/web-pkg-12-auth.lock
dispatch --once
ok "contract closes: still linked on the next pass with body_fix set → needs-you, no worker run" \
  eq "$(st pkg-12-auth phase) $(grep -c . "$FAKE/worker.log")" "needs-you 0"
ok "… with the text" grep -qF 'PR #51 is the contract PR but GitHub still links it as closing #101: edit the PR body so that no closing keyword stands before an issue number' "$FAKE/gh.log"

cfix contract-fixed pkg-12-auth "101 103" pkg-12-auth "" ; echo body_fix=51 >> "$CANCCU_HOME/state/pkg-12-auth"
dispatch --once
ok "contract closes: once the links are gone the pass goes on to the review" grep -q -- '--key review-51 ' "$FAKE/worker.log"
cfix contract-passed pkg-12-auth "101 103" pkg-12-auth "" "$(vcomment 2030-11-05T11:00:00Z "ok
Review verdict: pass $HB")"
echo body_fix=51 >> "$CANCCU_HOME/state/pkg-12-auth"
dispatch --once
ok "… a pass verdict already on that head is acted on without a new review" \
  eq "$(grep -c -- '--key review-' "$FAKE/worker.log") $(st pkg-12-auth phase)" "0 merging"

cfix contract-closes-issue 5 5 5-issue-5 5
dispatch --once
ok "contract closes: a single issue's contract PR linked as closing it → its worker is resumed, body_fix set" \
  eq "$(grep -cF -- "PR #51 is the contract PR, but GitHub links it as closing #5:" "$FAKE/worker.log") $(st 5 body_fix)" "1 51"

cfix contract-closes-dry pkg-12-auth "101 103" pkg-12-auth 101
before=$(cat "$CANCCU_HOME/state/pkg-12-auth")
dispatch --dry-run
ok "contract closes: a dry run changes nothing" \
  eq "$(grep -c . "$FAKE/worker.log") $(grep -cE '^(issue|pr) (edit|comment)' "$FAKE/gh.log") $([ "$(cat "$CANCCU_HOME/state/pkg-12-auth")" = "$before" ] && echo same)" "0 0 same"

env_new plan-ok-resume
{ issue 5 in-progress,plan-ok; } | issues
pr 50 5 $HA none "" true "$PLAN_BODY" | jq '.closingIssuesReferences = []' | jq -s . > "$FAKE/prs.json"
state 5 phase=needs-you pr=50 "ny_at=$((NOW - 600))" ny_kind=plan
json issue5.json '{"comments": []}'; route 'issue view 5 *' issue5.json; json pr50.json '{"comments": []}'; route 'pr view 50 *' pr50.json
dispatch --once
ok "the plan-ok resume tells the worker to close the issue in the same PR" grep -q 'web 5 The user approved the plan.*replace each `Plan for #<n>` line with `Closes #<n>`' "$FAKE/worker.log"

env_new fresh-plan-prompt
{ issue 5 in-progress; } | issues
state 5 phase=work plan_ok=1
ok "a fresh session of a build on a merged plan is told to execute it" grep -q 'The plan docs/plans/issue-5.md is approved and merged' <<<"$(lib eval 'fetch; unit_prompt 5')"

env_new method-cached
repo_settings false true false false
ok "the merge method is read once per pass, however many merges" eq "$(lib eval 'fetch; merge_flags 0; merge_flags 1; echo "${MF[*]}"') $(grep -c 'mergeQueue {' "$FAKE/gh.log")" "--squash 1"

# ---------------------------------------------------------------- `accepted` on the issue (#104)

# issue_accept <name> <accept_sha> <head> [who labelled] [when]: PR 50 waits for the accept of
# issue 5, whose `accepted` label (none on the PR) has that label event
issue_accept() {
  env_new "$1"
  { issue 5 in-progress,awaiting-accept,accepted; } | issues
  pr 50 5 "$3" | prs
  state 5 phase=accept pr=50 "accept_sha=$2" rounds=0 "accept_at=$((NOW - 3600))"
  jq -n --arg u "${4:-octo}" --arg t "${5:-2030-11-05T11:30:00Z}" \
    '[{event: "labeled", label: {name: "accepted"}, actor: {login: $u}, created_at: $t}]' > "$FAKE/events5.json"
  route 'api --paginate repos/example-org/web/issues/5/events' events5.json
}
issue_accept on-issue $HA $HA
dispatch --once
ok "accepted on the issue by the user after the request → auto-merge armed" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
ok "… the label taken off the issue" has gh.log "issue edit 5 -R example-org/web --remove-label accepted"
ok "… logged" grep -q '#5 PR #50: `accepted` was on issue #5; taken as the accept' "$CANCCU_HOME/dispatch.log"
issue_accept on-issue-old $HA $HA octo 2030-11-05T10:00:00Z
dispatch --once
ok "accepted on the issue before the accept request → no merge" hasnt gh.log "pr merge"
ok "… one warning naming the issue" eq "$(grep -c 'PR #50: `accepted` on #5 was not added by octo after the accept request; ignored' "$CANCCU_HOME/dispatch.log")" 1
issue_accept on-issue-other $HA $HA review-bot
dispatch --once
ok "accepted on the issue by another login → no merge" hasnt gh.log "pr merge"
ok "… the warning names the issue" grep -q '`accepted` on #5 was not added by octo' "$CANCCU_HOME/dispatch.log"
issue_accept on-issue-push $HA $HB
dispatch --once
ok "a new push while accepted sits on the issue → requeue takes it off the issue" has gh.log "issue edit 5 -R example-org/web --remove-label accepted"
ok "… no merge, review again" eq "$(grep -c '^pr merge' "$FAKE/gh.log")/$(st 5 phase)" 0/check
issue_accept to-accept $HA $HA
lib eval "fetch; to_accept 5 50 'manual: x' $HA"
ok "to_accept takes an old accepted off the issue too" has gh.log "issue edit 5 -R example-org/web --remove-label accepted"

env_new pkg-accept
{ issue 101 in-progress,awaiting-accept; issue 103 in-progress,accepted; } | issues
PR_BRANCH=pkg-12-auth pr 50 0 $HA | jq '.closingIssuesReferences = [{number: 101}, {number: 103}]' | prs
state pkg-12-auth pkg=auth step=12 "members=101 103" branch=pkg-12-auth risk=normal \
  phase=accept pr=50 accept_sha=$HA "accept_at=$((NOW - 3600))"
json events103.json '[{"event": "labeled", "label": {"name": "accepted"}, "actor": {"login": "octo"}, "created_at": "2030-11-05T11:30:00Z"}]'
route 'api --paginate repos/example-org/web/issues/103/events' events103.json
dispatch --once
ok "a package whose second member has accepted → auto-merge armed" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
ok "… the label taken off that member" has gh.log "issue edit 103 -R example-org/web --remove-label accepted"
ok "… logged" grep -q 'pkg-12-auth PR #50: `accepted` was on issue #103; taken as the accept' "$CANCCU_HOME/dispatch.log"
env_new health-accept
state pkg-12-health pkg=health step=12 health=1 members= branch=pkg-12-health
ok "a health pass has no issue to read accepted from" eq "$(lib members_of pkg-12-health)" ""

# ---------------------------------------------------------------- a merge of main only (#91)

env_new main-merge-only; mmrepo
mmo() { lib eval ". '$root/lib/canccu-merge.sh'; main_merge_only $1 $2 && echo yes || echo no"; }
ok "main_merge_only: one clean merge of main → true" eq "$(mmo "$MB_B" "$MB_MM1")" yes
ok "main_merge_only: two stacked clean merges of main → true" eq "$(mmo "$MB_B" "$MB_MM2")" yes
ok "main_merge_only: a merge of main with one more edited line → false" eq "$(mmo "$MB_B" "$MB_MX")" no
ok "main_merge_only: a merge of a branch that is not on main → false" eq "$(mmo "$MB_B" "$MB_MO")" no
ok "main_merge_only: a plain commit → false" eq "$(mmo "$MB_B" "$MB_PC")" no
ok "main_merge_only: a base the walk never reaches → false" eq "$(mmo "$MB_PC" "$MB_MM1")" no
ok "main_merge_only: a git error (an unknown head) → false" eq "$(mmo "$MB_B" "$HA")" no

# ---------------------------------------------------------------- the fix-check counts the PR's own lines (#150)

# fcrepo: a real repo in CLONE. The PR (FC_B) added a line to f.txt; main then added 150 lines
# at f.txt's top (and changed c.txt's line 2). FC_F: FC_B merged main cleanly, plus 10 own lines. FC_O:
# FC_B plus 150 own lines. FC_C: FC_C0 (FC_B plus an edit of c.txt's line 2) with main merged in by hand (a
# conflict, resolved to the PR's side).
fcrepo() {
  local d=$E/code/web i
  _fg() { GIT_AUTHOR_DATE=2030-11-05T10:00:00Z GIT_COMMITTER_DATE=2030-11-05T10:00:00Z \
          "$FAKE_REAL_GIT" -C "$d" -c user.name=octo -c user.email=octo@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
  rm -rf "$d"; mkdir -p "$d"; _fg init
  printf 'f1\nf2\nf3\n' > "$d/f.txt"; printf 'c1\nc2\nc3\n' > "$d/c.txt"; _fg add .; _fg commit -m root
  _fg checkout -b pr; echo p1 >> "$d/f.txt"; _fg commit -am "the PR"; FC_B=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _fg checkout main; { for ((i = 1; i <= 150; i++)); do echo "m$i"; done; cat "$d/f.txt"; } > "$d/x"; mv "$d/x" "$d/f.txt"
  sed -i 's/^c2$/c2 main/' "$d/c.txt"; _fg commit -am "main's 150 lines"; _fg update-ref refs/remotes/origin/main main
  _fg checkout -b fix pr; _fg merge --no-edit main; for ((i = 1; i <= 10; i++)); do echo "q$i"; done >> "$d/f.txt"
  _fg commit -am "a 10-line fix"; FC_F=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _fg checkout -b own pr; for ((i = 1; i <= 150; i++)); do echo "o$i"; done >> "$d/f.txt"
  _fg commit -am "150 own lines"; FC_O=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _fg checkout -b cfl pr; sed -i 's/^c2$/c2 pr/' "$d/c.txt"; _fg commit -am "the PR's c2"; FC_C0=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _fg merge --no-edit main; sed -i '/^[<=>|]\{7\}/d; /^c2 main$/d' "$d/c.txt"; _fg commit -am "merge main, c2 resolved"
  FC_C=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _fg checkout main; touch "$FAKE/realgit"
}
env_new fixcheck-count; fcrepo
ppf() { lib eval ". '$root/lib/canccu-merge.sh'; FIXCHECK_COUNT_MAIN=$1; postpass_full $2 $3"; }
ok "postpass_full: main's 150 lines merged in, plus a 10-line fix → no full review" eq "$(ppf 0 "$FC_B" "$FC_F")" ""
ok "… with FIXCHECK_COUNT_MAIN=1: full review, as before" eq "$(ppf 1 "$FC_B" "$FC_F")" "160 changed lines, over FIXCHECK_FULL_LINES=100"
ok "… 150 own lines: full review" eq "$(ppf 0 "$FC_B" "$FC_O")" "150 changed lines, over FIXCHECK_FULL_LINES=100"
ok "… a merge of main resolved by hand: no line counts (#336)" eq "$(ppf 0 "$FC_C0" "$FC_C")" ""

# FIXCHECK_COUNT_RESOLVED (#216 D9). rsrepo <main lines>: a PR (RS_B, the passed head) changes the
# 10 lines of a.txt, adds a line to b.txt and to auth.ts; main changes the same 10 lines of a.txt,
# puts <main lines> lines before b.txt's and edits auth.ts' first line; RS_H merges main into the
# PR, its 10 conflicting lines resolved by hand to the PR's. RS_M: the PR moves .github/w.yml out.
rsrepo() {
  local d=$E/code/web i
  _rg() { GIT_AUTHOR_DATE=2030-11-05T10:00:00Z GIT_COMMITTER_DATE=2030-11-05T10:00:00Z \
          "$FAKE_REAL_GIT" -C "$d" -c user.name=octo -c user.email=octo@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
  rm -rf "$d"; mkdir -p "$d/.github"; _rg init
  seq -f 'r%g' 10 > "$d/a.txt"; echo b1 > "$d/b.txt"; printf 'x1\nx2\nx3\n' > "$d/auth.ts"; echo w > "$d/.github/w.yml"
  _rg add .; _rg commit -m root
  _rg checkout -b pr; seq -f 'p%g' 10 > "$d/a.txt"; echo pb >> "$d/b.txt"; echo pa >> "$d/auth.ts"; _rg commit -am "the PR"
  RS_B=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _rg checkout main; seq -f 'm%g' 10 > "$d/a.txt"; { seq -f 'n%g' "$1"; echo b1; } > "$d/b.txt"; sed -i 's/^x1$/x1 main/' "$d/auth.ts"
  _rg commit -am "main"; _rg update-ref refs/remotes/origin/main main
  _rg checkout -b fix pr; _rg merge --no-edit main; _rg checkout --ours a.txt; _rg add a.txt; _rg commit --no-edit -m "merge main, resolved"
  RS_H=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _rg checkout -b mv pr; mkdir -p "$d/src"; _rg mv .github/w.yml src/w.yml; _rg commit -m "move"
  RS_M=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
  _rg checkout main; touch "$FAKE/realgit"
}
pr2() { lib eval ". '$root/lib/canccu-merge.sh'; FIXCHECK_COUNT_RESOLVED=$1; postpass_full $2 $3"; }
fce() { lib eval "FIXCHECK_COUNT_RESOLVED=$1; fixcheck_effort $2 $3"; }
env_new count-resolved; rsrepo 500
ok "a conflicting merge of main (500 main lines, 10 resolved), FIXCHECK_COUNT_RESOLVED=0: a fix-check (#336)" \
  eq "$(pr2 0 "$RS_B" "$RS_H")" ""
ok "… with 1 the same" eq "$(pr2 1 "$RS_B" "$RS_H")" ""
ok "… fixcheck_effort with 0: today's count (medium)" eq "$(fce 0 "$RS_B" "$RS_H")" medium
ok "… with 1: low" eq "$(fce 1 "$RS_B" "$RS_H")" low
env_new count-resolved-risky; rsrepo 0
ok "a risky path changed only by main: no full review with 0 (#336)" eq "$(pr2 0 "$RS_B" "$RS_H")" ""
ok "… none with 1" eq "$(pr2 1 "$RS_B" "$RS_H")" ""
ok "a file moved out of a gated path counts by its old path" eq "$(pr2 0 "$RS_B" "$RS_M")" "gated path .github/w.yml"
# a conflict in a gated path, resolved in the merge of main: no line counts, the path still does
d=$E/code/web
_rg checkout -b gw fix; echo pr-w > "$d/.github/w.yml"; _rg commit -am "the PR edits the workflow"
GW_B=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
_rg checkout -b main2 main; echo main-w > "$d/.github/w.yml"; _rg commit -am "main edits it too"
_rg update-ref refs/remotes/origin/main main2
_rg checkout gw; _rg merge --no-edit main2; echo resolved-w > "$d/.github/w.yml"; _rg add .github/w.yml; _rg commit --no-edit -m "merge main, resolved"
GW_H=$("$FAKE_REAL_GIT" -C "$d" rev-parse HEAD)
_rg checkout main
ok "a conflict in a gated path resolved in a merge of main: still a full review" eq "$(pr2 0 "$GW_B" "$GW_H")" "gated path .github/w.yml"
_rg update-ref refs/remotes/origin/main main
# a git that fails merge-tree: the effort's full count, never a smaller one
mkdir -p "$E/sbin"; printf '#!/usr/bin/env bash\ncase " $* " in *" merge-tree "*) exit 128 ;; esac\nexec "%s/git" "$@"\n' "$fb" > "$E/sbin/git"; chmod +x "$E/sbin/git"
env_new count-resolved-gitfail; rsrepo 500
ok "merge-tree failing → a full review: the merge cannot be read" eq "$( ( PATH="$E/../count-resolved-risky/sbin:$fb:$PATH"; . "$root/lib/canccu-common.sh"; . "$root/lib/canccu-merge.sh"; postpass_full "$RS_B" "$RS_H" ) 2>/dev/null)" \
  "the merges since the review cannot be read"
ok "merge-tree failing → fixcheck_effort's full count (medium)" eq "$( ( PATH="$E/../count-resolved-risky/sbin:$fb:$PATH"; . "$root/lib/canccu-common.sh"; FIXCHECK_COUNT_RESOLVED=1; fixcheck_effort "$RS_B" "$RS_H" ) 2>/dev/null)" medium

# ---------------------------------------------------------------- the accept kept on a merge of main (#92)

# keepenv <name> <phase> <setting> <new head>: PR 50, accepted by the user on MB_B (in accept, or
# in merging with how=accepted), has moved to the new head
keepenv() {
  env_new "$1" "KEEP_ACCEPT_ON_MAIN_MERGE=$3"; mmrepo
  { issue 5 in-progress,awaiting-accept; } | issues
  pr 50 5 "$4" green accepted | prs
  json events50.json '[{"event": "labeled", "label": {"name": "accepted"}, "actor": {"login": "octo"}, "created_at": "2030-11-05T11:30:00Z"}]'
  route 'api --paginate repos/example-org/web/issues/50/events' events50.json
  if [ "$2" = accept ]; then state 5 phase=accept pr=50 "accept_sha=$MB_B" rounds=0 "accept_at=$((NOW - 3600))"
  else state 5 phase=merging pr=50 "merge_sha=$MB_B" how=accepted "merge_at=$((NOW - 600))" "accept_sha=$MB_B" "accept_at=$((NOW - 3600))"; fi
}
for ph in accept merging; do
  keepenv "keep-$ph" "$ph" 1 "$MB_MM1"
  dispatch --once
  ok "$ph, KEEP_ACCEPT_ON_MAIN_MERGE=1, a clean merge of main → \`accepted\` kept" hasnt gh.log "remove-label accepted"
  ok "… auto-merge on the new head" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $MB_MM1"
  ok "… logged" grep -qF "#5 PR #50: \`accepted\` carried over from ${MB_B:0:7} to ${MB_MM1:0:7}: a merge of main only (KEEP_ACCEPT_ON_MAIN_MERGE=1)" "$CANCCU_HOME/dispatch.log"
  ok "… merging, how accepted, on the new head" eq "$(st 5 phase) $(st 5 how) $(st 5 merge_sha)" "merging accepted $MB_MM1"
  keepenv "keep-$ph-plus" "$ph" 1 "$MB_MX"
  dispatch --once
  ok "$ph, KEEP_ACCEPT_ON_MAIN_MERGE=1, a merge of main plus one line → \`accepted\` dropped" has gh.log "pr edit 50 -R example-org/web --remove-label accepted"
  ok "… no merge, review again" eq "$(grep -c -- '--auto' "$FAKE/gh.log")/$(st 5 phase)" 0/check
  keepenv "keep-$ph-off" "$ph" 0 "$MB_MM1"
  dispatch --once
  ok "$ph, KEEP_ACCEPT_ON_MAIN_MERGE=0, a clean merge of main → \`accepted\` dropped" has gh.log "pr edit 50 -R example-org/web --remove-label accepted"
  ok "… no merge, review again" eq "$(grep -c -- '--auto' "$FAKE/gh.log")/$(st 5 phase)" 0/check
done

# ---------------------------------------------------------------- a conflict with main (#89)

# dirtyenv <name> <phase> <mergeStateStatus> [config line...]: PR 50 (branch 5-thing, worktree of
# issue 5) waits in accept, in merging with auto-merge armed, or (ci) in check with no CI checks
# for longer than NO_CHECKS_MIN (GitHub runs none on a conflicting PR), at HA; main is 2 commits ahead
dirtyenv() {
  env_new "$1" "${@:4}"
  { issue 5 in-progress,awaiting-accept; } | issues
  pr 50 5 $HA "$([ "$2" = ci ] && echo none || echo green)" | jq --arg m "$3" '.mergeStateStatus = $m' | prs
  if [ "$2" = accept ]; then state 5 phase=accept pr=50 accept_sha=$HA pass_sha=$HA rounds=0 "accept_at=$((NOW - 3600))"
  elif [ "$2" = ci ]; then state 5 phase=check pr=50 "check_at=$((NOW - 3600))"
  else state 5 phase=merging pr=50 merge_sha=$HA pass_sha=$HA how=auto "merge_at=$((NOW - 60))"; fi
  mkdir -p "$WORKERS_DIR/worktrees/web/issue-5" && touch "$WORKERS_DIR/worktrees/web/issue-5/.git"
  echo 5-thing > "$FAKE/branch"; echo 2 > "$FAKE/behind"
}
for ph in accept merging; do
  dirtyenv "dirty-$ph" "$ph" DIRTY
  dispatch --once
  ok "$ph, the PR conflicts with main → main merged in by script, pushed" eq "$(grep -c 'merge --no-edit origin/main' "$FAKE/git.log") $(grep -c 'push origin HEAD:refs/heads/5-thing' "$FAKE/git.log")" "1 1"
  ok "… no AI run" eq "$(wc -l < "$FAKE/worker.log")" 0
  ok "… logged" grep -qF '#5 PR #50: conflicts with main; merged main into the branch by script (no AI run)' "$CANCCU_HOME/dispatch.log"
  ok "… noted for the head" eq "$(st 5 conflict_merge)" "$HA"
  [ "$ph" = merging ] && ok "… auto-merge disabled first" has gh.log "pr merge 50 -R example-org/web --disable-auto"
  dispatch --once
  ok "… once per head: GitHub still says DIRTY on the same head → no second merge" eq "$(grep -c 'merge --no-edit origin/main' "$FAKE/git.log")" 1
done

dirtyenv dirty-conflict accept DIRTY; printf 'src/a.ts\nsrc/b.ts\n' > "$FAKE/merge-conflict"
dispatch --once
ok "the merge of main conflicts → aborted, nothing pushed" eq "$(grep -c 'merge --abort' "$FAKE/git.log") $(grep -c push "$FAKE/git.log")" "1 0"
ok "… the worker resolves it, a merge run, told the files" grep -q -- '--fresh .*web 5 Rules for this run: .* Merging origin/main into the branch of PR #50 conflicts in: src/a.ts src/b.ts' "$FAKE/worker.log"
ok "… logged" grep -qF '#5 PR #50: conflicts with main in: src/a.ts src/b.ts; the worker resolves them' "$CANCCU_HOME/dispatch.log"
ok "… conflict_sha is the head; not a fix attempt" eq "$(st 5 conflict_sha) $(st 5 fixes)" "$HA "
rm -f "$WORKERS_DIR/web-5.lock"; last 5 done "could not resolve the conflict"
# GitHub has not recomputed the merge state yet: postpass_step, not conflict_merge, finds the head unchanged
pr 50 5 $HA | prs
dispatch --once
ok "… its run ends, reaped to check" eq "$(st 5 phase)" check
json pr50.json "$(detail "$(pr 50 5 $HA)" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
dispatch --once
ok "… it pushed nothing (still the passed head) → needs-you" has gh.log "PR #50 conflicts with main in: src/a.ts src/b.ts, and the worker's merge run pushed no resolution"
ok "… no second review, no second run" eq "$(grep -c -- '--key review-50' "$FAKE/worker.log") $(grep -c 'Merging origin/main into the branch' "$FAKE/worker.log")" "0 1"

# #614: the worker's merge run pushed (a new head), but the pass's PR list still shows the head from
# before the run: a fresh read finds the push, so no "pushed no resolution" needs-you
dirtyenv dirty-stale accept DIRTY; printf 'src/a.ts\n' > "$FAKE/merge-conflict"
dispatch --once
rm -f "$WORKERS_DIR/web-5.lock"; last 5 done "resolved the conflict"
pr 50 5 $HA | jq '.mergeStateStatus = "DIRTY"' | prs
json pr50.json "$(detail "$(pr 50 5 $HB)" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
dispatch --once
dispatch --once
ok "a stale PR list, the fresh head is a new push → no needs-you" eq "$(grep -c 'pushed no resolution' "$FAKE/gh.log")" 0

dirtyenv dirty-dirty accept DIRTY; printf ' M src/a.ts\n' > "$FAKE/dirty"
dispatch --once
ok "the merge by script cannot run → needs-you saying why" has gh.log "PR #50 conflicts with main; the merge by script did not run (uncommitted changes in the worktree)"

dirtyenv dirty-current accept DIRTY; echo 0 > "$FAKE/behind"
dispatch --once
ok "DIRTY but main is in already (GitHub's state is stale) → logged only" grep -qF '#5 PR #50: conflicts with main; the merge by script did not run (main is in already)' "$CANCCU_HOME/dispatch.log"
ok "… no needs-you on the issue, no push" eq "$(grep -c '^issue edit .*needs-you' "$FAKE/gh.log") $(grep -c push "$FAKE/git.log")" "0 0"

# #149: in phase ci too, a conflicting PR gets main merged in by script, not a no-checks needs-you
dirtyenv dirty-ci ci DIRTY
dispatch --once
ok "ci, the PR conflicts with main → main merged in by script, pushed" eq "$(grep -c 'merge --no-edit origin/main' "$FAKE/git.log") $(grep -c 'push origin HEAD:refs/heads/5-thing' "$FAKE/git.log")" "1 1"
ok "… logged" grep -qF '#5 PR #50: conflicts with main; merged main into the branch by script (no AI run)' "$CANCCU_HOME/dispatch.log"
ok "… no needs-you, no AI run" eq "$(grep -c needs-you "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log")" "0 0"
ok "… the new head noted, its CI wait timed from now" eq "$(st 5 main_merged) $(st 5 check_at)" "$FAKE_MERGED $NOW"
pr 50 5 "$FAKE_MERGED" none | prs
dispatch --once
ok "… next pass, the new head has no checks yet → no needs-you" eq "$(grep -c needs-you "$FAKE/gh.log")" 0

dirtyenv dirty-ci-conflict ci DIRTY; printf 'src/a.ts\n' > "$FAKE/merge-conflict"
dispatch --once
ok "ci, the merge of main conflicts → one worker merge run" grep -q 'Merging origin/main into the branch of PR #50 conflicts in: src/a.ts' "$FAKE/worker.log"
rm -f "$WORKERS_DIR/web-5.lock"; last 5 done "could not resolve the conflict"
dispatch --once; dispatch --once
ok "… the same head on later passes → no second merge run, needs-you" \
  eq "$(grep -c 'Merging origin/main into the branch' "$FAKE/worker.log") $(grep -c 'merge --no-edit origin/main' "$FAKE/git.log")" "1 1"
ok "… saying the run pushed no resolution" has gh.log "PR #50 conflicts with main in: src/a.ts, and the worker's merge run pushed no resolution"

dirtyenv dirty-ci-off ci DIRTY MERGE_MAIN_ANY_PHASE=0
dispatch --once
ok "ci, MERGE_MAIN_ANY_PHASE=0 → no merge of main in phase ci" not grep -qs 'merge --no-edit' "$FAKE/git.log"
ok "… no AI run" eq "$(wc -l < "$FAKE/worker.log")" 0
ok "… the no-checks needs-you names the conflict" has gh.log "no CI checks on PR #50: it conflicts with main, so GitHub runs no CI on it; merge main into it or say how"

for ph in accept merging; do
  dirtyenv "behind-$ph" "$ph" BEHIND
  dispatch --once
  ok "$ph, BEHIND only → nothing merged" hasnt git.log "merge --no-edit"
done
ok "fetch_prs reads mergeStateStatus" grep -q 'mergeStateStatus' "$root/lib/canccu-github.sh"

# ---------------------------------------------------------------- the merge queue's removal reason (#90)

# qrenv <name> <reason> <createdAt>: auto-merge off, not queued, 10 min after it was armed (11:50),
# and the PR's newest RemovedFromMergeQueueEvent; merge_group runs of PR 50 and of another PR
qrenv() {
  local qname=$1 qwhy=$2 qat=$3; shift 3
  merging_off "$qname" '{"state": "OPEN"}' "$@"
  mkdir -p "$WORKERS_DIR/worktrees/web/issue-5" && touch "$WORKERS_DIR/worktrees/web/issue-5/.git"
  echo 5-thing > "$FAKE/branch"; echo 2 > "$FAKE/behind"
  jq -n --arg r "$qwhy" --arg t "$qat" '{data: {repository: {pullRequest: {id: "PR_50", timelineItems: {nodes: [{reason: $r, createdAt: $t}]}}}}}' > "$FAKE/qr.json"
  route 'api graphql *RemovedFromMergeQueueEvent*' qr.json
  json mgruns.json '{"workflow_runs": [
    {"name": "CI", "html_url": "https://github.com/example-org/web/actions/runs/901", "head_branch": "gh-readonly-queue/main/pr-50-abc", "conclusion": "failure"},
    {"name": "Lint", "html_url": "https://github.com/example-org/web/actions/runs/902", "head_branch": "gh-readonly-queue/main/pr-50-abc", "conclusion": "success"},
    {"name": "CI", "html_url": "https://github.com/example-org/web/actions/runs/903", "head_branch": "gh-readonly-queue/main/pr-51-def", "conclusion": "failure"}]}'
  route 'api repos/example-org/web/actions/runs?event=merge_group&per_page=100*' mgruns.json
}
qrenv qr-conflict MERGE_CONFLICT 2030-11-05T11:55:00Z
dispatch --once
ok "the queue removed it for a conflict → main merged in by script" has git.log "merge --no-edit origin/main"
ok "… no needs-you" hasnt gh.log "needs-you"
ok "… logged" grep -qF '#5 PR #50: the merge queue removed it (merge conflict); merging main by script' "$CANCCU_HOME/dispatch.log"
qrenv qr-checks FAILED_CHECKS 2030-11-05T11:55:00Z
dispatch --once
ok "the queue removed it for failed checks → needs-you naming the failed run of its group" \
  has gh.log "the merge queue removed PR #50 because checks failed in its merge group: CI https://github.com/example-org/web/actions/runs/901. Not enqueued again"
ok "… not another PR's run, nor a green one" eq "$(grep -c -e 'runs/903' -e 'runs/902' "$FAKE/gh.log")" 0
ok "… no enqueue" not grep -q 'enqueuePullRequest' "$FAKE/gh.log"
qrenv qr-manual MANUAL 2030-11-05T11:55:00Z
dispatch --once
ok "removed for another reason → needs-you that says so" has gh.log "the merge queue removed PR #50 (reason: MANUAL); a manual removal or a queue change. Not enqueued again"
qrenv qr-old FAILED_CHECKS 2030-11-05T11:40:00Z
dispatch --once
ok "a removal from before merge_at → today's needs-you" has gh.log "auto-merge was disabled or the merge queue rejected PR #50"
ok "… not the removal's" hasnt gh.log "checks failed in its merge group"

# ---------------------------------------------------------------- a removal on known flaky or not-own checks (#561)

# rqenv <name> [config...]: the queue removed PR 50 for failed checks at 11:55; its merge group of
# mqsha (built after the 11:50 arm) has CI run 901 failed (job "test") and a green Lint run
rqenv() {
  local name=$1; shift
  qrenv "$name" FAILED_CHECKS 2030-11-05T11:55:00Z "$@"
  rq_runs completed
  rq_jobs '{"name": "test", "conclusion": "failure", "databaseId": 71}'
  json ok.json '{"data": {}}'; route 'api graphql *enqueuePullRequest*' ok.json
}
# rq_runs <status of CI run 901> [created_at]
rq_runs() {
  json mgruns.json '{"workflow_runs": [
    {"id": 901, "name": "CI", "html_url": "https://github.com/example-org/web/actions/runs/901", "head_branch": "gh-readonly-queue/main/pr-50-abc", "head_sha": "mqsha", "created_at": "'"${2:-2030-11-05T11:52:00Z}"'", "status": "'"$1"'", "conclusion": '"$([ "$1" = completed ] && echo '"failure"' || echo null)"'},
    {"id": 902, "name": "Lint", "html_url": "https://github.com/example-org/web/actions/runs/902", "head_branch": "gh-readonly-queue/main/pr-50-abc", "head_sha": "mqsha", "created_at": "'"${2:-2030-11-05T11:52:00Z}"'", "status": "completed", "conclusion": "success"}]}'
}
rq_jobs() {   # rq_jobs <job json>...: run 901's jobs
  local IFS=,
  json jobs901.json "{\"jobs\": [{\"name\": \"build\", \"conclusion\": \"success\", \"databaseId\": 70}, $*]}"
  route 'run view 901 -R example-org/web --json jobs*' jobs901.json
}
enqueues() { grep -c '^api graphql .*enqueuePullRequest' "$FAKE/gh.log"; }
today='the merge queue removed PR #50 because checks failed in its merge group: CI https://github.com/example-org/web/actions/runs/901. Not enqueued again: a failure there can be a real bug that only shows with the other PRs of the group'

rqenv rq-flaky "CI_FLAKY_CHECKS='^test\$'"
dispatch --once
ok "removal, every failed check known flaky → one enqueue, no needs-you" eq "$(enqueues) $(grep -c needs-you "$FAKE/gh.log")" "1 0"
ok "… pinned to the passed head" grep -q "^api graphql .*id=PR_50 .*head=$HA .*expectedHeadOid" "$FAKE/gh.log"
ok "… logged" grep -qF '#5 PR #50: merge queue removed it on test (known flaky); enqueued again once' "$CANCCU_HOME/dispatch.log"
ok "… recorded in flakes.log with the merge group's sha" grep -qF "$(printf '50\tmqsha\ttest\trequeued')" "$CANCCU_HOME/flakes.log"
ok "… the head marked, still merging" eq "$(st 5 mq_requeue) $(st 5 phase)" "$HA merging"
dispatch --once
ok "… the same removal is not acted on twice" eq "$(enqueues) $(grep -c needs-you "$FAKE/gh.log")" "1 0"
jq '.data.repository.pullRequest.timelineItems.nodes[0].createdAt = "2030-11-05T12:05:00Z"' "$FAKE/qr.json" > "$FAKE/qr.tmp" && mv "$FAKE/qr.tmp" "$FAKE/qr.json"
CANCCU_NOW=$((NOW + 600)) dispatch --once
ok "a second removal on the same head → needs-you, no second enqueue" eq "$(enqueues)" "1"
ok "… today's text" has gh.log "$today"

rqenv rq-real "CI_FLAKY_CHECKS='^lint\$'"
dispatch --once
ok "removal on a check not known to flake → needs-you with today's text" has gh.log "$today"
ok "… no enqueue" eq "$(enqueues) [$(st 5 mq_requeue)]" "0 []"

rqenv rq-mixed "CI_FLAKY_CHECKS='^test\$'"
rq_jobs '{"name": "test", "conclusion": "failure", "databaseId": 71}' '{"name": "e2e", "conclusion": "failure", "databaseId": 72}'
dispatch --once
ok "one failed check of two not known flaky → needs-you" eq "$(enqueues) $(grep -c "$today" "$FAKE/gh.log")" "0 1"

rqenv rq-main-red
json mainruns.json '{"check_runs": [{"name": "test", "conclusion": "failure", "completed_at": "2030-11-05T11:00:00Z"}]}'
route 'api repos/example-org/web/commits/main/check-runs*' mainruns.json
dispatch --once
ok "removal on a check red on main too → enqueued again" eq "$(enqueues) $(grep -c needs-you "$FAKE/gh.log")" "1 0"
ok "… as not its own" grep -qF '#5 PR #50: merge queue removed it on test (not its own); enqueued again once' "$CANCCU_HOME/dispatch.log"

rqenv rq-gh-fails "CI_FLAKY_CHECKS='^test\$'"
sed -i '1i api graphql *enqueuePullRequest*\tFAIL' "$FAKE/routes"
dispatch --once
ok "the enqueue fails → needs-you that says so" has gh.log "$today: enqueuing again failed (gh)"
ok "… nothing recorded as a flake" not grep -qs mqsha "$CANCCU_HOME/flakes.log"

rqenv rq-running "CI_FLAKY_CHECKS='^test\$'"
rq_runs in_progress
dispatch --once
ok "a run of the merge group still running → waits: no enqueue, no needs-you" eq "$(enqueues) $(grep -c needs-you "$FAKE/gh.log")" "0 0"

rqenv rq-stale "CI_FLAKY_CHECKS='^test\$'"
rq_runs completed 2030-11-05T11:40:00Z
dispatch --once
ok "only a merge group from before this arm → needs-you" eq "$(enqueues) $(grep -c "$today" "$FAKE/gh.log")" "0 1"

# ---------------------------------------------------------------- a GitHub error on the merge (#130)

# macc <name> [config...]: PR 50 of issue 5 waits for the accept of HA, accepted by octo since
macc() {
  env_new "$@"
  { issue 5 in-progress,awaiting-accept; } | issues
  pr 50 5 $HA green accepted | prs
  state 5 phase=accept pr=50 accept_sha=$HA "accept_at=$((NOW - 3600))"
  jq -n '[{event: "labeled", label: {name: "accepted"}, actor: {login: "octo"}, created_at: "2030-11-05T11:30:00Z"}]' > "$FAKE/events50.json"
  route 'api --paginate repos/example-org/web/issues/50/events' events50.json
}
# flaky <times> <error>: the first <times> `gh pr merge` calls fail with that error (0: every one)
flaky() {
  mkdir -p "$E/sbin"
  cat > "$E/sbin/gh" <<SH
#!/usr/bin/env bash
if [ "\$1 \$2" = "pr merge" ]; then
  k=\$(( \$(cat "$E/merges" 2>/dev/null || echo 0) + 1 )); echo "\$k" > "$E/merges"
  if [ "$1" = 0 ] || [ "\$k" -le "$1" ]; then echo "$2" >&2; exit 1; fi
fi
exec "$fb/gh" "\$@"
SH
  chmod +x "$E/sbin/gh"
}
fpass() { PATH="$E/sbin:$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --once > "$E/out" 2>&1; }
dlog() { grep -cF -- "$1" "$CANCCU_HOME/dispatch.log"; }

macc merge-502-once
flaky 1 'HTTP 502: Bad Gateway'
fpass
ok "a 502 on the merge → the retry is logged" grep -qF '#5 PR #50: GitHub error on the merge (try 1 of 3); trying again next pass: HTTP 502: Bad Gateway' "$CANCCU_HOME/dispatch.log"
ok "… the unit stays in accept, the try counted, no needs-you" eq "$(st 5 phase) $(st 5 merge_tries) $(grep -c needs-you "$FAKE/gh.log")" "accept 1 0"
fpass
ok "… the next pass merges" eq "$(dlog '#5 PR #50: auto-merge enabled (accepted)') $(st 5 phase)" "1 merging"
ok "… the tries cleared, still no needs-you" eq "[$(st 5 merge_tries)] $(grep -c needs-you "$FAKE/gh.log")" "[] 0"

macc merge-502-always MERGE_RETRY=2
flaky 0 'HTTP 502: Bad Gateway'
fpass; fpass
ok "a 502 on every merge, MERGE_RETRY=2 → two passes retry, no needs-you yet" \
  eq "$(dlog 'trying again next pass') $(st 5 phase) $(grep -c needs-you "$FAKE/gh.log")" "2 accept 0"
fpass
ok "… the third pass raises the needs-you" eq "$(st 5 phase) $(st 5 ny_stage)" "needs-you merge"
ok "… its reason ends with the tries" has gh.log "gh: HTTP 502: Bad Gateway (after 2 tries)"

macc merge-not-mergeable
flaky 0 'GraphQL: Pull request is not mergeable (enablePullRequestAutoMerge)'
fpass
ok "a refusal (not mergeable) → the needs-you at once, no retry" \
  eq "$(st 5 phase) $(dlog 'trying again next pass')" "needs-you 0"
ok "… with gh's error, no tries named" eq "$(grep -c 'Pull request is not mergeable' "$FAKE/gh.log") $(grep -c 'tries)' "$FAKE/gh.log")" "1 0"

# merging_step's direct merge (no auto-merge in the repo), CI green on the passed head
env_new merge-direct-502
{ issue 5 in-progress; } | issues
pr 50 5 $HA green | prs
json repo.json '{"allow_auto_merge": false}'
state 5 phase=merging pr=50 merge_sha=$HA how=auto merge_mode=direct "merge_at=$((NOW - 60))"
flaky 1 'HTTP 503: Service Unavailable'
fpass
ok "a direct merge's 503 → retried: merging (direct), no needs-you" \
  eq "$(st 5 phase) $(st 5 merge_mode) $(st 5 merge_tries) $(dlog 'GitHub error on the merge (try 1 of 3)')" "merging direct 1 1"
fpass
ok "… the next pass merges it directly" eq "$(dlog '#5 PR #50: merged directly') $(st 5 merge_mode) [$(st 5 merge_tries)]" "1 merged []"

# ---------------------------------------------------------------- clean status, a fresh conflict check (#213)

# --auto refused because the PR can merge right now: merged directly at the same head
macc merge-clean-status
flaky 1 'GraphQL: Pull request Pull request is in clean status (enablePullRequestAutoMerge)'
fpass
ok "--auto refused for clean status → a direct merge at the head, without --auto" \
  grep -qx "pr merge 50 -R example-org/web --squash --match-head-commit $HA" "$FAKE/gh.log"
ok "… logged" grep -qF "#5 PR #50: GitHub can merge it now (clean status); merging directly at ${HA:0:7}" "$CANCCU_HOME/dispatch.log"
ok "… merged, no needs-you" eq "$(st 5 phase) $(st 5 merge_mode) $(grep -c needs-you "$FAKE/gh.log")" "merging merged 0"

# the same refusal with CI still pending on the head: merge_direct waits, the next pass merges
macc merge-clean-status-pending
pr 50 5 $HA pending accepted | prs
flaky 1 'GraphQL: Pull request Pull request is in clean status (enablePullRequestAutoMerge)'
fpass
ok "clean status, CI pending → merge_mode=direct, waiting: no direct merge, no needs-you" \
  eq "$(st 5 phase) $(st 5 merge_mode) $(grep -c -- '--match-head-commit' "$FAKE/gh.log") $(grep -c needs-you "$FAKE/gh.log")" "merging direct 0 0"
pr 50 5 $HA green accepted | prs
fpass
ok "… CI green on the next pass → merged directly, without --auto" \
  eq "$(st 5 merge_mode) $(grep -c -- 'pr merge 50 -R example-org/web --squash --match-head-commit' "$FAKE/gh.log")" "merged 1"

# offenv <name> <fresh mergeable> <fresh mergeStateStatus>: auto-merge off, not queued, the pass's
# status UNKNOWN (main just moved); the fresh read of PR 50 says the given
offenv() {
  merging_off "$1" "$(jq -n --arg m "$2" --arg s "$3" --arg h "${4:-$HA}" '{state: "OPEN", mergeable: $m, mergeStateStatus: $s, headRefOid: $h}')"
  pr 50 5 $HA green | jq '.mergeStateStatus = "UNKNOWN"' | prs
  mkdir -p "$WORKERS_DIR/worktrees/web/issue-5" && touch "$WORKERS_DIR/worktrees/web/issue-5/.git"
  echo 5-thing > "$FAKE/branch"; echo 2 > "$FAKE/behind"
}
offenv off-conflicting CONFLICTING DIRTY
dispatch --once
ok "auto-merge off, the fresh read says CONFLICTING → main merged in by script" \
  grep -qF '#5 PR #50: conflicts with main; merged main into the branch by script (no AI run)' "$CANCCU_HOME/dispatch.log"
ok "… no needs-you" hasnt gh.log "needs-you"
offenv off-moved CONFLICTING DIRTY $HB
dispatch --once
ok "auto-merge off, the fresh read has a newer head → main is not merged into the old head" not grep -qs 'merge --no-edit' "$FAKE/git.log"
ok "… no needs-you" hasnt gh.log "needs-you"
offenv off-unknown UNKNOWN UNKNOWN
dispatch --once
ok "auto-merge off, the fresh read says UNKNOWN → no needs-you this pass" hasnt gh.log "needs-you"
ok "… nothing merged" not grep -qs 'merge --no-edit' "$FAKE/git.log"
ok "… still merging" eq "$(st 5 phase)" merging
offenv off-mergeable MERGEABLE CLEAN
dispatch --once
ok "auto-merge off, the fresh read says MERGEABLE, no queue removal → needs-you as before" \
  has gh.log "auto-merge was disabled or the merge queue rejected PR #50"

ok "gh_transient: 5xx, timeouts and dropped connections" lib gh_transient $'x\nPost "https://api.github.com/graphql": net/http: TLS handshake timeout'
ok "gh_transient: any case" lib gh_transient 'non-200 OK status code: 504 GATEWAY TIMEOUT'
ok "gh_transient: a refusal is not" not lib gh_transient 'GraphQL: Head branch was modified. Review and try the merge again.'

# munpark <name> <head> [labels]: a needs-you at the merge of the accepted HA; the PR's head given
munpark() {
  env_new "$1"
  { issue 5 "in-progress${3:+,$3}"; } | issues
  p=$(pr 50 5 "$2" green); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "${@:4}")"; route 'pr view 50 *' pr50.json
  json c5.json '{"comments": []}'; route 'issue view 5 *' c5.json
  state 5 phase=needs-you pr=50 accept_sha=$HA "accept_at=$((NOW - 3600))" "ny_at=$((NOW - 600))" ny_stage=merge merge_tries=3 \
    "reason=gh pr merge failed (after 3 tries)"
  touch "$CANCCU_HOME/paused"
}
munpark merge-unpark $HA
dispatch --once
ok "a merge needs-you lifted with no comment, head = accept_sha → back to accept, tries cleared" eq "$(st 5 phase) [$(st 5 merge_tries)]" "accept []"
ok "… logged" grep -qF '#5 PR #50: needs-you lifted at the merge; trying the merge again' "$CANCCU_HOME/dispatch.log"
ok "… the worker is not resumed" not started 5
munpark merge-unpark-push $HB
dispatch --once
ok "… with a newer head → requeued for review instead" eq "$(st 5 phase) $(dlog 'review again') $(dlog 'needs-you lifted at the merge')" "check 1 0"
munpark merge-unpark-auto $HA
sed -i '/^accept_sha=/d' "$CANCCU_HOME/state/5"
dispatch --once
ok "… no accept_sha (an automatic merge) → left in needs-you" eq "$(st 5 phase) $(dlog 'needs-you lifted')" "needs-you 0"
munpark merge-unpark-label $HA needs-you
dispatch --once
ok "… the label still there → nothing" eq "$(st 5 phase) $(dlog 'needs-you lifted')" "needs-you 0"
munpark merge-unpark-comment $HA "" "$(comment 2030-11-05T11:58:00Z 'Merged it by hand, wait')"
dispatch --once
ok "… a comment since → not unparked (resume_step's path)" eq "$(dlog 'needs-you lifted at the merge')" 0

# ---------------------------------------------------------------- canccu-ship by the leader (#186)

AL() { cut -f2- "$CANCCU_HOME/actions.log" 2>/dev/null; }
lship() {   # lship <name> <owner> [config lines...]: PR 50 of issue 5 in accept, stored owner <owner>
  env_new "$1" LEADER=on "${@:3}"
  { issue 5 in-progress,awaiting-accept; } | issues
  pr 50 5 $HA | prs
  state 5 phase=accept pr=50 accept_sha=$HA owner="$2" "reason=users see it: web/index.html"
}
lship ship-leader-po po LEADER_ACCEPTS=technical
out=$(CANCCU_ACTOR=leader PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" 5 2>&1); rc=$?
ok "CANCCU_ACTOR=leader canccu-ship on a po-owned accept: refused, the owner and its reason" \
  eq "$rc $out" "1 canccu-ship: refused: #5 is the product owner's (users see it: web/index.html)"
ok "… nothing merged, still in accept" eq "$(grep -c '^pr merge' "$FAKE/gh.log") $(st 5 phase)" "0 accept"
ok "… the refusal in actions.log" eq "$(AL)" "leader	canccu-ship	5	refused: #5 is the product owner's (users see it: web/index.html)"
lship ship-leader-none leader
out=$(CANCCU_ACTOR=leader PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" 5 2>&1); rc=$?
ok "CANCCU_ACTOR=leader canccu-ship, LEADER_ACCEPTS=none: refused" eq "$rc $out $(grep -c '^pr merge' "$FAKE/gh.log")" "1 canccu-ship: refused: LEADER_ACCEPTS is none 0"
lship ship-leader-own leader LEADER_ACCEPTS=technical
CANCCU_ACTOR=leader PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" 5 > "$E/out" 2>&1; rc=$?
ok "CANCCU_ACTOR=leader canccu-ship on a leader-owned accept, LEADER_ACCEPTS=technical: ships" \
  eq "$rc $(st 5 phase) $(grep -c "^pr merge 50 -R example-org/web --auto" "$FAKE/gh.log")" "0 merging 1"
ok "… and logs ok" eq "$(AL)" "leader	canccu-ship	5	ok"
lship ship-po-own po
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" 5 > "$E/out" 2>&1; rc=$?
ok "the product owner ships a po-owned accept as before, logged as po" eq "$rc $(st 5 phase) $(AL)" "0 merging po	canccu-ship	5	ok"
lship ship-run leader LEADER_ACCEPTS=technical
out=$(CANCCU_ACTOR=run PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" 5 2>&1); rc=$?
ok "CANCCU_ACTOR=run canccu-ship: refused" eq "$rc $out $(grep -c '^pr merge' "$FAKE/gh.log")" "1 canccu-ship: refused: a run never accepts 0"

# ---------------------------------------------------------------- the accept channels (#185)

# chan_env <name> [config line...]: PR 50 of managed issue 5 waits for the accept of head HA, with
# the user's `accepted` on the PR after the request
chan_env() {
  env_new "$@"
  { issue 5 in-progress,awaiting-accept; } | issues
  pr 50 5 $HA green accepted | prs
  state 5 phase=accept pr=50 accept_sha=$HA rounds=0 "accept_at=$((NOW - 3600))"
  json events50.json '[{"event": "labeled", "label": {"name": "accepted"}, "actor": {"login": "octo"}, "created_at": "2030-11-05T11:30:00Z"}]'
  route 'api --paginate repos/example-org/web/issues/50/events' events50.json
}
ship() { PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" "$@" > "$E/out" 2>&1; }
chan_env chan-ship ACCEPT_CHANNELS=ship
dispatch --once; dispatch --once
ok "ACCEPT_CHANNELS=ship: the user's label → no merge" hasnt gh.log "pr merge"
ok "… logged once" eq "$(grep -c '#5 PR #50: `accepted` label ignored: ACCEPT_CHANNELS does not list label' "$CANCCU_HOME/dispatch.log")" 1
ship 5
ok "… canccu-ship writes the accept record" eq "$(cat "$CANCCU_HOME/accepts.log")" "$NOW	5	50	$HA	po"
ok "… and the PR merges at that head" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
chan_env chan-label ACCEPT_CHANNELS=label
ship 5; rc=$?
ok "ACCEPT_CHANNELS=label: canccu-ship refuses" eq "$rc $(cat "$E/out")" "1 canccu-ship: refused: ACCEPT_CHANNELS does not list ship"
ok "… no record, no merge" eq "$([ -e "$CANCCU_HOME/accepts.log" ] && echo rec)$(grep -c '^pr merge' "$FAKE/gh.log")" 0
dispatch --once
ok "… the label still counts" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
chan_env chan-leader "ACCEPT_CHANNELS='label ship'"
CANCCU_ACTOR=leader ship 5; rc=$?
ok "a leader's canccu-ship without leader in ACCEPT_CHANNELS → refused" eq "$rc $(cat "$E/out")" "1 canccu-ship: refused: ACCEPT_CHANNELS does not list leader"
chan_env chan-leader-all LEADER=on LEADER_ACCEPTS=technical   # the leader ships what it owns (#186)
state 5 phase=accept pr=50 accept_sha=$HA owner=leader rounds=0 "accept_at=$((NOW - 3600))"
CANCCU_ACTOR=leader ship 5
ok "ACCEPT_CHANNELS=all: the leader's canccu-ship → the record names the leader" eq "$(cut -f2- "$CANCCU_HOME/accepts.log")" "5	50	$HA	leader"
ok "… merged at that head" has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
ok "accept_channel: all lists every channel, a list only its own" \
  eq "$(for v in all 'label ship' ship ''; do for c in label ship reply leader; do lib eval "ACCEPT_CHANNELS='$v'; accept_channel $c" && echo -n y || echo -n n; done; echo -n ' '; done)" "yyyy yynn nynn nnnn "
# chan_armed <name> <record head> [config line...]: PR 50 in accept, without a label, auto-merge armed on HA
chan_armed() {
  local h=$2; env_new "$1" "${@:3}"
  { issue 5 in-progress,awaiting-accept; } | issues
  pr 50 5 $HA | jq '.autoMergeRequest = {"enabledAt": "x"}' | prs
  state 5 phase=accept pr=50 accept_sha=$HA rounds=0 "accept_at=$((NOW - 3600))"
  [ -n "$h" ] && printf '%s\t5\t50\t%s\tpo\n' "$((NOW - 60))" "$h" > "$CANCCU_HOME/accepts.log"
  return 0
}
chan_armed chan-armed-record $HA ACCEPT_CHANNELS=ship
dispatch --once
ok "auto-merge armed on the head with an accept record for it → the ship accept: merging" eq "$(st 5 phase) $(st 5 how) $(st 5 merge_sha)" "merging accepted $HA"
chan_armed chan-armed-old $HB ACCEPT_CHANNELS=ship
dispatch --once
ok "… a record for another head → still waits for the accept" eq "$(st 5 phase)" accept
chan_armed chan-armed-none "" ACCEPT_CHANNELS=ship
dispatch --once
ok "… no record → still waits" eq "$(st 5 phase)" accept
chan_armed chan-armed-off $HA ACCEPT_CHANNELS=label
dispatch --once
ok "… ship not in ACCEPT_CHANNELS → the record does not count" eq "$(st 5 phase)" accept

# ---------------------------------------------------------------- a head that passed is not reviewed again (#214)

# reuse_env <name> <files json> [state line...]: PR 50 of issue 5 back in check at HA (CI green),
# its pass on HA acted on already (verdict_at); the state lines replace the default pass_sha=HA
reuse_env() {
  env_new "$1"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 $HA); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z "Review verdict: pass $HA")")"
  route 'pr view 50 *' pr50.json
  json files50.json "$2"; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json issue5.json '{"labels": [{"name": "in-progress"}], "comments": []}'; route 'issue view 5 *' issue5.json
  state 5 phase=check pr=50 "check_at=$NOW" verdict_at=2030-11-05T11:00:00Z full_sha=$HA stage=review "${@:3}"
  grep -q '^pass_sha=' "$CANCCU_HOME/state/5" || echo "pass_sha=$HA" >> "$CANCCU_HOME/state/5"
}
GATED='[{"filename": ".github/workflows/ci.yml"}]'
reuse_env reuse-after-dequeue "$GATED" ny_stage=merge
dispatch --once
ok "a merge-queue removal, needs-you cleared, the head unchanged: no reviewer starts" hasnt worker.log '--key review-50'
ok "… logged" grep -qF "#5 PR #50: head ${HA:0:7} passed review already; no new review (verdict reused)" "$CANCCU_HOME/dispatch.log"
ok "… a manual PR goes back to the accept" eq "$(st 5 phase)" accept
reuse_env reuse-auto '[{"filename": "src/a.ts"}]'
dispatch --once
ok "… an automatic one merges" eq "$(grep -c 'pr merge 50 -R example-org/web --auto' "$FAKE/gh.log") $(grep -c -- '--key review-50' "$FAKE/worker.log")" "1 0"
reuse_env reuse-after-fixcheck '[{"filename": "src/a.ts"}]' stage=fixcheck review_mode=fixcheck reviewed_sha=$HB
dispatch --once
ok "the same after a fix-check pass: no second fix-check" eq "$(grep -c -- '--key review-50' "$FAKE/worker.log") $(dlog 'passed review already')" "0 1"
reuse_env reuse-from-log '[{"filename": "src/a.ts"}]' pass_sha=
printf '2030-11-05T11:00:00Z\t50\t%s\tfull\tpass\t0\t0\t0\t-\t-\n' "$HA" > "$CANCCU_HOME/reviews.log"
dispatch --once
ok "a pass line in reviews.log, pass_sha empty: no review" eq "$(grep -c -- '--key review-50' "$FAKE/worker.log") $(dlog 'passed review already')" "0 1"
reuse_env reuse-log-other '[{"filename": "src/a.ts"}]' pass_sha=
printf '2030-11-05T11:00:00Z\t50\t%s\tfull\tchanges\t1\t0\t0\t-\t-\n2030-11-05T11:00:00Z\t51\t%s\tfull\tpass\t0\t0\t0\t-\t-\n' "$HA" "$HA" > "$CANCCU_HOME/reviews.log"
dispatch --once
ok "… a changes line, or another PR's pass, does not count: the review starts" eq "$(grep -c -- '--key review-50' "$FAKE/worker.log")" 1
# the worker's merge run for a conflict pushed nothing on the passed head: needs-you keeps priority
reuse_env reuse-conflict-run '[{"filename": "src/a.ts"}]' conflict_sha=$HA conflict_paths=src/a.ts
dispatch --once
ok "a conflict merge run that pushed nothing on a passed head → needs-you, no merge" \
  eq "$(grep -c 'pushed no resolution' "$FAKE/gh.log") $(grep -c 'pr merge 50' "$FAKE/gh.log")" "1 0"
# needs-work with a `full review` line, and the worker pushes nothing: one full review of that head
reuse_env reuse-full-asked '[{"filename": "src/a.ts"}]' phase=accept accept_sha=$HA "accept_at=$((NOW - 3600))"
printf '2030-11-05T11:00:00Z\t50\t%s\tfull\tpass\t0\t0\t0\t-\t-\n' "$HA" > "$CANCCU_HOME/reviews.log"
{ issue 5 in-progress,awaiting-accept,needs-work; } | issues
json issue5.json "$(comment 2030-11-05T11:45:00Z $'Look again.\n\nfull review' | jq -s '{labels: [{name: "in-progress"}, {name: "needs-work"}], comments: .}')"
dispatch --once
ok "needs-work with a full review line: review_asked is set" eq "$(st 5 review_asked)" 1
rm -f "$WORKERS_DIR/web-5.lock"; last 5 "done" 'nothing to change'
{ issue 5 in-progress; } | issues; : > "$FAKE/worker.log"
dispatch --once
ok "… the worker pushed nothing: one full review of that head" eq "$(grep -c -- "--key review-50" "$FAKE/worker.log") $(dlog 'passed review already')" "1 0"
ok "… review_asked is kept while it runs" eq "$(st 5 review_asked)" 1
# that review ends at the usage limit with no verdict: the pass in reviews.log is still not reused
rm -f "$WORKERS_DIR/web-review-50.lock"; last review-50 error "Claude AI usage limit reached|$((NOW + 3600))"
dispatch --once; echo $((NOW - 1)) > "$CANCCU_ROOT/backoff"; dispatch --once
ok "… it ends at the usage limit: the full review starts again, no verdict reused" \
  eq "$(grep -c -- "--key review-50" "$FAKE/worker.log") $(dlog 'passed review already') $(st 5 review_asked)" "2 0 1"

# a later review returned changes on the passed head (needs-work's full review, or the light
# upgrade's): the pass is not reused; with no push, the fix round's needs-you, never a merge
reuse_env reuse-then-changes '[{"filename": "src/a.ts"}]' pass_sha= stage=fixing reviewed_sha=$HA
printf '2030-11-05T11:00:00Z\t50\t%s\tfull\tpass\t0\t0\t0\t-\t-\n2030-11-05T12:00:00Z\t50\t%s\tfull\tchanges\t1\t0\t0\t-\t-\n' "$HA" "$HA" > "$CANCCU_HOME/reviews.log"
dispatch --once
ok "pass on a head, then changes on it, no push → no merge, needs-you 'pushed no fix'" \
  eq "$(grep -c 'pr merge 50' "$FAKE/gh.log") $(grep -c 'pushed no fix' "$FAKE/gh.log") $(dlog 'passed review already')" "0 1 0"
reuse_env reuse-then-changes-log '[{"filename": "src/a.ts"}]' pass_sha=
printf '2030-11-05T11:00:00Z\t50\t%s\tfull\tpass\t0\t0\t0\t-\t-\n2030-11-05T12:00:00Z\t50\t%s\tfull\tchanges\t1\t0\t0\t-\t-\n' "$HA" "$HA" > "$CANCCU_HOME/reviews.log"
dispatch --once
ok "… the newest reviews.log line of that head is changes: its older pass is not reused" \
  eq "$(grep -c 'pr merge 50' "$FAKE/gh.log") $(dlog 'passed review already')" "0 0"
reuse_env reuse-then-changes-sha '[{"filename": "src/a.ts"}]' stage=fixing reviewed_sha=$HA
dispatch --once
ok "… pass_sha still on that head in a fix round: no reuse either" \
  eq "$(grep -c 'pr merge 50' "$FAKE/gh.log") $(grep -c 'pushed no fix' "$FAKE/gh.log")" "0 1"

# a plain needs-work on a refused accept (no `full review` line), the worker pushes nothing: the
# accept came from the full review's Maintainer accept line, the fix-check's pass names none; the
# new cycle clears review_maccept, so a reused pass would merge without the product owner
reuse_env reuse-refused-accept '[{"filename": "src/a.ts"}]' phase=accept accept_sha=$HA "accept_at=$((NOW - 3600))" \
  stage=fixcheck review_mode=fixcheck reviewed_sha=$HB "review_maccept=breaking contract — the state file"
printf '2030-11-05T11:00:00Z\t50\t%s\tfixcheck\tpass\t0\t0\t0\t-\t-\n' "$HA" > "$CANCCU_HOME/reviews.log"
{ issue 5 in-progress,awaiting-accept,needs-work; } | issues
json issue5.json "$(comment 2030-11-05T11:45:00Z 'Not this way.' | jq -s '{labels: [{name: "in-progress"}, {name: "needs-work"}], comments: .}')"
dispatch --once
ok "needs-work on a refused accept, no full review line: review_asked is set" eq "$(st 5 review_asked)" 1
rm -f "$WORKERS_DIR/web-5.lock"; last 5 "done" 'nothing to change'
{ issue 5 in-progress; } | issues; : > "$FAKE/worker.log"
dispatch --once
ok "… the worker pushed nothing: no merge, one full review of that head" \
  eq "$(grep -c 'pr merge 50' "$FAKE/gh.log") $(grep -c -- "--key review-50" "$FAKE/worker.log") $(dlog 'passed review already')" "0 1 0"
# a stopped merge (needs-you at merge) whose accept came from a Risk: high kept only in review_risk
reuse_env reuse-risk-kept '[{"filename": "src/a.ts"}]' phase=needs-you ny_stage=merge "ny_at=$((NOW - 3600))" \
  stage=fixcheck review_mode=fixcheck reviewed_sha=$HB review_risk=high
printf '2030-11-05T11:00:00Z\t50\t%s\tfixcheck\tpass\t0\t0\t0\t-\t-\n' "$HA" > "$CANCCU_HOME/reviews.log"
{ issue 5 in-progress,needs-you,needs-work; } | issues
json issue5.json "$(comment 2030-11-05T11:45:00Z 'Not this way.' | jq -s '{labels: [{name: "in-progress"}, {name: "needs-work"}], comments: .}')"
dispatch --once
ok "needs-work with Risk: high kept only in review_risk: review_asked is set" eq "$(st 5 review_asked)" 1
rm -f "$WORKERS_DIR/web-5.lock"; last 5 "done" 'nothing to change'
{ issue 5 in-progress; } | issues; : > "$FAKE/worker.log"
dispatch --once
ok "… the worker pushed nothing: no merge, one full review of that head" \
  eq "$(grep -c 'pr merge 50' "$FAKE/gh.log") $(grep -c -- "--key review-50" "$FAKE/worker.log")" "0 1"

# ---------------------------------------------------------------- a failed review-gate run on the armed head (#618)

gatenv gate-failed FAILURE
dispatch --once
ok "armed, passed head, newest gate run FAILURE, an older one SUCCESS → that run rerun once" \
  eq "$(grep -c '^run rerun' "$FAKE/gh.log") $(grep -c '^run rerun 900 ' "$FAKE/gh.log")" "1 1"
ok "… one log line" grep -qF "#5 PR #50: the review gate's run on ${HA:0:7} failed; rerun once" "$CANCCU_HOME/dispatch.log"
ok "… kept for the head" eq "$(st 5 gate_rerun)" "$HA"
dispatch --once
ok "… failed again right after the rerun → no second rerun, no needs-you yet" \
  eq "$(grep -c '^run rerun' "$FAKE/gh.log") $(grep -c 'needs-you' "$FAKE/gh.log")" "1 0"
gatenv gate-failed-twice FAILURE
state 5 phase=merging pr=50 merge_sha=$HA pass_sha=$HA how=auto "merge_at=$((NOW - 600))" "gate_rerun=$HA" "gate_rerun_at=$((NOW - 600))"
dispatch --once
ok "still FAILURE after that rerun → needs-you, no second rerun" \
  eq "$(grep -c '^run rerun' "$FAKE/gh.log") $(grep -c 'needs-you' "$FAKE/gh.log")" "0 1"
ok "… says which check" has gh.log "review gate"
gatenv gate-failed-nopass FAILURE "$HB"
dispatch --once
ok "a FAILURE on a head without a pass → not rerun" eq "$(grep -c '^run rerun' "$FAKE/gh.log")" 0

echo "canccu-merge tests: $npass passed, $nfail failed"
(( nfail == 0 ))
