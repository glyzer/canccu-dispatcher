#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-steps3.sh — offline tests for the steps, part 3: an invalid plan's fix run and a
# step's needs-you with no epic (the feed ask and canccu-dispatcher plan). Harness: tests/lib/harness.sh.
#   bash tests/canccu-steps3.sh   one line per failure and a summary; exit 1 on failure
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

ms() { jq -nc --argjson n "$1" --arg t "$2" --argjson c "${3:-0}" '{number: $n, title: $t, open_issues: 0, closed_issues: $c, due_on: null}'; }
cpi() { jq -nc --argjson n "$1" --arg s "$2" --arg m "$3" --arg l "${4:-}" '{number: $n, title: "Checkpoint \($n)", state: $s, milestone: {title: $m},
  labels: ([{name: "checkpoint"}] + ($l | split(",") | map(select(. != "")) | map({name: .})))}'; }
# senv <name> <closed issues> [config...]: step "3 Events" (milestone 12), epic 90, checkpoint 95 open
senv() {
  local n=$1 c=$2; shift 2
  env_new "$n" "$@"
  ms 12 "3 Events" "$c" | jq -s . > "$FAKE/ms.json"; cpi 95 OPEN "3 Events" | jq -s . > "$FAKE/cps.json"
  json c90.json '{"comments": []}'; route 'issue view 90 *' c90.json; route 'api -X PATCH *' empty.json
}
# wave <w> <plan json> [phase]: the step runs this plan
wave() {
  mkdir -p "$CANCCU_HOME/steps"; printf '%s\n' "$2" > "$CANCCU_HOME/steps/12.plan-$1.json"
  printf 'phase=%s\nwave=%s\nplan=%s\nstarted_at=%s\ntitle=3 Events\nepic=90\ncheckpoint=95\n' "${3:-running}" "$1" "$CANCCU_HOME/steps/12.plan-$1.json" "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
}
merged_pkg() { printf '%s\t%s\t1\t%s\tnormal\t%s\tmerged\n' "$1" "$2" "$3" "$4" >> "$CANCCU_HOME/steps/12.packages"; }
P2='{"schema":1,"step":12,"wave":1,"packages":[
  {"name":"a","issues":[101,103],"risk":"normal","risk_reason":"x","areas":[],"depends_on":[]},
  {"name":"b","issues":[104],"risk":"low","risk_reason":"y","areas":[],"depends_on":["a"]}]}'
plans() { grep -c -- '--key plan-12' "$FAKE/worker.log"; }
# planned <w> <plan json>: the running planner of wave w ended with this plan as its final message
# (a plan whose wave is not w is a mistake in the test: counted as a failure)
planned() {
  [ "$(jq -r .wave <<<"$2")" = "$1" ] || { nfail=$((nfail + 1)); echo "FAIL [$tname] planned $1: the plan is of wave $(jq -r .wave <<<"$2")"; }
  rm -f "$WORKERS_DIR/web-plan-12.lock"; last plan-12 done "$2"
}

# ---------------------------------------------------------------- an invalid plan's fix run (#372, S4)

