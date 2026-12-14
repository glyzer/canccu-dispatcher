#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-steps.sh — offline tests for the roadmap steps: the current step, the plan's
# validation, the planner, waves, cross-step blockers, the health pass, the checkpoint, notes and
# the step budget. Harness: tests/lib/harness.sh.
#   bash tests/canccu-steps.sh    one line per failure and a summary; exit 1 on failure
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# ms <number> <title> [closed issues]: one open milestone (the API's shape)
ms() { jq -nc --argjson n "$1" --arg t "$2" --argjson c "${3:-0}" '{number: $n, title: $t, open_issues: 0, closed_issues: $c, due_on: null}'; }
# cpi <n> <OPEN|CLOSED> <milestone title>: a checkpoint issue
cpi() { jq -nc --argjson n "$1" --arg s "$2" --arg m "$3" '{number: $n, title: "Checkpoint \($n)", state: $s, milestone: {title: $m}, labels: [{name: "checkpoint"}]}'; }
# cs <milestones json> <checkpoints json> <issues json> [phases json]: the current steps' milestone numbers
cs() { lib current_steps_pure "$1" "$2" "$3" "${4:-{\}}" | jq -c '[.[] | .milestone]'; }
M1=$(ms 11 "1 Skeleton" 4) M2=$(ms 12 "2 Contracts" 2) M3=$(ms 13 "3 Events") PT=$(ms 19 "Parallel tracks" 1)
W2=$(issue 21 ready "" "2 Contracts") W3=$(issue 31 ready "" "3 Events") WP=$(issue 91 ready "" "Parallel tracks")

# ---------------------------------------------------------------- the current step (task 3)

env_new step-current
ok "step: the lowest milestone with open work is current" \
  eq "$(cs "[$M1,$M2,$M3]" "[$(cpi 5 CLOSED "1 Skeleton")]" "[$W2,$W3]")" "[12]"
ok "step: an open checkpoint keeps its step current (the pause)" \
  eq "$(cs "[$M1,$M2]" "[$(cpi 5 OPEN "1 Skeleton")]" "[$W2]")" "[11]"
ok "step: a step whose checkpoint is closed is not current" \
  eq "$(cs "[$M1,$M2]" "[$(cpi 5 CLOSED "1 Skeleton")]" "[$W2]")" "[12]"
ok "step: finished steps with no state and no checkpoint issue are not pending: the next step is current (#278)" \
  eq "$(cs "[$M1,$M2,$M3]" "[]" "[$W3]")" "[13]"
ok "step: epic and checkpoint issues are not work" \
  eq "$(cs "[$M1,$M2]" "[$(cpi 5 CLOSED "1 Skeleton")]" "[$(issue 7 epic "" "1 Skeleton"),$W2]")" "[12]"
ok "step: Parallel tracks runs alongside" \
  eq "$(lib current_steps_pure "[$M2,$PT]" "[]" "[$W2,$WP]" '{}' | jq -c '[.[] | [.milestone, .track]]')" '[[12,"main"],[19,"parallel"]]'
ok "step: a Parallel tracks checkpoint gates nothing" \
  eq "$(cs "[$PT,$M3]" "[$(cpi 6 OPEN "Parallel tracks")]" "[$WP,$W3]")" "[13,19]"
ok "step: an empty step with an open checkpoint is current (idle); the next waits" \
  eq "$(cs "[$M3,$(ms 14 "4 Later")]" "[$(cpi 8 OPEN "3 Events")]" "[$(issue 41 ready "" "4 Later")]")" "[13]"
ok "step: a step whose state is still running stays current" \
  eq "$(cs "[$M1,$M2]" "[]" "[$W2]" '{"11":"health"}')" "[11]"
ok "step: a done step is not current" eq "$(cs "[$M1,$M2]" "[]" "[$W2]" '{"11":"done"}')" "[12]"
ok "#239: an idle step with work done and no health pass yet stays current (no checkpoint issue)" \
  eq "$(cs "[$M1,$M2]" "[]" "[$W2]" '{"11":{"phase":"idle","health":""}}')" "[11]"
ok "#239: … not once its health pass ran" eq "$(cs "[$M1,$M2]" "[]" "[$W2]" '{"11":{"phase":"idle","health":"merged"}}')" "[12]"
ok "#239: … nor a step with no work done" \
  eq "$(cs "[$(ms 11 "1 Skeleton"),$M2]" "[]" "[$W2]" '{"11":{"phase":"idle","health":""}}')" "[12]"
ok "#239: … nor a done step" eq "$(cs "[$M1,$M2]" "[]" "[$W2]" '{"11":{"phase":"done","health":""}}')" "[12]"
ok "#223: a follow-up ticket is not work: a step with only it open has work_open 0 (health-due can come)" \
  eq "$(lib current_steps_pure "[$M1]" "[]" "[$(issue 8 follow-up "" "1 Skeleton")]" '{"11":{"phase":"idle","health":""}}' | jq -c '.[0].work_open')" 0
ok "step: no milestone → no step (the fast lane only)" eq "$(cs "[]" "[]" "[$(issue 5 ready)]")" "[]"
ok "step: the step data: epic, checkpoint, work counts" \
  eq "$(lib current_steps_pure "[$M1]" "[$(cpi 5 OPEN "1 Skeleton")]" "[$(issue 7 epic "" "1 Skeleton"),$(issue 8 ready "" "1 Skeleton")]" '{}' |
        jq -c '.[0] | [.epic, .checkpoint.issue, .checkpoint.state, .work_open, .work_closed, .track]')" '[7,5,"open",1,4,"main"]'

