# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# lib/canccu-feed.sh — the event feed of docs/plan/contracts.md §3: one line in $CANCCU_HOME/events
# per change of state a person must act on, and the heartbeat every pass touches. Sourced by
# lib/canccu-common.sh; `canccu-dispatcher wait` sources it alone (feed_wait needs only
# CANCCU_HOME). The log stays as it is: the feed is in addition to it.

declare -F now >/dev/null || now() { echo "${CANCCU_NOW:-$(date +%s)}"; }
feed_file() { echo "$CANCCU_HOME/events"; }
# feed.open: key=id of the open items that have no unit state of their own (holds, checkpoints, PRs)
feed_open_file() { echo "$CANCCU_HOME/feed.open"; }

# feed <owner> <class> <kind> <unit> <pr> <url> <text>: appends one line and prints its id. The
# id is read and the line written under the file's own lock: two writers never share an id. The
# Telegram message goes after the lock (a slow API never holds up another writer), never to the
# caller's output (it reads the id); `wait` sources this file alone, with no notifier.
feed() {
  local f a=() x id; f=$(feed_file)
  (( ${CANCCU_DRY:-0} )) && return 0
  for x in "$@"; do x=${x//[$'\t\n\r']/ }; a+=("${x:--}"); done
  id=$( ( flock -w 30 9 || exit 1
    id=$(tail -n 1 "$f" 2>/dev/null | cut -f2)
    [[ $id =~ ^[0-9]+$ ]] || id=0
    id=$((id + 1))
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(iso "$(now)")" "$id" "${a[@]:0:6}" "${a[6]:0:200}" >> "$f" || exit 1
    echo "$id" ) 9>>"$(kv_lock "$f")" ) || return 1
  echo "$id"
  ! declare -F notify_event >/dev/null || notify_event "$id" >/dev/null 2>&1 || true
}
# feed_closed <id> <new state> [unit]: the line that settles item <id>
feed_closed() { feed - info closed "${3:--}" - - "closes $1: $2" >/dev/null; }
# feed_kind_of <id>: the kind of the line <id>
feed_kind_of() { awk -F '\t' -v i="$1" '$2 == i { print $5 }' "$(feed_file)" 2>/dev/null; }

# feed_open <key> <owner> <class> <kind> <unit> <pr> <url> <text>: one line for an item with no unit
# state, written once while the item stays open
feed_open() {
  local key=$1 id; shift
  [ -n "$(kv_get "$(feed_open_file)" feed "$key")" ] && return 0
  id=$(feed "$@") && [ -n "$id" ] && kv_set "$(feed_open_file)" feed "$key=$id"
  return 0
}
# feed_settle <key> <new state>: the item no longer waits: its closed line, once
feed_settle() {
  local id; id=$(kv_get "$(feed_open_file)" feed "$1")
  [ -n "$id" ] || return 0
  feed_closed "$id" "$2"; kv_set "$(feed_open_file)" feed "$1="
}
feed_open_keys() { sed -n "s/^\($1[^=]*\)=[0-9].*/\1/p" "$(feed_open_file)" 2>/dev/null; }

# ---------------------------------------------------------------- a unit's waiting items

# feed_ny_kind <K>: the feed kind of a unit in needs-you: a run that ended with nothing to show is
# run-ended, told apart by needs_you's reason
feed_ny_kind() {
  case $(st_get "$1" ny_kind) in plan) echo plan; return 0 ;; question) echo question; return 0 ;; esac
  case $(st_get "$1" reason) in
    "the worker stopped:"*|"the worker finished without an open PR"*|"the worker's run was denied commands and opened no PR"*) echo run-ended ;;
    *) echo needs-you ;;
  esac
}
feed_url() { if [ -n "$2" ]; then pr_url "$2"; else issue_url "$1"; fi; }

