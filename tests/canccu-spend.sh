#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-spend.sh — offline tests for the run settings and the spend log: the health pass's
# model and effort (HEALTH_MODEL, HEALTH_EFFORT), the spend log's per-run columns (tokens, model,
# effort, run type, session, window change, outcome) and the cost-per-merged-PR report
# (canccu-status --spend). Harness: tests/lib/harness.sh.
#   bash tests/canccu-spend.sh   one line per failure and a summary; exit 1 on failure
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"
# a dispatcher worker exports its own WORKER_* (run type, effort, window): a run under test must
# not inherit them
unset "${!WORKER_@}"

ms() { jq -nc --argjson n "$1" --arg t "$2" --argjson c "${3:-0}" '{number: $n, title: $t, open_issues: 0, closed_issues: $c, due_on: null}'; }
# henv <name> [config...]: a health pass an older release left in flight (#431), resumed
henv() {
  env_new "$@"
  state pkg-12-health health=1 step=12 phase=work
}
hrun() { lib eval 'run_worker pkg-12-health go "10 1 5"' > "$E/out" 2>&1; }
# hline: the health pass's start in worker.log; henv_of <var>: its value in that start's environment
hline() { grep -F -- '--key pkg-12-health' "$FAKE/worker.log"; }
henv_of() { awk -v v="$1" '/^=== / { h = ($0 ~ /--key pkg-12-health/) } h && index($0, v "=") == 1 { sub(/^[^=]*=/, ""); print }' "$FAKE/worker.envdump"; }

# ---------------------------------------------------------------- the health pass's model and effort (#75)

henv health-set MODEL=claude-opus-5-5 HEALTH_MODEL=claude-haiku-5-5 HEALTH_EFFORT=low
hrun
ok "health: HEALTH_MODEL is the health pass's model" grep -qF -- '--model claude-haiku-5-5' <<<"$(hline)"
ok "… HEALTH_EFFORT its effort" eq "$(henv_of WORKER_EFFORT)" low
ok "… its run type is health" eq "$(henv_of WORKER_RUN_TYPE)" health

henv health-unset MODEL=claude-opus-5-5
hrun
ok "health: no HEALTH_MODEL → MODEL" grep -qF -- '--model claude-opus-5-5' <<<"$(hline)"
ok "… no HEALTH_EFFORT → no effort, as before" eq "$(henv_of WORKER_EFFORT)" ""

henv health-bad HEALTH_EFFORT=fast
hrun
ok "health: an effort claude does not know is not passed" eq "$(henv_of WORKER_EFFORT)" ""
ok "… and said" grep -q 'HEALTH_EFFORT is not an effort level' "$CANCCU_HOME/dispatch.log"

env_new health-not-others MODEL=claude-opus-5-5 HEALTH_MODEL=claude-haiku-5-5 HEALTH_EFFORT=low
{ issue 10 ready; } | issues
dispatch --once
ok "a worker of an issue keeps MODEL and no effort" \
  eq "$(grep -c -- '--model claude-opus-5-5 --name #10 ' "$FAKE/worker.log") $(grep -c '^WORKER_EFFORT=low' "$FAKE/worker.envdump")" "1 0"

ok "health: the prompt asks for a short report for the lead" grep -q 'Keep that report short' <<<"$(lib health_prompt 12 pkg-12-health)"

# the real engine passes the effort to claude as --effort, and none without one
mkdir -p "$E/code/web/.git" "$E/wd"
printf 'repo=web\nkey=9\nkind=worker\npid=\nwindow=\n' > "$WORKERS_DIR/web-9.lock"
(cd "$E/wd" && PATH="$fb:$PATH" CODE_ROOT="$E/code" WORKER_EFFORT=low "$root/libexec/canccu-worker" __run web 9 5 1 2 "" "$(pfile)" "$E/wd" "" >/dev/null 2>&1)
ok "engine: WORKER_EFFORT → claude --effort" grep -qF -- '--effort low' "$FAKE/claude.args"
: > "$FAKE/claude.args"
printf 'repo=web\nkey=9\nkind=worker\npid=\nwindow=\n' > "$WORKERS_DIR/web-9.lock"
(cd "$E/wd" && PATH="$fb:$PATH" CODE_ROOT="$E/code" "$root/libexec/canccu-worker" __run web 9 5 1 2 "" "$(pfile)" "$E/wd" "" >/dev/null 2>&1)
ok "engine: no WORKER_EFFORT → no --effort" not grep -qF -- '--effort' "$FAKE/claude.args"

