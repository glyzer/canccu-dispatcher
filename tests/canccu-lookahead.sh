#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-lookahead.sh — LOOKAHEAD_WAVES (#434): the next wave builds while this one waits.
. "$(dirname "$0")/lib/harness.sh"

ms() { jq -nc --argjson n "$1" --arg t "$2" --argjson c "${3:-0}" '{number: $n, title: $t, open_issues: 0, closed_issues: $c, due_on: null}'; }
cpi() { jq -nc --argjson n "$1" --arg m "$2" '{number: $n, title: "Checkpoint", state: "OPEN", milestone: {title: $m}, labels: [{name: "checkpoint"}]}'; }
PA='{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[101],"risk":"high","risk_reason":"x","areas":[],"depends_on":[]}]}'
# lenv <name> [config...]: step "3 Events" runs wave 1, whose only package (#101) waits for an
# accept; step "4 Later" has the ready issue 41; no checkpoint
lenv() {
  env_new "$@"
  jq -s . > "$FAKE/ms.json" < <(ms 12 "3 Events" 1; ms 13 "4 Later"); echo '[]' > "$FAKE/cps.json"
  json c90.json '{"comments": []}'; route 'issue view 90 *' c90.json; route 'api -X PATCH *' empty.json
  { issue 90 epic "" "3 Events"; issue 101 in-progress,awaiting-accept "" "3 Events"; issue 41 ready "" "4 Later"; } | issues
  mkdir -p "$CANCCU_HOME/steps"; printf '%s\n' "$PA" > "$CANCCU_HOME/steps/12.plan-1.json"
  printf 'phase=running\nwave=1\nplan=%s\nstarted_at=%s\ntitle=3 Events\ntrack=main\nepic=90\n' "$CANCCU_HOME/steps/12.plan-1.json" "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
  waits 101 1
}
# waits <n> <wave> [accept_at]: unit <n> of step 3 waits for the product owner's accept
waits() {
  state "$1" pkg=a step=12 "wave=$2" "members=$1" branch="$1-x" phase=accept pr="7$2" "accept_sha=$HA" "accept_at=${3:-$((NOW - 60))}" "reason=manual: risk high"
  pr "7$2" "$1" "$HA" | jq -s . > "$FAKE/prs.json"
}
plans() { grep -c -- "--key plan-$1" "$FAKE/worker.log"; }

lenv ahead
dispatch --once; dispatch --once
ok "wave N+1 starts while a wave N PR waits for an accept: the next milestone's planner runs" eq "$(plans 13)" 1
ok "… step 3 stays current, step 4 is marked as ahead of it" eq "$(sed -n 's/^ahead=//p' "$CANCCU_HOME/steps/13")" 12
ok "… no deep review of step 3 before its merges" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" 0

lenv ahead-off LOOKAHEAD_WAVES=0
dispatch --once; dispatch --once
ok "LOOKAHEAD_WAVES=0: the next milestone waits, as before" eq "$(plans 13)" 0

lenv ahead-checkpoint
cpi 95 "3 Events" | jq -s . > "$FAKE/cps.json"
dispatch --once; dispatch --once
ok "a step with a checkpoint issue never lets later work pass it" eq "$(plans 13)" 0

lenv ahead-building
state 101 pkg=a step=12 wave=1 members=101 branch=101-x phase=work; live_lock 101
dispatch --once
ok "a unit still building: the next milestone waits" eq "$(plans 13)" 0

lenv within
{ issue 90 epic "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 105 ready "" "3 Events"; } | issues
dispatch --once
ok "within a milestone the next wave starts" eq "$(plans 12)" 1
for ph in check merging; do
  lenv "over-$ph"; state 101 pkg=a step=12 wave=1 members=101 phase=$ph
  ok "a wave whose unit only waits on CI or the gate ($ph) is over" lib wave_over 12
done
lenv over-off LOOKAHEAD_WAVES=0; state 101 pkg=a step=12 wave=1 members=101 phase=check
ok "… not with LOOKAHEAD_WAVES=0" not lib wave_over 12

lenv cap
{ issue 90 epic "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 102 in-progress "" "3 Events"; issue 105 ready "" "3 Events"; } | issues
waits 102 2; waits 101 1
dispatch --once
ok "at most one wave ahead: two waves wait → no third" eq "$(plans 12)" 0
lenv cap-two LOOKAHEAD_WAVES=2
{ issue 90 epic "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 102 in-progress "" "3 Events"; issue 105 ready "" "3 Events"; } | issues
waits 102 2; waits 101 1
dispatch --once
ok "… LOOKAHEAD_WAVES=2 plans it" eq "$(plans 12)" 1

# wave 1 took 600 s and its accept has waited longer than that
lenv slow
printf 'w1_start=%s\nw1_end=%s\n' "$((NOW - 3000))" "$((NOW - 2400))" >> "$CANCCU_HOME/steps/12"
waits 101 1 "$((NOW - 2400))"
dispatch --once; dispatch --once
ok "a wave waiting on the product owner longer than it took blocks further look-ahead" eq "$(plans 13)" 0
ok "… one feed line says so" eq "$(grep -c 'no further look-ahead' "$CANCCU_HOME/events")" 1

# another track: the main track's waiting waves and holds are not the Parallel tracks step's
for v in cap slow; do
  lenv "track-$v"
  jq -s . > "$FAKE/ms.json" < <(ms 12 "3 Events" 1; ms 13 "4 Later"; ms 14 "Parallel tracks")
  { issue 90 epic "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 102 in-progress "" "3 Events"
    issue 61 ready "" "Parallel tracks"; } | issues
  if [ $v = cap ]; then waits 102 2; waits 101 1
  else printf 'w1_start=%s\nw1_end=%s\n' "$((NOW - 3000))" "$((NOW - 2400))" >> "$CANCCU_HOME/steps/12"; waits 101 1 "$((NOW - 2400))"; fi
  dispatch --once; dispatch --once
  ok "main track: $v: the Parallel tracks step still plans its wave" eq "$(plans 14)" 1
done

# a unit of a step that is no longer current keeps its track: the main track's gate still counts it
lenv gone
state 102 pkg=a step=12 wave=2 members=102 branch=102-x phase=accept pr=72 "accept_sha=$HA" "accept_at=$((NOW - 60))" "reason=manual: risk high"
jq -s . > "$FAKE/ms.json" < <(ms 13 "4 Later")
pr 71 101 "$HA" > "$FAKE/p1"; pr 72 102 "$HA" > "$FAKE/p2"; jq -s . "$FAKE/p1" "$FAKE/p2" > "$FAKE/prs.json"
dispatch --once; dispatch --once
ok "a unit whose step is not current keeps its main track: two waiting waves hold the next one" eq "$(plans 13)" 0

echo "canccu-lookahead tests: $npass passed, $nfail failed"
(( nfail == 0 ))
