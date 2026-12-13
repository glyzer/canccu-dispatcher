#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-cirerun.sh — the rerun of a red head's workflow: its waits are bounded and logged
# once, only a GitHub Actions job URL gives a job id, and a known flaky check never spends a fix run
# (the harness: tests/lib/harness.sh).
. "$(dirname "$0")/lib/harness.sh"

wt5() { mkdir -p "$WORKERS_DIR/worktrees/web/issue-5" && touch "$WORKERS_DIR/worktrees/web/issue-5/.git"; }
rrenv() {   # rrenv <name>: issue 5 is in check; PR 50 has red CI (job 77 of run 700), main is in
  env_new "$@"
  { issue 5 in-progress; } | issues
  pr 50 5 $HA red | jq '.statusCheckRollup[0].detailsUrl = "https://github.com/example-org/web/actions/runs/700/job/77"' | prs
  state 5 phase=check pr=50 "check_at=$NOW"
  wt5; echo 5-thing > "$FAKE/branch"; echo 0 > "$FAKE/behind"
  printf 'test\tRun tests\t2030-11-05T10:00:00Z FAIL tests/a.sh: expected 2, got 3\n' > "$FAKE/joblog"
  route 'run view --job 77 *' joblog
  json ok.json '{}'; route 'run rerun *' ok.json
}

# GitHub keeps refusing the rerun as "already running": a wait of at most 10 minutes, logged once
rrenv refused-bounded; : > "$FAKE/routes"; route 'run rerun *' RERUN_REFUSED
dispatch --once; dispatch --once
ok "a refused rerun is logged once over two passes (warn_once)" \
  eq "$(grep -c 'rerun of run 700 refused (still running)' "$CANCCU_HOME/dispatch.log")" 1
ok "… waiting: no needs-you, no fix run" eq "$(grep -c needs-you "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log")" "0 0"
echo "ci_wait_at=$HA:$((NOW - 700))" >> "$CANCCU_HOME/state/5"
dispatch --once
ok "refused for more than 10 minutes → needs-you naming the check, no fix run" \
  eq "$(grep -c 'CI is red on PR #50; its failed jobs could not be rerun for 10 minutes: run 700 (test)' "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log")" "1 0"

