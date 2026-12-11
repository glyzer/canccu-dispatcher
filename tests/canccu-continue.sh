#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-continue.sh — a worker that stops at its turn or time budget while it makes progress
# continues on its own (#127): up to CONTINUE_MAX runs, within the unit's USD budget; needs-you
# only without progress or once those are used up. A resume after the usage limit gets the rest of
# the unit's work budget.
. "$(dirname "$0")/lib/harness.sh"

# cenv <name> <state...>: issue 5 at work on PR 50 (head HB); its run (12 turns, $1.00, 3 min) has
# ended with the given exit status, its handoff its last message
cenv() {
  env_new "$1"
  { issue 5 in-progress; } | issues
  pr 50 5 "$HB" | prs
  state 5 phase=work "started=$NOW" pr=50 branch=5-thing "${@:2}"
}
wlast() { grep -- '--name #5 ' "$FAKE/worker.log" | tail -1; }
runs() { grep -c -- '--name #5 ' "$FAKE/worker.log"; }

# ---------------------------------------------------------------- progress: it continues

cenv cont-turns run_head="$HA"
last 5 'stopped: turn budget 250' $'Done: the parser. Left: the docs.'
dispatch --once
ok "a turn-budget stop with a new head on its PR: no needs-you" eq "$(grep -c 'needs-you' "$FAKE/gh.log") $(st 5 phase)" "0 work"
ok "… a continuation run starts at once" eq "$(runs)" 1
ok "… with fresh turns and minutes and the USD the unit has left" grep -qE ' turns=250 cost=79(\.0+)? min=150$' <<<"$(wlast)"
ok "… a fresh session with the run's handoff" eq "$(grep -c -- '--fresh' <<<"$(wlast)") $(grep -cF 'Left: the docs.' <<<"$(wlast)")" "1 1"
ok "… it is told which continuation it is and to push as it goes" \
  eq "$(grep -cF 'continuation 1 of 3' <<<"$(wlast)") $(grep -cF 'push at least every 30 turns' <<<"$(wlast)")" "1 1"
ok "… counted, and the PR's head kept for the next stop" eq "$(st 5 cont) $(st 5 run_head)" "1 $HB"
ok "… what it used is summed: turns, USD, seconds" eq "$(st 5 used)" "12 1.00 180"
ok "… logged" grep -qF "#5 stopped at its turn budget with progress (PR #50 at ${HB:0:7}); continuation 1 of 3" "$CANCCU_HOME/dispatch.log"

cenv cont-time run_head="$HA"
last 5 'stopped: time budget 150m' 'Left: tests.'
dispatch --once
ok "a time-budget stop with progress continues too" eq "$(runs) $(st 5 cont)" "1 1"

cenv cont-ready run_head="$HB" run_draft=true
last 5 'stopped: turn budget 250' 'Left: tests.'
dispatch --once
ok "the PR moved from draft to ready: progress" eq "$(runs) $(st 5 cont)" "1 1"

cenv cont-held run_head="$HA"
touch "$CANCCU_HOME/paused"
last 5 'stopped: turn budget 250' 'Left: tests.'
dispatch --once
ok "paused: the continuation waits" eq "$(runs) $(st 5 phase) $(grep -c 'needs-you' "$FAKE/gh.log")" "0 continue 0"
rm -f "$CANCCU_HOME/paused"
dispatch --once
ok "… and starts once the pause ends" eq "$(runs) $(st 5 phase) $(st 5 cont)" "1 work 1"

cenv cont-spend run_head="$HB" cont=2
printf '%s\tweb\t5\t1.00\tbuild\n' "$((NOW + 30))" > "$WORKERS_DIR/spend.log"
last 5 done 'PR ready.'
dispatch --once
ok "the spend log marks a continuation's run" grep -qP '[\t,]cont=2(,|$)' "$WORKERS_DIR/spend.log"
ok "… a run that finished ends the chain" eq "$(st 5 cont)" ""

# ---------------------------------------------------------------- no progress, or nothing left

