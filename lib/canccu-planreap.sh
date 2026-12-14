# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-planner.sh (sourced at its end, never run): the end of a
# planner's run (its plan checked, fixed once, or the lead's) and the step's needs-you.

# reap_planner <m>: the planner ended. Its plan is its final message (the engine's exit report),
# parsed as JSON and written by the dispatcher to steps/<m>.plan-<w>.json, which is checked and
# used. A valid plan starts the wave; none is the lead's (needs-you on the epic); the first
# invalid one of a wave goes back to the planner once (plan_fix_due), a second is the lead's; a
# usage limit backs off and plans again.
reap_planner() {
  local m=$1 w s last kind=none status="" v err own plan tmp carried allowed ur ov cut
  s=$(step_get "$m" planner_started); [ -n "$s" ] || return 0
  run_alive "plan-$m" && return 0
  [ -e "$(run_lock "plan-$m")" ] && mut "$CANCCU_WORKER" --unlock "$REPO_NAME" "plan-$m" >/dev/null
  w=$(step_get "$m" planner_wave); last="$WORKERS_DIR/$REPO_NAME-plan-$m.last"
  [ -e "$last" ] && (( $(stat -c %Y "$last") >= s )) && IFS='|' read -r kind status <<<"$(run_exit "$last")"
  step_set "$m" planner_started=
  if [ "$kind" = usage ]; then
    set_backoff "$(usage_reset "$(run_msg "plan-$m")")"
    log "step $(step_title "$m"): the planner hit the usage limit; plans again after the back-off"; return 0
  fi
  if [ "$kind" != "done" ]; then step_needs_you "$m" "the planner of wave $w ended without a plan (${status:-$kind})"; return 0; fi
  plan=$(run_msg "plan-$m" | jq -ce 'if type == "object" then . else error("not an object") end' 2>/dev/null) || plan=""
  if [ -z "$plan" ]; then
    err="not JSON (the planner's final message must be the plan alone)"
    plan_fix_due "$m" "$w" "$err" "" || step_needs_you "$m" "the plan of wave $w is invalid: $err"
    return 0
  fi
  # the planner's plan is checked from a temp file; the dispatcher's copy, with the carried
  # packages, is written once (temp file and rename)
  own="$CANCCU_HOME/steps/$m.plan-$w.json"
  if (( ! CANCCU_DRY )); then mkdir -p "${own%/*}" && tmp=$(mktemp "${own%/*}/.plan.XXXXXX") || { log "step $m: cannot write $own"; return 0; }
  else own=$(mktemp "${CANCCU_DRY_TMP:-${TMPDIR:-/tmp}}/plan.XXXXXX") && tmp=$(mktemp "${own%/*}/.plan.XXXXXX") || return 0; fi
  # the last wave's live packages (waiting for an accept or needs-you, or behind one) go on in
  # this one; a package of the plan may depend on one of them
  if ! carried=$(carried_packages "$m"); then
    rm -f -- "$tmp"; step_needs_you "$m" "the plan of wave $w could not take over the unfinished packages of wave $(step_get "$m" wave) (their plan $(step_get "$m" plan) cannot be read)"; return 0
  fi
  # before carry_kept: a carried package whose issue the planner listed again stays carried
  v=$(plan_cut "$plan" "$carried" "$(step_get "$m" plan_issues)" "$(plan_merged "$m")")
  plan=$(jq -c .plan <<<"$v") cut=$(jqr '.cut | map("#\(.)") | join(", ")' <<<"$v")
  printf '%s\n' "$plan" > "$tmp" || { rm -f -- "$tmp"; log "step $m: cannot write $own"; return 0; }
  allowed=$(plan_allowed "$m" "$carried" "$(carry_kept "$plan" "$carried")")
  # a planned issue whose blockers could not be read is neither allowed nor refused: the plan
  # waits for the next pass's read (planner_started again), never for the lead
  ur=$(jq -r --slurpfile a <(printf '%s' "$allowed") '[.packages[]?.issues[]? | numbers | select(IN($a[0].unread[]))] | unique | map("#\(.)") | join(", ")' "$tmp" 2>/dev/null)
  if [ -n "$ur" ]; then
    rm -f -- "$tmp"; step_set "$m" planner_started="$s"
    log "step $(step_title "$m"): a blockers read failed while checking the plan of wave $w; checked again next pass ($ur)"; return 0
  fi
  [ -z "$cut" ] || log "step $(step_title "$m"): wave $w: left out of the plan, not in the list the planner was given: $cut"
  v=$(plan_validate "$tmp" "$allowed" "$m" "$w" "$(running_areas "$m")")
  err=$(jqr '.errors | join("; ")' <<<"$v")
  if [ -n "$err" ]; then
    # the rejected plan stays beside the plans, for the planner's fix run and the lead (a dry
    # run keeps nothing)
    if (( CANCCU_DRY )); then rm -f -- "$tmp"; else mv -f -- "$tmp" "${own%.json}.rejected.json" || rm -f -- "$tmp"; fi
    plan_fix_due "$m" "$w" "$err" "$( (( CANCCU_DRY )) || echo "${own%.json}.rejected.json")" ||
      step_needs_you "$m" "the plan of wave $w is invalid: $err"
    return 0
  fi
  # a package overlapping a running one waits for it: the dispatcher adds the dependency the
  # planner left out (no cycle: a running package is outside the plan's graph and never depends
  # on a new one) and keeps the decision in the plan's notes
  ov=$(jqr '.overlaps // [] | .[] | "\(.name) overlaps running \(.on) in \(.area); depends on it now"' <<<"$v")
  if [ -n "$ov" ]; then
    plan=$(jq -c --argjson o "$(jq -c '.overlaps' <<<"$v")" --arg ov "$ov" \
      '.packages |= map(.name as $x | .depends_on = ((.depends_on // []) + [$o[] | select(.name == $x) | .on] | unique))
       | .notes = ((.notes // []) + ($ov | split("\n")))' <<<"$plan") ||
      { rm -f -- "$tmp"; step_needs_you "$m" "the plan of wave $w overlaps a running package and the dependency could not be added"; return 0; }
    while IFS= read -r err; do log "step $(step_title "$m"): wave $w: $err"; done <<<"$ov"
  fi
  if ! plan=$(plan_carry "$plan" "$carried"); then
    rm -f -- "$tmp"; step_needs_you "$m" "the plan of wave $w could not take over the unfinished packages of wave $(step_get "$m" wave)"; return 0
  fi
  printf '%s\n' "$plan" > "$tmp" && mv -f -- "$tmp" "$own" || { rm -f -- "$tmp"; log "step $m: cannot write $own"; return 0; }
  # a stopped step keeps its stop and its reason: the wave starts once the stop is resolved (ny_from)
  if [ "$(step_get "$m" ny_kind)" = stop ]; then step_set "$m" ny_from=running ny_next=
  else step_set "$m" phase=running ny_reason=; fi
  step_set "$m" wave="$w" "w${w}_start=$(now)" plan="$own" plan_at="$(now)" plan_fix_err= plan_fix_plan= left_out="$(jqr '.left_out | map(tostring) | join(" ")' <<<"$v")" \
    lead_adds=
  log "step $(step_title "$m"): wave $w planned: $(jqr '[.packages[].name] | join(", ")' "$own")"
  post_plan "$m"
}

# plan_fix_due <m> <w> <errors> [rejected plan file]: the first invalid plan of wave w: the planner
# runs once more with the errors and its plan (start_planner, phase planning); 1: the fix run was
# had (plan_fix=<w>), the plan is the lead's. A lead's replan of the same wave gets no second one.
plan_fix_due() {
  [ "$(step_get "$1" plan_fix)" != "$2" ] || return 1
  step_set "$1" plan_fix="$2" plan_fix_err="$(oneline 1500 "$3")" plan_fix_plan="${4:-}"
  log "step $(step_title "$1"): the plan of wave $2 is invalid: $3; the planner fixes it once"
}

# step_needs_you <m> <reason> [stop]: the step waits for the lead: needs-you and a comment on its
# checkpoint (step_ask_issue). A stop (step_stop_reason) ends by itself once the lead fixed what it
# names; any other (the plan) when the lead removes the label. The plan failing while the step is
# stopped keeps the stop: the step waits on the plan once the stop is resolved (ny_from, ny_next).
step_needs_you() {
  local m=$1 i; i=$(step_ask_issue "$m")
  if [ "${3:-}" = stop ]; then
    if [ "$(step_get "$m" phase)" != needs-you ]; then step_set "$m" ny_from="$(step_get "$m" phase)"
    # it already waits on the plan: back to that, with its reason, once the stop is resolved
    elif [ -z "$(step_get "$m" ny_kind)" ]; then step_set "$m" ny_from=needs-you ny_next="$(step_get "$m" ny_reason)"; fi
    step_set "$m" phase=needs-you ny_kind=stop ny_reason="$(oneline 300 "$2")" ny_at="$(now)"
    log "step $(step_title "$m") stopped, needs-you: $2$(its_url "$( [ -n "$i" ] && issue_url "$i")")"
    [ -n "$i" ] || { warn_once "noissue-$m" "step $(step_title "$m") needs you, but it has no open checkpoint to say so on"; return 0; }
    has_label "$i" needs-you || edit_issue "$i" --add-label needs-you
    comment_issue "$i" "**Needs you** (canccu-dispatch): step $(step_title "$m"): $2. Nothing of this step starts until that is sorted out; the dispatcher goes on by itself then."
    return 0
  fi
  if [ "$(step_get "$m" ny_kind)" = stop ]; then step_set "$m" ny_from=needs-you ny_next="$(oneline 300 "$2")" ny_at="$(now)"
  else step_set "$m" phase=needs-you ny_kind= ny_reason="$(oneline 300 "$2")" ny_at="$(now)"; fi
  STEP_NY_NOW+=" $m "   # this pass's issue list predates the label
  log "step $(step_title "$m") needs-you: $2$(its_url "$( [ -n "$i" ] && issue_url "$i")")"
  [ -n "$i" ] || { step_ny_ask "$m" "$2"; return 0; }
  edit_issue "$i" --add-label needs-you
  comment_issue "$i" "**Needs you** (canccu-dispatch): step $(step_title "$m"): $2
${NY_TAIL:-Remove \`needs-you\` from this issue to plan again; your comments here go to the planner.}"
}

# byte_cut <n> <text>: <text> cut to <n> bytes plus "…", whatever the locale, never inside a
# UTF-8 sequence. oneline counts characters, which overruns a budget in bytes.
byte_cut() {
  local LC_ALL=C i=$1 s=$2
  if (( ${#s} > i )); then
    while (( i > 0 )) && [[ ${s:i:1} == [$'\x80'-$'\xbf'] ]]; do i=$(( i - 1 )); done
    s="${s:0:i}…"
  fi
  printf '%s' "$s"
}
# ask_fit <room> <floor> <a> <b>: cuts two parts of a feed ask to <room> bytes together, into
# FIT_A and FIT_B: <a> gives way first, down to <floor>, then <b>. A cut part's "…" counts as 3.
ask_fit() {
  local n la lb
  n=$(LC_ALL=C; a=$3 b=$4; echo "${#a} ${#b}"); read -r la lb <<<"$n"
  n=$(( $1 - lb )); (( n > $2 )) || n=$2
  FIT_A=$3
  (( la <= n )) || FIT_A=$(byte_cut $(( n - 3 )) "$3")
  n=$(LC_ALL=C; echo $(( $1 - ${#FIT_A} )))
  FIT_B=$4
  (( lb <= n )) || FIT_B=$(byte_cut $(( n > 3 ? n - 3 : 0 )) "$4")
}
# step_fit <m> <between> <reason> <after>: "step <title><between><reason><after>" within the 200
# bytes (under LC_ALL=C) a feed line's text is cut at: the title gives way before the reason, and
# <after> stays whole
step_fit() {
  local fixed="step $2$4" room
  room=$(LC_ALL=C; echo $(( 200 - ${#fixed} )))
  ask_fit "$room" 20 "$(step_title "$1")" "$(oneline 300 "$3")"
  printf 'step %s%s%s%s' "$FIT_A" "$2" "$FIT_B" "$4"
}

# step_ny_ask <m> <reason>: a step's needs-you with no checkpoint to say it on: a feed ask
# (the lead's only sign of it) naming the command that frees it (lead_plan); NY_ASK_TAIL for a
# caller that "plan again" does not fit
step_ny_ask() {
  step_ask "step-ny-$1" "$1" "$(step_fit "$1" ": " "$2" \
    "${NY_ASK_TAIL:-; no checkpoint to answer on: run canccu-dispatcher plan --project $CANCCU_PROJECT $1 to plan again}")"
}

# step_ask <key> <m> <text>: the feed ask of a step with no checkpoint, once while open
step_ask() { feed_open "$1" po ask needs-you - - "https://github.com/$REPO/milestone/$2" "$3"; }

# step_noissue_lines: for canccu-status, what the current steps with no checkpoint wait on
# a person for: with an issue its needs-you label lists it
step_noissue_lines() {
  local m t n x _
  for m in $(current_step_ids); do
    [ -z "$(step_ask_issue "$m")" ] || continue
    t=$(step_title "$m")
    [ "$(step_get "$m" phase)" = needs-you ] && echo "  step $t · $(step_get "$m" ny_reason)"
    [ -n "$(step_get "$m" budget_ny)" ] && echo "  step $t · reached STEP_BUDGET: no new run of it starts"
    [ -n "$(step_get "$m" xblock_ny)" ] &&
      while read -r n x _; do echo "  step $t · waits on #$x (it blocks #$n)"; done < <(cross_step_blocks "$m")
  done
  return 0
}

# step_asks_move <m>: once per step: releases before #568 asked on the epic. That needs-you goes,
# and what the step still waits on is asked again where asks go now; without that a step waiting
# on its plan would plan again by itself, its checkpoint carrying no label to remove
step_asks_move() {
  local m=$1 e r
  [ -z "$(step_get "$m" asks_moved)" ] || return 0
  step_set "$m" asks_moved=1
  e=$(step_get "$m" epic)
  [ -n "$e" ] && _issue_open "$e" && has_label "$e" needs-you || return 0
  [ "$(st_get "pkg-$m-health" phase)" != needs-you ] || return 0   # the health run's own label
  [ "$(step_get "$m" phase)" = needs-you ] || [ -n "$(step_get "$m" budget_ny)$(step_get "$m" xblock_ny)" ] || return 0
  edit_issue "$e" --remove-label needs-you
  log "step $(step_title "$m"): needs-you removed from epic #$e; its asks go on the checkpoint or the feed now"
  # budget_tick and xblock_tick ask again once what they have said is forgotten
  step_over_budget "$m" && step_set "$m" budget_ny=
  (( CANCCU_DRY )) || rm -f "$CANCCU_HOME/steps/$m.xblock"
  [ "$(step_get "$m" phase)" = needs-you ] || return 0
  r=$(step_get "$m" ny_reason)
  if [ "$(step_get "$m" ny_kind)" = stop ]; then step_set "$m" ny_reason=   # step_tick says it again
  elif [[ $r == "$INTAKE_NY"* ]]; then r=${r#"$INTAKE_NY"}; intake_needs_you "$m" "${r%.}"
  else step_needs_you "$m" "$r"; fi
}

# plan_retry <m>: the lead removed needs-you from the checkpoint: plan again with their comments
plan_retry() {
  local m=$1 i c; i=$(step_ask_issue "$m")
  [ "$(step_get "$m" phase)" = needs-you ] || return 0
  [[ ${STEP_NY_NOW:-} == *" $m "* ]] && return 0
  # no checkpoint to answer on: it stays the lead's (never a new planner on its own)
  [ -n "$i" ] || { warn_once "noissue-$m" "step $(step_title "$m") needs you, but it has no checkpoint to answer on: run canccu-dispatcher plan --project $CANCCU_PROJECT $m"; return 0; }
  has_label "$i" needs-you && return 0
  c=$(user_comments "$i" "" "$(step_get "$m" ny_at)")
  step_set "$m" phase=idle ny_reason= lead_adds="$(oneline 3000 "$c")"
  feed_settle "step-ny-$m" "planning again"
  log "step $(step_title "$m"): needs-you removed; planning again"
}