# #391: a prompt file that is gone starts no claude: the run ends as crashed, with its cause in the log
: > "$FAKE/claude.args"; rm -f "$WORKERS_DIR/web-9.last" "$WORKERS_DIR/web-9.log"
printf 'repo=web\nkey=9\nkind=worker\npid=\nwindow=\n' > "$WORKERS_DIR/web-9.lock"
(cd "$E/wd" && PATH="$fb:$PATH" CODE_ROOT="$E/code" "$root/libexec/canccu-worker" __run web 9 5 1 2 "" "$E/no-such-prompt" "$E/wd" "" >/dev/null 2>&1)
ok "engine: a missing prompt file starts no claude" eq "$(grep -c . "$FAKE/claude.args")" 0
ok "… the log names the file" grep -qF "could not read the prompt file $E/no-such-prompt" "$WORKERS_DIR/web-9.log"
ok "… the run is reported as crashed" grep -q 'crashed (no prompt)' "$WORKERS_DIR/web-9.last"
ok "… and its lock is gone" not test -e "$WORKERS_DIR/web-9.lock"
ok "… and one spend line, its cost unknown" grep -qP "\tweb\t9\t\?\t" "$WORKERS_DIR/spend.log"

# ---------------------------------------------------------------- the spend log's columns (#72)

# env_of <header pattern> <var>: the variable in the fake engine's environment for the start whose
# command line matches the pattern (the last such start)
env_of() { awk -v p="$1" -v v="$2" '/^=== / { h = ($0 ~ p); if (h) val = "" } h && index($0, v "=") == 1 { val = substr($0, length(v) + 2) } END { print val }' "$FAKE/worker.envdump"; }
# col <n> <line>: a spend.log line's column
col() { cut -f"$1" <<<"$2"; }

env_new spend-engine
mkdir -p "$E/cb" "$E/code/web/.git" "$E/wd"
cat > "$E/cb/claude" <<'EOF2'
#!/bin/bash
echo '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.45,"resetsAt":4102444800}}}}'
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.42,"result":"ok","usage":{"input_tokens":100,"output_tokens":20,"cache_read_input_tokens":300,"cache_creation_input_tokens":40}}'
EOF2
chmod +x "$E/cb/claude"
run11() { printf 'repo=web\nkey=11\nkind=worker\npid=\nwindow=\n' > "$WORKERS_DIR/web-11.lock"
          (cd "$E/wd" && PATH="$E/cb:$fb:$PATH" CODE_ROOT="$E/code" "$@" "$root/libexec/canccu-worker" __run web 11 5 1 2 claude-x "$(pfile)" "$E/wd" "" >/dev/null 2>&1); }
run11 env WORKER_RUN_TYPE=build WORKER_EFFORT=low
ok "engine: the old columns first, then type, model, effort, session, the tokens; no window, no outcome yet" \
  grep -qP '^[0-9]+\tweb\t11\t0.42\tbuild\tclaude-x\tlow\tfresh\t100\t20\t300\t40\t-\t-\t-\t[0-9]+$' "$WORKERS_DIR/spend.log"
run11 env WORKER_RUN_TYPE=review WORKER_EFFORT_NOTE=medium WORKER_WINDOW_DELTA=1 WORKER_WINDOW_BEFORE=40
ok "engine: a resumed session; the effort note without an effort; the window before and after (USAGE_WINDOW_DELTA=1)" \
  grep -qP '^[0-9]+\tweb\t11\t0.00\treview\tclaude-x\tmedium\tresumed\t100\t20\t300\t40\t40\t45\t-\t[0-9]+$' "$WORKERS_DIR/spend.log"
