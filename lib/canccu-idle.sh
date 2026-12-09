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
  for f in "$CANCCU_HOME"/steps/*; do
    [[ ${f##*/} =~ ^[0-9]+$ ]] || continue
    case $(step_get "${f##*/}" phase) in checkpoint|needs-you) echo "step $(step_get "${f##*/}" title) waits"; return 0 ;; esac
  done
  for f in $(wave_steps); do [ -n "$(wave_rows "$f" asked)" ] && { echo "a wave accept is open"; return 0; }; done
  [ -z "$(feed_open_keys hold-)" ] || echo "a hold is open"
}
# idle_waiting: what an idle project could take on next
idle_waiting() {
  local f n p=""
  n=$(jqr '[.[] | select(any(.labels[]; .name == "follow-up"))] | length' <<<"${ISSUES:-[]}")
  for f in $(printf '%s\n' "$CANCCU_HOME"/steps/* | sed 's|.*/||' | grep -x '[0-9]*' | sort -n); do p=$(step_get "$f" polish)$'\n'$p; done
  p=$(grep -m1 . <<<"$p")
  f=$(cat "$CANCCU_HOME"/steps/*.notes 2>/dev/null | grep -c .)
  echo "${n:-0} follow-up open, $f notes${p:+, the last polish list #$p}"
}

# queue_low: a step's wave runs and no ready work is left behind it: a line, not a stop
queue_low() {
  local f m=""
  for f in "$CANCCU_HOME"/steps/*; do
    [[ ${f##*/} =~ ^[0-9]+$ ]] && [ "$(step_get "${f##*/}" phase)" = running ] && [ -n "$(step_get "${f##*/}" wave)" ] && m=${f##*/}
  done
  if [ -n "$(ready_left)" ]; then feed_settle queue-low "work is ready"
  elif [ -n "$m" ]; then
    feed_open queue-low "$(idle_owner)" ask queue-empty - - - "queue low: step $(step_get "$m" title) has nothing ready behind its wave; $(idle_waiting)"
  fi
}

# idle_tick: once per pass. A spell starts when no run lives and ends when one does; each of its
# lines is written once. Paused or backing off, the stillness is explained.
idle_tick() {
  local min=${IDLE_ALARM_MIN:-60} t since from un why
  t=$(now)
  queue_low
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