cenv cont-none run_head="$HB"
last 5 'stopped: turn budget 250' 'Left: everything.'
dispatch --once
ok "no new head: needs-you, saying so" \
  grep -qF '#5 needs-you: the worker stopped: turn budget 250, with no new pushed commits on PR #50' "$CANCCU_HOME/dispatch.log"
ok "… no continuation" eq "$(runs)" 0

cenv cont-nopr
echo '[]' > "$FAKE/prs.json"
last 5 'stopped: turn budget 250' 'Left: everything.'
dispatch --once
ok "no PR at all: needs-you" eq "$(runs) $(st 5 phase)" "0 needs-you"

# a branch pushed but no PR yet (#442): the branch moving on origin is progress too
cenv cont-nopr-moved run_branch_head=aaa111
echo '[]' > "$FAKE/prs.json"; echo bbb222 > "$FAKE/remote-head"
last 5 'stopped: time budget 300m' 'Left: the PR.'
dispatch --once
ok "no PR, but its branch moved on origin: continues, not needs-you" eq "$(runs) $(st 5 cont) $(st 5 run_branch_head)" "1 1 bbb222"
ok "… told to open the PR before anything else" grep -qF 'open the PR (draft is fine) before anything else' <<<"$(wlast)"

cenv cont-nopr-still run_branch_head=bbb222
echo '[]' > "$FAKE/prs.json"; echo bbb222 > "$FAKE/remote-head"
last 5 'stopped: time budget 300m' 'Left: the PR.'
dispatch --once
ok "no PR and the branch did not move: needs-you" eq "$(runs) $(st 5 phase)" "0 needs-you"

# an unknown start head is no progress (#442): a unit in flight across the upgrade (a PR, no
# run_branch_head, its head unchanged), and a no-PR unit whose start lookup failed
cenv cont-pr-nobh run_head="$HB"
echo "$HB" > "$FAKE/remote-head"
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "a PR with an unchanged head and no run_branch_head: needs-you, as before" eq "$(runs) $(st 5 phase)" "0 needs-you"

cenv cont-nopr-unknown
echo '[]' > "$FAKE/prs.json"; echo bbb222 > "$FAKE/remote-head"
last 5 'stopped: time budget 300m' 'Left: the PR.'
dispatch --once
ok "no PR and an unknown start head: needs-you" eq "$(runs) $(st 5 phase)" "0 needs-you"

cenv cont-nopr-unpushed run_branch_head=none
echo '[]' > "$FAKE/prs.json"; echo bbb222 > "$FAKE/remote-head"
last 5 'stopped: time budget 300m' 'Left: the PR.'
dispatch --once
ok "no PR, not pushed at the start and pushed since: continues" eq "$(runs) $(st 5 cont)" "1 1"

# an ls-remote that fails at the stop of a unit with no PR: the commits are unknown, not absent
cenv cont-nopr-lsfail run_branch_head=bbb222
echo '[]' > "$FAKE/prs.json"; touch "$FAKE/ls-remote-fail"
last 5 'stopped: time budget 300m' 'Left: the PR.'
dispatch --once
ok "no PR and a failed ls-remote at the stop: needs-you, saying the pushed commits are unknown" \
  grep -qF '#5 needs-you: the worker stopped: time budget 300m, with no PR and pushed commits unknown (ls-remote failed)' "$CANCCU_HOME/dispatch.log"
ok "… not that there are no new ones" eq "$(grep -c 'no new pushed commits' "$CANCCU_HOME/dispatch.log")" 0
cenv cont-nopr-empty; echo '[]' > "$FAKE/prs.json"; echo bbb222 > "$FAKE/remote-head"
last 5 'stopped: time budget 300m' 'x'
dispatch --once
ok "no PR, an empty run_branch_head and a remote head present: needs-you, the commits reported as not new" \
  eq "$(grep -c 'with no PR and no new pushed commits' "$CANCCU_HOME/dispatch.log")" 1