ok "step: a failed milestones read: no step acts; the fast lane still starts" eq "$(
  env_new step-noread; { issue 5 ready; issue 101 ready "" "3 Events"; } | issues
  route 'api repos/example-org/web/milestones*' FAIL; dispatch --once
  grep -c -- '--key plan-' "$FAKE/worker.log"; started 5 && echo fast; ls "$CANCCU_HOME/steps" 2>/dev/null | wc -l)" "0
fast
0"

# ---------------------------------------------------------------- plan validation (task 4)

pv() { lib plan_validate "$root/tests/fixtures/plans/$1.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2; }
ok "plan: a valid plan has no errors"   eq "$(pv valid | jq -c .errors)" "[]"
ok "plan: an issue twice"               eq "$(pv duplicate | jq -r '.errors[0]')" "issue #101 is in more than one package (auth-flow, event-list)"
ok "plan: an unknown issue"             eq "$(pv unknown | jq -r '.errors[0]')" "issue #999 is unknown (not an open, unblocked ready issue of this step)"
ok "plan: a cycle"                      eq "$(pv cycle | jq -r '.errors[0]')" "dependency cycle: a → b → a"
ok "plan: a missing risk"               eq "$(pv missing-risk | jq -r '.errors[0]')" "event-list: risk missing or not low|normal|high"
ok "plan: a bad or reserved name"       eq "$(pv bad-name | jq -r '.errors | join("; ")')" 'package 1: bad name "Auth Flow"; package 2: bad name "health"'
ok "plan: an unknown dependency"        eq "$(pv unknown-dep | jq -r '.errors[0]')" "event-list depends on unknown package nope"
ok "plan: a self dependency"            eq "$(pv self-dep | jq -r '.errors[0]')" "a depends on itself"
ok "plan: a left-out issue is no error" eq "$(pv left-out | jq -c '[.errors, .left_out]')" "[[],[107]]"
# a package's planned lines (#216 D10): optional, a whole number of 1 or more
pvl() { jq --argjson l "$1" '.packages[0].lines = $l' "$root/tests/fixtures/plans/valid.json" > "$T/lines.json"
        lib plan_validate "$T/lines.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -r '.errors | join("; ")'; }
ok "plan: lines 800 validates" eq "$(pvl 800)" ""
ok "plan: the name deep is reserved (the deep review's unit)" \
  eq "$(jq '.packages[0].name = "deep"' "$root/tests/fixtures/plans/valid.json" > "$T/deep.json"; lib plan_validate "$T/deep.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -r '.errors[0]')" 'package 1: bad name "deep"'
# a cadence round's branch is pkg-<m>-deep-r<r>: a package of that name would share it
for x in deep-r1 deep-r12; do
  ok "plan: the reserved name $x" \
    eq "$(jq --arg x "$x" '.packages[0].name = $x' "$root/tests/fixtures/plans/valid.json" > "$T/deep.json"; lib plan_validate "$T/deep.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -r '.errors[0]')" "package 1: bad name \"$x\""
done
ok "plan: deep-review and deep-r are no round branch, so allowed" \
  eq "$(for x in deep-review deep-r; do jq --arg x "$x" '.packages[0].name = $x' "$root/tests/fixtures/plans/valid.json" > "$T/deep.json"; lib plan_validate "$T/deep.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -r '[.errors[] | select(test("bad name"))] | length'; done | paste -sd' ')" "0 0"
ok "plan: lines 0 is rejected" eq "$(pvl 0)" "auth-flow: lines is not a whole number of 1 or more"
ok "plan: lines as a string is rejected" eq "$(pvl '"800"')" "auth-flow: lines is not a whole number of 1 or more"
ok "plan: lines 1.5 is rejected" eq "$(pvl 1.5)" "auth-flow: lines is not a whole number of 1 or more"
ok "the planner asks for lines with BUDGET_LINES > 0" grep -qF 'Give each package "lines": your estimate of its changed lines.' <<<"$(lib eval 'BUDGET_LINES=500; planner_prompt 12 1 "101"')"
ok "… not with 0" not grep -qF 'Give each package "lines"' <<<"$(lib eval 'BUDGET_LINES=0; planner_prompt 12 1 "101"')"
ok "plan: a fenced file is not JSON"    eq "$(pv fenced | jq -r '.errors[0]')" "not JSON"
ok "plan (#54 review): a file of two plans is not one plan" \
  eq "$(cat "$root/tests/fixtures/plans/valid.json" "$root/tests/fixtures/plans/valid.json" > "$T/twice.json"
        lib plan_validate "$T/twice.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -sc 'map(.errors)')" '[["not JSON"]]'
ok "plan (review 3, finding 2): no depends_on is an empty list: valid, and its package is listed" \
  eq "$(jq 'del(.packages[].depends_on) | .packages |= .[:1]' "$root/tests/fixtures/plans/valid.json" > "$T/nodeps.json"
        lib plan_validate "$T/nodeps.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -c .errors) $(
        mkdir -p "$CANCCU_HOME/steps"; echo "plan=$T/nodeps.json" > "$CANCCU_HOME/steps/12"; lib plan_packages 12 | cut -f1,2 | tr '\t' :)" \
  "[] auth-flow:101 103"