BADP='{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[101,999],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
GOODP='{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[101],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
# fixenv <name> [config...]: the planner of wave 1 runs; ready 101 and 103 (the epic 90 unless NOEPIC)
fixenv() {
  senv "$1" 0 "${@:2}"
  { [ -n "${NOEPIC:-}" ] || issue 90 epic "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; } | issues
  [ -z "${NOEPIC:-}" ] || echo '[]' > "$FAKE/cps.json"
  dispatch --once
}
fixenv planfix
planned 1 "$BADP"; dispatch --once
ok "plan fix (#372): a first invalid plan → the planner runs again, no needs-you" \
  eq "$(plans) $(grep -c needs-you "$FAKE/gh.log") $(sed -n 's/^plan_fix=//p' "$CANCCU_HOME/steps/12")" "2 0 1"
fx=$(grep -- '--key plan-12' "$FAKE/worker.log" | tail -1)
ok "… its prompt has the rejected plan" grep -qF "Your plan of this wave was rejected: $(jq -c . <<<"$BADP")" <<<"$fx"
ok "… the errors and the fix line" \
  grep -qF 'The errors: issue #999 is unknown (not an open, unblocked ready issue of this step). Fix only these errors; change nothing else.' <<<"$fx"
ok "… the first prompt had none of it" not grep -q 'Fix only these errors' <<<"$(grep -- '--key plan-12' "$FAKE/worker.log" | head -1)"
planned 1 "$BADP"; dispatch --once
ok "plan fix (#372): the fix run's plan invalid too → needs-you on the epic" \
  eq "$(plans) $(grep -c '^issue comment 90 .*the plan of wave 1 is invalid: issue #999 is unknown' "$FAKE/gh.log") $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "2 1 needs-you"
fixenv planfix-ok
planned 1 "$BADP"; dispatch --once; planned 1 "$GOODP"; dispatch --once
ok "plan fix (#372): the fix run's plan valid → the wave runs" \
  eq "$(sed -n 's/^phase=//p;s/^wave=//p' "$CANCCU_HOME/steps/12" | tr '\n' ' ')$(grep -c -- '--name #101 ' "$FAKE/worker.log") $(grep -c needs-you "$FAKE/gh.log")" "running 1 1 0"
fixenv planfix-prose
rm -f "$WORKERS_DIR/web-plan-12.lock"; last plan-12 done "not a plan"; dispatch --once
ok "plan fix (#372): a final message that is not JSON gets the fix run too" \
  eq "$(plans) $(grep -- '--key plan-12' "$FAKE/worker.log" | tail -1 | grep -c 'The errors: not JSON')" "2 1"

# ---------------------------------------------------------------- needs-you with no epic (#372, S3)

NOEPIC=1 fixenv ny-noepic
planned 1 "$BADP"; dispatch --once; planned 1 "$BADP"; dispatch --once
ny=$(awk -F '\t' '$5 == "needs-you"' "$CANCCU_HOME/events")
ok "no epic (#372): the step's needs-you is a feed ask for the product owner" \
  eq "$(cut -f3,4,5,8 <<<"$ny")" "po	ask	needs-you	https://github.com/example-org/web/milestone/12"
ok "… its text names the reason and the command" \
  grep -qE '^step 3 Events: the plan of wave 1 is invalid: .*; no epic or checkpoint to answer on: run canccu-dispatcher plan --project web 12 to plan again$' <<<"$(cut -f9 <<<"$ny")"
dispatch --once
ok "… written once" eq "$(awk -F '\t' '$5 == "needs-you"' "$CANCCU_HOME/events" | wc -l) $(plans)" "1 2"
# #391: a long step title is cut, not the command at the end of the text
(PATH="$fb:$PATH"; . "$root/lib/canccu-common.sh"; step_title() { printf 'T%.0s' {1..150}; }; step_ny_ask 55 "the plan is invalid") >/dev/null 2>&1
long=$(awk -F '\t' '$5 == "needs-you" && $9 ~ /^step TTT/ { print $9 }' "$CANCCU_HOME/events")
ok "step_ny_ask (#391): a 150-character title keeps the text within the 200 feed cap" eq "$(LC_ALL=C; echo $(( ${#long} <= 200 )) )" 1
ok "… and the command whole at its end" grep -qF 'run canccu-dispatcher plan --project web 55 to plan again' <<<"$long"
(PATH="$fb:$PATH"; . "$root/lib/canccu-common.sh"; step_title() { printf 'U%.0s' {1..150}; }; step_ny_ask 56 "the plan of wave 1 is invalid: a package names an unknown issue") >/dev/null 2>&1
long=$(awk -F '\t' '$5 == "needs-you" && $9 ~ /^step UUU/ { print $9 }' "$CANCCU_HOME/events")
ok "step_ny_ask (#391): a long title and a reason over 20 characters stay within 200 bytes" eq "$(LC_ALL=C; echo $(( ${#long} <= 200 )) )" 1
ok "… and the text ends in the command" grep -qF 'to plan again' <<<"${long: -13}"

out=$(PATH="$fb:$PATH" "$root/bin/canccu-dispatcher" plan --project web 12 2>&1); rc=$?
ok "plan (#372): canccu-dispatcher plan frees the step" eq "$rc $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "0 idle"
ok "… it says so" grep -q 'step 3 Events: needs-you cleared (canccu-dispatcher plan); planning again' <<<"$out"
ok "… the ask is settled" grep -qE "	closed	.*	closes $(cut -f2 <<<"$ny"): planning again$" "$CANCCU_HOME/events"
dispatch --once
ok "… and the next pass plans again" eq "$(plans)" 3
out=$(PATH="$fb:$PATH" "$root/bin/canccu-dispatcher" plan --project web 12 2>&1); rc=$?
ok "plan (#372): a step that does not wait for a plan → refused" eq "$rc $(grep -c 'does not wait for a plan (phase planning)' <<<"$out")" "1 1"
out=$(PATH="$fb:$PATH" "$root/bin/canccu-dispatcher" plan --project web 77 2>&1); rc=$?
ok "plan (#372): no such step → refused" eq "$rc $(grep -c 'no step of milestone 77' <<<"$out")" "1 1"
ok "plan (#372): no milestone → the usage" eq "$(PATH="$fb:$PATH" "$root/bin/canccu-dispatcher" plan --project web >/dev/null 2>&1; echo $?)" 2

echo "canccu-steps3 tests: $npass passed, $nfail failed"
(( nfail == 0 ))
