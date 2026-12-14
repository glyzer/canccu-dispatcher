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
ok "… without a notes count" not grep -qw 'notes' <<<"$(field queue-empty 9)"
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

# a done step's leftover phase is not owed (#556): done_at, or a closed milestone
ienv donestep; printf 'phase=needs-you\ndone_at=%s\ntitle=3 Events\n' "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
itick; later
ok "a done step with phase=needs-you: queue-empty opens" eq "$(kinds queue-empty)" 1
ienv closedstep; printf 'phase=needs-you\ntitle=3 Events\n' > "$CANCCU_HOME/steps/12"
ftick() { lib eval 'ISSUES=$(cat "$FAKE/issues.json"); fetch_steps; idle_tick'; }
ftick; CANCCU_NOW=$((NOW + 3700)) ftick
ok "a closed milestone's step with phase=needs-you: queue-empty opens" eq "$(kinds queue-empty)" 1
ienv openstep; printf 'phase=needs-you\ntitle=3 Events\n' > "$CANCCU_HOME/steps/12"
json ms.json '[{"number":12,"title":"3 Events","open_issues":0,"closed_issues":1}]'
ftick; CANCCU_NOW=$((NOW + 3700)) ftick
ok "an open milestone's step with phase=needs-you still waits" eq "$(kinds queue-empty)" 0

# ready work that does not start (#556): one ready-stall line that says why, once per spell
stalls() { cat "$CANCCU_HOME/$1" 2>/dev/null | grep -c 'ready work has not started for'; }
why() { sed -n 's/.*ready work has not started for [0-9]* min: [^;]*; //p' "$CANCCU_HOME/events" | tail -1; }
ienv rstall; { issue 8 ready; issue 9 ready; } | issues
itick
ok "no ready-stall before IDLE_ALARM_MIN" eq "$(stalls events)" 0
later; later 7400
ok "ready work nothing starts: one ready-stall line" eq "$(stalls events)" 1
ok "… class ask, kind idle, no unit" eq "$(field idle 3) $(field idle 4) $(field idle 6)" "po ask -"
ok "… it names the issues and a reason" grep -qF 'for 61 min: #8, #9; no reason found' "$CANCCU_HOME/events"
ok "… dispatch.log says the same, once" eq "$(stalls dispatch.log)" 1
live_lock 8; later 7500
ok "a run starting settles it" eq "$(kinds closed)" 1
rm "$WORKERS_DIR"/web-8.lock; later 7600
ok "the clock starts again after the run" eq "$(stalls events)" 1
later 11300
ok "the next spell writes its own" eq "$(stalls events) $(stalls dispatch.log)" "2 2"
: | issues; later 11400
ok "no ready work left: settled" eq "$(kinds closed)" 2

ienv many; for n in $(seq 101 130); do issue "$n" ready; done | issues
itick; later
ok "a long list is cut, the reason stays" grep -qF '#112 +18 more; no reason found' "$CANCCU_HOME/events"
ienv rpaused; { issue 8 ready; } | issues; touch "$CANCCU_HOME/paused" "$CANCCU_ROOT/backoff"
itick; later
ok "paused: said first" eq "$(why)" paused
ienv rback; { issue 8 ready; } | issues; echo "$((NOW + 9999))" > "$CANCCU_ROOT/backoff"
itick; later
ok "backing off" eq "$(why)" "backing off"
ienv rusage; { issue 8 ready; } | issues
printf '{"at":%s,"info":{"unifiedWindows":{"seven_day":{"utilization":0.99,"resetsAt":%s}}}}\n' "$((NOW + 3600))" "$((NOW + 99999))" > "$WORKERS_DIR/usage.json"
itick; later
ok "usage hold" eq "$(why)" "usage hold"
ienv rcap; { issue 8 ready; } | issues; echo TOTAL_CAP=1 >> "$CANCCU_ROOT/config"
mkdir -p "$CANCCU_ROOT/projects/tools/workers"
printf 'repo=tools\nkey=3\nkind=worker\npid=%s\nwindow=\nstarted=%s\n' "$$" "$NOW" > "$CANCCU_ROOT/projects/tools/workers/tools-3.lock"
itick; later
ok "no free slot: worker cap" eq "$(why)" "worker cap"
ienv rblocked; { issue 8 ready "Blocked by #9"; issue 9; } | issues
itick; later
ok "blocked" eq "$(why)" blocked
ienv rwave; { issue 8 ready "" "3 Events"; } | issues
itick; later
ok "an issue of a step: waiting for a wave or plan" eq "$(why)" "waiting for a wave or plan"

# a closed milestone's step is set to done, once (#556)
ienv tidy; printf 'phase=needs-you\ntitle=3 Events\n' > "$CANCCU_HOME/steps/12"
printf 'phase=running\ntitle=4 Talks\n' > "$CANCCU_HOME/steps/13"
json ms.json '[{"number":13,"title":"4 Talks","open_issues":1,"closed_issues":0}]'
dispatch --once; dispatch --once
ok "a closed milestone's step is set to done" grep -qx 'phase=done' "$CANCCU_HOME/steps/12"
ok "… with done_at" grep -qx "done_at=$NOW" "$CANCCU_HOME/steps/12"
ok "… one log line" eq "$(grep -c 'step 3 Events: milestone closed, state set to done' "$CANCCU_HOME/dispatch.log")" 1
ok "an open milestone's step is left alone" not grep -q 'step 4 Talks: milestone closed' "$CANCCU_HOME/dispatch.log"

echo "canccu-idle tests: $npass passed, $nfail failed"
(( nfail == 0 ))
