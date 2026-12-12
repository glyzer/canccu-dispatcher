# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by canccu-steps.sh; never run: look-ahead (#434). A wave whose units only wait (accept,
# CI, the gate) does not stop the next one, in its milestone or the next: LOOKAHEAD_WAVES waves
# ahead at most, 0 for none of this. A step with an open checkpoint is never passed. The step
# field `ahead` names the step a later one started past; w<n>_start and w<n>_end time wave n.

lookahead_on() { [[ ${LOOKAHEAD_WAVES:-1} =~ ^[0-9]+$ ]] && (( ${LOOKAHEAD_WAVES:-1} > 0 )); }
waiting_phase() { case $1 in accept) return 0 ;; check|merging) lookahead_on ;; *) return 1 ;; esac; }

# in_scope <m> <k> [<track of m>]: unit k counts for step m's look-ahead gate. The main track shares
# one gate (a step plans ahead of the one before it); a Parallel tracks step has its own, so the
# main track's waiting waves never hold it back. No m: every unit. A loop passes m's track, read once.
in_scope() {
  local m=$1 k=$2 s
  [ -n "$m" ] || return 0
  s=$(st_get "$k" step); [ -n "$s" ] || return 1
  [ "$s" = "$m" ] && return 0
  # the unit's step may no longer be current, so its track is read from the step file
  [ "${3:-$(step_track "$m")}" = main ] && [ "$(step_get "$s" track)" = main ]
}

# lookahead_held [<m>]: the first unit (of step m's scope) waiting on the product owner for longer
# than its wave took, or 1
lookahead_held() {
  local k m w s e at tr; tr=$(step_track "${1:-0}")
  for k in $(managed); do
    in_scope "${1:-}" "$k" "$tr" || continue
    [ "$(st_get "$k" phase)" = accept ] && [ "$(need_owner "$k" accept)" = po ] || continue
    m=$(st_get "$k" step) w=$(st_get "$k" wave); [ -n "$m" ] && [ -n "$w" ] || continue
    s=$(step_get "$m" "w${w}_start") e=$(step_get "$m" "w${w}_end"); [ -n "$s" ] && [ -n "$e" ] || continue
    at=$(st_get "$k" accept_at); (( ${at:-0} > e )) || at=$e
    (( $(now) - at > e - s )) && { echo "$k"; return 0; }
  done
  return 1
}
lookahead_tick() {
  local k
  if lookahead_on && k=$(lookahead_held); then
    feed_open hold-lookahead po ask hold "$k" "$(st_get "$k" pr)" - "wave $(st_get "$k" wave) has waited on you longer than it took to build (#$k): no further look-ahead until it is accepted"
  else feed_settle hold-lookahead "no wave waits too long"; fi
}

# lookahead_may_plan <m>: another wave of step m may be planned: not too many wait already, none
# for too long, in m's scope
lookahead_may_plan() {
  local k n tr; tr=$(step_track "${1:-0}")
  lookahead_on || return 0
  n=$(for k in $(managed); do
        in_scope "${1:-}" "$k" "$tr" || continue
        [ -n "$(st_get "$k" step)" ] && [ -n "$(st_get "$k" wave)" ] && waiting_phase "$(st_get "$k" phase)" &&
          echo "$(st_get "$k" step) $(st_get "$k" wave)"
      done | sort -u | grep -c .)
  (( n <= LOOKAHEAD_WAVES )) && ! lookahead_held "$1" >/dev/null
}

# step_yields <m>: a later step may start past this current one: it has no open checkpoint, and
# every unit of it is merged or only waiting, with nothing of its own left to build
step_yields() {
  local m=$1 k w
  [ -z "$(cur "$m" 'select(.checkpoint.state == "open") | .checkpoint.issue')" ] || return 1
  case $(step_get "$m" phase) in idle|running|deep|health-due|health) ;; *) return 1 ;; esac
  w=$(step_get "$m" wave); (( ${w:-0} > 0 )) || return 1
  for k in $(managed); do
    [ "$(st_get "$k" step)" = "$m" ] && ! is_step_run "$k" || continue
    waiting_phase "$(st_get "$k" phase)" || return 1
  done
  ! wave_can_start "$m" && [ -z "$(planner_issues "$m" | head -1)" ]
}

# lookahead_extend: the current steps plus the main-track steps started past the first one. Reads
# only (canccu-status calls it too): step_init marks a step as ahead.
lookahead_extend() {
  local list prev m2 n=0
  lookahead_on || return 0
  prev=$(jqr '[.[] | select(.track == "main")][0].milestone // empty' <<<"$CURRENT_STEPS"); [ -n "$prev" ] || return 0
  list=$(step_list)
  for m2 in $(jqr --argjson p "$prev" '[.[] | select(.track == "main")] | (map(.milestone) | index($p)) as $i
                                       | .[$i + 1:][] | select(.pending) | .milestone' <<<"$list"); do
    (( n < LOOKAHEAD_WAVES )) || break
    if [ -z "$(step_get "$m2" ahead)" ]; then
      step_yields "$prev" && ! lookahead_held "$prev" >/dev/null || break
      [ -n "$(jqr --arg t "$(step_title "$m2")" '.[] | select((.milestone.title // null) == $t)
              | select(any(.labels[]; .name == "ready")) | .number' <<<"$ISSUES")" ] || break
      LOOKAHEAD_FROM[$m2]=$prev
    fi
    CURRENT_STEPS=$(jq -c --argjson m "$m2" --argjson all "$list" \
      '. + [$all[] | select(.milestone == $m) | del(.pending)] | sort_by(.track != "main")' <<<"$CURRENT_STEPS")
    prev=$m2 n=$((n + 1))
  done
}