ok "plan: a name an earlier package used (review #45, finding 6)" \
  eq "$(lib plan_validate "$root/tests/fixtures/plans/valid.json" "$(jq -c '.earlier = [{name: "auth-flow"}]' "$root/tests/fixtures/plans/input.json")" 12 2 | jq -r '.errors[0]')" \
  "package name auth-flow was used by an earlier package"

# #166: a new package whose areas overlap a running package's must depend on it (#372: the
# dispatcher adds the dependency, so an overlap is no error)
# pvo <plan json> [running json]: the errors and overlaps of a plan of wave 2 whose input carries package r
# (running r in lib/a/b.sh, unless given)
RUN_R='[{"name":"r","areas":["lib/a/b.sh"]}]'
pvo() {
  printf '%s\n' "$1" > "$T/ov.json"
  lib plan_validate "$T/ov.json" "$(jq -c '.carried = [{name: "r"}]' "$root/tests/fixtures/plans/input.json")" 12 2 "${2:-$RUN_R}" |
    jq -c '.errors + [.overlaps[] | "\(.name) overlaps running \(.on) in \(.area)"]'
}
ovp() { jq -nc --argjson a "$1" --argjson d "$2" --argjson x "${3:-{\}}" \
  '{schema: 1, step: 12, wave: 2, packages: [{name: "n", issues: [101], risk: "low", risk_reason: "x", areas: $a, depends_on: $d} + $x]}'; }
ok "plan (#166): a new package in lib/a, running r in lib/a/b.sh, no dependency → the overlap error" \
  eq "$(pvo "$(ovp '["lib/a"]' '[]')")" '["n overlaps running r in lib/a/b.sh"]'
ok "plan (#166): … with the dependency on r → valid" eq "$(pvo "$(ovp '["lib/a"]' '["r"]')")" '[]'
ok "plan (#166): the other way round (running lib/a/, new lib/a/b.sh) → the overlap error" \
  eq "$(pvo "$(ovp '["lib/a/b.sh"]' '[]')" '[{"name":"r","areas":["lib/a/"]}]')" '["n overlaps running r in lib/a/b.sh"]'
ok "plan (#166): the same path → the overlap error" eq "$(pvo "$(ovp '["lib/a/b.sh"]' '[]')")" '["n overlaps running r in lib/a/b.sh"]'
ok "plan (#166): a sibling with a common name start (lib/a vs lib/ab) is no overlap" \
  eq "$(pvo "$(ovp '["lib/ab"]' '[]')" '[{"name":"r","areas":["lib/a"]}]')" '[]'
ok "plan (#166): a planner's package with carried_from is still checked against the running ones" \
  eq "$(pvo "$(ovp '["lib/a"]' '[]' '{"carried_from": 1}')")" '["n overlaps running r in lib/a/b.sh"]'
ok "plan (#372): an overlap is no error: it is reported apart, for the dispatcher to add the dependency" \
  eq "$(printf '%s\n' "$(ovp '["lib/a"]' '[]')" > "$T/ov.json"
        lib plan_validate "$T/ov.json" "$(jq -c '.carried = [{name: "r"}]' "$root/tests/fixtures/plans/input.json")" 12 2 "$RUN_R" | jq -c '[.errors, .overlaps]')" \
  '[[],[{"name":"n","on":"r","area":"lib/a/b.sh"}]]'
ok "plan (#372): an overlap and a cycle among the plan's packages: the cycle is still an error" \
  eq "$(pvo "$(jq -nc '{schema: 1, step: 12, wave: 2, packages: [
          {name: "n", issues: [101], risk: "low", risk_reason: "x", areas: ["lib/a"], depends_on: ["o"]},
          {name: "o", issues: [103], risk: "low", risk_reason: "x", areas: [], depends_on: ["n"]}]}')")" \
  '["dependency cycle: n → o → n","n overlaps running r in lib/a/b.sh"]'
ok "plan (#166): no running packages given → no overlap check" \
  eq "$(printf '%s\n' "$(ovp '["lib/a"]' '[]')" > "$T/ov.json"; lib plan_validate "$T/ov.json" "$(cat "$root/tests/fixtures/plans/input.json")" 12 2 | jq -c .errors)" '[]'

# #54: values over 256 KiB (Linux takes at most 128 KiB per argument) still reach jq
BIGIS=$(jq -nc '[range(1; 301) | {number: (1000 + .), title: "Issue \(.)", labels: [{name: "ready"}], body: ("b" * 1024),
                 milestone: {title: "2 Contracts"}}]')
BIGPK=$(jq -nc '[range(1; 301) | {name: "p\(.)", issues: [1000 + .], risk: "low", risk_reason: ("r" * 1024), areas: [], depends_on: []}]')
ok "#54: the values are over 256 KiB" eq "$(( ${#BIGIS} > 262144 && ${#BIGPK} > 262144 ))" 1
ok "#54: current_steps_pure takes 300 issues with 1 KiB bodies" eq "$(cs "[$M1,$M2]" "[$(cpi 5 CLOSED "1 Skeleton")]" "$BIGIS")" "[12]"
ok "#54: plan_validate takes a large input" \
  eq "$(lib plan_validate "$root/tests/fixtures/plans/valid.json" "$(jq -c --slurpfile is <(printf '%s' "$BIGIS") '.issues += $is[0]' \
          "$root/tests/fixtures/plans/input.json")" 12 2 | jq -c '[.errors, (.left_out | length)]')" "[[],300]"
