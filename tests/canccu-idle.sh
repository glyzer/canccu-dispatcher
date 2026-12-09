#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-idle.sh — the project's idle and queue-low feed lines (#430).
. "$(dirname "$0")/lib/harness.sh"

# ienv <name> [config...]: a project with one follow-up issue, nothing ready, nothing managed
ienv() { env_new "$@"; { issue 7 follow-up; } | issues; mkdir -p "$CANCCU_HOME/steps"; }
itick() { lib eval 'ISSUES=$(cat "$FAKE/issues.json"); idle_tick'; }
later() { CANCCU_NOW=$((NOW + ${1:-3700})) itick; }
kinds() { cat "$CANCCU_HOME/events" 2>/dev/null | awk -F '\t' -v k="$1" '$5 == k' | grep -c .; }
field() { awk -F '\t' -v k="$1" -v f="$2" '$5 == k { print $f; exit }' "$CANCCU_HOME/events"; }

ienv empty
itick
ok "no line before IDLE_ALARM_MIN" eq "$(kinds queue-empty)" 0
later; later 7400
ok "nothing running, ready or waiting for IDLE_ALARM_MIN: one queue-empty" eq "$(kinds queue-empty)" 1
ok "… class ask, owner po without a leader" eq "$(field queue-empty 3) $(field queue-empty 4)" "po ask"
ok "… it says what waits" grep -qF '1 follow-up open' <<<"$(field queue-empty 9)"
ok "… canccu-status's line" grep -qE '^idle since 2030-11-05T12:00:00Z: nothing ready' <<<"$(lib idle_status)"
live_lock 9; later 7500
ok "work starts: the line is closed" eq "$(kinds closed)" 1
ok "… and no idle status" eq "$(lib idle_status)" ""
rm "$WORKERS_DIR"/web-9.lock; later 7600; later 11300
ok "the next spell writes its own" eq "$(kinds queue-empty)" 2

ienv leader LEADER=on
itick; later
ok "with a leader the line is the leader's" eq "$(field queue-empty 3)" leader
touch "$CANCCU_HOME/heartbeat"
ok "… its wait --owner leader wakes on it" grep -qF 'queue-empty' <<<"$(CANCCU_NOW=$(date +%s) lib feed_wait leader 0 1)"

ienv ready; { issue 8 ready; } | issues
itick; later
ok "ready work: nothing" eq "$(kinds queue-empty)" 0
ienv accept; state 5 phase=accept pr=50
itick; later
ok "a unit waiting on an accept: nothing" eq "$(kinds queue-empty) $(kinds idle)" "0 0"
ienv cp; printf 'phase=checkpoint\nwave=1\n' > "$CANCCU_HOME/steps/12"
itick; later
ok "a checkpoint waiting: nothing" eq "$(kinds queue-empty)" 0
ienv paused; touch "$CANCCU_HOME/paused"
itick; later
ok "paused: nothing" eq "$(kinds queue-empty)" 0

ienv stall; state 5 phase=waiting
itick; later; later 7400
ok "a unit in a state with no owner: one project stall line" eq "$(kinds idle) $(kinds queue-empty)" "1 0"
ok "… it names the unit and has none of its own" eq "$(field idle 6) $(grep -c '#5 (waiting)' "$CANCCU_HOME/events")" "- 1"
ok "… canccu-status names it" grep -qF ': #5 (waiting) has no owner' <<<"$(lib idle_status)"

ienv low; printf 'phase=running\nwave=2\ntitle=3 Events\n' > "$CANCCU_HOME/steps/12"
live_lock 9; state 9 phase=work step=12
itick; itick
ok "the step's last wave runs with nothing ready behind it: one queue-low line" eq "$(grep -c 'queue low' "$CANCCU_HOME/events")" 1
{ issue 8 ready; } | issues; itick
ok "… closed once something is ready" eq "$(kinds closed)" 1

echo "canccu-idle tests: $npass passed, $nfail failed"
(( nfail == 0 ))
