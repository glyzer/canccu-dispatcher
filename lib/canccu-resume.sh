# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by lib/canccu-pipeline.sh; never run: the dispatcher pass, step 4 (resume).

# ---------------------------------------------------------------- 4. resume

# user_comments: lib/canccu-accepts.sh

# full_review_asked <comments>: the lead asks for a new full review with a line that is just
# `full review` (any case; spaces, `*`, `_`, backticks and a final . or ! allowed): the words
# inside a sentence ("no need for a full review") are no marker
full_review_asked() { grep -qiE '^[[:space:]*_`]*full review[[:space:]*_`.!]*$' <<<"$1"; }

# extra_round <n> <pr> <comments>: needs-work on a needs-you left in the fix round by a fix-check's
# open items (open_sha; not a refused accept, not a stopped merge, which park at merge) and no
# `full review` line: one more fix round, then a fix-check of open_sha..head against those items
# and the lead's comments. 1 when this needs-work is not one; 0 once handled or deferred.
extra_round() {
  local n=$1 pr=$2 c=$3 osha items cm=""
  osha=$(st_get "$n" open_sha)
  [ "$(st_get "$n" phase)" = needs-you ] && [ -n "$osha" ] && [ "$(st_get "$n" ny_stage)" != merge ] || return 1
  case $(st_get "$n" stage) in fixing|fixcheck) ;; *) return 1 ;; esac
  full_review_asked "$c" && return 1
  items=$(cat "$(open_file "$pr" "$osha")" 2>/dev/null)
  [ -n "$items" ] || items="The open items of the fix-check were not saved: read the newest PR comment ending in 'Review verdict: changes $osha' (gh pr view $pr -R $REPO --comments)."
  resume "$n" "The user asked for one more fix round on PR #$pr (needs-work) for the open items of its fix-check. Fix them and address their comments, rerun the checks, push once and stop: the dispatcher watches CI. A narrow fix-check of this fix diff against those items follows, then the merge or the product owner. The open items: $items Their comments: ${c:-none found; read the latest comments on the PR and the issue}" needs-work || return 0
  [ -n "$c" ] && cm=$'\n\n'"The user's needs-work comments (also to be fixed): $c"
  # rebuilt from the saved items each time, so a second needs-work in the round never appends
  save_findings "$n" "$pr" "$(findings_file "$pr" "$osha")" "$items$cm"
  needs_work_done "$n"
  st_set "$n" stage=fixing reviewed_sha="$osha"
  log "#$n PR #$pr: needs-work on the fix-check's open items; one more fix round, then a fix-check of ${osha:0:7}..head"
}

# review_comments <n> <pr>: the user's comments posted since the running review (or fix-check)
# started and not yet taken by a needs-work round: the verdict is read after them, so they would
# otherwise never reach a round. 1 on a gh error (the caller tries again next pass).
review_comments() {
  user_comments "$1" "$2" "$(newest_of "$(st_get "$1" nw_at)" "$(st_get "$1" started)")"
}

# review_nw_round <n> <pr> <comments>: the review passed, but the lead sent the PR back
# (`needs work`) while it ran: a needs-work round, as resume_step's, never the accept or the merge
# of a head the lead rejected. 1 when the round did not start: the verdict is acted on again.
review_nw_round() {
  local n=$1 pr=$2 c=$3 refused=""
  may_start "$n" || return 1
  { has_label "$n" awaiting-accept || [ -n "$(st_get "$n" review_maccept)" ] ||
    [ "$(st_get "$n" review_risk)" = high ]; } && refused=1
  LEAD_MODEL=$(model_line "$c") resume "$n" "The user rejected PR #$pr (needs-work) while its review ran. Address their comments, rerun the checks, push once and stop: the dispatcher watches CI. Their comments: $c" needs-work || return 1
  full_review_asked "$c" || history_answer "$pr"
  needs_work_done "$n"
  new_cycle "$n"
  { [ -n "$refused" ] || full_review_asked "$c"; } && st_set "$n" review_asked=1
  log "#$n PR #$pr: needs work posted during the review; a needs-work round, not the accept"
}

