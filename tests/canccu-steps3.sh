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

BADP='{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[999],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
GOODP='{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[101],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
# fixenv <name> [config...]: the planner of wave 1 runs; ready 101 and 103 (the epic 90 unless NOEPIC)
fixenv() {
  senv "$1" 0 "${@:2}"
  { [ -n "${NOEPIC:-}" ] || { issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; }; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; } | issues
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
ok "plan fix (#372): the fix run's plan invalid too → needs-you on the checkpoint" \
  eq "$(plans) $(grep -c '^issue comment 95 .*the plan of wave 1 is invalid: issue #999 is unknown' "$FAKE/gh.log") $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "2 1 needs-you"
fixenv planfix-ok
planned 1 "$BADP"; dispatch --once; planned 1 "$GOODP"; dispatch --once
ok "plan fix (#372): the fix run's plan valid → the wave runs" \
  eq "$(sed -n 's/^phase=//p;s/^wave=//p' "$CANCCU_HOME/steps/12" | tr '\n' ' ')$(grep -c -- '--name #101 ' "$FAKE/worker.log") $(grep -c needs-you "$FAKE/gh.log")" "running 1 1 0"
fixenv planfix-prose
rm -f "$WORKERS_DIR/web-plan-12.lock"; last plan-12 done "not a plan"; dispatch --once
ok "plan fix (#372): a final message that is not JSON gets the fix run too" \
  eq "$(plans) $(grep -- '--key plan-12' "$FAKE/worker.log" | tail -1 | grep -c 'The errors: not JSON')" "2 1"

# ---------------------------------------------------------------- a plan naming an issue it was not given (#583)

dlog() { cat "$CANCCU_HOME/dispatch.log"; }
wpkgs() { jq -c '[.packages[] | "\(.name):\(.issues | join(","))>\(.depends_on | join(","))"]' "$CANCCU_HOME/steps/12.plan-2.json"; }
# pk <name> <issues> [depends on, JSON]: a package of a planner's plan
pk() { jq -nc --arg n "$1" --argjson i "[$2]" --argjson d "${3:-[]}" '{name: $n, issues: $i, risk: "low", risk_reason: "x", areas: [], depends_on: $d}'; }
plan2() { printf '{"schema":1,"step":12,"wave":2,"packages":[%s]}' "$(IFS=,; echo "$*")"; }
# oldenv <name>: package "old" of wave 1 (#101) waits on needs-you; the planner of wave 2 runs for 104 and 105
oldenv() {
  senv "$1" 0
  { issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 in-progress,needs-you "" "3 Events"
    issue 104 ready "" "3 Events"; issue 105 ready "" "3 Events"; } | issues
  wave 1 "$(printf '{"schema":1,"step":12,"wave":1,"packages":[%s]}' "$(pk old 101)")"
  state 101 pkg=old step=12 wave=1 members=101 branch=101-x phase=needs-you
  dispatch --once
}
oldenv foreign-pkg
planned 2 "$(plan2 "$(pk d 104)" "$(pk again 101)")"; dispatch --once
ok "foreign issue (#583): the valid package starts, no needs-you, no fix run" \
  eq "$(started 104 && echo y) $(grep -c 'the plan of wave 2 is invalid' <<<"$(dlog)") $(plans)" "y 0 1"
ok "… the extra issue is logged as left out" grep -q 'wave 2: left out of the plan, not in the list the planner was given: #101' <<<"$(dlog)"
ok "… the running package is still carried" eq "$(wpkgs)" '["d:104>","old:101>"]'

oldenv foreign-mixed
planned 2 "$(plan2 "$(pk d 104,101)" "$(pk e 105 '["again"]')" "$(pk again 101)")"; dispatch --once
ok "foreign issue (#583): cut from a mixed package; a dependency on the dropped package moves to the one that holds the issue" \
  eq "$(wpkgs)" '["d:104>","e:105>old","old:101>"]'
ok "… the other package starts, the dependant waits" eq "$(started 104 && echo y) $(started 105 && echo y)" "y "

oldenv foreign-reused
planned 2 "$(plan2 "$(pk d 104 '["old"]')" "$(pk old 101)")"; dispatch --once
ok "foreign issue (#583): the running package listed again under its name is dropped, not a reused name" \
  eq "$(wpkgs) $(grep -c needs-you <<<"$(dlog)")" '["d:104>old","old:101>"] 0'
ok "wave over (#583): the log says why nothing of it started" grep -qF 'wave 2 is over (not started: d waits for old)' <<<"$(dlog)"

oldenv foreign-all
BAD2=$(plan2 "$(pk again 101)")
planned 2 "$BAD2"; dispatch --once
ok "every package foreign (#583): the reason is logged and the planner runs again" \
  eq "$(grep -c 'the plan of wave 2 is invalid: issue #101 is unknown.*the planner fixes it once' <<<"$(dlog)") $(plans)" "1 2"
planned 2 "$BAD2"; dispatch --once
ok "… a second time it is needs-you, and no wave 2 is planned or over" \
  eq "$(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12") $(grep -cE 'wave 2 (planned|is over)' <<<"$(dlog)")" "needs-you 0"