# feed_unit_moved <K> <old phase> <new phase>: unit_moved's part: a waiting item settles (one
# closed line) when the unit leaves it, and entering accept or needs-you writes one line. The
# same phase written again with the same kind is "still waiting": no line.
feed_unit_moved() {
  local k=$1 new=$3 id kind pr r
  id=$(st_get "$k" idle_ev)
  if [ -n "$id" ] && [ "$2" != "$new" ]; then feed_closed "$id" "$new" "$k"; _st_put "$k" idle_ev=; fi
  case $new in accept) kind=accept ;; needs-you) kind=$(feed_ny_kind "$k") ;; *) kind="" ;; esac
  id=$(st_get "$k" ev_id)
  if [ -n "$id" ]; then
    [ -n "$kind" ] && [ "$kind" = "$(feed_kind_of "$id")" ] && return 0
    feed_closed "$id" "$new" "$k"; _st_put "$k" ev_id=
  fi
  # FEED_QUIET: a move back to an item already answered (a merge needs-you lifted) asks nothing
  [ -n "$kind" ] && (( ! ${FEED_QUIET:-0} )) || return 0
  pr=$(st_get "$k" pr); r=$(st_get "$k" reason)
  id=$(feed "$(st_get "$k" owner)" ask "$kind" "$k" "$pr" "$(feed_url "$k" "$pr")" "#$k $kind: ${r#manual: }")
  [ -z "$id" ] || _st_put "$k" ev_id="$id" ev_at="$(now)"
}

# ---------------------------------------------------------------- the pass's part

# feed_heartbeat: the pass is alive (wait reads its age)
feed_heartbeat() { (( ${CANCCU_DRY:-0} )) || touch "$CANCCU_HOME/heartbeat"; }

# feed_tick <open unit...>: the items no unit write announces: the usage back-off, our PRs labelled
# needs-you, and the idle alarm
feed_tick() {
  local pr n k
  if backing_off; then feed_open hold-usage - info hold - - - "usage back-off: nothing new starts until $(iso "$(backoff_until)")"
  else feed_settle hold-usage "the back-off is over"; fi
  local open=" "
  # no jq start on a pass whose PRs carry no needs-you at all: the common case, and jq 1.6 is slow
  [[ ${PRS:-} == *needs-you* ]] && for pr in $(jqr '.[] | select(any(.labels[]?; .name == "needs-you")) | .number' <<<"$PRS"); do
    ! accept_ny_pr "$pr" || continue
    n=$(ping_pr_issue "$pr"); [ -n "$n" ] || continue
    k=$(unit_of_issue "$n")
    ! unit_gone "$k" || { feed_settle "pr-$pr" "issue closed"; continue; }
    open+="pr-$pr "
    feed_open "pr-$pr" "$(need_owner "$k" pr-needs-you)" ask pr-needs-you "$k" "$pr" "$(pr_url "$pr")" "PR #$pr needs-you"
  done
  [ -e "$(feed_open_file)" ] && for k in $(feed_open_keys pr-); do [[ $open == *" $k "* ]] || feed_settle "$k" "no needs-you"; done
  [ "${LEADER:-off}" != on ] || { feed_handover; feed_stalls; }
  feed_idle "$@"
  wave_accept_tick
  idle_tick
}
. "${BASH_SOURCE[0]%/*}/canccu-idle.sh"

# feed_stalls: each stall `watch` reports (lead_stall) as one leader line, so the leader blocks on
# one wait only. Checked every 10 minutes as watch does, with its own record of what it reported:
# a person's watch or stall still prints the same stall.
feed_stalls() {
  local at l id
  (( ${CANCCU_DRY:-0} )) && return 0
  at=$(kv_get "$(feed_open_file)" feed stall_at); [[ $at =~ ^[0-9]+$ ]] || at=0
  (( $(now) - at >= 600 )) || return 0
  kv_set "$(feed_open_file)" feed "stall_at=$(now)"
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    id=$(feed leader info stall - - - "${l#stall: }")
    # a PR's line is kept by key, so closed_settle_tick can settle it
    [[ -z $id || ! $l =~ ^"stall: PR #"([0-9]+) ]] || kv_set "$(feed_open_file)" feed "stall-pr-${BASH_REMATCH[1]}=$id"
  done < <(STALL_SEEN=$CANCCU_HOME/stall.fed lead_stall)
  return 0
}

