# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by lib/canccu-merge.sh: the merge queue's reads and moves for merging_step (in the queue,
# removed from it and why, a stuck entry kicked, a cancelled review gate run rerun).

# in_merge_queue <pr>: the PR sits in the merge queue (auto-merge hands it over there). A gh
# error counts as yes: the MERGE_WAIT_MIN bound still catches a PR that never merges.
in_merge_queue() {
  local r
  r=$(ghj api graphql -F o="${REPO%%/*}" -F r="${REPO#*/}" -F p="$1" \
        -f query='query($o: String!, $r: String!, $p: Int!) { repository(owner: $o, name: $r) { pullRequest(number: $p) { mergeQueueEntry { state } } } }' \
        -q '.data.repository.pullRequest.mergeQueueEntry != null') || return 0
  [ "$r" = true ]
}

# queue_removal <pr>: "<PR node id>\t<reason>\t<createdAt>" of the PR's newest removal from the merge queue;
# nothing when there is none or gh fails
queue_removal() {
  ghj api graphql -F o="${REPO%%/*}" -F r="${REPO#*/}" -F p="$1" \
    -f query='query($o: String!, $r: String!, $p: Int!) { repository(owner: $o, name: $r) { pullRequest(number: $p) { id timelineItems(itemTypes: [REMOVED_FROM_MERGE_QUEUE_EVENT], last: 1) { nodes { ... on RemovedFromMergeQueueEvent { reason createdAt } } } } } }' \
    -q '.data.repository.pullRequest | .id as $id | .timelineItems.nodes[-1] // empty | "\($id)\t\(.reason // "")\t\(.createdAt // "")"' 2>/dev/null
}