# run_mark: a unit with a PR is judged by the PR, so its branch is not read; one without is
cenv cont-mark
: > "$FAKE/git.log"; echo bbb222 > "$FAKE/remote-head"
lib eval 'fetch; run_mark 5'
ok "run_mark: a unit with a PR: no ls-remote, no branch head kept" eq "$(grep -c 'ls-remote' "$FAKE/git.log") [$(st 5 run_branch_head)] $(st 5 run_head)" "0 [] $HB"
echo '[]' > "$FAKE/prs.json"; : > "$FAKE/git.log"
lib eval 'fetch; run_mark 5'
ok "… a unit with no PR: its branch head is read and kept" eq "$(grep -c 'ls-remote' "$FAKE/git.log") $(st 5 run_branch_head)" "1 bbb222"

# the continuation of a single issue says when the PR is ready; a package's task already does
cenv cont-ready-line run_head="$HA"
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "a single issue's continuation: mark the PR ready when done" eq "$(grep -cF 'Mark the PR ready when done.' <<<"$(wlast)")" 1
cenv cont-ready-handoff run_head="$HA"
last 5 'stopped: turn budget 250' 'Left: docs; then mark the PR ready.'
dispatch --once
ok "… a handoff that says 'mark the PR ready' does not drop the line" eq "$(grep -cF 'Mark the PR ready when done.' <<<"$(wlast)")" 1
cenv cont-ready-pkg run_head="$HA" pkg=a members=5
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "… a package's: not added (its task says it)" eq "$(grep -cF 'Mark the PR ready when done.' <<<"$(wlast)")" 0

cenv cont-pr-then run_head="$HA"
echo aaa111 > "$FAKE/remote-head"
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "a PR exists: the extra line is not given" eq "$(runs) $(grep -cF 'open the PR' <<<"$(wlast)")" "1 0"

state 5 pkg=a members=5 risk=normal 'risk_reason=plain code'
ok "a package's prompt: a draft PR after the first pushed task" grep -qF 'open a draft PR right after your first pushed task' <<<"$(lib package_prompt 5)"

cenv cont-cap run_head="$HA" cont=3
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "CONTINUE_MAX continuations used: needs-you, saying so" \
  grep -qF '#5 needs-you: the worker stopped: turn budget 250; its 3 continuations (CONTINUE_MAX) are used' "$CANCCU_HOME/dispatch.log"

cenv cont-usd run_head="$HA" "used=400 79.50 9000"
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "the unit's USD budget used up: needs-you, saying so" \
  grep -qF '#5 needs-you: the worker stopped: turn budget 250; the work budget of $80 is used ($80.50)' "$CANCCU_HOME/dispatch.log"

cenv cont-cost run_head="$HA"
last 5 'stopped: cost budget $80' 'Left: docs.'
dispatch --once
ok "a cost-budget stop: needs-you as before" eq "$(runs) $(st 5 phase)" "0 needs-you"

cenv cont-off run_head="$HA"
echo CONTINUE_MAX=0 >> "$CANCCU_HOME/config"
last 5 'stopped: turn budget 250' 'Left: docs.'
dispatch --once
ok "CONTINUE_MAX=0: needs-you at once" eq "$(runs) $(st 5 phase)" "0 needs-you"

cenv used-garbled "used=12 1.00 180"
echo 'a header of another shape' > "$WORKERS_DIR/web-5.last"
lib used_add 5
ok "a report header of another shape: what the unit used so far is kept" eq "$(st 5 used)" "12 1.00 180"

cenv used-stale "used=12 1.00 180"
last 5 'done' 'an older run'; touch -d "@$((NOW - 3600))" "$WORKERS_DIR/web-5.last"
dispatch --once
ok "a run that left no report of its own (an older .last): its turns and USD are not counted again" eq "$(st 5 used)" "12 1.00 180"

# ---------------------------------------------------------------- the usage-limit resume

cenv limited-left "used=30 10 600"
state 5 phase=limited pr=50 branch=5-thing "used=30 10 600" "started=$NOW"
dispatch --once
ok "a resume after the usage limit gets the rest of the work budget, not BUDGET_RESUME" \
  grep -qE ' turns=220 cost=70(\.0+)? min=140$' <<<"$(wlast)"

cenv limited-spent
state 5 phase=limited pr=50 branch=5-thing "used=250 79 9000" "started=$NOW"
dispatch --once
ok "… never less than BUDGET_RESUME" grep -qE ' turns=80 cost=20(\.0+)? min=45$' <<<"$(wlast)"