ok "#54: carry_kept takes a large plan" \
  eq "$(lib carry_kept "$(jq -c '{packages: (. + [{name: "x", issues: [201]}])}' <<<"$BIGPK")" \
          '[{"name":"e","issues":[201],"depends_on":[]},{"name":"f","issues":[202],"depends_on":[]}]' | jq -c 'map(.name)')" '["f"]'
ok "#54: plan_carry takes a large carried list" \
  eq "$(lib plan_carry '{"packages":[{"name":"e","issues":[201],"depends_on":[]}]}' "$BIGPK" | jq '.packages | length')" 301
ok "#54: plan_allowed takes a large carried list" eq "$(lib plan_allowed 12 "$BIGPK" | jq '.carried | length')" 300
ok "#54 (review): a package the snapshot cannot look up again is left out, not a stub" \
  eq "$(mkdir -p "$CANCCU_HOME/steps"
        jq -nc '{packages: [{name: "ok", issues: [101], risk: "low"}, {name: "a\\b", issues: [102], risk: "low"}]}' > "$T/esc.json"
        printf 'plan=%s\nwave=1\n' "$T/esc.json" > "$CANCCU_HOME/steps/12"; lib eval '. "$root/lib/canccu-snapshot.sh"; snap_packages 12' | jq -c '[.packages[].name]')" '["ok"]'

# ---------------------------------------------------------------- the planner (task 5)

# stepenv <name> [config...]: step "3 Events" (milestone 12): epic 90, checkpoint 95, ready 101 103 104
stepenv() {
  env_new "$@"
  ms 12 "3 Events" 0 | jq -s . > "$FAKE/ms.json"
  cpi 95 OPEN "3 Events" | jq -s . > "$FAKE/cps.json"
  { issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 ready "" "3 Events"; } | issues
  json c90.json '{"comments": [], "labels": [{"name": "epic"}]}'; route 'issue view 90 *' c90.json
  route 'api -X PATCH *' empty.json
}
# planned <w> <plan json>: the running planner of wave w ended with this plan as its final message
planned() { rm -f "$WORKERS_DIR/web-plan-12.lock"; last plan-12 done "$2"; }
PLAN='{"schema":1,"step":12,"wave":1,"packages":[
  {"name":"auth-flow","issues":[101,103],"risk":"high","risk_reason":"sessions","areas":["src/auth/"],"depends_on":[]},
  {"name":"list","issues":[104],"risk":"low","risk_reason":"a list","areas":["src/web/"],"depends_on":["auth-flow"]}]}'

stepenv planner
dispatch --once
ok "planner: ready issues and no plan → the planner starts, untrusted, in its own worktree" \
  grep -qF -- "--key plan-12 --dir $WORKERS_DIR/worktrees/web/plan-12 --name plan#12 --untrusted web " "$FAKE/worker.log"
ok "… its prompt names the ready, unblocked, unmanaged step issues" eq "$(pissues)" "#101, #103, #104"
ok "… and gives it no directory (no --add-dir of the project's)" not grep -q "WORKER_ADD_DIRS=.*$CANCCU_HOME" "$FAKE/worker.envdump"
ok "… the prompt carries the rules and the schema" grep -qF 'never split an issue, never create one' "$FAKE/worker.log"
ok "… phase planning" eq "$(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" planning
dispatch --once
ok "planner: no second planner while it runs" eq "$(grep -c -- '--key plan-12' "$FAKE/worker.log")" 1
planned 1 "$PLAN"; dispatch --once
ok "planner: a valid plan → wave 1 running" eq "$(sed -n 's/^phase=//p;s/^wave=//p' "$CANCCU_HOME/steps/12" | tr '\n' ' ')" "running 1 "
ok "… one comment on the epic with both markers" grep -q '^issue comment 90 .*canccu-plan.*canccu-dispatch' "$FAKE/gh.log"
ok "… the package with no dependency starts" grep -qF -- "--name pkg#auth-flow --key pkg-12-auth-flow --dir $WORKERS_DIR/worktrees/web/pkg-12-auth-flow --keep-session web pkg-12-auth-flow " "$FAKE/worker.log"
ok "… its dependant waits" not grep -q -- '--name #104' "$FAKE/worker.log"
ok "… every member taken: ready removed" eq "$(grep -cE '^issue edit (101|103) -R example-org/web --remove-label ready' "$FAKE/gh.log")" 2
ok "… the package state" eq "$(cat "$CANCCU_HOME/state/pkg-12-auth-flow" | grep -E '^(members|branch|risk)=' | sort | tr '\n' ' ')" "branch=pkg-12-auth-flow members=101 103 risk=high "
ok "… the budget scaled by 2 issues" grep -qE 'pkg-12-auth-flow .* turns=500 cost=160 min=300$' "$FAKE/worker.log"
ok "… the package prompt: no subagents (#88), Closes lines, Package and Risk" \
  grep -qF 'requests reviews, starts subagents or writes skills' "$FAKE/worker.log"
ok "… the planner's key and the package's are charged to the step" eq "$(tr '\n' ' ' < "$CANCCU_HOME/steps/12.keys")" "plan-12 pkg-12-auth-flow "