# feed_ack: the leader's acknowledged line id (leader_ack), 0 when none. One above the last line
# means the events file was reset (its ids start again at 1): that ack is cleared, or it would
# silence every hand-over until the new ids caught up with it.
feed_ack() {
  local ack last
  ack=$(kv_get "$(feed_open_file)" feed leader_ack); [[ $ack =~ ^[0-9]+$ ]] || ack=0
  last=$(tail -n 1 "$(feed_file)" 2>/dev/null | cut -f2); [[ $last =~ ^[0-9]+$ ]] || last=0
  if (( ack > last )); then kv_set "$(feed_open_file)" feed "leader_ack="; ack=0; fi
  echo "$ack"
}

# feed_handover: rule 7 of docs/plan/contracts.md §1: a unit's item stored for the leader whose
# line the leader has not acknowledged (leader_ack, from `wait --owner leader --ack`) passes to the
# product owner once its line is 60 minutes old. One way only: nothing hands it back, and leaving
# the phase clears the owner. An item with no line id (state from before the feed) has nothing the
# leader could have acked, so it stays. An idle line has no stored owner: its line names it.
feed_handover() {
  local k id nid ack at pr t o
  ack=$(feed_ack)
  for k in $(managed); do
    ! unit_acked "$k" || continue
    pr=$(st_get "$k" pr)
    id=$(st_get "$k" idle_ev)
    if [[ $id =~ ^[0-9]+$ ]] && (( id > ack )); then
      read -r o at <<<"$(awk -F '\t' -v i="$id" '$2 == i { print $3, $1 }' "$(feed_file)" 2>/dev/null)"
      at=$(iso_epoch "${at:-}")
      if [ "${o:-}" = leader ] && [[ $at =~ ^[0-9]+$ ]] && (( $(now) - at >= 3600 )); then
        t="#$k (idle) passed to the product owner: the leader did not acknowledge it in 60 min"
        # the ask first: when it returns no id the leader's line stays open and the next pass tries again
        nid=$(feed po ask handover "$k" "$pr" "$(feed_url "$k" "$pr")" "$t")
        if [ -n "$nid" ]; then
          feed_closed "$id" "passed to the product owner" "$k"
          _st_put "$k" idle_ev="$nid"
          log "$t"
        fi
      fi
    fi
    [ "$(st_get "$k" owner)" = leader ] || continue
    id=$(st_get "$k" ev_id); [[ $id =~ ^[0-9]+$ ]] && (( id > ack )) || continue
    at=$(st_get "$k" ev_at); [ -n "$at" ] || at=$(st_get "$k" phase_at); [[ $at =~ ^[0-9]+$ ]] && (( $(now) - at >= 3600 )) || continue
    t="#$k passed to the product owner: the leader did not acknowledge it in 60 min"
    # the ask first, as above; the leader's line is closed once it is out: no longer open for it
    nid=$(feed po ask handover "$k" "$pr" "$(feed_url "$k" "$pr")" "$t")
    [ -n "$nid" ] || continue
    feed_closed "$id" "passed to the product owner" "$k"
    _st_put "$k" owner=po ev_id="$nid" ev_at="$(now)"
    log "$t"
  done
}

