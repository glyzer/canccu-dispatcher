# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by canccu-dispatch after canccu-common.sh; never run: the dispatcher pass, step 5 (accept, merging; step 6 is lib/canccu-aftermerge.sh).

# ---------------------------------------------------------------- 5. accept

# pr_gone <n> <pr>: the PR left the open list while the issue is open. The health pass's PR:
# health_pr_closed (a close) or finish_unit (a merge) takes it from here. A merged plan-only PR:
# plan_back. Another merged one (a part of an issue included): merged_left.
pr_gone() {
  local j
  is_step_run "$1" && return 0
  j=$(ghj pr view "$2" -R "$REPO" --json state,title,body,closingIssuesReferences,headRefName) || return 0
  case $(jqr .state <<<"$j") in
    CLOSED) needs_you "$1" "PR #$2 was closed without merging" ;;
    MERGED)
      if is_contract_pr "$1" "$(jqr '.headRefName // ""' <<<"$j")"; then contract_back "$1" "$2"
      elif plan_pr_merged "$1" "$j"; then plan_back "$1" "$2" "$(jqr '.headRefName // ""' <<<"$j")"
      else merged_left "$1" "$2" "$j"; fi ;;
  esac
  return 0
}

# merged_left <K> <pr> <pr view json>: the unit's PR merged with a member still open. One its
# `Closes` names is closed by GitHub a moment later: wait for that (gone_at), MERGE_CLOSE_MIN, then
# close it ourselves (GitHub sometimes leaves it open, as after a 5xx on the merge call). A close
# refused for good is left at once; one that keeps failing transiently, at the MERGE_WAIT_MIN bound. A member it does not name (or a named one
# still open after that) never closes on its own; parking the unit would block the `ready` that
# restarts it, so the unit is released and the member waits for a person with needs-you; one the PR
# is a part of (part_of) is queued again instead. The open
# list is capped: a member missing from it is confirmed with gh, and a gh error decides nothing
# (the next pass tries again).
merged_left() {
  local k=$1 pr=$2 j=$3 m r s left=() named=() closed=() parts=() at
  for m in $(members_of "$k"); do
    if _issue_open "$m"; then s=OPEN
    else s=$(ghj issue view "$m" -R "$REPO" --json state -q .state) && [ -n "$s" ] ||
      { log "#$k: gh error reading issue #$m; retrying next pass"; return 0; }
    fi
    if [ "$s" != OPEN ]; then closed+=("$m"); continue; fi
    if [ "$(jqr --argjson m "$m" 'any(.closingIssuesReferences[]?; .number == $m)' <<<"$j")" = true ]; then named+=("$m")
    elif part_of "$m" "$j"; then parts+=("$m")
    else left+=("$m"); fi
  done
  if (( ${#named[@]} )); then
    at=$(st_get "$k" gone_at)
    [ -n "$at" ] || { st_set "$k" gone_at="$(now)"; return 0; }
    (( $(now) - at > MERGE_CLOSE_MIN * 60 )) || return 0
    for m in "${named[@]}"; do
      if mut_out gh issue close "$m" -R "$REPO" --reason completed --comment "Closed by canccu-dispatch: PR #$pr merged and names this issue as closing, but GitHub left it open."$'\n\n'"$CANCCU_MARK"; then
        closed+=("$m")
        log "#$k PR #$pr merged; closed #$m (GitHub left it open)"
        unlabel_args "$m" needs-you
        (( ${#r[@]} )) && mut gh issue edit "$m" -R "$REPO" "${r[@]}"
      # a refusal (a locked issue, no rights) stays one: only a transient error is waited out
      elif ! mut_transient || (( $(now) - at > MERGE_WAIT_MIN * 60 )); then left+=("$m")
      else log "#$k: gh error closing issue #$m; retrying next pass"; return 0
      fi
    done
  fi
  unit_merged "$k" "$pr" "$(jqr '.title // ""' <<<"$j")" "${closed[@]}"
  if (( ${#parts[@]} )); then
    drop_branch "$k" "$(jqr '.headRefName // ""' <<<"$j")"
  fi
  for m in "${parts[@]}"; do
    unlabel_args "$m" needs-you
    mut gh issue edit "$m" -R "$REPO" --add-label ready "${r[@]}"
    feed - info part-merged "$m" "$pr" "https://github.com/$REPO/issues/$m" "#$m: part PR #$pr merged; queued again" >/dev/null
    log "#$k PR #$pr: a part merged; #$m back to the queue"
  done
  for m in "${left[@]}"; do
    mut gh issue edit "$m" -R "$REPO" --add-label needs-you
    mut gh issue comment "$m" -R "$REPO" --body "**Needs you** (canccu-dispatch): PR #$pr merged but did not close this issue. The dispatcher no longer manages it. If the work is done, close the issue. If work is left, remove \`needs-you\` and add \`ready\`: a new worker starts from main."$'\n\n'"$CANCCU_MARK"
  done
  step_unit_finished "$k" MERGED "$pr" "$(jqr '.body // ""' <<<"$j")" "$(jqr '.title // ""' <<<"$j")"
  # with the unit's state gone, no later pass writes this needs-you to the feed: it goes there now
  for m in "${left[@]}"; do
    feed "$(owner_of "$k" needs-you)" ask needs-you "$m" "$pr" "https://github.com/$REPO/issues/$m" \
      "#$m needs-you: PR #$pr merged but did not close it; unit released" >/dev/null
  done
  st_rm "$k"
  (( ${#left[@]} )) && log "#$k needs-you: PR #$pr merged but left $(printf '#%s, ' "${left[@]}" | sed 's/, $//') open; unit released"
  return 0
}

# drop_branch <K> <head branch>: delete a merged head branch on GitHub. The unit's next PR (the
# next part, the build after a plan) gets the same name, and a squash-merged branch left there
# would refuse its push.
drop_branch() {
  [ -n "$2" ] || return 0
  mut gh api -X DELETE "repos/$REPO/git/refs/heads/$2" >/dev/null || log "#$1: branch $2 not deleted on GitHub (gone already?)"
}

# unlabel_args <n> <label>...: the caller's array r becomes the `gh issue edit` flags that remove
# those of the labels issue n has
unlabel_args() {
  local n=$1 l; shift
  r=()
  for l; do has_label "$n" "$l" && r+=(--remove-label "$l"); done
}

# part_of <n> <pr view json>: the PR body says it is one part of issue n: a "Part <k> of #n" line
# and a `Refs #n`. Both: either alone also occurs in prose about another PR's work.
part_of() {
  guard 20 jq -e --arg n "$1" '(.body // "") | split("\n")
    | any(test("^[\\s>*_-]*Part [0-9]+ of #\($n)\\b"; "i"))
      and any(test("(^|\\s)[*_]*Refs[*_:]* +(#[0-9]+[, ]+)*#\($n)\\b"; "i"))' <<<"$2" >/dev/null
}

# contract_back <K> <pr>: the unit's contract-first PR merged (is_contract_pr); its issues stay
# open. Its review and merge round is over: the unit's own PR starts afresh in check, which
# resumes the worker on a draft (contract_merged) to bring in main and finish.
contract_back() {
  local k=$1 pr=$2 main
  main=$(pr_for "$k")
  st_set "$k" phase=check check_at="$(now)" pr="$main" contract_merged="$pr" \
    merge_mode= merge_at= merge_sha= how= accept_sha= accept_at=
  new_cycle "$k"
  log "#$k PR #$pr: the contract PR merged; the package goes on in PR #${main:-?}"
}

# plan_pr_merged <K> <pr view json>: a merged PR that closes none of the unit's issues and says it
# is a plan ("Plan for #n", or Tier: plan): the plan is on main, the issues stay open for the build.
# After plan-ok it is the build itself (classify keeps one that closes nothing from merging).
plan_pr_merged() {
  local m
  [ "$(st_get "$1" plan_ok)" = 1 ] && return 1
  { [ -n "$(jqr "$PR_ISSUES_JQ"' plan_for[]' <<<"$2")" ] || is_plan_body "$(jqr '.body // ""' <<<"$2")"; } || return 1
  for m in $(members_of "$1"); do
    [ "$(jqr --argjson m "$m" 'any(.closingIssuesReferences[]?; .number == $m)' <<<"$2")" = true ] && return 1
  done
  return 0
}

# plan_back <K> <pr> <head branch>: the unit's plan-only PR merged. The unit goes back to the
# queue as the lead did by hand: no longer managed, its worktree, branch and session gone (a fresh
# start), its issues `ready`, their approval kept (planok_mark: the start sets plan_ok and
# executes the plan) and no longer needs-you. The head branch goes too (drop_branch).
plan_back() {
  local k=$1 pr=$2 m r
  unit_cleanup "$k" "$pr"
  drop_branch "$k" "${3:-}"
  for m in $(members_of "$k"); do
    unlabel_args "$m" needs-you
    mut gh issue edit "$m" -R "$REPO" --add-label ready "${r[@]}"
    planok_mark "$m"
  done
  st_rm "$k"
  log "#$k PR #$pr: the plan merged; back to the queue, the plan approved"
}

# requeue <n> <pr> <why>: a push after classification: drop `accepted` and auto-merge, review again
# (after a fix-check: a new fix-check; never a second full review)
requeue() {
  local n=$1 pr=$2
  drop_accepted "$n" "$pr"
  st_set "$n" phase=check check_at="$(now)" merge_mode= merge_tries= accept_sha= accept_owner=
  case $(st_get "$n" stage) in
    fixing|fixcheck) log "#$n PR #$pr: $3; \`accepted\` dropped, the fix-check is void: fix-check again" ;;
    *) log "#$n PR #$pr: $3; \`accepted\` dropped, review again" ;;
  esac
}

accept_step() {
  local n=$1 pr head i on=""
  pr=$(st_get "$n" pr)
  pr_is_open "$pr" || { pr_gone "$n" "$pr"; return; }
  head=$(pr_get "$pr" .headRefOid)
  if [ "$head" != "$(st_get "$n" accept_sha)" ]; then
    keep_accept "$n" "$pr" "$(st_get "$n" accept_sha)" "$head"
    case $? in 0|2) ;; *) requeue "$n" "$pr" "new push since the classification" ;; esac
    return 0
  fi
  conflict_merge "$n" "$pr" "$head" && return 0
  ship_armed "$n" "$pr" "$head" && return 0
  if [ "$(st_get "$n" ask_sha)" != "$head" ]; then auto_merge_read; ask_block "$n" "$pr" "$(accept_lines "$n")"; fi
  # the label on an issue of the unit is tolerated too, under the same checks as on the PR; one
  # that does not count never hides a later one that does
  local held=() h
  pr_has_label "$pr" accepted && held+=("$pr")
  for i in $(members_of "$n"); do has_label "$i" accepted && held+=("$i"); done
  (( ${#held[@]} )) || return 0
  accept_channel label || { warn_once "accept-label-$pr" "#$n PR #$pr: \`accepted\` label ignored: ACCEPT_CHANNELS does not list label"; return 0; }
  for h in "${held[@]}"; do accepted_by_user "$h" "$(st_get "$n" accept_at)" && { on=$h; break; }; done
  if [ -z "$on" ]; then
    warn_once "accept-$pr" "#$n PR #$pr: \`accepted\` on $(printf '#%s ' "${held[@]}")was not added by $USER_LOGIN after the accept request; ignored"
    return 0
  fi
  history_answer "$pr"
  # the issue's label goes only once the merge is under way: a failed merge keeps the accept
  merge_auto "$n" "$pr" accepted "$head" || return 0
  if [ "$on" != "$pr" ]; then
    # taken off, so it can never count again for a later head
    mut gh issue edit "$on" -R "$REPO" --remove-label accepted
    log "#$n PR #$pr: \`accepted\` was on issue #$on; taken as the accept"
  fi
  return 0
}

# head_moved <n> <pr> <head>: the PR's head, read fresh, is no longer <head>. The pass's PR list can predate a
# push the worker's merge run made (#614): "pushed no resolution" is only said of a head that is still current.
# An unreadable head is not a move: the old verdict stands.
head_moved() {
  local h; h=$(pr_detail "$2" 2>/dev/null | jqr '.headRefOid // ""' 2>/dev/null)
  [ -n "$h" ] && [ "$h" != "$3" ] || return 1
  log "#$1 PR #$2: the head moved to ${h:0:7} since this pass's list; the next pass decides"
}

# conflict_merge <n> <pr> <head> [disarm|queue] [dirty]: GitHub says the PR conflicts with main (DIRTY; queue: the merge
# queue said so; dirty: a fresh read did, where the pass's status is stale): merge
# main in by script (main_merge), once per head, so a merge that leaves it conflicting never loops. Its push is a new head:
# no new review (postpass_step), CI waits start now (check_at), the old head's red is not its own (main_merged, as in ci_red).
# A real conflict: one worker merge run; it pushed nothing (same head) → needs-you. disarm: auto-merge off first. BEHIND: the queue's. 1: nothing done.
conflict_merge() {
  local n=$1 pr=$2 head=$3
  [ "${4:-}" = queue ] || [ "${5:-}" = dirty ] || [ "$(pr_get "$pr" '.mergeStateStatus // ""')" = DIRTY ] || return 1
  if [ "$(st_get "$n" conflict_merge)" = "$head" ]; then
    [ "$(st_get "$n" conflict_sha)" = "$head" ] || return 1
    head_moved "$n" "$pr" "$head" && return 0
    needs_you "$n" "PR #$pr conflicts with main in: $(st_get "$n" conflict_paths), and the worker's merge run pushed no resolution"; return 0
  fi
  st_set "$n" conflict_merge="$head"
  [ "${4:-}" = disarm ] && armed "$n" "$pr" && mut gh pr merge "$pr" -R "$REPO" --disable-auto
  main_merge "$n" "$pr"
  case $MERGED in
    merged) st_set "$n" mm_err= main_merged="$(guard 20 git -C "$(unit_wt "$n")" rev-parse HEAD 2>/dev/null)" check_at="$(now)"
      log "#$n PR #$pr: conflicts with main; merged main into the branch by script (no AI run)" ;;
    conflict)
      [ "$(st_get "$n" conflict_sha)" = "$head" ] && { head_moved "$n" "$pr" "$head" && return 0; needs_you "$n" "PR #$pr conflicts with main in: $MERGE_WHY, and the worker's merge run pushed no resolution"; return 0; }
      # no slot: nothing was changed (the merge was aborted), so the next pass tries again
      may_start "$n" || { st_set "$n" conflict_merge=; return 0; }
      resume "$n" "$(conflict_task "$pr" "$MERGE_WHY")" merge || { st_set "$n" conflict_merge=; return 0; }
      st_set "$n" conflict_sha="$head" conflict_paths="$MERGE_WHY"
      log "#$n PR #$pr: conflicts with main in: $MERGE_WHY; the worker resolves them" ;;
    current)  # GitHub's merge state is stale: said only; the next head gets its own try
      log "#$n PR #$pr: conflicts with main; the merge by script did not run (main is in already)"; return 1 ;;
    *) # an error (a push refused, a fetch timed out) is often gone a pass later: retried, so only
       # 3 in a row (fixed, not a setting) reach the user. Skipped (uncommitted changes, another branch): at once
       if [ "$MERGED" = error ]; then
         local k; k=$(st_get "$n" mm_err); k=$(( ${k:-0} + 1 ))
         log "#$n PR #$pr: conflicts with main; the merge by script did not run ($MERGE_WHY; error $k of 3)"
         if (( k < 3 )); then st_set "$n" conflict_merge= mm_err="$k"; return 0; fi
       fi
       st_set "$n" mm_err=
       needs_you "$n" "PR #$pr conflicts with main; the merge by script did not run ($MERGE_WHY)" ;;
  esac
  return 0
}

# merging_step <n>: auto-merge is armed (merge_mode empty), or, without auto-merge, the PR waits to
# merge directly (merge_mode direct; merged once done). A push disarms auto-merge (armed: by the
# state or by GitHub) and reviews again; auto-merge switched off (by GitHub, or the queue rejected
# the PR; a fresh conflict goes to conflict_merge first), or a merge that takes longer than MERGE_WAIT_MIN (direct: CI not green by then, no
# checks after NO_CHECKS_MIN, or the PR still open after the direct merge) → needs-you, so no PR
# waits here forever. Armed, a cancelled review gate run reruns once per head (gate_rerun).
merging_step() {
  local n=$1 pr head at mode j jh
  pr=$(st_get "$n" pr)
  pr_is_open "$pr" || { pr_gone "$n" "$pr"; return; }
  mode=$(st_get "$n" merge_mode)
  head=$(pr_get "$pr" .headRefOid)
  if [ "$head" != "$(st_get "$n" merge_sha)" ]; then
    armed "$n" "$pr" && mut gh pr merge "$pr" -R "$REPO" --disable-auto
    if [ "$(st_get "$n" how)" = accepted ]; then
      keep_accept "$n" "$pr" "$(st_get "$n" merge_sha)" "$head"
      case $? in 0|2) return 0 ;; esac
    fi
    if [ -z "$mode" ]; then requeue "$n" "$pr" "new push after auto-merge was enabled; auto-merge disabled"
    else requeue "$n" "$pr" "new push after the review passed; not merged"; fi
    return
  fi
  [ "$mode" != merged ] && conflict_merge "$n" "$pr" "$head" disarm && return 0
  at=$(st_get "$n" merge_at); [ -n "$at" ] || { at=$(now); st_set "$n" merge_at="$at"; }
  case $mode in
    merged)   # the PR is still in this pass's list; open long after the merge → needs-you
      (( $(now) - at > MERGE_WAIT_MIN * 60 )) && needs_you "$n" "PR #$pr is still open $MERGE_WAIT_MIN min after the direct merge"
      return 0 ;;
    direct)
      case $(direct_ci "$pr") in
        none) if (( $(now) - at > ${NO_CHECKS_MIN:-10} * 60 )); then
                needs_you "$n" "no CI checks on PR #$pr at ${head:0:7} ${NO_CHECKS_MIN:-10} min after the review passed; not merged"; return 0
              fi ;;
        pending) if (( $(now) - at > MERGE_WAIT_MIN * 60 )); then
                   needs_you "$n" "PR #$pr has not merged $MERGE_WAIT_MIN min after the review passed; CI is not green on ${head:0:7}"; return 0
                 fi ;;
      esac
      merge_direct "$n" "$pr"; return 0 ;;
  esac
  if (( $(now) - at > MERGE_WAIT_MIN * 60 )); then
    mut gh pr merge "$pr" -R "$REPO" --disable-auto
    needs_you "$n" "PR #$pr has not merged $MERGE_WAIT_MIN min after auto-merge was enabled; auto-merge disabled (check the merge queue)"
  elif [ "$(pr_get "$pr" '.autoMergeRequest != null')" = false ] && (( $(now) - at > 120 )) && ! in_merge_queue "$pr"; then
    # merged meanwhile (the queue's reason `merged`, or this pass's list is older): no rejection
    j=$(ghj pr view "$pr" -R "$REPO" --json state,body,closingIssuesReferences,headRefName,headRefOid,mergeable,mergeStateStatus 2>/dev/null)
    if [ "$(jqr '.state // ""' <<<"$j" 2>/dev/null)" = MERGED ]; then
      if plan_pr_merged "$n" "$j"; then plan_back "$n" "$pr" "$(jqr '.headRefName // ""' <<<"$j")"
      else st_set "$n" merge_mode=merged merge_at="$(now)"; log "#$n PR #$pr: merged (auto-merge is off because it is done)"; fi
      return 0
    fi
    # GitHub turns auto-merge off when main moves and the PR conflicts, while the pass's status
    # still says UNKNOWN: the fresh read decides. UNKNOWN there too: the next pass looks again
    # (MERGE_WAIT_MIN still bounds it).
    # a push landed since the pass's list: this pass's head is stale, the next pass decides
    jh=$(jqr '.headRefOid // ""' <<<"$j" 2>/dev/null)
    [ -z "$jh" ] || [ "$jh" = "$head" ] || return 0
    case $(jqr '"\(.mergeable // "")/\(.mergeStateStatus // "")"' <<<"$j" 2>/dev/null) in
      CONFLICTING/*|*/DIRTY) conflict_merge "$n" "$pr" "$head" "" dirty; return 0 ;;
      UNKNOWN/*) return 0 ;;
    esac
    queue_removed "$n" "$pr" "$head" "$at" || needs_you "$n" "auto-merge was disabled or the merge queue rejected PR #$pr"
  elif gate_rerun "$n" "$pr" "$head"; then :
  elif [ "$(st_get "$n" queue_kick)" != "$head" ] && (( $(now) - at > ${NO_CHECKS_MIN:-10} * 60 )); then
    queue_kick "$n" "$pr" "$head"
  fi
  return 0
}

# shellcheck source=canccu-mqueue.sh
. "$_canccu_lib/canccu-mqueue.sh"

# own_change <base> <head>: the numstat of the change base..head over the PR's own diff at head (all
# files, when that list cannot be read; a rename's two paths). With main merged in since base
# (main_merged_since), only the PR's own commits count (own_commit_stats), so neither main's lines
# nor a resolved conflict's do; else git diff base..head. 1: the change cannot be read.
own_change() {
  local mb files=()
  mb=$(guard 20 git -C "$CLONE" merge-base origin/$BASE_BRANCH "$2" 2>/dev/null)
  [ -n "$mb" ] && mapfile -t files < <(guard 20 git -C "$CLONE" -c core.quotePath=off diff --name-only --no-renames "$mb" "$2" 2>/dev/null)
  if main_merged_since "$1" "$2" >/dev/null; then own_commit_stats "$1" "$2" "${files[@]}"
  else change_stats "$1" "$2" "${files[@]}"; fi
}
# lines_over <numstat>: why that change is too big for a fix-check, over FIXCHECK_FULL_LINES; nothing when it is not
lines_over() {
  local total max=${FIXCHECK_FULL_LINES:-100}
  [[ $max =~ ^[0-9]+$ ]] || max=100
  total=$(numstat_total "$1")
  (( total > max )) && echo "$total changed lines, over FIXCHECK_FULL_LINES=$max"
  return 0
}
# own_lines_over <base> <head>: lines_over of own_change; a change that cannot be read is said too
# (the cost of that is a full review, never a missed one)
own_lines_over() { local s; s=$(own_change "$1" "$2") || { echo "the change cannot be read"; return; }; lines_over "$s"; }

# postpass_full <base> <head>: why the change base..head needs a full review, not a fix-check;
# nothing when it does not: too many lines of the PR's own (own_change), or a gated or risky path
# among its files or those a merge in it edits (merge_edit_files: a merge counts no line, #336, but
# a resolution in such a path still gets a full review). Merges that cannot be read: a full review.
postpass_full() {
  local stats paths p re
  stats=$(own_change "$1" "$2") || { echo "the change cannot be read"; return; }
  p=$(lines_over "$stats"); [ -n "$p" ] && { echo "$p"; return; }
  p=$(merge_edit_files "$1" "$2") || { echo "the merges since the review cannot be read"; return; }
  paths=$(cut -f3- <<<"$stats"; [ -z "$p" ] || printf '%s\n' "$p")
  p=$(grep -m1 -E "$(gated_re)" <<<"$paths") && { echo "gated path $p"; return; }
  for re in "$RISKY_PATHS" "$FIXCHECK_RISKY"; do [ -n "$re" ] && p=$(grep -m1 -iE "$re" <<<"$paths") && { echo "risky path $p"; return; }; done
  return 0
}

# postpass_step <n> <pr> <head>: check_pr's new head after a pass (pass_sha), outside a fix round. A
# merge of main only takes the pass on (CI is green here); another change gets a fix-check of
# everything since the last full review (full_sha), so several small pushes never add up
# unreviewed, or a full review when the change is big or touches a gated or risky path. The
# worker's merge run for a conflict (conflict_merge) ends here, reaped to check: if it pushed
# nothing (still the passed head), needs-you, never a second review. 1: not such a head, check_pr goes on.
postpass_step() {
  local n=$1 pr=$2 head=$3 psha base why
  psha=$(st_get "$n" pass_sha)
  if [ -n "$psha" ] && [ "$head" = "$psha" ] && [ "$(st_get "$n" conflict_sha)" = "$head" ]; then
    needs_you "$n" "PR #$pr conflicts with main in: $(st_get "$n" conflict_paths), and the worker's merge run pushed no resolution"; return 0
  fi
  [ -n "$psha" ] && [ "$head" != "$psha" ] || return 1
  case $(st_get "$n" stage) in fixing|fixcheck) return 1 ;; esac
  pr_fetch "$pr"
  if main_merge_only "$psha" "$head"; then
    log "#$n PR #$pr: the new head ${head:0:7} is a merge of main only since the pass at ${psha:0:7}; no new review"
    # the pass moves first, so the ask form after_pass writes shows this head as passed; put back
    # when it fails: a classify retry or a failed merge sees this head again
    st_set "$n" pass_sha="$head"
    after_pass "$n" "$pr" "$head" "merge of main" || st_set "$n" pass_sha="$psha"
    return 0
  fi
  base=$(st_get "$n" full_sha); base=${base:-$psha}
  { backing_off || pause_holds; } && return 0
  if [ -n "$(reviewer_token_problem)" ]; then room || return 0; else room "$n" || return 0; fi
  why=$(postpass_full "$base" "$head")
  if [ -n "$why" ]; then
    # asked for (review_asked), so REVIEW_LIGHT never makes it a light one: the change is big,
    # gated or risky
    log "#$n PR #$pr: push after the pass; full review ($why)"; st_set "$n" review_asked=1; start_review "$pr" "$n" "$head"
  else
    log "#$n PR #$pr: push after the pass; fix-check of ${base:0:7}..${head:0:7}"; start_reviewer "$pr" "$n" "$head" postpass "$base"
  fi
  return 0
}