# owed_round <n> <pr> <comments> <comment|needs-work>: the lead's comment (or needs-work) on the
# needs-you of a full review's `changes` that had no review fix run left (fix_owed): that round
# goes on as a fix run (FIX_MODEL) on the saved findings, with the comments as more items, then a
# fix-check of reviewed_sha..head against both (check_pr), never a new full review: that one comes
# only with a `full review` line, or when the fix is over FIXCHECK_FULL_LINES (fix_cont). The user
# asked for it, so it counts in neither fix budget. With a `full review` line the owed round is
# dropped and 1 returned: the caller takes its full-review way. 1 also when this needs-you is not
# one; 0 once handled or deferred.
owed_round() {
  local n=$1 pr=$2 c=$3 rsha ff items cm=""
  [ "$(st_get "$n" fix_owed)" = 1 ] && [ "$(st_get "$n" phase)" = needs-you ] || return 1
  if full_review_asked "$c"; then
    # review_asked: a pass of this head never stands in for the full review asked for
    st_set "$n" fix_owed= stage=review reviewed_sha= review_asked=1; return 1
  fi
  rsha=$(st_get "$n" reviewed_sha); ff=$(findings_file "$pr" "$rsha")
  items=$(cat "$ff" 2>/dev/null)
  [ -n "$items" ] || items="The review's findings were not saved: read the newest PR comment ending in 'Review verdict: changes $rsha' (gh pr view $pr -R $REPO --comments)."
  resume "$n" "The independent reviewer asked for changes on PR #$pr and the user commented on them: this is the review's fix round. Fix every blocking finding below and address the user's comments, rerun the checks, push once and stop: the dispatcher watches CI. Leave the review's non-blocking findings alone: they went to a follow-up issue. A narrow fix-check of your fix diff against the findings and the comments follows, then the merge or the product owner. The blocking findings: $(findings_inline "$items" "$ff") The user's comments: ${c:-none found; read the latest comments on the PR and the issue}" fix || return 0
  [ -n "$c" ] && cm=$'\n\n'"The user's comments on the review (also to be fixed): $c"
  save_findings "$n" "$pr" "$ff" "$items$cm"
  [ "$4" = needs-work ] && needs_work_done "$n"
  st_set "$n" fix_owed= fix_cont=1 stage=fixing
  log "#$n PR #$pr: the user's $4 on the review's changes; the worker fixes the findings of ${rsha:0:7}, then a fix-check"
}

# queued_round <n> [accept]: at the end of a run that would stop with a question or unfinished work,
# or wait for the accept: a comment queued meanwhile starts a needs-work round instead, while a fix
# run is left. It counts in no budget, like every round the user asks for. 1 when it did not start:
# the caller goes on as before.
# Its own run can post a comment under the user's login, which would start the next round without
# end: one per PR (cq_round) until the user acts on the unit (resume_step).
queued_round() {
  local n=$1 pr c ma rk
  pr=$(st_get "$n" pr); [ -n "$pr" ] || pr=$(pr_for "$n")
  [ -n "$pr" ] && [ "$(st_get "$n" cq_round)" != "$pr" ] && pr_is_open "$pr" && fix_left "$n" "$pr" || return 1
  c=$(queued_comments "$n" "$pr") && [ -n "$c" ] && may_start "$n" || return 1
  # resume adds the comments themselves
  LEAD_MODEL=$(model_line "$c") resume "$n" "The user commented on PR #$pr or its issue while your last run was alive, so this is a needs-work round. Address the comments, rerun the checks, push once and stop: the dispatcher watches CI." needs-work || return 1
  full_review_asked "$c" || history_answer "$pr"
  # a reason to wait held only in the state survives the new cycle: a reused pass must ask for the accept
  ma=$(st_get "$n" review_maccept); rk=$(st_get "$n" review_risk)
  new_cycle "$n"
  st_set "$n" review_maccept="$ma" review_risk="$rk"
  st_set "$n" cq_round="$pr"
  # only a `full review` line asks for a new review: a round that pushes nothing leaves the passed
  # head as it is, and a reused pass asks for the accept again, never merges without it (#629)
  ! full_review_asked "$c" || st_set "$n" review_asked=1
  log "#$n PR #$pr: a comment posted during the run; a needs-work round instead of waiting"
}

# resume_waiting <K>: a worker stopped blocked: it goes on once every blocker its issues name is
# closed; with none named only the user can tell, so their comment resumes it (needs-you). The old
# `blocked` label still holds.
resume_waiting() {
  local n=$1 m c links=0
  unit_blocked "$n" && return 0
  for m in $(members_of "$n"); do c=$(links_closed "$m") || return 0; links=$((links + c)); done
  if (( links == 0 )); then
    needs_you "$n" "the worker stopped blocked and its issue names no blocker (\`Blocked by: #n\`): comment to resume it. $(st_get "$n" reason)"
    return 0
  fi
  blocked_unmark "$(lead_of "$n")"
  room "$n" && resume "$n" "The issue's blockers are closed: check them again, then do the work." blocked
}