# queue_removed <n> <pr> <head> <merge_at>: auto-merge is off and the PR is out of the queue: act on
# the queue's reason, if it removed the PR after this merge was armed. GitHub's reason is no
# documented enum, so it is matched by substring. Enqueued again only by queue_requeue: any other
# failed check in a merge group can be a real bug that only shows with the group's other PRs.
# 1: no such removal.
queue_removed() {
  local n=$1 pr=$2 id why at runs names text
  IFS=$'\t' read -r id why at <<<"$(queue_removal "$pr")"
  [ -n "$why" ] && [ -n "$at" ] && (( $(iso_epoch "$at") + 0 > $4 )) || return 1
  case ${why,,} in
    *conflict*)
      log "#$n PR #$pr: the merge queue removed it (merge conflict); merging main by script"
      conflict_merge "$n" "$pr" "$3" queue || needs_you "$n" "the merge queue removed PR #$pr for a conflict with main; main was merged in by script once on this head already" ;;
    *check*|*fail*)
      # gh's --jq takes no --arg: the prefix goes in the filter (pr is a number). \u001f, not a
      # tab: read and cut would fold the empty conclusion of a run still going
      runs=$(ghj api "repos/$REPO/actions/runs?event=merge_group&per_page=100" -q '.workflow_runs[]?
        | select((.head_branch // "") | startswith("gh-readonly-queue/'"$BASE_BRANCH"'/pr-'"$pr"'-"))
        | [.created_at, .head_sha, .id, .status, .conclusion, .name, .html_url] | map(. // "" | tostring) | join("\u001f")' 2>/dev/null)
      names=$(awk -F'\037' '$5 ~ /^(failure|timed_out|cancelled)$/ { o = o (o == "" ? "" : ", ") $6 " " $7 } END { printf "%s", o }' <<<"$runs")
      text="the merge queue removed PR #$pr because checks failed in its merge group: ${names:-none found}. Not enqueued again: a failure there can be a real bug that only shows with the other PRs of the group"
      queue_requeue "$n" "$pr" "$3" "$4" "$id" "$runs" "$text" || needs_you "$n" "$text" ;;
    *) needs_you "$n" "the merge queue removed PR #$pr (reason: $why); a manual removal or a queue change. Not enqueued again" ;;
  esac
  return 0
}

# queue_requeue <n> <pr> <head> <merge_at> <PR node id> <runs> <needs-you text>: a removal for failed
# checks goes back into the queue, once per head (mq_requeue), when every failed job of the PR's
# newest merge group is flaky_known, or the red is not the PR's (ci_not_own_of). The failed jobs are
# those ci_failed would name, read from the group's runs: the PR's own check list has none of them.
# Waits (0) while a run of the group still goes: a job may yet fail for real. 1: not this case, or
# the jobs cannot be read, so the caller's needs-you stands.
queue_requeue() {
  local n=$1 pr=$2 head=$3 group sha id status c j jobs failed="" names why name
  [ "$(st_get "$n" mq_requeue)" != "$head" ] || return 1
  # only a group built since this arm: an earlier entry's failures say nothing about this one
  group=$(awk -F'\037' -v since="$(iso "$4")" '$1 >= since' <<<"$6" | sort)
  sha=$(tail -n 1 <<<"$group" | cut -d$'\037' -f2); [ -n "$sha" ] || return 1
  group=$(awk -F'\037' -v sha="$sha" '$2 == sha' <<<"$group")
  if awk -F'\037' '$4 != "completed" { busy = 1 } END { exit !busy }' <<<"$group"; then
    warn_once "mq-busy-$pr" "#$n PR #$pr: the merge queue removed it; its merge group still has runs going: judged once they end"; return 0
  fi
  while IFS=$'\x1f' read -r _ _ id status c _; do
    case $c in success|skipped|neutral) continue ;; esac
    j=$(ghj run view "$id" -R "$REPO" --json jobs 2>/dev/null) || return 1
    jobs=$(jqr --arg ign "" --argjson p "$pr" --arg id "$id" "$CI_CHECKS"' .jobs[]?
      | (.conclusion // "" | ascii_upcase) as $c | select($c | ci_bad)
      | "\($id)\t\(.name)\t\($c)\t\(.databaseId)"' <<<"$j" 2>/dev/null)
    # a failed run with no failed job (a startup failure) cannot be judged
    [ -n "$jobs" ] || return 1
    failed+=$jobs$'\n'
  done <<<"$group"
  failed=${failed%$'\n'}; [ -n "$failed" ] || return 1
  names=$(cut -f2 <<<"$failed" | awk '!seen[$0]++')
  why="known flaky"
  while IFS= read -r name; do flaky_known "$name" || why=""; done <<<"$names"
  if [ -z "$why" ]; then
    ci_not_own_of "$failed"; [ -n "$NOT_OWN" ] || return 1
    why="not its own"
  fi
  st_set "$n" mq_requeue="$head"
  # pinned to the passed head: a push since this pass's read must not ride into the queue unreviewed
  if ! mut_out gh api graphql -f id="$5" -f head="$head" -f query='mutation($id: ID!, $head: GitObjectID!) { enqueuePullRequest(input: {pullRequestId: $id, expectedHeadOid: $head}) { clientMutationId } }'; then
    needs_you "$n" "$7: enqueuing again failed (gh)"; return 0
  fi
  # a new wait: this removal is older than it, and MERGE_WAIT_MIN starts over
  st_set "$n" merge_at="$(now)"
  log "#$n PR #$pr: merge queue removed it on $(paste -sd, <<<"$names" | sed 's/,/, /g') ($why); enqueued again once"
  while IFS= read -r name; do flaky_record "$pr" "$sha" "$name" requeued; done <<<"$names"
}

# queue_kick <n> <pr> <head>: GitHub sometimes starts no merge_group run for a queue entry, which
# then waits for checks until the queue's own timeout. An entry whose merge group is NO_CHECKS_MIN old,
# with no run for it, is dequeued and enqueued again (that starts them), once per head: still stuck,
# MERGE_WAIT_MIN's needs-you follows. The age is the group's head commit's, not the entry's: when the
# queue drops the entry ahead, it rebuilds this one's group, and its runs show up seconds later. Without
# a head commit date, the time since enqueuedAt. A gh error reading decides nothing.
queue_kick() {
  local n=$1 pr=$2 r id at oid c made
  r=$(ghj api graphql -F o="${REPO%%/*}" -F r="${REPO#*/}" -F p="$pr" \
        -f query='query($o: String!, $r: String!, $p: Int!) { repository(owner: $o, name: $r) { pullRequest(number: $p) { id mergeQueueEntry { state enqueuedAt headCommit { oid committedDate } } } } }' \
        -q '.data.repository.pullRequest | select(.mergeQueueEntry.state == "AWAITING_CHECKS") | "\(.id) \(.mergeQueueEntry.enqueuedAt) \(.mergeQueueEntry.headCommit.committedDate // "-") \(.mergeQueueEntry.headCommit.oid // "")"') || return 0
  read -r id at made oid <<<"$r"
  [ "$made" = - ] || at=$made
  [ -n "$id" ] && [ -n "$at" ] && (( $(now) - $(iso_epoch "$at") > ${NO_CHECKS_MIN:-10} * 60 )) || return 0
  if [ -n "$oid" ]; then
    c=$(ghj api "repos/$REPO/actions/runs?event=merge_group&head_sha=$oid&per_page=1" -q .total_count) || return 0
    [ "$c" = 0 ] || return 0
  fi
  st_set "$n" queue_kick="$head"
  mut gh api graphql -f id="$id" -f query='mutation($id: ID!) { dequeuePullRequest(input: {id: $id}) { clientMutationId } }' >/dev/null ||
    { log "#$n PR #$pr: its merge group has no runs, and the dequeue failed; MERGE_WAIT_MIN still applies"; return 0; }
  if ! mut_out gh api graphql -f id="$id" -f query='mutation($id: ID!) { enqueuePullRequest(input: {pullRequestId: $id}) { clientMutationId } }'; then
    needs_you "$n" "PR #$pr was dequeued to restart its merge group, but could not be enqueued again; add it to the merge queue by hand. gh: $(oneline 300 "$MUT_OUT")"
    return 0
  fi
  log "#$n PR #$pr: the merge queue started no merge_group run in ${NO_CHECKS_MIN:-10} min; dequeued and enqueued again"
}

# gate_rerun <n> <pr> <head>: the review gate's newest run on the armed, passed head was cancelled (by
# hand, by GitHub, or by a repo's older gate with a concurrency group) or failed (the gate's own reads
# hit a GitHub 5xx, #618): the required check stays red and auto-merge waits until MERGE_WAIT_MIN for
# nothing. "Newest" is the highest run id, as GitHub counts it, never the latest completedAt: a rerun of
# an older run can finish after the failed newer one (#388). That run reruns, once per head. A second
# cancel is someone's, and MERGE_WAIT_MIN still bounds the wait; a second failure says so at once
# (needs-you), but only 2 min after the rerun: until then the rollup may still show the old result.
# A head without a pass is never rerun: the rerun only re-reads a verdict, it cannot make one. 1: nothing to rerun.
gate_rerun() {
  local n=$1 pr=$2 head=$3 rows id c word="was cancelled"
  [ "$(st_get "$n" pass_sha)" = "$head" ] || return 1
  review_checks_running "$pr" && return 1
  rows=$(jqr --argjson p "$pr" --arg ign "${REVIEW_CHECKS:-}" '($ign | split(" ") | map(select(. != ""))) as $ig
    | .[] | select(.number == $p) |
    [ .statusCheckRollup[]? | { n: (.name // .context), c: ((.conclusion // .state // "") | ascii_upcase),
        t: (.completedAt // .startedAt // ""), u: (.detailsUrl // .targetUrl // "") }
      | .id = ((.u | capture("/actions/runs/(?<i>[0-9]+)/").i // "0") | tonumber)
      | select(.n as $x | $ig | index($x)) ]
    | group_by(.n) | map(max_by([.id, .t])) | .[] | select(.c == "CANCELLED" or .c == "FAILURE")
    | "\(.u | capture("/actions/runs/(?<id>[0-9]+)/").id // "") \(.c)"' <<<"$PRS" | sort -u)
  [ -n "$rows" ] || return 1
  if [ "$(st_get "$n" gate_rerun)" = "$head" ]; then
    case $rows in *FAILURE*) ;; *) return 1 ;; esac
    (( $(now) - $(st_get "$n" gate_rerun_at) > 120 )) || return 1
    needs_you "$n" "the review gate's run on ${head:0:7} failed again after a rerun on PR #$pr; the merge waits on it (check the gate's log, rerun it by hand)"
    return 0
  fi
  case $rows in *FAILURE*) word=failed ;; esac
  st_set "$n" gate_rerun="$head" gate_rerun_at="$(now)"
  log "#$n PR #$pr: the review gate's run on ${head:0:7} $word; rerun once"
  while read -r id c; do
    [ -n "$id" ] || continue
    mut_out gh run rerun "$id" -R "$REPO" || log "#$n PR #$pr: rerun of the gate's run $id failed ($(oneline 200 "$MUT_OUT"))"
  done <<<"$rows"
  return 0
}