sed -i '/rate_limit_event/d' "$E/cb/claude"; rm -f "$WORKERS_DIR/usage.json"
run11 env WORKER_WINDOW_DELTA=1 WORKER_WINDOW_BEFORE=40
ok "engine: no reading from this run → the window after is unknown" eq "$(tail -1 "$WORKERS_DIR/spend.log" | cut -f5,13,14)" "-	40	-"
cat > "$E/cb/claude" <<'EOF2'
#!/bin/bash
for i in 1 2 3 4 5 6 7 8 9; do printf '{"type":"assistant","message":{"id":"m%s","content":[{"type":"text","text":"t"}]}}\n' "$i"; done
EOF2
run11 env WORKER_RUN_TYPE=build
ok "engine: a run with no result has no cost and no tokens" eq "$(tail -1 "$WORKERS_DIR/spend.log" | cut -f4,5,9-12)" "?	build	-	-	-	-"
printf '#!/bin/bash\nsleep 2\n' > "$E/cb/claude"
t0=$(date +%s); run11 env WORKER_RUN_TYPE=build; t1=$(date +%s)
secs=$(tail -1 "$WORKERS_DIR/spend.log" | cut -f16)
ok "engine: column 16 is the run's wall seconds, a whole number" \
  test "$(grep -cE '^[0-9]+$' <<<"$secs")" = 1 -a "${secs:-0}" -ge 2 -a "${secs:-0}" -le "$((t1 - t0))"
ok "engine: every line has 16 columns" eq "$(awk -F '\t' 'NF != 16' "$WORKERS_DIR/spend.log")" ""

# ---------------------------------------------------------------- a resumed session's cost (#630)
# claude's result cost for a resumed session covers the whole session; the line logs the run's own share
cat > "$E/cb/claude" <<'EOF2'
#!/bin/bash
echo "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"num_turns\":1,\"total_cost_usd\":$(cat "$FAKE/cost"),\"result\":\"ok\"}"
EOF2
run12() { printf 'repo=web\nkey=12\nkind=worker\npid=\nwindow=\n' > "$WORKERS_DIR/web-12.lock"
          echo "$1" > "$FAKE/cost"
          (cd "$E/wd" && PATH="$E/cb:$fb:$PATH" CODE_ROOT="$E/code" FAKE="$FAKE" "$root/libexec/canccu-worker" __run web 12 5 20 2 claude-x "$(pfile)" "$E/wd" "" >/dev/null 2>&1); }
run12 7.91; run12 8.08
ok "resumed: a fresh run of 7.91 and its resume reporting 8.08 log 7.91 and 0.17" \
  eq "$(grep -P '\tweb\t12\t' "$WORKERS_DIR/spend.log" | cut -f4,8 | tr '\t\n' '  ')" "7.91 fresh 0.17 resumed "
run12 8.50
ok "resumed: the third run takes off the second's total" eq "$(tail -1 "$WORKERS_DIR/spend.log" | cut -f4)" 0.42
run12 8.00
ok "resumed: never below 0" eq "$(tail -1 "$WORKERS_DIR/spend.log" | cut -f4)" 0.00
rm -f "$WORKERS_DIR/web-12.cost"; run12 9.00
ok "resumed: the session's earlier cost unknown → the reported cost" eq "$(tail -1 "$WORKERS_DIR/spend.log" | cut -f4,8)" "9.00	resumed"

# the dispatcher names each run's type, and the window before when USAGE_WINDOW_DELTA=1
env_new spend-types USAGE_WINDOW_DELTA=1
jq -n --argjson at "$NOW" '{at: $at, info: {unifiedWindows: {five_hour: {utilization: 0.3, resetsAt: ($at + 3600)}}}}' > "$WORKERS_DIR/usage.json"
{ issue 10 ready; } | issues
dispatch --once
ok "type: a new issue's worker is a build" eq "$(env_of '#10 ' WORKER_RUN_TYPE)" build
ok "window: the 5-hour share at the start, with USAGE_WINDOW_DELTA=1" eq "$(env_of '#10 ' WORKER_WINDOW_BEFORE) $(env_of '#10 ' WORKER_WINDOW_DELTA)" "30 1"
env_new spend-nodelta
jq -n --argjson at "$NOW" '{at: $at, info: {unifiedWindows: {five_hour: {utilization: 0.3, resetsAt: ($at + 3600)}}}}' > "$WORKERS_DIR/usage.json"
{ issue 10 ready; } | issues
dispatch --once
ok "window: off by default" eq "$(env_of '#10 ' WORKER_WINDOW_BEFORE) $(env_of '#10 ' WORKER_WINDOW_DELTA)" " 0"