# the plan comment is edited in place on the next wave
json c90.json "$(jq -n --arg b "x $(printf '<!-- canccu-plan -->')"$'\n\n<!-- canccu-dispatch -->' '{comments: [{author: {login: "octo"}, body: $b, url: "https://github.com/example-org/web/issues/90#issuecomment-777"}]}')"
lib eval 'fetch; post_plan 12' >/dev/null 2>&1
ok "planner: the next wave edits the same comment (PATCH), not a second one" grep -q '^api -X PATCH repos/example-org/web/issues/comments/777 ' "$FAKE/gh.log"
# … and the edited body shows a path under $HOME as ~/…, like every posted text
pf=$(sed -n 's/^plan=//p' "$CANCCU_HOME/steps/12" | tail -1)
jq '.packages[0].risk_reason = "touches /home/someone/code/web/src/auth"' "$pf" > "$pf.tmp" && mv "$pf.tmp" "$pf"
: > "$FAKE/gh.log"
lib eval 'HOME=/home/someone; fetch; post_plan 12' >/dev/null 2>&1
ok "planner: the PATCH body shows a \$HOME path as ~/" grep -qF 'touches ~/code/web/src/auth' <(grep '^api -X PATCH' "$FAKE/gh.log")
ok "… and has no /home/" not grep -q /home/ <(grep '^api -X PATCH' "$FAKE/gh.log")

# review #45, finding 1: the untrusted planner never decides which issues are eligible
# (a) it plans an issue it was not given (not ready): unknown, nothing starts
stepenv planner-allowlist
{ issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 ready "" "3 Events"
  issue 200 "" "" "3 Events"; } | issues
dispatch --once
planned 1 '{"schema":1,"step":12,"wave":1,"packages":[{"name":"x","issues":[200],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
dispatch --once
planned 1 '{"schema":1,"step":12,"wave":1,"packages":[{"name":"x","issues":[200],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
dispatch --once   # the fix run (#372) brings the same plan
ok "planner (finding 1): an issue it was not given is unknown → needs-you" \
  grep -q '^issue comment 95 .*the plan of wave 1 is invalid: issue #200 is unknown' "$FAKE/gh.log"
ok "… the dispatcher's line ends with the checkpoint's URL" grep -qE 'needs-you: the plan of wave 1 is invalid: .* · https://github.com/example-org/web/issues/95$' "$E/out"
ok "… #200 is never built" not grep -qE -- '--name (#200|pkg#x) ' "$FAKE/worker.log"
# (b) review 2, finding 1: a planner that plants symlinks (and a FIFO) where it can write: the
# dispatcher reads only its final message, writes nowhere it can reach, and remakes its worktree
stepenv planner-symlink
cp "$CANCCU_HOME/config" "$E/config.before"
# what an earlier planner left in its worktree: links to the config, a FIFO
W=$WORKERS_DIR/worktrees/web/plan-12; mkdir -p "$W"; : > "$W/.git"
ln -s "$CANCCU_HOME/config" "$W/wave-1.json"; ln -s "$CANCCU_HOME/config" "$W/input-1.json"; mkfifo "$W/plan.fifo"
mkdir -p "$CANCCU_HOME/plans" "$E/trap"; ln -s "$E/trap" "$CANCCU_HOME/plans/12"
dispatch --once
ok "planner (review 2, finding 1): its worktree is made afresh (the old one removed first)" grep -qF "worktree remove --force $W" "$FAKE/git.log"
planned 1 "$PLAN"
timeout 60 bash -c 'PATH="$1:$PATH" CANCCU_WORKER="$1/worker" "$2/bin/canccu-dispatch" --once > /dev/null 2>&1' _ "$fb" "$root"; rc=$?
ok "… the pass is not blocked and takes the plan from the final message" eq "$rc $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "0 running"
ok "… the plan in use is the dispatcher's own copy" eq "$(sed -n 's/^plan=//p' "$CANCCU_HOME/steps/12")" "$CANCCU_HOME/steps/12.plan-1.json"
ok "… nothing was written through a planted link: the config is unchanged" cmp -s "$CANCCU_HOME/config" "$E/config.before"
ok "… and the dispatcher wrote nothing through the old plans/ link" eq "$(find "$E/trap" -mindepth 1 | wc -l)" 0
# (c) an issue that stops being eligible after the plan (its ready label removed) is not built
stepenv planner-recheck CAP=1
dispatch --once
planned 1 '{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[104],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
live_lock 5; dispatch --once   # the plan is taken; no slot to start it
{ issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 "" "" "3 Events"; } | issues
rm -f "$WORKERS_DIR/web-5.lock"; dispatch --once
ok "planner (finding 1): a planned issue no longer ready is not started" not grep -q -- '--name #104 ' "$FAKE/worker.log"
ok "… its package is refused, so the wave is over and the rest is planned again" \
  eq "$(lib eval 'fetch; fetch_steps; package_status 12 a') $(grep -c -- '--key plan-12' "$FAKE/worker.log")" "refused 2"

stepenv planner-bad
BAD='{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[101,999],"risk":"low","risk_reason":"x","areas":[],"depends_on":[]}]}'
dispatch --once; planned 1 "$BAD"
dispatch --once
ok "planner (#372): a first invalid plan → no needs-you, the planner runs again" \
  eq "$(grep -c 'needs-you' "$FAKE/gh.log") $(grep -c -- '--key plan-12' "$FAKE/worker.log")" "0 2"