# ---------------------------------------------------------------- needs-you with no epic (#372, S3)

NOEPIC=1 fixenv ny-noepic
planned 1 "$BADP"; dispatch --once; planned 1 "$BADP"; dispatch --once
ny=$(awk -F '\t' '$5 == "needs-you"' "$CANCCU_HOME/events")
ok "no epic (#372): the step's needs-you is a feed ask for the product owner" \
  eq "$(cut -f3,4,5,8 <<<"$ny")" "po	ask	needs-you	https://github.com/example-org/web/milestone/12"
ok "… its text names the reason and the command" \
  grep -qE '^step 3 Events: the plan of wave 1 is invalid: .*; no checkpoint to answer on: run canccu-dispatcher plan --project web 12 to plan again$' <<<"$(cut -f9 <<<"$ny")"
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

# #415: the title gives way before the reason does
(PATH="$fb:$PATH"; . "$root/lib/canccu-common.sh"; step_title() { printf 'V%.0s' {1..150}; }; step_ny_ask 57 "the plan of wave 1 is invalid: unknown issue #4711") >/dev/null 2>&1
long=$(awk -F '\t' '$5 == "needs-you" && $9 ~ /^step VVV/ { print $9 }' "$CANCCU_HOME/events")
ok "step_ny_ask (#415): a long title leaves the reason and its issue number" grep -qF ': the plan of wave 1 is invalid: unknown issue #4711; no checkpoint' <<<"$long"
ok "… and the command, within 200 bytes" eq "$(LC_ALL=C; echo $(( ${#long} <= 200 )))${long: -13}" "1to plan again"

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

# ---------------------------------------------------------------- a stop with no epic or checkpoint (#401)

status() { PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" COLUMNS=200 "$root/bin/canccu-status" 2>&1; }
# ny_lines: what canccu-status lists under "needs you:"
ny_lines() { status | awk '/^needs you:/ { f = 1; next } /^[^ ]/ { f = 0 } f'; }
asks() { awk -F '\t' -v k="$1" '$4 == "ask" && $5 == k' "$CANCCU_HOME/events" 2>/dev/null; }
# done_step <name>: step 12 was done and tagged, has no epic or checkpoint, and #101 joined it
done_step() {
  senv "$1" 1 "STEP_TAG='step-{n}'"
  echo '[]' > "$FAKE/cps.json"; issue 101 ready "" "3 Events" | issues
  echo "step-3 step-12" > "$FAKE/tags"
  mkdir -p "$CANCCU_HOME/steps"; printf 'phase=done\ndone_at=%s\ntitle=3 Events\n' "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
}

done_step stop-noissue
dispatch --once
ny=$(asks needs-you)
ok "stop, no issue (#401): one feed ask for the product owner, with the reason" \
  eq "$(cut -f3,8,9 <<<"$ny")" "po	https://github.com/example-org/web/milestone/12	step 3 Events stopped: use a new milestone: the step was done and is tagged, and has new open work: #101"
dispatch --once
ok "… written once" eq "$(asks needs-you | wc -l)" 1
ok "… canccu-status lists it under needs you, with the reason" \
  grep -q '^  step 3 Events · use a new milestone: the step was done and is tagged, and has new open work: #101' <<<"$(ny_lines)"
echo -n | issues
dispatch --once
ok "… the stop resolved: the ask is settled" \
  grep -qE "	closed	.*	closes $(cut -f2 <<<"$ny"): the stop is resolved$" "$CANCCU_HOME/events"
ok "… and the status line is gone" not grep -q '3 Events' <<<"$(ny_lines)"

# #415: a long title never costs the stop's reason its issue number
LT=$(printf 'W%.0s' {1..250})
done_step stop-long
{ ms 12 "$LT" 0; } | jq -s . > "$FAKE/ms.json"; issue 101 ready "" "$LT" | issues
dispatch --once
t=$(asks needs-you | cut -f9)
ok "stop ask (#415): a long title, the reason and #101 survive within 200" \
  eq "$(grep -c 'stopped: use a new milestone: the step was done and is tagged, and has new open work: #101$' <<<"$t") $(LC_ALL=C; echo $(( ${#t} <= 200 )))" "1 1"

# the room is in bytes: a title of multi-byte characters must be cut in bytes too
LT="3 Gate — stop — $(printf 'é%.0s' {1..190})"
done_step stop-utf8
{ ms 12 "$LT" 0; } | jq -s . > "$FAKE/ms.json"; issue 101 ready "" "$LT" | issues
LC_ALL=C.UTF-8 dispatch --once
t=$(asks needs-you | cut -f9)
ok "stop ask (#415): a non-ASCII long title leaves the reason and #101" \
  eq "$(grep -c 'stopped: use a new milestone: the step was done and is tagged, and has new open work: #101$' <<<"$t") $(LC_ALL=C; echo $(( ${#t} <= 200 )))" "1 1"
ok "… and no character is split" iconv -f UTF-8 -t UTF-8 -o /dev/null <<<"$t"

# a step stopped before the dispatcher had this ask gets it on the next pass
done_step stop-noissue-old
printf 'phase=needs-you\nny_kind=stop\nny_from=done\nny_reason=use a new milestone: the step was done and is tagged, and has new open work: #101\ndone_at=%s\ntitle=3 Events\n' "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
dispatch --once
ok "stop, no issue (#401): a step already stopped gets its ask" eq "$(asks needs-you | wc -l)" 1

# with a checkpoint nothing changes
done_step stop-withissue
cpi 95 OPEN "3 Events" | jq -s . > "$FAKE/cps.json"
{ issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; } | issues
dispatch --once
ok "stop with a checkpoint (#401): no step ask, no step line under needs you" \
  eq "$(asks needs-you | wc -l) $(ny_lines | grep -c '^  step ')" "0 0"

# any other step needs-you with no issue: a wait on a later step's issue, the plan, the budget
senv xblock-noissue 0
echo '[]' > "$FAKE/cps.json"
{ ms 12 "3 Events" 0; ms 13 "4 More" 0; } | jq -s . > "$FAKE/ms.json"
{ issue 101 ready "" "3 Events"; issue 105 ready "" "4 More"; } | issues
json dep101.json '[{"number": 105, "state": "open"}]'; route 'api repos/example-org/web/issues/101/dependencies/blocked_by' dep101.json
dispatch --once; dispatch --once
ny=$(asks needs-you)
ok "cross-step wait, no issue (#401): one feed ask with the pair" \
  eq "$(cut -f3,9 <<<"$ny")" "po	step 3 Events waits on #105 in step 4 More (it blocks #101)"
ok "… canccu-status lists it" grep -q '^  step 3 Events · waits on #105 (it blocks #101)' <<<"$(ny_lines)"
sed -i '/issues\/101\/dependencies/d' "$FAKE/routes"
dispatch --once
ok "… resolved: the ask is settled" grep -qE "	closed	.*	closes $(cut -f2 <<<"$ny"): " "$CANCCU_HOME/events"

# #415: two long titles share the room; both issue numbers survive
senv xblock-long 0
echo '[]' > "$FAKE/cps.json"
A="3 $(printf 'A%.0s' {1..150})" B="4 $(printf 'B%.0s' {1..150})"
{ ms 12 "$A" 0; ms 13 "$B" 0; } | jq -s . > "$FAKE/ms.json"
{ issue 101 ready "" "$A"; issue 105 ready "" "$B"; } | issues
json dep101.json '[{"number": 105, "state": "open"}]'; route 'api repos/example-org/web/issues/101/dependencies/blocked_by' dep101.json
dispatch --once
t=$(asks needs-you | cut -f9)
ok "cross-step ask (#415): long titles, both numbers survive within 200" \
  eq "$(grep -cE '^step 3 A{20,}… waits on #105 in step 4 B{20,}… \(it blocks #101\)$' <<<"$t") $(LC_ALL=C; echo $(( ${#t} <= 200 )))" "1 1"

senv plan-noissue 0
echo '[]' > "$FAKE/cps.json"; issue 101 ready "" "3 Events" | issues
mkdir -p "$CANCCU_HOME/steps"; printf 'phase=needs-you\nny_kind=\nny_reason=the plan is invalid\nbudget_ny=1\ntitle=3 Events\n' > "$CANCCU_HOME/steps/12"
out=$(ny_lines)
ok "plan needs-you, no issue (#401): canccu-status lists it" grep -q '^  step 3 Events · the plan is invalid' <<<"$out"
ok "budget hold, no issue (#401): canccu-status lists it" grep -q '^  step 3 Events · reached STEP_BUDGET' <<<"$out"

echo "canccu-steps3 tests: $npass passed, $nfail failed"
(( nfail == 0 ))