effenv spend-review '[{"filename": "src/a.ts", "changes": 10}]' "Tier: feature"
dispatch --once
ok "type: the full review, with its code-review effort as the effort" \
  eq "$(env_of 'review#50' WORKER_RUN_TYPE) $(env_of 'review#50' WORKER_EFFORT_NOTE) $(env_of 'review#50' WORKER_EFFORT)" "review high "

review_env spend-fix 'Review verdict: changes' review
dispatch --once
ok "type: the worker resumed with the review's findings is a fix" eq "$(env_of 'The independent reviewer asked for changes' WORKER_RUN_TYPE)" fix

# ---------------------------------------------------------------- the outcome column (spend_note)

env_new spend-note
L5="$((NOW - 100))	web	5	2.00	build	-	-	fresh	1	2	3	4	-	-	-"
printf '%s\tweb\t5\t1.00\n%s\n%s\tweb\t6\t3.00\tbuild\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 900))" "$L5" "$((NOW - 50))" > "$WORKERS_DIR/spend.log"
lib spend_note 5 "$((NOW - 200))" pr=50 rounds=0
ok "note: the key's newest line since the run started gets the outcome" eq "$(sed -n 2p "$WORKERS_DIR/spend.log" | cut -f15)" "pr=50,rounds=0"
ok "… the other lines stay as they were" eq "$(sed -n '1p;3p' "$WORKERS_DIR/spend.log" | cut -f1-4 | tr '\n' ' ')" "$((NOW - 900))	web	5	1.00 $((NOW - 50))	web	6	3.00 "
lib spend_note 5 "$((NOW - 200))" ci=green pr=51
ok "note: a field already there is replaced, a new one added" eq "$(sed -n 2p "$WORKERS_DIR/spend.log" | cut -f15)" "rounds=0,ci=green,pr=51"
ok "… the other columns are untouched" eq "$(sed -n 2p "$WORKERS_DIR/spend.log" | cut -f1-14)" "$(cut -f1-14 <<<"$L5")"
cp "$WORKERS_DIR/spend.log" "$E/before"
lib spend_note 5 "$((NOW - 10))" ci=red
ok "note: no line since the run started → nothing changes" cmp -s "$E/before" "$WORKERS_DIR/spend.log"
lib spend_note 5 "$((NOW - 1000))" x=1
ok "note: an old four-column line … is never the newest of a later run" eq "$(sed -n 1p "$WORKERS_DIR/spend.log")" "$((NOW - 900))	web	5	1.00"
printf '%s\tweb\t7\t1.00\n' "$((NOW - 5))" >> "$WORKERS_DIR/spend.log"
lib spend_note 7 0 pr=none
ok "… and one written by hand gets the missing columns as -" eq "$(tail -1 "$WORKERS_DIR/spend.log")" "$((NOW - 5))	web	7	1.00	-	-	-	-	-	-	-	-	-	-	pr=none"

