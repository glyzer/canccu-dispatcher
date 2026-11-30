#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-run.sh — bin/canccu-run through its own entry point (#324): a hand resume of a unit
# idle in check loads every helper it calls, and a refused start says its real reason (the
# harness: tests/lib/harness.sh).
. "$(dirname "$0")/lib/harness.sh"

hrun() { PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-run" "$@" > "$E/out" 2>&1; }

# idle in check: red CI after its one rerun, nothing running
env_new run-check
{ issue 5 in-progress; } | issues
pr 50 5 "$HA" red | prs
state 5 phase=check pr=50 branch=5-thing "check_at=$NOW" "ci_rerun=$HA" "started=$((NOW - 3600))"
hrun 5 "fix the red test"; rc=$?
ok "canccu-run on a unit idle in check: exit 0" eq "$rc" 0
ok "… the worker starts with the message" grep -q -- '--name #5 .*web 5 .*The user says: fix the red test' "$FAKE/worker.log"
ok "… no helper is missing (resume_budget, run_mark)" not grep -qE 'command not found|resume_budget|run_mark' "$E/out"
ok "… the unit is at work" eq "$(st 5 phase)" work

# a refused start names its real reason: the cap usage allows, why, and the runs that hold it
env_new run-refused PACE=cap
{ issue 5 in-progress; } | issues
pr 50 5 "$HA" red | prs
state 5 phase=check pr=50 branch=5-thing "check_at=$NOW" "started=$((NOW - 3600))"
jq -n --argjson at "$((NOW - 60))" --argjson wr "$((NOW + 4 * 86400))" \
  '{at: $at, info: {unifiedWindows: {five_hour: {utilization: 0.03, resetsAt: ($at + 3600)}, seven_day: {utilization: 0.6, resetsAt: $wr}}}}' > "$WORKERS_DIR/usage.json"
mkdir -p "$CANCCU_ROOT/projects/tools/workers"
printf 'repo=tools\nkey=9\nkind=worker\npid=%s\nwindow=\nstarted=%s\n' "$$" "$NOW" > "$CANCCU_ROOT/projects/tools/workers/tools-9.lock"
hrun 5 "go on"; rc=$?
ok "a start refused by the pace cap: exit 1, no run" eq "$rc $(grep -c '^--quiet' "$FAKE/worker.log")" "1 0"
ok "… the reason names the cap, why, and the runs that hold it" \
  grep -q 'could not start worker #5: usage allows 1 run(s) at once over all projects (PACE=cap, ahead of the week) and 1 are running: 5-hour 3% · weekly 60%' "$E/out"

# usage_cap unreadable: the refusal says so instead of a usage text that shows low shares
env_new run-badcap
{ issue 5 in-progress; } | issues
pr 50 5 "$HA" red | prs
state 5 phase=check pr=50 branch=5-thing "check_at=$NOW" "started=$((NOW - 3600))"
lib eval 'usage_cap() { echo; }; resume 5 "go on"' > "$E/out" 2>&1
ok "an unreadable usage cap: the start is refused with that reason" \
  eq "$(grep -c 'could not start worker #5: the usage cap could not be read' "$E/out") $(grep -c '^--quiet' "$FAKE/worker.log")" "1 0"

echo "canccu-run tests: $npass passed, $nfail failed"
(( nfail == 0 ))