planned 1 "$BAD"; dispatch --once
ok "planner: an invalid plan after the fix run → the step needs-you on the checkpoint with the reason" \
  grep -q '^issue comment 95 .*the plan of wave 1 is invalid: issue #999 is unknown' "$FAKE/gh.log"
ok "… nothing starts" not grep -q -- '--name pkg#' "$FAKE/worker.log"
ok "… labelled" grep -q '^issue edit 95 -R example-org/web --add-label needs-you' "$FAKE/gh.log"
{ issue 90 epic "" "3 Events"; issue 95 checkpoint,needs-you "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 ready "" "3 Events"; } | issues
dispatch --once
ok "… while it carries needs-you, no planner" eq "$(grep -c -- '--key plan-12' "$FAKE/worker.log")" 2
{ issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 ready "" "3 Events"; } | issues
json c95.json "$(jq -n '{comments: [{author: {login: "octo"}, createdAt: "2030-11-05T13:00:00Z", body: "put 101 alone"}]}')"
route 'issue view 95 *' c95.json
dispatch --once
ok "planner: needs-you removed → it plans again with the lead's comment" eq "$(grep -c -- '--key plan-12' "$FAKE/worker.log") $(grep -- '--key plan-12' "$FAKE/worker.log" | tail -1 | grep -o 'The lead adds: put 101 alone')" "3 The lead adds: put 101 alone"

stepenv planner-none
dispatch --once; rm -f "$WORKERS_DIR/web-plan-12.lock"; last plan-12 "stopped: turn budget 60"
dispatch --once
ok "planner: it stopped without a plan → needs-you" grep -q '^issue comment 95 .*the planner of wave 1 ended without a plan' "$FAKE/gh.log"
stepenv planner-prose
dispatch --once; planned 1 $'Here is the plan:\n```json\n'"$PLAN"$'\n```'
dispatch --once; planned 1 $'Here is the plan:\n```json\n'"$PLAN"$'\n```'
dispatch --once
ok "planner: a final message that is not only the JSON plan → needs-you, not JSON" grep -q '^issue comment 95 .*the plan of wave 1 is invalid: not JSON' "$FAKE/gh.log"

stepenv planner-usage
dispatch --once; rm -f "$WORKERS_DIR/web-plan-12.lock"; last plan-12 "error" "Claude AI usage limit reached|$((NOW + 600))"
dispatch --once
ok "planner: the usage limit → back-off, no needs-you" eq "$(test -s "$CANCCU_ROOT/backoff" && echo backoff) $(grep -c 'needs-you' "$FAKE/gh.log")" "backoff 0"
rm -f "$CANCCU_ROOT/backoff"; dispatch --once
ok "… plans again after it" eq "$(grep -c -- '--key plan-12' "$FAKE/worker.log")" 2

stepenv planner-cap CAP=1
{ issue 5 ready; issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; } | issues
dispatch --once
ok "planner: CAP 1 and a fast-lane issue → the fast lane goes first, the planner waits" eq "$(started 5 && echo fast) $(grep -c -- '--key plan-12' "$FAKE/worker.log")" "fast 0"

stepenv planner-dry
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" CANCCU_DRY=1 "$root/bin/canccu-dispatch" --dry-run > "$E/out" 2>&1
ok "planner: --dry-run starts nothing and writes no step state" eq "$(grep -c . "$FAKE/worker.log") $(ls "$CANCCU_HOME/steps" 2>/dev/null | wc -l)" "0 0"
ok "… it says it would start the planner" grep -q 'would: start planner plan#12' "$E/out"
ok "… it prints the current step" grep -q '^  3 Events · ' "$E/out"
ok "… and writes no step state" test ! -e "$CANCCU_HOME/steps/12"

# review 3, finding 1: a stop raised while the planner runs holds the wave that planner brings
stepenv planner-stopped
dispatch --once
# its epic closed while the step runs: a stop, said on the checkpoint
{ issue 95 checkpoint "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 ready "" "3 Events"; } | issues
dispatch --once
planned 1 "$PLAN"; dispatch --once
ok "planner (review 3, finding 1): the plan of a stopped step starts nothing" \
  eq "$(grep -c -- '--name pkg#' "$FAKE/worker.log") $(sed -n 's/^ny_from=//p' "$CANCCU_HOME/steps/12") $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "0 running needs-you"
{ issue 90 epic "" "3 Events"; issue 95 checkpoint,needs-you "" "3 Events"; issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; issue 104 ready "" "3 Events"; } | issues
dispatch --once
ok "… once the stop is resolved the wave runs and the label goes" \
  eq "$(grep -c -- '--name pkg#auth-flow' "$FAKE/worker.log") $(grep -c '^issue edit 95 -R example-org/web --remove-label needs-you' "$FAKE/gh.log")" "1 1"

# #166: rolling waves (WAVE_ROLLING=1): the next wave is planned once nothing of this one waits
# to start and a slot is free, while its packages still run
PR1='{"schema":1,"step":12,"wave":1,"packages":[
  {"name":"a","issues":[101],"risk":"normal","risk_reason":"x","areas":["lib/a/b.sh"],"depends_on":[]},
  {"name":"b","issues":[104],"risk":"low","risk_reason":"y","areas":[],"depends_on":["a"]}]}'