printf '1. src/a.ts:3 off by one; fix: use <=\n   - nested detail\n2. src/b.ts:9 leak\n\nNon-blocking:\n- naming\n* wording\n\nRisk: normal — x\nReview verdict: changes %s\n' "$HA" > "$E/rev.md"
ok "findings: blocking before Non-blocking, non-blocking after, top-level items only" eq "$(lib findings_count "$E/rev.md")" "2 2"
# #94: a changes review with no Blocking heading (an older prompt, a fix-check): its unheaded items block
printf '1. src/a.ts:3 off by one\n2. src/b.ts:9 leak\n\nNon-blocking:\n- naming\n\nReview verdict: changes %s\n' "$HA" > "$E/unheaded.md"
ok "findings: a changes review without a Blocking heading → the items before Non-blocking block" eq "$(lib findings_count "$E/unheaded.md")" "2 1"
printf 'Change:\n- adds a flag\n- fixes a typo\n- drops a file\n\n1. src/a.ts:3 off by one\n\nNon-blocking:\n- naming\n\nReview verdict: changes %s\n' "$HA" > "$E/chg.md"
ok "findings: the Change: lines of a review with no Blocking heading are no findings" eq "$(lib findings_count "$E/chg.md")" "1 1"
printf 'Change:\n- adds a flag\n- fixes a typo\n- drops a file\nBlocking:\n1. src/a.ts:3 off by one\n2. src/b.ts:9 leak\nNon-blocking:\n- naming\n\nReview verdict: changes %s\n' "$HA" > "$E/chgnb.md"
ok "findings: no blank line between the Change: items and Blocking: → the blocking items count" eq "$(lib findings_count "$E/chgnb.md")" "2 1"
# #317: a finding that starts "Change:" is a finding, not the Change: heading
printf 'Blocking:\n* Change: the lock is dropped early\n* b second\n\nReview verdict: changes %s\n' "$HA" > "$E/chgitem.md"
ok "findings: an item that starts with Change: counts, and so do the ones after it" eq "$(lib findings_count "$E/chgitem.md")" "2 0"
printf '**Change:**\n- adds a flag\n\nBlocking:\n1. src/a.ts:3 off by one\n\nReview verdict: changes %s\n' "$HA" > "$E/chgbold.md"
ok "… a bold Change: heading still opens the summary" eq "$(lib findings_count "$E/chgbold.md")" "1 0"
printf 'Checked:\n- the tests\n\nBlocking:\n1. src/a.ts:3 off by one\n\nNon-blocking:\n- naming\n\nReview verdict: changes %s\n' "$HA" > "$E/headed.md"
ok "findings: a changes review with a Blocking heading → only its items block" eq "$(lib findings_count "$E/headed.md")" "1 1"
ok "findings: no file → none" eq "$(lib findings_count "$E/none.md")" "0 0"
# #94: what a passed review lists before any heading (what it checked) counts as neither
printf 'Checked:\n1. the tests\n2. the docs\n3. the config\n\nNon-blocking:\n- naming\n\nReview verdict: pass %s\n' "$HA" > "$E/pass.md"
ok "findings: a passed review's list of checks, no Blocking heading → 0 blocking" eq "$(lib findings_count "$E/pass.md")" "0 1"
printf 'I checked:\n- the tests\n\n**Blocking**\n1. src/a.ts:3 off by one\n\n## Non-blocking\n- naming\n- wording\n' > "$E/both.md"
ok "findings: both headings → each part counted, the items before them in neither" eq "$(lib findings_count "$E/both.md")" "1 2"
printf '%s\tweb\treview-50\t1.00\treview\t-\thigh\tfresh\t-\t-\t-\t-\t-\t-\t-\n%s\tweb\t5\t1.00\tfix\t-\t-\tresumed\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 30))" "$((NOW - 20))" >> "$WORKERS_DIR/spend.log"
# a review file in the shape of §8 (#190): one blocking finding left, one demoted, one non-blocking
printf 'Blocking:\n1. [correctness] src/a.ts:3 — off by one\n   Evidence: 3 items give 2\n   Fix: use <=\n2. [style] src/b.ts:9 — naming\n   Evidence: x\nNon-blocking:\n- [docs] a.md:1 — wording\nPre-existing: none\nFindings: 2 blocking, 1 non-blocking, 0 pre-existing\nReview verdict: changes %s\n' "$HA" > "$E/rev8.md"
touch -d "@$NOW" "$E/rev8.md"
lib spend_review_note 5 50 "$E/rev8.md" "$HA" "$((NOW - 100))"
ok "note: a review's verdict, its findings left and the rest, the unit's fix rounds" eq "$(grep -P '\treview-50\t' "$WORKERS_DIR/spend.log" | cut -f15)" "verdict=changes,blocking=1,nonblocking=2,rounds=1,mode=full"
touch -d "@$NOW" "$E/rev.md"
lib spend_review_note 5 50 "$E/rev.md" "$HA" "$((NOW - 100))"
ok "… a file without the block has no valid verdict; its findings are the estimate" eq "$(grep -P '\treview-50\t' "$WORKERS_DIR/spend.log" | cut -f15)" "verdict=none,blocking=2,nonblocking=2,rounds=1,mode=full"
# #390: the outcome names the review's mode: full, light (a light pass of this head), fix-check
mkdir -p "$CANCCU_HOME/reviews"
mode_of() { lib spend_review_note 5 50 "$E/rev.md" "$HA" "$((NOW - 100))"; grep -P '\treview-50\t' "$WORKERS_DIR/spend.log" | cut -f15 | grep -o 'mode=.*'; }
echo fixcheck > "$CANCCU_HOME/reviews/50.mode"
ok "note: a fix-check review is mode=fix-check" eq "$(mode_of)" "mode=fix-check"
echo postpass > "$CANCCU_HOME/reviews/50.mode"
ok "… and so is a post-pass" eq "$(mode_of)" "mode=fix-check"
echo review > "$CANCCU_HOME/reviews/50.mode"; echo "$HA" > "$CANCCU_HOME/reviews/50.light"
ok "… a full review whose head was light is mode=light" eq "$(mode_of)" "mode=light"
echo other > "$CANCCU_HOME/reviews/50.light"
ok "… a light mark of another head is mode=full" eq "$(mode_of)" "mode=full"
rm -f "$CANCCU_HOME/reviews/50.mode" "$CANCCU_HOME/reviews/50.light"

