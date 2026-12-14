# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by canccu-feed.sh; never run: the project's own idle lines (#430): queue-empty, queue
# low, and the stall of a unit nobody owns. State in $CANCCU_HOME/idle.

idle_get() { kv_get "$CANCCU_HOME/idle" idle "$1"; }
idle_put() { (( CANCCU_DRY )) || kv_set "$CANCCU_HOME/idle" idle "$@"; }
idle_owner() { [ "${LEADER:-off}" = on ] && echo leader || echo po; }

# ready_left: open `ready` issues nothing has taken yet
ready_left() {
  jqr '.[] | select([.labels[].name] | index("ready") and
    ((index("in-progress") or index("blocked") or index("needs-you") or index("epic") or index("checkpoint")) | not)) | .number' <<<"${ISSUES:-[]}"
}
# idle_unowned: "#k (phase)" of every unit no named person is asked about
idle_unowned() {
  local k ph out=""
  for k in $(managed); do
    ph=$(st_get "$k" phase)
    case $ph in ""|accept|needs-you|stopped) ;; *) out+="${out:+, }#$k ($ph)" ;; esac
  done
  echo "$out"
}
# idle_owed: what waits on a named owner, or nothing
idle_owed() {
  local k f
  for k in $(managed); do
    case $(st_get "$k" phase) in accept|needs-you|stopped) echo "#$k waits ($(st_get "$k" phase))"; return 0 ;; esac
  done
  for f in $(step_ids); do
    # a done step's leftover phase asks nobody (#556)
    [ -z "$(step_get "$f" done_at)" ] && ! step_closed "$f" || continue
    case $(step_get "$f" phase) in checkpoint|needs-you) echo "step $(step_get "$f" title) waits"; return 0 ;; esac
  done
  for f in $(wave_steps); do [ -n "$(wave_rows "$f" asked)" ] && { echo "a wave accept is open"; return 0; }; done
  [ -z "$(feed_open_keys hold-)" ] || echo "a hold is open"
}
# idle_waiting: what an idle project could take on next
idle_waiting() {
  local f n p=""
  n=$(jqr '[.[] | select(any(.labels[]; .name == "follow-up"))] | length' <<<"${ISSUES:-[]}")
  for f in $(step_ids); do p=$(step_get "$f" polish)$'\n'$p; done
  p=$(grep -m1 . <<<"$p")
  f=$(cat "$CANCCU_HOME"/steps/*.notes 2>/dev/null | grep -c .)
  echo "${n:-0} follow-up open, $f notes${p:+, the last polish list #$p}"
}

# queue_low: a step's wave runs and no ready work is left behind it: a line, not a stop
queue_low() {
  local f m=""
  for f in $(step_ids); do
    [ "$(step_get "$f" phase)" = running ] && [ -n "$(step_get "$f" wave)" ] && m=$f
  done
  if [ -n "$(ready_left)" ]; then feed_settle queue-low "work is ready"
  elif [ -n "$m" ]; then
    feed_open queue-low "$(idle_owner)" ask queue-empty - - - "queue low: step $(step_get "$m" title) has nothing ready behind its wave; $(idle_waiting)"
  fi
}

# ready_why <n...>: the first reason the pass did not start these ready issues. The per-issue
# reasons must cover every one of them: a single unexplained issue is what the alarm is for.
ready_why() {
  local n c busy blocked=0 stepped=0
  paused && { echo paused; return 0; }
  backing_off && { echo "backing off"; return 0; }
  upgrade_holds && { echo "upgrade pending"; return 0; }
  [ -e "$CANCCU_HOME/.disk-low" ] && { echo "disk low"; return 0; }
  c=$(usage_cap)
  { draining || (( c < TOTAL_CAP && $(total_running) >= c )); } && { echo "usage hold"; return 0; }
  (( ${#WANT_KEYS[@]} || $(free_slots) <= 0 )) && { echo "worker cap"; return 0; }
  busy=$(exclusive_busy)
  for n; do
    if [ -n "$(blockers_open "$n" | tr -d ' \n')" ] || { [ -n "$busy" ] && is_exclusive "$n"; }; then blocked=1
    elif [ "$(jqr --argjson n "$n" 'any(.[]; .number == $n and .milestone != null and all(.labels[]; .name != "fast"))' <<<"$ISSUES")" = true ]; then stepped=1
    else echo "no reason found"; return 0; fi
  done
  if (( blocked && ! stepped )); then echo blocked; else echo "waiting for a wave or plan"; fi
}

# ready_stall <now> <min>: ready work no run was started for. Its own clock: a pause or back-off
# explains the other lines, but here it is the reason to give.
ready_stall() {
  local t=$1 min=$2 list from shown text n
  list=$(for n in $(ready_left | sort -n); do unit_acked "$(unit_of_issue "$n")" || echo "$n"; done)
  if [ -n "$(live_runs)" ]; then feed_settle ready-stall "work started"; idle_put ready_since=; return 0; fi
  if [ -z "$list" ]; then feed_settle ready-stall "no ready work left"; idle_put ready_since=; return 0; fi
  from=$(idle_get ready_since); [ -n "$from" ] || { from=$t; idle_put ready_since="$t"; }
  (( t - from >= min * 60 )) || return 0
  [ -z "$(kv_get "$(feed_open_file)" feed ready-stall)" ] || return 0
  # cut: the feed keeps 200 characters, and the reason comes after the list
  shown=$(head -n 12 <<<"$list" | sed 's/^/#/' | paste -sd, | sed 's/,/, /g')
  (( $(wc -l <<<"$list") <= 12 )) || shown+=" +$(( $(wc -l <<<"$list") - 12 )) more"
  # shellcheck disable=SC2086  # one argument per issue number
  text="ready work has not started for $(( (t - from) / 60 )) min: $shown; $(ready_why $list)"
  log "$text"
  feed_open ready-stall "$(idle_owner)" ask idle - - - "$text"
}

# idle_tick: once per pass. A spell starts when no run lives and ends when one does; each of its
# lines is written once. Paused or backing off, the stillness is explained.
idle_tick() {
  local min=${IDLE_ALARM_MIN:-60} t since from un why
  t=$(now)
  queue_low
  ready_stall "$t" "$min"
  if paused || backing_off || [ -n "$(live_runs)" ]; then
    feed_settle queue-empty "work started"; feed_settle project-stall "work started"
    idle_put since= empty_since= reason=
    return 0
  fi
  since=$(idle_get since); [ -n "$since" ] || { since=$t; idle_put since="$t"; }
  un=$(idle_unowned) why=$(idle_owed)
  if [ -n "$un" ]; then
    idle_put reason="$un has no owner" empty_since=
    (( t - since < min * 60 )) ||
      feed_open project-stall "$(idle_owner)" ask idle - - - "nothing has run for $(( (t - since) / 60 )) min, and no one is asked about $un"
  elif [ -n "$why" ] || [ -n "$(ready_left)" ]; then
    idle_put reason="${why:-ready work has not started}" empty_since=
  else
    from=$(idle_get empty_since); [ -n "$from" ] || { from=$t; idle_put empty_since="$t"; }
    idle_put reason="nothing ready and nothing waits"
    (( t - from < min * 60 )) ||
      feed_open queue-empty "$(idle_owner)" ask queue-empty - - - "nothing ready for $(( (t - from) / 60 )) min: $(idle_waiting)"
  fi
}
# idle_status: canccu-status's line
idle_status() {
  local s; s=$(idle_get since)
  [ -z "$s" ] || echo "idle since $(iso "$s"): $(idle_get reason)"
}