# feed_idle <open unit...>: a unit no rule moved for IDLE_ALARM_MIN writes one idle line until its
# phase changes. Paused or backing off, the stillness is explained (a hold line, or your pause).
feed_idle() {
  local k ph at min pr id live
  paused && return 0; backing_off && return 0
  live=" $(live_runs | cut -d' ' -f1 | tr '\n' ' ') "
  for k; do
    [ -z "$(st_get "$k" idle_ev)" ] || continue
    ! unit_acked "$k" && ! unit_gone "$k" || continue
    # waiting: blocked by another issue; stopped: by you (canccu-stop)
    ph=$(st_get "$k" phase); case $ph in ""|accept|needs-you|waiting|stopped) continue ;; esac
    pr=$(st_get "$k" pr)
    [[ $live == *" $k "* || $live == *" review-$pr "* || $live == *" answer-$k "* ]] && continue
    at=$(st_get "$k" phase_at)
    # a unit from before phase_at: its clock starts now
    [[ $at =~ ^[0-9]+$ ]] || { _st_put "$k" phase_at="$(now)"; continue; }
    min=$(( ($(now) - at) / 60 ))
    (( min >= ${IDLE_ALARM_MIN:-60} )) || continue
    id=$(feed "$(owner_of "$k" idle)" ask idle "$k" "$pr" "$(feed_url "$k" "$pr")" "#$k sits in $ph for $min min with nothing running")
    [ -z "$id" ] || _st_put "$k" idle_ev="$id"
  done
}

# ---------------------------------------------------------------- wait

# heartbeat_stale: what to say when the heartbeat is missing or older than 10 minutes, else nothing
# (wait and watch exit 3 then: the dispatcher may be down)
heartbeat_stale() {
  local hb=$CANCCU_HOME/heartbeat age
  [ -e "$hb" ] || { echo "heartbeat stale: none written yet; the dispatcher may be down"; return 0; }
  age=$(( ($(now) - $(stat -c %Y "$hb")) / 60 ))
  (( age < 10 )) || echo "heartbeat stale: $age min; the dispatcher may be down"
}

# feed_wait <owner or empty> <ack or empty> [timeout s]: blocks until a line with an id above ack
# (default: the leader's stored leader_ack for owner leader, else the last id now) for that owner
# (lines of owner - only without one), prints it, returns 0; returns 3 when the heartbeat is older
# than 10 minutes, or when the timeout passed with no line (each says which). It polls: no inotify
# dependency. The leader's --ack is recorded first (leader_ack, never lowered but capped at the
# last id): feed_handover reads it.
feed_wait() {
  local owner=$1 ack=$2 t=${3:-0} f hb l old last end s
  f=$(feed_file)
  if [ "$owner" = leader ] && [[ $ack =~ ^[0-9]+$ ]]; then
    # at most the last id: a mistyped --ack 99999 would ack every item still to come
    last=$(tail -n 1 "$f" 2>/dev/null | cut -f2); [[ $last =~ ^[0-9]+$ ]] || last=0
    (( ack <= last )) || ack=$last
    old=$(feed_ack)
    (( ack <= old )) || kv_set "$(feed_open_file)" feed "leader_ack=$ack"
  fi
  # no --ack: the leader goes on from its stored ack (a restarted leader neither replays nor skips);
  # one that never acked starts from 0, or the lines queued before its first start would be skipped
  [ -z "$ack" ] && [ "$owner" = leader ] && ack=$(feed_ack)
  [ -n "$ack" ] || { ack=$(tail -n 1 "$f" 2>/dev/null | cut -f2); [[ $ack =~ ^[0-9]+$ ]] || ack=0; }
  # SECONDS, not now(): the timeout is wall time, and CANCCU_NOW pins now() in the tests
  end=$((SECONDS + t))
  while :; do
    l=$(awk -F '\t' -v a="$ack" -v o="$owner" '$2 + 0 > a + 0 && (o == "" || $3 == o) { print; exit }' "$f" 2>/dev/null)
    [ -n "$l" ] && { printf '%s\n' "$l"; return 0; }
    hb=$(heartbeat_stale); [ -z "$hb" ] || { echo "$hb"; return 3; }
    s=${CANCCU_WAIT_EVERY:-5}
    if (( t )); then
      (( SECONDS < end )) || { echo "wait: nothing within ${t}s"; return 3; }
      (( end - SECONDS >= s )) || s=$((end - SECONDS))
    fi
    sleep "$s"
  done
}