# the dispatcher notes the outcome when it reaps the run, and CI when it checks the PR
env_new spend-reap
{ issue 5 in-progress; } | issues
pr 50 5 $HA pending | prs
state 5 phase=work "started=$((NOW - 600))"
last 5 done
printf '%s\tweb\t5\t2.00\tbuild\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 10))" > "$WORKERS_DIR/spend.log"
dispatch --once
ok "reap: the worker's line names its PR and the fix rounds so far" eq "$(cut -f15 "$WORKERS_DIR/spend.log")" "pr=50,rounds=0"
pr 50 5 $HA red | prs
dispatch --once
ok "check: CI red on its PR is noted on the worker's line, with the wait since the check began" \
  eq "$(cut -f15 "$WORKERS_DIR/spend.log")" "pr=50,rounds=0,ci=red,ci_wait=0"

# #398: a review voided by a push still carries its mode, or the cost report counts it as an old line
env_new spend-void
mkdir -p "$CANCCU_HOME/reviews"; echo fixcheck > "$CANCCU_HOME/reviews/50.mode"
{ issue 5 in-progress; } | issues
p=$(pr 50 5 "$HB" pending); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
state 5 phase=review pr=50 "review_sha=$HA" "started=$((NOW - 600))"
printf '%s\tweb\treview-50\t0.80\treview\t-\thigh\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 10))" > "$WORKERS_DIR/spend.log"
dispatch --once
ok "void: a review voided by a push notes verdict=void and its mode" \
  grep -qP '\treview-50\t.*\tverdict=void,mode=fix-check$' "$WORKERS_DIR/spend.log"

# ---------------------------------------------------------------- the cost per merged PR (canccu-status --spend)

env_new spend-report
printf '%s\t5\t50\tauto-merge\tIssue 5\n' "$((NOW - 10))" > "$CANCCU_HOME/merged.log"
{ printf '%s\tweb\t5\t1.00\n' "$((NOW - 600))"
  printf '%s\tweb\t5\t2.00\tbuild\tclaude-opus-5-5\t-\tfresh\t-\t-\t-\t-\t-\t-\tpr=50\n' "$((NOW - 500))"
  printf '%s\tweb\treview-50\t1.00\treview\tclaude-sonnet-5-5\thigh\tfresh\t-\t-\t-\t-\t-\t-\tverdict=changes\n' "$((NOW - 400))"
  printf '%s\tweb\t5\t?\tfix\tclaude-opus-5-5\t-\tresumed\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 300))"
  printf '%s\tweb\t5\t0.50\tfix\tclaude-opus-5-5\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 200))"
  printf '%s\tweb\tanswer-5\t0.25\tanswer\tclaude-opus-5-5\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 100))"
  printf '%s\tweb\t6\t9.00\tbuild\tclaude-opus-5-5\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 50))"
  printf '%s\tother\t5\t7.00\tbuild\tclaude-opus-5-5\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW - 50))"
  printf '%s\tweb\t5\t3.00\tbuild\tclaude-opus-5-5\t-\tfresh\t-\t-\t-\t-\t-\t-\t-\n' "$((NOW + 100))"; } > "$WORKERS_DIR/spend.log"
rep=$(PATH="$fb:$PATH" "$root/bin/canccu-status" --spend 2>&1)
ok "report: every run of the PR, lost ones and fix rounds too; other units, repos and later runs not" \
  grep -qF 'PR #50 (#5 Issue 5) · 2 fix rounds · $4.75 · 6 runs (1 lost, so at least)' <<<"$rep"