# a job of the same run still running: the wait is bounded by CI_WAIT_MIN from check_at, not by 10 minutes
rrenv busy-bounded
pr 50 5 $HA red | jq '.statusCheckRollup[0].detailsUrl = "https://github.com/example-org/web/actions/runs/700/job/77"
  | .statusCheckRollup += [{name: "lint", status: "IN_PROGRESS", conclusion: "", detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/78"}]' | prs
state 5 phase=check pr=50 "check_at=$((NOW - 660))"
dispatch --once
ok "a job still running after 11 minutes keeps waiting: no needs-you, no fix run, no rerun" \
  eq "$(grep -c needs-you "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log") $(grep -c '^run rerun' "$FAKE/gh.log")" "0 0 0"
state 5 phase=check pr=50 "check_at=$((NOW - 91 * 60))"
dispatch --once
ok "… still running after 90 minutes → needs-you, no fix run" \
  eq "$(grep -c "still has jobs running after 90 min" "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log")" "1 0"
ok "… needs-you clears ci_wait_at" eq "[$(st 5 ci_wait_at)]" "[]"

# a refused rerun parks after 600 s; the needs-you lifted on the same head does not park again at once
rrenv refused-lifted; : > "$FAKE/routes"; route 'run rerun *' RERUN_REFUSED
echo "ci_wait_at=$HA:$((NOW - 700))" >> "$CANCCU_HOME/state/5"
dispatch --once
ok "a refused rerun → needs-you after 600 s" eq "$(grep -c 'could not be rerun for 10 minutes' "$FAKE/gh.log")" 1
state 5 phase=check pr=50 "check_at=$NOW"
dispatch --once
ok "… lifted on the same head: it waits again, no second needs-you" \
  eq "$(grep -c 'could not be rerun for 10 minutes' "$FAKE/gh.log") $(st 5 phase)" "1 check"

# only /actions/runs/<id>/job/<id> is a job id: another CI's URL with /job/<n> is no Actions job
ok "ci_failed: a check URL that only contains /job/<n> has no run and no job id" \
  eq "$(lib eval 'PRS=$(jq -n "[{number: 50, statusCheckRollup: [{name: \"ext\", status: \"COMPLETED\", conclusion: \"FAILURE\", detailsUrl: \"https://ci.example.com/job/99\"}]}]"); ci_failed 50')" "$(printf '\text\tFAILURE\t')"

# a cancelled check whose cancel was not its time limit (a hand cancel, or an annotation lookup that
# fails) stays "CI (cancelled)" and is rerun like a failed one; a failed lookup is not cached
cancelled() {   # cancelled <name> [lookup fail]
  rrenv "$1"
  pr 50 5 $HA red | jq '.statusCheckRollup = [{name: "CI", status: "COMPLETED", conclusion: "CANCELLED", completedAt: "2030-11-05T10:12:00Z",
    detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/77"}]' | prs
  if [ "${2:-}" = fail ]; then route 'fail:api repos/example-org/web/check-runs/77/annotations' x
  else json ann.json '[{"message": "The run was canceled by octo."}]'; route 'api repos/example-org/web/check-runs/77/annotations*' ann.json; fi
}
cancelled cancel-lookup-fails fail
dispatch --once
ok "a cancelled check, its annotation lookup failing → rerun, named as cancelled" \
  eq "$(grep -c '^run rerun 700 ' "$FAKE/gh.log") $(grep -c 'CI red on .* (CI (cancelled)); whole workflow rerun' "$CANCCU_HOME/dispatch.log")" "1 1"
ok "… the fix run says nothing of a time limit" not grep -q 'time limit' "$FAKE/worker.log"
cancelled cancel-by-hand
dispatch --once
ok "a hand cancel (an annotation without the time limit) → rerun, named as cancelled" \
  eq "$(grep -c '^run rerun 700 ' "$FAKE/gh.log") $(grep -c 'CI red on .* (CI (cancelled)); whole workflow rerun' "$CANCCU_HOME/dispatch.log")" "1 1"
ok "… the result is false, kept for the job" \
  eq "$(lib eval 'PRS='"'"'[{"number": 50, "statusCheckRollup": [{"name": "CI", "status": "COMPLETED", "conclusion": "CANCELLED", "detailsUrl": "https://github.com/example-org/web/actions/runs/700/job/77"}]}]'"'"'; ci_timeouts_load 50; echo "${CI_TIMEDOUT[77]:-unset}"')" false

# ---------------------------------------------------------------- a red that is not the PR's (#369)

# reredenv <name>: rrenv after its first rerun: that rerun ended red too (ci_rerun_at 700 s ago), and
# main's head has a green check named test
reredenv() {
  rrenv "$1"
  state 5 phase=check pr=50 "check_at=$NOW" "ci_rerun=$HA" "ci_rerun_at=$((NOW - 700))"
  json main.json '{"check_runs": [{"name": "test", "status": "completed", "conclusion": "success", "completed_at": "2030-11-05T09:00:00Z"}]}'
  route 'api repos/example-org/web/commits/main/check-runs*' main.json
}
second() {   # second <name> <reason in the log>: one second rerun of run 700, logged, no fix run
  ok "$1 → a second rerun of the whole workflow" eq "$(grep -c '^run rerun 700 ' "$FAKE/gh.log")" 1
  ok "… no fix run" eq "$(wc -l < "$FAKE/worker.log")" 0
  ok "… logged" grep -qF "#5 PR #50: CI red on ${HA:0:7} looks like no fault of the PR ($2" "$CANCCU_HOME/dispatch.log"
  ok "… saying it reruns first" grep -qF "rerun again before any fix run" "$CANCCU_HOME/dispatch.log"
  ok "… kept for the head" eq "$(st 5 ci_rerun2)" "$HA"
}
reredenv second-infra
printf 'test\tRun tests\t2030-11-05T10:00:00Z Error: toomanyrequests: rate limit reached\n' > "$FAKE/joblog"
dispatch --once
second "an infra failure" "infra: "
echo "ci_rerun_at=$((NOW - 700))" >> "$CANCCU_HOME/state/5"
dispatch --once
ok "… the second rerun red too → the fix run, as before; no third rerun" \
  eq "$(wc -l < "$FAKE/worker.log") $(grep -c '^run rerun' "$FAKE/gh.log")" "1 1"

reredenv second-timedout
pr 50 5 $HA red | jq '.statusCheckRollup = [{name: "test", status: "COMPLETED", conclusion: "CANCELLED", completedAt: "2030-11-05T10:12:00Z",
  detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/77"}]' | prs
json ann.json '[{"message": "The job running on runner x has exceeded the maximum execution time of 20 minutes."}]'
route 'api repos/example-org/web/check-runs/77/annotations*' ann.json
dispatch --once
second "a TIMED_OUT-only red" "every failed job timed out or was cancelled"

reredenv second-main-red
json main.json '{"check_runs": [{"name": "test", "status": "completed", "conclusion": "success", "completed_at": "2030-11-05T08:00:00Z"},
  {"name": "test", "status": "completed", "conclusion": "failure", "completed_at": "2030-11-05T09:00:00Z"}]}'
dispatch --once
second "the same job red on main" "test is red on main too"

reredenv own-failure
dispatch --once
ok "a failure of the PR's own → the fix run, no second rerun" \
  eq "$(wc -l < "$FAKE/worker.log") $(grep -c '^run rerun' "$FAKE/gh.log") [$(st 5 ci_rerun2)]" "1 0 []"

# ---------------------------------------------------------------- a refused rerun of a run in progress (#369)

rrenv refused-running; : > "$FAKE/routes"; route 'run rerun *' RERUN_REFUSED
json run700.json '{"status": "in_progress"}'; route 'run view 700 *' run700.json
echo "ci_wait_at=$HA:$((NOW - 700))" >> "$CANCCU_HOME/state/5"
dispatch --once
ok "refused as already running, the run in progress → it waits past 600 s: no needs-you, no fix run" \
  eq "$(grep -c needs-you "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log")" "0 0"
ok "… logged as waiting on the run" grep -qF '#5 PR #50: CI red; run 700 still has jobs running: the rerun waits for them' "$CANCCU_HOME/dispatch.log"
state 5 phase=check pr=50 "check_at=$((NOW - 91 * 60))" "ci_wait_at=$HA:$((NOW - 700))"
dispatch --once
ok "… still running after CI_WAIT_MIN → needs-you" eq "$(grep -c 'still has jobs running after 90 min' "$FAKE/gh.log")" 1

# ---------------------------------------------------------------- the whole workflow, and known flaky checks (#560)

# flenv <name> [config...]: rrenv with checks test and lint red in run 700
flenv() {
  rrenv "$@"
  redboth 2030-11-05T10:00:00Z
}
redboth() {   # redboth <completedAt>: test and lint of run 700 ended red then
  pr 50 5 $HA red | jq --arg t "$1" '.statusCheckRollup = [("test", "lint") | {name: ., status: "COMPLETED", conclusion: "FAILURE", completedAt: $t,
    detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/77"}]' | prs
}
reruns() { grep -c '^run rerun' "$FAKE/gh.log"; }
later() { echo "ci_rerun_at=$((NOW - 700))" >> "$CANCCU_HOME/state/5"; }
flakes() { cut -f2- "$CANCCU_HOME/flakes.log" 2>/dev/null | tr '\t\n' ' ;'; }
seed() {   # seed <check> <days ago>...: flakes.log lines of rerun-green heads
  local c=$1 d; shift
  for d; do printf '%s\t9\t%s\t%s\trerun-green\n' "$((NOW - d * 86400))" "$HB" "$c" >> "$CANCCU_HOME/flakes.log"; done
}

flenv whole
dispatch --once; dispatch --once
ok "the rerun is of the whole workflow (no --failed), once per head" \
  eq "$(grep '^run rerun' "$FAKE/gh.log")" "run rerun 700 -R example-org/web"
ok "… logged so" grep -qF "#5 PR #50: CI red on ${HA:0:7} (lint, test); whole workflow rerun once before any fix run" "$CANCCU_HOME/dispatch.log"
pr 50 5 $HA green | prs
dispatch --once; dispatch --once
ok "green after the rerun → flakes.log gets one line per formerly red check, once" \
  eq "$(flakes)" "50 $HA lint rerun-green;50 $HA test rerun-green;"
ok "… each with its time" eq "$(cut -f1 "$CANCCU_HOME/flakes.log" | sort -u)" "$NOW"

flenv green-without-rerun
pr 50 5 $HA green | prs
dispatch --once
ok "a green head nothing was rerun on records no flake" eq "$(flakes)" ""

flenv known-setting "CI_FLAKY_CHECKS='^(test|lint)\$'"
dispatch --once; later
dispatch --once
ok "all red checks known by CI_FLAKY_CHECKS → a second whole rerun, no fix run" \
  eq "$(reruns) $(grep -c -- --failed "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log") $(st 5 ci_rerun2)" "2 0 0 $HA"
ok "… logged" grep -qF "#5 PR #50: CI red on ${HA:0:7}: every failed check is a known flaky one (lint, test); rerun again, no fix run" "$CANCCU_HOME/dispatch.log"
later
dispatch --once
ok "… still red → needs-you naming them, no fix run, no third rerun" \
  eq "$(grep -c 'known flaky check(s) lint, test still red after two whole reruns' "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log") $(reruns) $(st 5 phase)" "1 0 2 needs-you"
ok "… and no FIX_ATTEMPTS counted" eq "[$(st 5 fixes)]" "[]"

flenv known-history
seed test 1 13; seed lint 2 3
dispatch --once; later; dispatch --once
ok "2 lines in 14 days per check → known: the second rerun" eq "$(reruns) $(wc -l < "$FAKE/worker.log")" "2 0"
later; dispatch --once
ok "… then needs-you, no fix run" eq "$(st 5 phase) $(wc -l < "$FAKE/worker.log")" "needs-you 0"

# one line, or a line older than 14 days, is not enough, and one unknown check beside a known one
# leaves the head unknown
flenv unknown
seed test 1 2; seed lint 1 15
dispatch --once; later; dispatch --once
ok "an unknown red check after the rerun → the fix run, as before; no second rerun" \
  eq "$(reruns) $(grep -c 'CI is red on PR #50' "$FAKE/worker.log") [$(st 5 ci_rerun2)]" "1 1 []"

# the second rerun's green records the checks of both rounds, each once
flenv second-green CI_FLAKY_CHECKS='lint'
seed test 1 2
dispatch --once; later
pr 50 5 $HA red | jq '.statusCheckRollup = [{name: "lint", status: "COMPLETED", conclusion: "FAILURE", completedAt: "2030-11-05T10:00:00Z",
  detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/77"}]' | prs
dispatch --once
pr 50 5 $HA green | prs
dispatch --once
ok "green after the second rerun → a line for each check red before either" \
  eq "$(grep -c "$HA.test.rerun-green" "$CANCCU_HOME/flakes.log") $(grep -c "$HA.lint.rerun-green" "$CANCCU_HOME/flakes.log")" "1 1"

# a known flaky check failed while another job of the run still runs: judged once the run ended
flenv known-busy CI_FLAKY_CHECKS='^test$'
dispatch --once; later
pr 50 5 $HA red | jq '.statusCheckRollup = [{name: "test", status: "COMPLETED", conclusion: "FAILURE", completedAt: "2030-11-05T10:00:00Z",
  detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/77"},
  {name: "lint", status: "IN_PROGRESS", conclusion: "", detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/78"}]' | prs
dispatch --once
ok "a job still running → no verdict on the head yet: no needs-you, no second rerun spent" \
  eq "$(reruns) $(grep -c needs-you "$FAKE/gh.log") [$(st 5 ci_rerun2)]" "1 0 []"

echo "canccu-cirerun tests: $npass passed, $nfail failed"
(( nfail == 0 ))