resume_step() {
  local n=$1 phase pr c since refused=""
  run_alive "$n" && return 0
  phase=$(st_get "$n" phase); pr=$(st_get "$n" pr);
  if has_label "$n" plan-ok; then
    room "$n" || return 0
    # the lead's answers to the plan's questions ("split; build package 1 only") shape what gets
    # built; a gh error keeps plan-ok for the next pass rather than resume without them
    since=$(st_get "$n" ny_at); c=$(user_comments "$n" "$pr" "${since:-$(st_get "$n" started)}") ||
      { log "#$n: gh error reading the comments for plan-ok; retrying next pass"; return 0; }
    st_set "$n" cq_round=
    resume "$n" "The user approved the plan. Execute it.$(worker_skills) Build it in this PR: replace each \`Plan for #<n>\` line with \`Closes #<n>\` and set the real \`Tier:\` line.${c:+ The user answered the questions of the plan: $c}" plan || return 0
    # only once the worker runs: a failed start keeps the signal
    has_label "$n" accepted && edit_issue "$n" --remove-label accepted
    label_mem "$(lead_of "$n")" del plan-ok
    st_set "$n" plan_ok=1; new_cycle "$n"
  elif has_label "$n" needs-work; then
    room "$n" || return 0
    # the user's comments since the PR reached them: the accept request, else the merge or the verdict
    # the newest of them; none at all (no verdict yet) → since the worker started
    since=$(newest_of "$(st_get "$n" accept_at)" "$(st_get "$n" merge_at)" "$(iso_epoch "$(st_get "$n" verdict_at)")")
    # a gh error decides nothing (it could hide a `full review` line): needs-work stays for the next pass
    c=$(user_comments "$n" "$pr" "${since:-$(st_get "$n" started)}") ||
      { log "#$n PR #$pr: gh error reading the comments for needs-work; retrying next pass"; return 0; }
    st_set "$n" cq_round=
    LEAD_MODEL=$(model_line "$c") owed_round "$n" "$pr" "$c" needs-work && return 0
    LEAD_MODEL=$(model_line "$c") extra_round "$n" "$pr" "$c" && return 0
    # a refused accept (or a Maintainer accept or Risk: high kept only in the state, read before
    # new_cycle clears them) asks for a full review: a reused pass would merge without the accept
    { has_label "$n" awaiting-accept || [ "$phase" = accept ] || [ -n "$(st_get "$n" review_maccept)" ] ||
      [ "$(st_get "$n" review_risk)" = high ]; } && refused=1
    LEAD_MODEL=$(model_line "$c") resume "$n" "The user rejected PR #$pr (needs-work). Address their comments, rerun the checks, push once and stop: the dispatcher watches CI. Their comments: ${c:-none found; read the latest comments on the PR and the issue}" needs-work || return 0
    # a full review asked for re-reviews the open items: nobody fixed or answered them yet
    full_review_asked "$c" || history_answer "$pr"
    needs_work_done "$n"
    new_cycle "$n"
    # kept until the full review's verdict is acted on: it holds for the next head, even the same
    # one, and through a review run that ends with no verdict (check_pr)
    { [ -n "$refused" ] || full_review_asked "$c"; } && st_set "$n" review_asked=1
  elif [ "$phase" = needs-you ]; then
    c=$(user_comments "$n" "$pr" "$(st_get "$n" ny_at)")
    [ -z "$c" ] || st_set "$n" cq_round=
    [ -n "$c" ] && room "$n" && LEAD_MODEL=$(model_line "$c") owed_round "$n" "$pr" "$c" comment && return 0
    # the answer to a worker's Question: is the one follow-up whose conversation matters
    [ -n "$c" ] && room "$n" && LEAD_MODEL=$(model_line "$c") resume "$n" "The user answered: $c" "$([ "$(st_get "$n" ny_kind)" = question ] && echo answer || echo user)"
  elif [ "$phase" = limited ]; then
    room "$n" && resume "$n" "$(limited_task "$n")" limited && handoff_keep "$n" ""
  elif [ "$phase" = continue ]; then
    # PACE=pause holds it like a new start: a continuation is a whole new run (#127)
    pace_holds && { warn_once "pace-continue-$n" "#$n: PACE=pause holds its continuation"; return 0; }
    room "$n" && resume "$n" "$(continue_task "$n")" continue && handoff_keep "$n" ""
  elif [ "$phase" = retry ]; then
    room "$n" && resume "$n" "$(crash_task "$n")" crash
  elif [ "$phase" = waiting ]; then
    resume_waiting "$n"
  fi
  return 0
}