ok "… grouped by model and run type" grep -qE '^  claude-opus-5-5 +fix +2 runs +\$ +0\.50  1 lost$' <<<"$rep"
ok "… the review by its own model" grep -qE '^  claude-sonnet-5-5 +review +1 run +\$ +1\.00$' <<<"$rep"
ok "… a line from before the new columns as model and type -" grep -qE '^  \(default\) +- +1 run +\$ +1\.00$' <<<"$rep"
ok "… and the total over all merged PRs" grep -qF 'all 1 merged PR · $4.75 · 6 runs (1 lost, so at least)' <<<"$rep"
# #157: a run's seconds as column 16 on some lines; old 15-column lines alongside give the same totals
awk -F '\t' -v OFS='\t' 'NR % 2 == 0 { $0 = $0 OFS 120 } { print }' "$WORKERS_DIR/spend.log" > "$E/mixed"
mv "$E/mixed" "$WORKERS_DIR/spend.log"
ok "report: a log of 15- and 16-column lines gives the same report" \
  eq "$(PATH="$fb:$PATH" "$root/bin/canccu-status" --spend 2>&1)" "$rep"
rm "$CANCCU_HOME/merged.log"
ok "report: nothing merged yet → said" grep -q 'no merged PR yet' <<<"$(PATH="$fb:$PATH" "$root/bin/canccu-status" --spend 2>&1)"

# ---------------------------------------------------------------- the test runs of a run (#188)

env_new spend-tests
mkdir -p "$E/cb" "$E/code/web/.git" "$E/wd"
# tu() <id> <command>: a top-level Bash call; res() <id>: its result, after the sleep between them
cat > "$E/cb/claude" <<'EOF2'
#!/bin/bash
tu() { printf '{"type":"assistant","message":{"id":"m%s","content":[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":"%s"}}]}}\n' "$1" "$1" "$2"; }
res() { printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"%s","content":"ok"}]}}\n' "$1"; }
tu a 'tests/run lib/a.sh'; sleep 1; res a
tu b 'git status'; sleep 1; res b
tu c 'tests/runner x'; sleep 1; res c
tu d '  tests/run --affected'; sleep 1; res d
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":4,"total_cost_usd":0.10,"result":"ok","usage":{}}'
EOF2
chmod +x "$E/cb/claude"
run11 env WORKER_RUN_TYPE=build
o=$(tail -1 "$WORKERS_DIR/spend.log" | cut -f15)
ok "tests: two tests/run calls → tests=2 and their summed seconds in the outcome; other commands not" \
  grep -qxE 'test_secs=[23],tests=2' <<<"$o"
lib spend_note 11 0 pr=50
ok "tests: the dispatcher's note keeps the engine's fields" grep -qxE 'test_secs=[23],tests=2,pr=50' <<<"$(tail -1 "$WORKERS_DIR/spend.log" | cut -f15)"
run11 env WORKER_RUN_TYPE=build WORKER_TEST_CMD='make test'
ok "tests: another TEST_CMD → those calls are not counted, the outcome stays -" eq "$(tail -1 "$WORKERS_DIR/spend.log" | cut -f15)" "-"
env_new spend-testcmd
{ issue 10 ready; } | issues
dispatch --once
ok "tests: the dispatcher passes TEST_CMD (default tests/run) to the engine" eq "$(env_of '#10 ' WORKER_TEST_CMD)" "tests/run"

# ---------------------------------------------------------------- canccu-status --kpi (#188)

