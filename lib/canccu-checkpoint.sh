# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by canccu-steps.sh; never run: a step's health pass, closing checkpoint and end, and step_tick, which drives every phase of a step.

# ---------------------------------------------------------------- health pass and checkpoint

# health_due <m>: every work issue of the step is closed, some work was done, no health pass yet
health_due() {
  [ "$(cur "$1" .work_open)" = 0 ] && (( $(cur "$1" .work_closed) > 0 )) && [ -z "$(step_get "$1" health)" ] &&
    [ -z "$(step_get "$1" round_phase)" ]   # a cadence round in progress ends first
}
# label_by_user <issue|pr> <label> <since epoch>: its newest such label event is USER_LOGIN's, after then
label_by_user() {
  local e; e=$(ghj api --paginate "repos/$REPO/issues/$1/events" |
    jqr -s --arg l "$2" '[.[][] | select(.event == "labeled" and .label.name == $l)] | last
      | select(. != null) | "\(.actor.login // "") \(.created_at)"') || return 1
  [ -n "$e" ] && [ "${e%% *}" = "$USER_LOGIN" ] && [ "${e%% *}" != "$REVIEWER_LOGIN" ] &&
    [[ ${e#* } > "$(iso "${3:-0}")" ]]
}
# checkpoint_summary <m>: the checkpoint comment
checkpoint_summary() {
  local m=$1 sp nc
  read -r sp nc <<<"$(step_spend "$m")"
  printf '**Checkpoint** for step %s (canccu-dispatch)\n\n**Packages**\n' "$(step_title "$m")"
  local k nm w is rk pr out c
  while IFS=$'\t' read -r k nm w is rk pr out; do
    [ -n "$k" ] && printf -- '- %s (%s risk): %s · PR #%s · %s\n' "$nm" "$rk" "$(sed -E 's/([0-9]+)/#\1/g; s/ /, /g' <<<"$is")" "$pr" "$out"
  done < "$CANCCU_HOME/steps/$m.packages" 2>/dev/null
  printf '\n**Health pass:** %s\n\n**Spend:** $%s of STEP_BUDGET $%s%s\n\n' \
    "$(case $(step_get "$m" health) in skipped) c=$(step_get "$m" cleanup); if [ -n "$c" ]; then echo "cleanup issue #$c"; elif [ "${STEP_DEEP_REVIEW:-1}" = 0 ]; then echo "health checklist not walked (STEP_DEEP_REVIEW=0)"; else echo "nothing to do"; fi ;; closed) echo "PR #$(step_get "$m" health_pr) closed without merging" ;;
         *) echo "PR #$(step_get "$m" health_pr)" ;; esac)" \
    "$sp" "$STEP_BUDGET" "$( (( nc > 0 )) && echo " (+$nc runs without a reported cost)")"
  deep_summary "$m"
  printf '**Roadmap notes**\n%s\n\n**Follow-ups**\n%s\n\n' \
    "$(awk -F '\t' '$2 == "roadmap" { printf "- %s (PR #%s)\n", $4, $3 }' "$CANCCU_HOME/steps/$m.notes" 2>/dev/null | grep . || echo none)" \
    "$(awk -F '\t' '$2 == "follow-up" { printf "- %s (PR #%s)\n", $4, $3 }' "$CANCCU_HOME/steps/$m.notes" 2>/dev/null | grep . || echo none)"
  echo "Label this issue \`accepted\` or close it to start the next step."
}
# health_labels_clear <K>: the health pass is finished. Its needs-you lives on the step's issue
# (lead_of) and goes; on the checkpoint it stays while the step has a cause of its own
# (step_ny_clear) or waits there for its accept (the `accepted` label).
health_labels_clear() {
  local k=$1 m i; m=$(st_get "$k" step) i=$(lead_of "$k")
  [ -n "$i" ] || return 0
  [ "$(st_get "$k" phase)" = needs-you ] || return 0
  if [ "$i" = "$(step_ask_issue "$m")" ]; then step_ny_clear "$m"
  elif has_label "$i" needs-you; then edit_issue "$i" --remove-label needs-you; fi
}
# health_pr_closed <m>: the health pass's PR was closed without merging: the health pass ends
# (closed), its unit is finished, and the checkpoint follows; the lead decides there
health_pr_closed() {
  local m=$1 k="pkg-$1-health" pr st
  is_managed "$k" && [ "$(step_get "$m" health)" = running ] || return 0
  pr=$(st_get "$k" pr); [ -n "$pr" ] && ! pr_is_open "$pr" || return 0
  st=$(ghj pr view "$pr" -R "$REPO" --json state -q .state) || return 0
  [ "$st" = CLOSED ] || return 0
  step_set "$m" health=closed health_pr="$pr"; st_set "$k" skipped=1
  log "#$k: PR #$pr was closed without merging; the health pass ends and the checkpoint follows"
  step_ny_clear "$m"
}
# waiting_checkpoints: "<issue> <m>" for each step m that waits for `accepted` on its checkpoint
waiting_checkpoints() {
  local m c
  for m in $(step_ids); do
    [ "$(step_get "$m" phase)" = checkpoint ] || continue
    c=$(step_get "$m" checkpoint); [ -n "$c" ] && echo "$c $m"
  done
  return 0
}
# checkpoint_tick <m>: after the health pass: needs-you and the summary on the checkpoint; then wait
# for `accepted` (the user's label) or its close
checkpoint_tick() {
  local m=$1 c st ph u; c=$(cur "$m" '.checkpoint.issue // empty'); st=$(cur "$m" '.checkpoint.state // empty')
  ph=$(step_get "$m" phase)
  local l
  if [ "$ph" = health ]; then
    health_pr_closed "$m"
    case $(step_get "$m" health) in merged|skipped|closed) ;; *) return 0 ;; esac
    if [ -z "$c" ] || [ "$st" = closed ]; then step_done "$m" "it has no open checkpoint, so it skips the checkpoint pause"; return 0; fi
    edit_issue "$c" --add-label needs-you
    # the summary's link: the monitor's needs-you item and this line end with it
    comment_issue_url "$c" "$(checkpoint_summary "$m")"; u=$COMMENT_URL
    step_set "$m" phase=checkpoint checkpoint_at="$(now)" checkpoint_url="$u"
    log "step $(step_title "$m"): checkpoint #$c waits for accepted$(its_url "${u:-$(issue_url "$c")}")"
    feed_open "checkpoint-$m" po ask checkpoint - - "${u:-$(issue_url "$c")}" "step $(step_title "$m"): checkpoint #$c waits for accepted"; return 0
  fi
  [ "$ph" = checkpoint ] || return 0
  [ -n "$c" ] || { step_done "$m" "its checkpoint is gone, so the pause ends"; return 0; }
  if [ "$st" != closed ]; then
    l=$(jqr --argjson c "$c" '.[] | select(.number == $c) | .labels[].name' <<<"$CHECKPOINTS")
    checkpoint_labelled "$l" || return 0
    checkpoint_ok "$c" "$(step_get "$m" checkpoint_at)" "$l" ||
      { warn_once "cpok-$c" "step $(step_title "$m"): accepted on #$c was not added by $USER_LOGIN after the summary; ignored"; return 0; }
    # the step is done only once the close went through: else the next pass tries again
    mut gh issue close "$c" -R "$REPO" --comment "Checkpoint OK: step $(step_title "$m") is done. $CANCCU_MARK" ||
      { log "step $(step_title "$m"): closing checkpoint #$c failed; retrying next pass"; return 0; }
  fi
  mut gh issue edit "$c" -R "$REPO" --remove-label needs-you
  step_done "$m" "checkpoint #$c OK"
  local t; t=$(step_tag_name "$m") && release_tag "$m" "$t"
}
# step_done <m> <why>: the step is done (done_at: from now on, new open work or an open
# checkpoint in it is the lead's, see step_stop_reason); its epic closes when its sub-issues are;
# its planner's worktree goes
step_done() {
  local wt; wt=$(plan_wt "$1")
  step_set "$1" phase=done done_at="$(now)"
  log "step $(step_title "$1") is done: $2"
  feed_settle "checkpoint-$1" "done"
  # the release work after a step is the leader's: its line must reach `wait --owner leader`
  local o=-; [ "${LEADER:-off}" = on ] && o=leader
  feed "$o" info step-done - - - "step $(step_title "$1") is done: $2" >/dev/null
  [ -e "$wt" ] && { mut git -C "$CLONE" worktree remove --force "$wt" || log "step $1: cannot remove the planner worktree $wt"; }
  close_step_epic "$1"
}
# step_closed <m>: its milestone is not among the open ones this pass read. Never on a failed read,
# nor on a full page: a milestone past it would look closed.
step_closed() {
  (( ${STEPS_OK:-0} )) &&
    [ "$(jqr --argjson m "$1" 'length < 100 and all(.[]; .number != $m)' <<<"$MILESTONES")" = true ]
}
# steps_closed_tick: a step whose milestone was closed by hand is done: it is never current again,
# so no step_tick would move it on (#556)
steps_closed_tick() {
  local m
  for m in $(step_ids); do
    [ "$(step_get "$m" phase)" != "done" ] && step_closed "$m" || continue
    [ -n "$(step_get "$m" done_at)" ] || step_set "$m" done_at="$(now)"
    step_set "$m" phase=done
    log "step $(step_title "$m"): milestone closed, state set to done"
  done
}
# close_step_epic <m>: close the step's epic once its step is done and every sub-issue is closed
# (close_epics leaves a step's epic open until then: it is where the step talks to the lead)
close_step_epic() {
  local e subs; e=$(step_get "$1" epic)
  [ -n "$e" ] && _issue_open "$e" || return 0
  subs=$(ghj api --paginate "repos/$REPO/issues/$e/sub_issues" | jqr '.[] | .state') || return 0
  [ -n "$subs" ] && ! grep -qx open <<<"$subs" || return 0
  mut gh issue close "$e" -R "$REPO" --comment "Step $(step_title "$1") is done. $CANCCU_MARK" && log "epic #$e closed"
}
# step_holds_epic <n>: the issue is the epic of a step that is not done
step_holds_epic() {
  local m
  for m in $(step_ids); do
    [ "$(step_get "$m" epic)" = "$1" ] && [ "$(step_get "$m" phase)" != "done" ] && return 0
  done
  return 1
}
# step_stop_reason <m>: what the dispatcher does not handle on its own, for the lead: an open
# checkpoint after the step was done, new open work in a done step that has its tag (a release
# is out: that work belongs in a new milestone), its epic closed while it runs. Nothing when there
# is none. New work in an untagged done step is no stop: step_reopen_check reopens the step for
# the ready part of it, and the rest waits for the product owner like any not-ready issue. A
# finished package's issue open again is not a stop either: like any issue of the step, the
# planner takes it with `ready` (merged_left leaves one with needs-you until a person looked).
step_stop_reason() {
  local m=$1 c e
  if [ -n "$(step_get "$m" done_at)" ]; then
    c=$(cur "$m" 'select(.checkpoint.state == "open") | .checkpoint.issue')
    [ -n "$c" ] && { echo "checkpoint #$c is open again, but the step was done"; return 0; }
    if (( $(cur "$m" .work_open) > 0 )) && step_tagged "$m"; then
      echo "use a new milestone: the step was done and is tagged, and has new open work: $(step_open_work "$m")"
      return 0
    fi
  fi
  e=$(step_get "$m" epic)
  [ -n "$e" ] && [ "$(step_get "$m" phase)" != "done" ] && ! _issue_open "$e" && echo "its epic #$e is closed while the step runs"
  return 0
}
# step_tagged <m>: its step tag is on origin (the checkpoint OK pushed it). 0 tagged, 1 not,
# 2 unknown (ls-remote failed or timed out: a missing tag is exit 0 with no output)
step_tagged() {
  local t o; t=$(step_tag_name "$1") || return 1
  [ "$(step_get "$1" tagged)" = 1 ] && return 0   # a pushed tag stays: no ls-remote on every pass
  o=$(guard 30 git -C "$CLONE" ls-remote --tags origin "refs/tags/$t" 2>/dev/null) || return 2
  [ -n "$o" ] || return 1
  step_set "$1" tagged=1
}
# step_reopen_check <m>: a done step with new open work that is `ready` reopens itself, as at its
# checkpoint (checkpoint_back): idle, so the planner plans it like any, and the health pass, the
# deep review and the checkpoint come again once it is closed. deep_prev keeps the head the last
# deep review read, so the next one covers the new range only. Not for an open checkpoint or a
# tagged step: those are stops (step_stop_reason). Its epic, closed with the step, stays closed:
# clearing it keeps "its epic is closed while the step runs" from stopping the step at once.
step_reopen_check() {
  local m=$1 w e
  [ -n "$(step_get "$m" done_at)" ] && (( $(cur "$m" .work_open) > 0 )) || return 0
  [ -z "$(cur "$m" 'select(.checkpoint.state == "open") | .checkpoint.issue')" ] || return 0
  w=$(step_open_work "$m" ready); [ -n "$w" ] || return 0
  step_tagged "$m" && return 0; [ $? -eq 1 ] || return 0   # tagged, or unknown: not this pass
  e=$(step_get "$m" epic)
  step_set "$m" phase=idle done_at= health= health_pr= cleanup= checkpoint_at= checkpoint_url= \
    deep= deep_pr= deep_blocking= polish= deep_prev="$(step_get "$m" deep_head)"
  [ -z "$e" ] || _issue_open "$e" || step_set "$m" epic=
  if [ "$(step_get "$m" ny_kind)" = stop ]; then   # it was stopped for this work: the stop is over
    step_set "$m" ny_kind= ny_from= ny_reason= ny_next=
    step_ny_clear "$m"; feed_settle "step-stop-$m" "reopened for new work"
  fi
  log "step $(step_title "$m"): reopened for new work ($w)"
  feed - info step-reopened - - - "step $(step_title "$m"): reopened for new work ($w)" >/dev/null
}
# step_open_work <m> [label]: its open work issues, "#a, #b"; with a label, only those that carry it
step_open_work() {
  jqr --arg t "$(step_title "$1")" --arg l "${2:-}" '[.[] | select((.milestone.title // null) == $t)
    | select([.labels[].name] | (index("epic") or index("checkpoint") or index("follow-up")) | not)
    | select($l == "" or ([.labels[].name] | index($l))) | "#\(.number)"] | join(", ")' <<<"$ISSUES"
}
# checkpoint_back <m>: the checkpoint's "not yet, polish these first" is new work in the step
# (#243), which must not wait for the accept it is meant to earn: the step plans it like
# any, and once it is closed the health pass and the checkpoint come again, with a fresh summary.
# The deep review is not redone: the polish is what it asked for.
checkpoint_back() {
  local m=$1 c; c=$(cur "$m" '.checkpoint.issue // empty')
  # a budget or cross-step ask shares the label; step_ny_clear drops it with that cause
  [ -z "$c" ] || [ -n "$(step_get "$m" budget_ny)$(step_get "$m" xblock_ny)" ] ||
    mut gh issue edit "$c" -R "$REPO" --remove-label needs-you || true
  step_set "$m" phase=idle health= health_pr= cleanup= checkpoint_at= checkpoint_url=
  feed_settle "checkpoint-$m" "new work"
  log "step $(step_title "$m"): new open work at its checkpoint ($(step_open_work "$m")); back to planning"
}

# ---------------------------------------------------------------- one step, once per pass

# step_tick <m> <may start 0|1>: the step's bookkeeping, then its planner or health pass if due
step_tick() {
  local m=$1 go=${2:-1} ph
  local r
  step_init "$m"
  step_asks_move "$m"   # first: what follows may end the cause whose label it moves
  step_reopen_check "$m"
  # what the dispatcher does not handle on its own stops the step: nothing starts for it, the
  # lead is asked (needs-you, one line); once it is gone the step goes on where it was
  r=$(step_stop_reason "$m")
  if [ -n "$r" ]; then
    [ "$(step_get "$m" ny_kind)" = stop ] && [ "$(step_get "$m" ny_reason)" = "$(oneline 300 "$r")" ] ||
      step_needs_you "$m" "$r" stop
    # every pass: the step's issue can go while it is stopped
    [ -n "$(step_ask_issue "$m")" ] || step_ask "step-stop-$m" "$m" "$(step_fit "$m" " stopped: " "$r" "")"
    return 0
  fi
  if [ "$(step_get "$m" phase)" = needs-you ] && [ "$(step_get "$m" ny_kind)" = stop ]; then
    r=$(step_get "$m" ny_from); step_set "$m" phase="${r:-needs-you}" ny_kind= ny_from=
    # back to the plan's needs-you (it failed during the stop): its reason; else none
    [ -n "$r" ] && step_set "$m" ny_reason="$(step_get "$m" ny_next)" ny_next=
    log "step $(step_title "$m"): the stop is resolved; it goes on"; step_ny_clear "$m"
    feed_settle "step-stop-$m" "the stop is resolved"
  fi
  pre5_tick "$m"
  lookahead_tick
  xblock_tick "$m"; budget_tick "$m"; notes_tick "$m"; cadence_tick "$m" "$go"
  ph=$(step_get "$m" phase)
  case $ph in
    needs-you) plan_retry "$m" ;;
    running)
      # when the wave was first over: lookahead_held's measure of one wave's time
      if wave_over "$m" && [ -z "$(step_get "$m" "w$(step_get "$m" wave)_end")" ]; then step_set "$m" "w$(step_get "$m" wave)_end=$(now)"; fi
      if wave_over "$m"; then step_set "$m" phase=idle; log "step $(step_title "$m"): wave $(step_get "$m" wave) is over"
      elif wave_rolls "$m"; then step_set "$m" phase=idle; log "step $(step_title "$m"): wave $(step_get "$m" wave) rolls on; planning the next one"; fi ;;
    # an accept that came after the wave was over lets a dependant start: the wave goes on
    idle) wave_can_start "$m" && { step_set "$m" phase=running; log "step $(step_title "$m"): wave $(step_get "$m" wave) goes on"; } ;;
    # a polish issue filed just now is not in this pass's snapshot (work_open 0): the health
    # pass would start with it open, so the step waits for the next pass's snapshot
    deep) deep_tick "$m"; [ "$(step_get "$m" phase)" = idle ] && return 0 ;;
    checkpoint) if (( $(cur "$m" .work_open) > 0 )); then checkpoint_back "$m"; else checkpoint_tick "$m"; fi ;;
    health) checkpoint_tick "$m" ;;
  esac
  ph=$(step_get "$m" phase)
  # every item of a step intake opened was dropped: nothing was built, so no health pass
  if [ "$ph" = idle ] && intake_new_step "$m" && health_due "$m"; then step_set "$m" health=skipped; return 0; fi
  # every work issue closed: the step stays current (health-due) until its health pass starts
  [ "$ph" = idle ] && health_due "$m" && { step_set "$m" phase=health-due; ph=health-due; }
  case $ph in idle|planning|health-due) ;; *) return 0 ;; esac
  # the health checklist is part of the deep review (#431): without one due, nothing runs
  if health_due "$m" && ! deep_due "$m"; then step_set "$m" phase=health health=skipped; return 0; fi
  [ "$ph" = planning ] && [ -n "$(step_get "$m" planner_started)" ] && return 0
  (( go )) || return 0
  if health_due "$m"; then start_deep "$m"
  else
    lookahead_may_plan "$m" || return 0
    start_planner "$m" || { [ "$ph" = planning ] && [ -z "$(planner_issues "$1" | head -1)" ] && step_set "$m" phase=idle; }; fi
  return 0
}