# rollenv <name> [config...]: wave 1 of PR1 runs: package a (101) in work, b blocked behind it, 105 ready to plan
rollenv() {
  stepenv "$@"
  { issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 104 ready "" "3 Events"; issue 105 ready "" "3 Events"; } | issues
  mkdir -p "$CANCCU_HOME/steps"; printf '%s\n' "$PR1" > "$CANCCU_HOME/steps/12.plan-1.json"
  printf 'phase=running\nwave=1\nplan=%s\nstarted_at=%s\ntitle=3 Events\nepic=90\ncheckpoint=95\n' "$CANCCU_HOME/steps/12.plan-1.json" "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
  state 101 pkg=a step=12 wave=1 members=101 branch=101-x phase=work; live_lock 101
}
rolls() { grep -c 'step 3 Events: wave 1 rolls on; planning the next one' "$CANCCU_HOME/dispatch.log"; }
plans12() { grep -c -- '--key plan-12' "$FAKE/worker.log"; }

rollenv rolling WAVE_ROLLING=1
dispatch --once
ok "rolling (#166): a package in work, none pending, a slot free → the next wave is planned" \
  eq "$(rolls) $(plans12) $(sed -n 's/^planner_wave=//p' "$CANCCU_HOME/steps/12")" "1 1 2"
ok "… with the issue left to plan, not the blocked dependant's" eq "$(pissues)" "#105"
ok "… the planner gets the running package's areas" \
  grep -qF '"name":"a","issues":[101],"outcome":"running","pr":null,"areas":["lib/a/b.sh"]' <<<"$(grep -- '--key plan-12' "$FAKE/worker.log" | tail -1)"
ok "… and the overlap rule" grep -qF "A new package whose files overlap a running package's areas must name it in depends_on." "$FAKE/worker.log"
planned 2 '{"schema":1,"step":12,"wave":2,"packages":[{"name":"c","issues":[105],"risk":"low","risk_reason":"z","areas":["lib/a"],"depends_on":["a"]}]}'
dispatch --once
ok "… its plan (depending on the running package it overlaps) is taken: wave 2" \
  eq "$(sed -n 's/^wave=//p;s/^plan=.*\///p' "$CANCCU_HOME/steps/12" | tr '\n' ' ')" "2 12.plan-2.json "
ok "… which runs on: nothing of it can start (c waits for a), but nothing is left to plan either" \
  eq "$(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12") $(plans12) $(grep -c 'step 3 Events: wave 2 rolls on' "$CANCCU_HOME/dispatch.log")" "running 1 0"
