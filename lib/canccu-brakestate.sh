# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash
# lib/canccu-brakestate.sh — the review brake's state (docs/plan/contracts.md §8): the file
# `brake` in the project's home, `<time> <trigger>`. Sourced by lib/canccu-common.sh and by
# bin/canccu-dispatcher (which reads no common), never run; it needs nothing but CANCCU_HOME, and
# lib/canccu-actionslog.sh for the switch.

brake_file() { echo "$CANCCU_HOME/brake"; }
# brake_on: engaged. Read on every review decision: a test of the file, nothing more.
brake_on() { [ -e "$CANCCU_HOME/brake" ]; }
# brake_text: "on since <time> (<trigger>)" while engaged, nothing otherwise
brake_text() {
  local l
  brake_on || return 0
  l=$(head -n 1 "$CANCCU_HOME/brake" 2>/dev/null)
  echo "on since ${l%% *} (${l#* })"
}

# brake_cmd [on|release] [why]: `canccu-dispatcher brake`. Only the product owner engages and
# releases: the leader and a run are refused like a locked setting (exit 3), and the refusal is in
# the actions log too, so the product owner sees who tried. Nothing else writes or removes the file
# (rule 7 of the plan). `on` needs lib/canccu-common.sh (brake_engage).
brake_cmd() {
  local why
  case ${1:-} in
    "") if brake_on; then echo "brake: $(brake_text)"; else echo "brake: off"; fi ;;
    on)
      _brake_po "brake on" engages || return
      brake_on && { echo "the review brake is already $(brake_text)"; return 0; }
      why=$(oneline 150 "${2:-}")
      brake_engage "set by hand: ${why:-no reason given}" || return 1
      actions_log "brake on" - engaged ;;
    release)
      _brake_po "brake release" releases || return
      # the hold an older release wrote for its automatic trigger
      rm -f "$CANCCU_HOME/brake-released"
      brake_on || { echo "the review brake is not on"; return 0; }
      rm -f "$CANCCU_HOME/brake" || { echo "canccu-dispatcher: cannot remove $(brake_file)" >&2; return 1; }
      actions_log "brake release" - released
      echo "review brake released" ;;
    *) return 2 ;;
  esac
}
# _brake_po <action> <verb>: exit 3, logged, for anyone but the product owner
_brake_po() {
  [ "$(cfg_actor)" = po ] && return 0
  actions_log "$1" - refused
  echo "canccu-dispatcher: refused: only the product owner $2 the review brake" >&2; return 3
}