env_new spend-kpi
export CLAUDE_CONFIG_DIR=$E/claude
lt=$CLAUDE_CONFIG_DIR/projects/$(sed 's/[^A-Za-z0-9]/-/g' <<<"$CANCCU_HOME/leader")
mkdir -p "$lt"
u() { printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","usage":{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s}}}\n' "$@"; }
{ u 2030-11-05T10:00:00.000Z m1 10 20 300 40
  u 2030-11-05T10:00:01.000Z m1 10 20 300 40   # the same message's next block: counted once
  u 2030-11-05T11:00:00.000Z m2 1 2 3 4
  echo '{"type":"user","timestamp":"2030-11-05T11:00:00.000Z","message":{"content":"hi"}}'
  echo 'not json'
  u 2030-10-20T11:00:00.000Z m0 9 9 9 9; } > "$lt/a.jsonl"     # older than 7 days
u 2030-11-04T23:59:59.000Z m3 100 200 0 0 > "$lt/b.jsonl"
touch -d "@$NOW" "$lt"/*.jsonl   # a transcript older than the window is not read
d5=$(date -u -d 2030-11-05T08:00:00Z +%s) d3=$(date -u -d 2030-11-03T08:00:00Z +%s)
{ printf '%s\tweb\t5\t1.00\tbuild\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\ttest_secs=60,tests=2,pr=50\t100\n' "$d5"
  printf '%s\tweb\t6\t1.00\tfix\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\ttest_secs=200,tests=1\t300\n' "$d5"
  printf '%s\tweb\t6\t1.00\tfix\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\tpr=51\t300\n' "$d5"
  printf '%s\tother\t6\t1.00\tfix\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\ttest_secs=999,tests=1\t300\n' "$d5"
  printf '%s\tweb\t7\t1.00\tbuild\t-\t-\tfresh\t-\t-\t-\t-\t-\t-\ttest_secs=10,tests=1\t50\n' "$d3"; } > "$WORKERS_DIR/spend.log"
{ echo '2030-11-05T09:00:00Z #5 pinged @octo as review-bot: accept'
  echo '2030-11-05T10:00:00Z #6 pinged @octo as review-bot: plan'
  echo '2030-11-05T10:00:01Z #6 started a worker'
  echo '2030-11-04 08:00:00 #7 pinged @octo as review-bot: question'; } > "$CANCCU_HOME/dispatch.log"
f() { printf '%s\t%s\t%s\t%s\t%s\t-\t-\t-\tx\n' "$@"; }
{ f 2030-11-05T08:00:00Z 1 po ask accept
  f 2030-11-05T08:01:00Z 2 po ask needs-you
  f 2030-11-05T08:02:00Z 3 po interrupt dispatcher
  f 2030-11-05T08:03:00Z 4 - info closed
  f 2030-11-05T08:04:00Z 5 - info step-done
  f 2030-11-04T08:00:00Z 6 leader ask needs-you; } > "$CANCCU_HOME/events"
kpi=$(PATH="$fb:$PATH" "$root/bin/canccu-status" --kpi 2>&1)
ok "kpi: the four blocks, the last 7 days, newest first" eq "$kpi" "leader tokens per day (input · output · cache read · cache write):
  2030-11-05  11 · 22 · 303 · 44
  2030-11-04  100 · 200 · 0 · 0
  2030-11-03  none
  2030-11-02  none
  2030-11-01  none
  2030-10-31  none
  2030-10-30  none
test runs per day (TEST_CMD calls in runs: count · median · longest):
  2030-11-05  3 · median 30s · longest 200s
  2030-11-04  none
  2030-11-03  1 · median 10s · longest 10s
  2030-11-02  none
  2030-11-01  none
  2030-10-31  none
  2030-10-30  none
pings per day:
  2030-11-05  2
  2030-11-04  1
  2030-11-03  0
  2030-11-02  0
  2030-11-01  0
  2030-10-31  0
  2030-10-30  0
feed lines per day (po ask · po interrupt · leader ask · info):
  2030-11-05  2 · 1 · 0 · 2
  2030-11-04  0 · 0 · 1 · 0
  2030-11-03  0 · 0 · 0 · 0
  2030-11-02  0 · 0 · 0 · 0
  2030-11-01  0 · 0 · 0 · 0
  2030-10-31  0 · 0 · 0 · 0
  2030-10-30  0 · 0 · 0 · 0"
rm -rf "$lt"
ok "kpi: no leader transcripts → leader: none" eq "$(PATH="$fb:$PATH" "$root/bin/canccu-status" --kpi 2>&1 | head -1)" "leader: none"
rm -f "$WORKERS_DIR/spend.log" "$CANCCU_HOME/dispatch.log" "$CANCCU_HOME/events"
ok "kpi: no spend log, log or feed → the blocks still print, empty" \
  eq "$(PATH="$fb:$PATH" "$root/bin/canccu-status" --kpi 2>&1 | grep -c 'per day')" 3
unset CLAUDE_CONFIG_DIR

echo "canccu-spend tests: $npass passed, $nfail failed"
(( nfail == 0 ))