ok "… the running package is in the new plan with carried_from" \
  eq "$(jq -c '[.packages[] | "\(.name):\(.carried_from // "-")"]' "$CANCCU_HOME/steps/12.plan-2.json")" '["c:-","a:1","b:1"]'
ok "… and not flagged as overlapping itself (the check runs before the carry)" \
  eq "$(cat "$CANCCU_HOME/dispatch.log" "$FAKE/gh.log" | grep -c 'overlaps running')" 0
ok "… it is still running, not started again" eq "$(grep -c -- '--name #101 ' "$FAKE/worker.log") $(st 101 phase)" "0 work"

rollenv rolling-overlap WAVE_ROLLING=1
dispatch --once
planned 2 '{"schema":1,"step":12,"wave":2,"packages":[{"name":"c","issues":[105],"risk":"low","risk_reason":"z","areas":["lib/a"],"depends_on":[]}]}'
dispatch --once
ok "rolling (#372): a new package overlapping the running one without depending on it → the dispatcher adds the dependency: wave 2" \
  eq "$(sed -n 's/^wave=//p' "$CANCCU_HOME/steps/12") $(jq -c '.packages[] | select(.name == "c") | .depends_on' "$CANCCU_HOME/steps/12.plan-2.json")" '2 ["a"]'
ok "… the decision is in the plan file" \
  eq "$(jq -c .notes "$CANCCU_HOME/steps/12.plan-2.json")" '["c overlaps running a in lib/a/b.sh; depends on it now"]'
ok "… and in the log, with no needs-you" \
  eq "$(grep -c 'step 3 Events: wave 2: c overlaps running a in lib/a/b.sh; depends on it now' "$CANCCU_HOME/dispatch.log") $(grep -c needs-you "$FAKE/gh.log")" "1 0"

rollenv rolling-ny WAVE_ROLLING=1
dispatch --once
BAD2='{"schema":1,"step":12,"wave":2,"packages":[{"name":"c","issues":[999],"risk":"low","risk_reason":"z","areas":[],"depends_on":[]}]}'
planned 2 "$BAD2"; dispatch --once; planned 2 "$BAD2"; dispatch --once
ok "rolling: the plan of wave 2 invalid after its fix run → needs-you" grep -q '^issue comment 95 .*the plan of wave 2 is invalid: issue #999' "$FAKE/gh.log"
# the dependency of b is met while the lead looks at the rejected plan of wave 2
{ issue 90 epic "" "3 Events"; issue 95 checkpoint,needs-you "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 104 ready "" "3 Events"; issue 105 ready "" "3 Events"; } | issues
printf '%s\n' "$(jq -c '.packages[1].depends_on = []' <<<"$PR1")" > "$CANCCU_HOME/steps/12.plan-1.json"
dispatch --once
ok "… a package of the current wave whose wait ended still starts while the step needs you" \
  eq "$(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12") $(grep -c -- '--name #104 ' "$FAKE/worker.log")" "needs-you 1"

rollenv rolling-pending WAVE_ROLLING=1
printf '%s\n' "$(jq -c '.packages[1].depends_on = []' <<<"$PR1")" > "$CANCCU_HOME/steps/12.plan-1.json"
dispatch --once
ok "rolling (#166): a package pending → no early plan" eq "$(rolls) $(plans12)" "0 0"

rollenv rolling-noslot WAVE_ROLLING=1 CAP=1
dispatch --once
ok "rolling (#166): no slot free → no early plan" eq "$(rolls) $(plans12) $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "0 0 running"

rollenv rolling-nothing WAVE_ROLLING=1
{ issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 104 ready "" "3 Events"; } | issues
dispatch --once
ok "rolling (#166): nothing left to plan → no early plan, the wave runs on" \
  eq "$(rolls) $(plans12) $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "0 0 running"

# #431: the planner runs once per wave start; inside a wave only for an issue added since
rollenv rolling-seen WAVE_ROLLING=1
echo 'plan_issues=101 104 105 ' >> "$CANCCU_HOME/steps/12"
dispatch --once
ok "rolling (#431): nothing added since the last planner run → no second run inside the wave" eq "$(rolls) $(plans12)" "0 0"
{ issue 90 epic "" "3 Events"; issue 95 checkpoint "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 104 ready "" "3 Events"; issue 105 ready "" "3 Events"; issue 106 ready "" "3 Events"; } | issues
dispatch --once
ok "… an issue added → planned" eq "$(rolls) $(plans12)" "1 1"

rollenv rolling-off
dispatch --once
ok "rolling (#166): WAVE_ROLLING=0 → the wave waits (today's barrier)" eq "$(rolls) $(plans12) $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12")" "0 0 running"

# #372 (S1): a blockers read that fails while the plan is checked keeps the plan for the next pass
stepenv blockers-blip
dispatch --once
planned 1 "$PLAN"
route 'api repos/example-org/web/issues/103/dependencies/blocked_by' FAIL
dispatch --once
ok "blip (#372): a '?' from blockers while checking the plan → no needs-you, the plan is kept" \
  eq "$(grep -c needs-you "$FAKE/gh.log") $(sed -n 's/^phase=//p' "$CANCCU_HOME/steps/12") $(grep -c -- '--name pkg#' "$FAKE/worker.log")" "0 planning 0"
ok "… the log says so" \
  grep -q 'step 3 Events: a blockers read failed while checking the plan of wave 1; checked again next pass' "$CANCCU_HOME/dispatch.log"
ok "… no planner runs again" eq "$(grep -c -- '--key plan-12' "$FAKE/worker.log")" 1
sed -i '/issues\/103\/dependencies/d' "$FAKE/routes"
dispatch --once
ok "… the next pass checks it again and takes it: wave 1 running" \
  eq "$(sed -n 's/^phase=//p;s/^wave=//p' "$CANCCU_HOME/steps/12" | tr '\n' ' ')$(grep -c -- '--name pkg#auth-flow' "$FAKE/worker.log")" "running 1 1"
stepenv blockers-real
dispatch --once
planned 1 "$PLAN"
json dep103.json '[{"number": 7, "state": "open"}]'; route 'api repos/example-org/web/issues/103/dependencies/blocked_by' dep103.json
dispatch --once
ok "blip (#372): a read that succeeds and shows a blocker → the issue is unknown (the plan's fix run)" \
  grep -q 'the plan of wave 1 is invalid: issue #103 is unknown .*the planner fixes it once' "$CANCCU_HOME/dispatch.log"

# #86: a finished package's issue open again is ordinary step work, never a stop
stepenv reopened-merged
printf '101\ta\t1\t101\tnormal\t50\tmerged\n' > "$CANCCU_HOME/steps/12.packages"
dispatch --once
ok "a merged package's issue open again (ready): the step is not stopped" \
  eq "$(grep -c 'Nothing of this step starts' "$FAKE/gh.log") $(sed -n 's/^ny_kind=//p' "$CANCCU_HOME/steps/12")" "0 "
ok "… the issue is offered to the planner" eq "$(lib eval 'fetch; planner_issues 12' | tr '\n' ' ')" "101 103 104 "
ok "… the planner runs with it" eq "$(pissues)" "#101, #103, #104"

# #107: a step waits on needs-you with nothing to answer on (no epic, no checkpoint): the pass asks
# for no unit's state with an empty key, so no shell error reaches stderr or the log
stepenv ny-noissue
echo '[]' > "$FAKE/cps.json"
{ issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; } | issues
mkdir -p "$CANCCU_HOME/steps"; printf 'phase=needs-you\nny_kind=\nny_reason=the plan is invalid\nny_at=%s\n' "$NOW" > "$CANCCU_HOME/steps/12"
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --once > "$E/out" 2> "$E/err"
ok "a needs-you step with no epic or checkpoint: nothing on stderr" eq "$(cat "$E/err")" ""
ok "… no shell error in the log" not grep -qE 'read error|unbound variable' "$CANCCU_HOME/dispatch.log"

echo "canccu-steps tests: $npass passed, $nfail failed"
(( nfail == 0 ))