# ---------------------------------------------------------------- a cut-off follow-up keeps its task (E3, E6)

# tenv <name>: cenv with the fix model set; a needs-work follow-up started, its task saved
tenv() {
  env_new "$1" FIX_MODEL=claude-sonnet-5-5 FIX_EFFORT=medium MODEL=claude-opus-5-5
  { issue 5 in-progress; } | issues
  pr 50 5 "$HB" | prs
  state 5 phase=work "started=$NOW" pr=50 branch=5-thing
  lib eval 'resume 5 "Rename parse to read_all, as the user asked." needs-work' > /dev/null
  : > "$FAKE/worker.log"; rm -f "$WORKERS_DIR/web-5.lock"
}
tfile="handoffs/5.task"
model() { grep -oE -- '^--quiet --model [^ ]+' "$FAKE/worker.log" | awk '{ print $3 }' | tail -1; }
effort() { sed -n 's/^WORKER_EFFORT=//p' "$FAKE/worker.envdump" | tail -1; }
rtype() { sed -n 's/^WORKER_RUN_TYPE=//p' "$FAKE/worker.envdump" | tail -1; }
tenv task-saved
ok "a needs-work follow-up's task is saved beside the handoff, its kind on the first line" \
  eq "$(head -1 "$CANCCU_HOME/$tfile") $(grep -c 'Rename parse to read_all' "$CANCCU_HOME/$tfile")" "kind: needs-work 1"
state 5 phase=limited
dispatch --once
ok "cut off by the usage limit with no handoff: the resume carries the task" \
  grep -qF 'The task of the run that was cut off: Rename parse to read_all, as the user asked.' <<<"$(wlast)"
ok "… on the fix model, effort and run type of its kind (needs-work)" eq "$(model) $(effort) $(rtype)" "claude-sonnet-5-5 medium fix"
ok "… the task kept until a run is done" test -e "$CANCCU_HOME/$tfile"
state 5 phase=work "started=$NOW"; rm -f "$WORKERS_DIR/web-5.lock"; last 5 done 'Renamed it.'
dispatch --once
ok "… dropped once the next run is done" test ! -e "$CANCCU_HOME/$tfile"

tenv task-crash
state 5 phase=retry retry_status=killed
dispatch --once
ok "a crash retry with no handoff: the task too, on its kind's model" \
  eq "$(grep -cF 'The task of the run that was cut off: Rename parse' <<<"$(wlast)") $(model)" "1 claude-sonnet-5-5"

tenv task-nudged
state 5 phase=work "started=$NOW" nudged=1 "nudge_reset=$((NOW + 3600))"; last 5 done 'Done: half. Left: the tests.'
dispatch --once
ok "a run nudged at the usage stop: its handoff and the task both kept" \
  eq "$(st 5 phase) $(test -e "$(lib handoff_file 5)" && echo h) $(test -e "$CANCCU_HOME/$tfile" && echo t)" "limited h t"
tenv task-user
lib eval 'resume 5 "The user answered: use port 8080." answer' > /dev/null
ok "the next follow-up overwrites the task" eq "$(head -1 "$CANCCU_HOME/$tfile")" "kind: answer"
lib eval 'resume 5 "$(limited_task 5)" limited' > /dev/null
ok "… a limited resume never saves its own text as the task" eq "$(head -1 "$CANCCU_HOME/$tfile")" "kind: answer"

# ---------------------------------------------------------------- a one-issue package keeps its scaled budget

env_new cont-onepkg
state 5 pkg=a step=12 members=5 plan_lines=900
bud() { lib eval ". \"\$_canccu_lib/canccu-pipeline.sh\"; BUDGET_LINES=300 BUDGET_PACKAGE_MAX='9000 9000 9000' BUDGET_WORK='100 10 60' BUDGET_RESUME='10 2 20'; $1 5"; }
ok "a one-issue package (numeric key, pkg set): its work budget is scaled by its planned lines" eq "$(bud work_full)" "300 30 180"
ok "… and its resume budget" eq "$(bud resume_budget)" "30 6 60"

echo "canccu-continue tests: $npass passed, $nfail failed"; (( nfail == 0 ))
