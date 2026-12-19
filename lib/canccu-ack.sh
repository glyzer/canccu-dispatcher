# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# lib/canccu-ack.sh — the leader's acknowledgement of a unit and the silence over closed issues
# (#564): `canccu-dispatcher ack`, when an ack ends, and the settling of a closed issue's lines.
# Sourced by lib/canccu-common.sh; unit_acked is in lib/canccu-actions.sh.

ack_clear() { st_set "$1" ack_at= ack_reason= ack_kind= ack_stage= ack_until= ack_why= ack_head=; }

# ack_covers <K> <reason> <kind> <stage>: this needs-you is the cause the leader acknowledged. The
# kind and stage are the ack's own copies: an unpark or a later needs-you rewrites the unit's.
ack_covers() {
  unit_acked "$1" || return 1
  [ "$(oneline 200 "$2")" = "$(st_get "$1" ack_reason)" ] ||
    { [ "$3" = "$(st_get "$1" ack_kind)" ] && [ "$4" = "$(st_get "$1" ack_stage)" ]; }
}

ack_usage() {
  echo "usage: canccu-dispatcher ack [--project <name>] <n> [--until <m>] [--why <text>] | ack [--project <name>] --clear <n>" >&2
  return 2
}

# ack_cmd <arg...>: the subcommand, its --project already taken off
ack_cmd() {
  local n="" clear=0 until="" why="" k pr head="" note=""
  while [ $# -gt 0 ]; do
    case $1 in
      --clear) clear=1 ;;
      --until) [[ ${2:-} =~ ^[0-9]+$ ]] || { ack_usage; return; }; until=$2; shift ;;
      --why) [ -n "${2:-}" ] || { ack_usage; return; }; why=$(oneline 200 "$2"); shift ;;
      *) [[ $1 =~ ^[0-9]+$ ]] && [ -z "$n" ] || { ack_usage; return; }; n=$1 ;;
    esac
    shift
  done
  [ -n "$n" ] && { (( ! clear )) || [ -z "$until$why" ]; } || { ack_usage; return; }
  k=$(unit_of_issue "$n")
  is_managed "$k" || { echo "canccu-dispatcher ack: no unit of #$n in project $CANCCU_PROJECT" >&2; return 2; }
  if (( clear )); then ack_clear "$k"; log "#$k: the leader's ack is cleared"; return 0; fi
  # the head now, so a push before the next pass ends the ack too; unread, that pass records it
  pr=$(st_get "$k" pr)
  [ -z "$pr" ] || head=$(ghj pr view "$pr" -R "$REPO" --json headRefOid -q .headRefOid 2>/dev/null) || head=""
  st_set "$k" ack_at="$(now)" ack_reason="$(st_get "$k" reason)" ack_kind="$(st_get "$k" ny_kind)" \
    ack_stage="$(st_get "$k" ny_stage)" ack_until="$until" ack_why="$why" ack_head="$head"
  note="${why:+: $why}${until:+, until #$until}"
  log "#$k acknowledged by the leader$note"
  echo "#$k acknowledged$note"
}

# ack_tick: an ack ends with a new PR head, or when the issue it waited for closed
ack_tick() {
  local k pr head seen m
  for k in $(managed); do
    unit_acked "$k" || continue
    pr=$(st_get "$k" pr) head=""
    [ -z "$pr" ] || head=$(pr_get "$pr" '.headRefOid // ""')
    seen=$(st_get "$k" ack_head)
    if [ -n "$head" ] && [ -n "$seen" ] && [ "$head" != "$seen" ]; then
      ack_clear "$k"; log "#$k: new head on PR #$pr, the leader's ack ended"; continue
    fi
    [ -z "$head" ] || [ -n "$seen" ] || st_set "$k" ack_head="$head"
    m=$(st_get "$k" ack_until)
    if [ -n "$m" ] && ! _issue_open "$m"; then
      ack_clear "$k"
      feed "$(idle_owner)" info ack-ended "$k" - - "#$k: #$m closed; your ack on #$k ended" >/dev/null
    fi
  done
}

# unit_gone <K>: its lead issue is not in this pass's open list
unit_gone() { local n; n=$(lead_of "$1"); [ -n "$n" ] && ! _issue_open "$n"; }
# pr_left_json <pr json>: the PR names issues and none of them is open
pr_left_json() {
  local n k
  n=$(pr_issues "$1")
  [ -n "$n" ] || return 1
  for k in $n; do ! _issue_open "$k" || return 1; done
}

# closed_settle_tick: the open idle, stall and pr-* lines of a closed issue's unit or PR settle
closed_settle_tick() {
  local k pr id key j
  for k in $(managed); do
    unit_gone "$k" || continue
    id=$(st_get "$k" idle_ev)
    [ -z "$id" ] || { feed_closed "$id" "issue closed" "$k"; _st_put "$k" idle_ev=; }
    pr=$(st_get "$k" pr)
    [ -z "$pr" ] || { feed_settle "pr-$pr" "issue closed"; feed_settle "stall-pr-$pr" "issue closed"; }
  done
  # a PR no unit holds: by the issues it names
  for key in $(feed_open_keys pr-) $(feed_open_keys stall-pr-); do
    j=$(pr_get "${key##*-}" .)
    if [ -n "$j" ] && pr_left_json "$j"; then feed_settle "$key" "issue closed"; fi
  done
}
