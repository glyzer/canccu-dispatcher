#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-dispatch2.sh — offline tests for canccu-dispatch, continued: log times, the state
# format, the holds of a pass, run exits and crashes, one PR with its contract change (the
# harness: tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# ---------------------------------------------------------------- log times and the state format

env_new log-utc
dispatch --once
ok "log: a line starts with its UTC time and a Z" \
  grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$CANCCU_HOME/dispatch.log"
ok "… the test clock's time, whatever the host's zone" grep -q '^2030-11-05T12:00:00Z ' <<<"$(TZ=JST-9 lib log x)"

# units in flight across the upgrade: a running worker, a needs-you and a merge; the pass after
# the migration does to them what it does with the format file already there
fmt_env() {
  env_new "$1"
  { issue 5 in-progress; issue 6 needs-you; issue 7 in-progress; } | issues
  pr 70 7 $HA green | prs
  json pr70.json '{"state": "OPEN", "title": "feat: seven", "headRefOid": "'$HA'", "autoMergeRequest": {"enabledAt": "2030-11-05T11:00:00Z"}}'
  route 'pr view 70 *' pr70.json
  state 5 phase=work "started=$NOW" color=0; live_lock 5
  state 6 phase=needs-you "reason=the worker stopped: crashed (exit 1)" color=1
  state 7 phase=merging pr=70 how=auto merge_sha=$HA "merge_at=$((NOW - 60))" color=2
}
fmt_env fmt-before; echo 1 > "$CANCCU_HOME/state.format"
dispatch --once; base_out=$(grep -v 'state format' "$E/out" | cut -c22-); base_gh=$(cat "$FAKE/gh.log")
base_st=$(for n in 5 6 7; do cat "$CANCCU_HOME/state/$n"; done)
fmt_env fmt-upgrade
dispatch --once
ok "state format: a project without state.format is migrated to 6" eq "$(cat "$CANCCU_HOME/state.format")" 6
ok "… the migration is logged" grep -qE '^[0-9TZ:-]{20} state format 0 → 1: ' "$CANCCU_HOME/dispatch.log"
ok "… step by step (1 → 2: the owner of the waiting units)" \
  grep -qE '^[0-9TZ:-]{20} state format 1 → 2: the owner of 1 waiting unit\(s\) set' "$CANCCU_HOME/dispatch.log"
ok "… 2 → 3: workflow v2's fields start empty (#216)" \
  grep -qE "^[0-9TZ:-]{20} state format 2 → 3: no field changes \(workflow v2's new fields start empty\)" "$CANCCU_HOME/dispatch.log"
ok "… 3 → 4: round_from starts empty" \
  grep -qE "^[0-9TZ:-]{20} state format 3 → 4: no field changes \(round_from starts empty\)" "$CANCCU_HOME/dispatch.log"
ok "… 4 → 5: no step is finished here, so none is marked (#277)" \
  grep -qE "^[0-9TZ:-]{20} state format 4 → 5: 0 step\(s\) that may be finished marked" "$CANCCU_HOME/dispatch.log"
ok "… 5 → 6: run_branch_head starts empty (#442)" \
  grep -qE "^[0-9TZ:-]{20} state format 5 → 6: no field changes \(run_branch_head starts empty\)" "$CANCCU_HOME/dispatch.log"
ok "… the needs-you unit in flight gets its owner (#70)" eq "$(st 6 owner)" po
ok "… the pass then handles the work, needs-you and merging units as before (state)" \
  eq "$(for n in 5 6 7; do cat "$CANCCU_HOME/state/$n"; done)" "$base_st"
ok "… (GitHub calls)" eq "$(cat "$FAKE/gh.log")" "$base_gh"
ok "… (pane lines)" eq "$(grep -v 'state format' "$E/out" | cut -c22-)" "$base_out"
dispatch --once
ok "… the next start migrates nothing (one line per step, 0 → 1 → 2 → 3 → 4 → 5 → 6)" eq "$(grep -c 'state format' "$CANCCU_HOME/dispatch.log")" 6
echo 9 > "$CANCCU_HOME/state.format"; : > "$FAKE/gh.log"
dispatch --once; rc=$?
ok "state format 9: the start stops" eq "$rc" 1
ok "… with the message" grep -qF 'state format 9 is newer than this release knows (6); install a newer release' "$E/out"
ok "… before any pass (no GitHub call)" eq "$(wc -l < "$FAKE/gh.log")" 0
ok "… and the file is left as it was" eq "$(cat "$CANCCU_HOME/state.format")" 9
ok "--dry-run with state format 9 stops too" \
  grep -qF 'is newer than this release knows' <<<"$(PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --dry-run 2>&1)"
fmt_env fmt-2to3; echo 2 > "$CANCCU_HOME/state.format"
before=$(cd "$CANCCU_HOME/state" && cat 5 6 7)
ok "state format 2 → 3 with units in flight: the migration says so (#216)" eq "$(lib state_migrate_3)" "no field changes (workflow v2's new fields start empty)"
ok "… and changes no unit" eq "$(cd "$CANCCU_HOME/state" && cat 5 6 7)" "$before"
dispatch --once
ok "… a start migrates it: format 6, four migration lines" \
  eq "$(cat "$CANCCU_HOME/state.format") $(grep -c 'state format' "$CANCCU_HOME/dispatch.log")" "6 4"
rm -f "$CANCCU_HOME/state.format"
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --dry-run > "$E/dry" 2>&1
ok "--dry-run on an old project says it would migrate, and writes nothing" \
  eq "$(grep -c 'would: migrate the state format 0 → 1' "$E/dry") $([ -e "$CANCCU_HOME/state.format" ] && echo written || echo none)" "1 none"
ok "… all six migrations, each said once (#307)" eq "$(grep -c 'would: migrate the state format' "$E/dry")" 6

# ---------------------------------------------------------------- holds: low disk, GitHub rate limit

# fake df: the free MB in $FAKE/df_mb (plenty without it), for any path
cat > "$fb/df" <<'EOF2'
#!/usr/bin/env bash
printf 'Filesystem 1048576-blocks Used Available Capacity Mounted on\nfake 99999 1 %s 1%% /\n' "$(cat "$FAKE/df_mb" 2>/dev/null || echo 99999)"
EOF2
chmod +x "$fb/df"
status() { PATH="$fb:$PATH" "$root/bin/canccu-status" 2>&1; }

env_new disk-low
{ issue 3 ready; } | issues
echo 100 > "$FAKE/df_mb"
dispatch --once; dispatch --once
ok "disk: below DISK_MIN_MB a ready issue does not start" not started 3
ok "… the hold is logged once over two passes" \
  eq "$(grep -c "disk: 100 MB free for $WORKERS_DIR, below DISK_MIN_MB (200); nothing new starts" "$CANCCU_HOME/dispatch.log")" 1
ok "canccu-status shows the low disk" grep -qF ' · disk low: 100 MB (DISK_MIN_MB 200)' <<<"$(status)"
state 7 phase=limited; { issue 3 ready; issue 7 in-progress; } | issues
dispatch --once
ok "… the disk hold holds no resume of started work" eq "$(not started 3 && echo held) $(st 7 phase)" "held work"
rm -f "$CANCCU_HOME/state/7"; { issue 3 ready; } | issues
echo 500 > "$FAKE/df_mb"
dispatch --once
ok "… with 500 MB free the next pass starts it" started 3
ok "… and logs the clear line" grep -q 'disk: 500 MB free again; starts resume$' "$CANCCU_HOME/dispatch.log"
ok "canccu-status: no disk part once it cleared" not grep -qF 'disk low' <<<"$(status)"
rm -f "$FAKE/df_mb"
env_new status-accepts
ok "canccu-status names the accept channels: all by default" grep -qx 'accepts: all' <<<"$(status)"
env_new status-accepts-some "ACCEPT_CHANNELS='label ship'"
ok "… or the ones ACCEPT_CHANNELS lists" grep -qx 'accepts: label ship' <<<"$(status)"

# fake gh in front of the harness's: $FAKE/limit-once makes the next issue list answer with a
# rate limit (once)
mv "$fb/gh" "$fb/gh.real"
cat > "$fb/gh" <<'EOF2'
#!/usr/bin/env bash
if [ -e "$FAKE/limit-once" ] && [ "$1 $2" = "issue list" ]; then
  rm -f "$FAKE/limit-once"; echo "gh: API rate limit exceeded for user ID 1. (HTTP 403)" >&2; exit 1
fi
exec "$(dirname "$0")/gh.real" "$@"
EOF2
chmod +x "$fb/gh"

env_new gh-limit
{ issue 3 ready; } | issues
json ratelimit.json "{\"resources\": {\"core\": {\"reset\": $((NOW + 600))}}}"
route 'api rate_limit*' ratelimit.json
touch "$FAKE/limit-once"
dispatch --once
ok "rate limit: a read that hits it writes gh_limit with the reset" eq "$(cat "$CANCCU_HOME/gh_limit" 2>/dev/null)" $((NOW + 600))
ok "… (read from gh api rate_limit)" has gh.log "api rate_limit"
ok "canccu-status shows the rate limit" grep -qF " · GitHub rate limit until $(date -u -d "@$((NOW + 600))" +%FT%TZ)" <<<"$(status)"
: > "$FAKE/gh.log"
dispatch --once; dispatch --once
ok "… the next passes make no gh call" eq "$(wc -l < "$FAKE/gh.log")" 0
ok "… and log the pause once" \
  eq "$(grep -c "GitHub rate limit: passes pause until $(date -u -d "@$((NOW + 600))" +%FT%TZ)$" "$CANCCU_HOME/dispatch.log")" 1
ok "… the pass did not end early" not grep -q "the pass ended early" "$E/out"
CANCCU_NOW=$((NOW + 601)) dispatch --once
ok "… after the reset the over line" grep -q 'GitHub rate limit over; passes resume$' "$CANCCU_HOME/dispatch.log"
ok "… the file goes" not test -e "$CANCCU_HOME/gh_limit"
ok "… and the pass runs" started 3

env_new gh-limit-secondary
lib eval 'CANCCU_MUT_TO_LOG=1; mut_out sh -c "echo \"You have exceeded a secondary rate limit\" >&2; exit 1"' > /dev/null
ok "rate limit: a write that hits the secondary limit pauses 15 minutes" eq "$(cat "$CANCCU_HOME/gh_limit" 2>/dev/null)" $((NOW + 900))
ok "… without asking GitHub for the reset" hasnt gh.log "rate_limit"
rm -f "$CANCCU_HOME/gh_limit"
lib eval 'ghj issue view 5 --json body' > /dev/null
ok "rate limit: a read with another error writes nothing" not test -e "$CANCCU_HOME/gh_limit"
mv -f "$fb/gh.real" "$fb/gh"

# ---------------------------------------------------------------- canccu-stop --forget

stop() { PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-stop" "$@" > "$E/out" 2>&1; }
env_new stop-forget
{ issue 21 needs-you; issue 22 needs-you,blocked; } | issues
state pkg-4-thing pkg=4 step=1 members="21 22" phase=needs-you pr=70 branch=pkg-4-thing
wt="$WORKERS_DIR/worktrees/web/pkg-4-thing"; mkdir -p "$wt"; echo x > "$wt/file"
live_lock pkg-4-thing; : > "$WORKERS_DIR/web-pkg-4-thing.id"; : > "$WORKERS_DIR/web-pkg-4-thing.nudge"
mkdir -p "$CANCCU_HOME/blocked"; : > "$CANCCU_HOME/blocked/22"
stop --forget 21
ok "--forget: the run is stopped" grep -q '^--kill web pkg-4-thing$' "$FAKE/worker.log"
ok "… no state file" not test -e "$CANCCU_HOME/state/pkg-4-thing"
ok "… no worktree" not test -e "$wt"
ok "… (git worktree remove --force)" grep -qF "worktree remove --force $wt" "$FAKE/git.log"
ok "… no run lock, .id or .nudge" eq "$(compgen -G "$WORKERS_DIR/*pkg-4-thing*" | wc -l)" 0
ok "… the labels removed from each member" \
  eq "$(grep -c -e 'issue edit 21 -R example-org/web --remove-label needs-you$' -e 'issue edit 22 -R example-org/web --remove-label needs-you$' "$FAKE/gh.log")" 2
ok "… the PR and the branch are left alone" hasnt gh.log "pr "
ok "… the log line" grep -qF '#pkg-4-thing forgotten (canccu-stop --forget): runs stopped, state and worktree removed, labels cleared' "$CANCCU_HOME/dispatch.log"
stop --forget 21; rc=$?
ok "… a second call: nothing to forget, exit 0" eq "$(cat "$E/out") $rc" "nothing to forget for #21 0"

# ---------------------------------------------------------------- run exits: denials, crashes, starting (#133)

DEN=$'PR opened.\n\nPermission denials (information):\nBash git push --force\nWrite /etc/x'
# den_env <name>: issue 5's worker finished with denials, its PR #50 at $FAKE_MERGED, its worktree there
den_env() {
  env_new "$1"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 "${2:-$FAKE_MERGED}"); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
  mkdir -p "$WORKERS_DIR/worktrees/web/issue-5"; touch "$FAKE/branch"   # the fake git's HEAD: $FAKE_MERGED
  state 5 phase=work "started=$NOW" pr=50; last 5 done "$DEN"
}
den_env denied-clean
dispatch --once
ok "denials, PR head = worktree HEAD, clean → worker done" grep -q '#5 worker done' "$CANCCU_HOME/dispatch.log"
ok "… no needs-you" hasnt gh.log "needs-you"
den_env denied-head "$HA"
dispatch --once
ok "denials, PR head differs → needs-you: denied commands and left work" \
  grep -qF "#5 needs-you: the worker's run was denied commands and left work its PR does not have (worktree ${FAKE_MERGED:0:7}, PR ${HA:0:7}, 0 uncommitted files)" "$CANCCU_HOME/dispatch.log"
ok "… its body lists the denials" grep -q 'issue comment 5 .*Bash git push --force.*Write /etc/x' "$FAKE/gh.log"
den_env denied-dirty
echo ' M src/a.ts' > "$FAKE/dirty"
dispatch --once
ok "denials, clean head but one uncommitted file → the same needs-you" \
  grep -qF "needs-you: the worker's run was denied commands and left work its PR does not have (worktree ${FAKE_MERGED:0:7}, PR ${FAKE_MERGED:0:7}, 1 uncommitted files)" "$CANCCU_HOME/dispatch.log"
den_env denied-gone; rm -rf "$WORKERS_DIR/worktrees/web/issue-5"
dispatch --once
ok "denials, the worktree gone → a mismatch" grep -qF "needs-you: the worker's run was denied commands and left work" "$CANCCU_HOME/dispatch.log"
den_env denied-no-pr; echo '[]' > "$FAKE/prs.json"; state 5 phase=work "started=$NOW"
dispatch --once
ok "denials, no PR → needs-you: denied commands and opened no PR" \
  grep -qF "#5 needs-you: the worker's run was denied commands and opened no PR" "$CANCCU_HOME/dispatch.log"

env_new crash-retry
{ issue 5 in-progress; } | issues
state 5 phase=work "started=$NOW"; last 5 'crashed (exit 1)' boom
dispatch --once
ok "crash: one fresh run with the handoff (kind crash)" \
  grep -q '^--quiet --name #5 --fresh web 5 Rules for this run: .*Your earlier run ended without finishing (crashed (exit 1))\. Continue the task from where the branch and this handoff leave it\.' "$FAKE/worker.log"
ok "… the retry log line" grep -qF '#5 the worker stopped (crashed (exit 1)); one fresh run with the handoff (try 1 of 1)' "$CANCCU_HOME/dispatch.log"
ok "… no needs-you" hasnt gh.log "needs-you"
ok "… crash_tries 1, phase work" eq "$(st 5 crash_tries) $(st 5 phase)" "1 work"
rm -f "$WORKERS_DIR/web-5.lock"; last 5 'crashed (exit 1)' boom
dispatch --once
ok "… a second crash → needs-you: the worker stopped: crashed (exit 1)" \
  grep -qF '#5 needs-you: the worker stopped: crashed (exit 1)' "$CANCCU_HOME/dispatch.log"
env_new crash-then-done
{ issue 5 in-progress; } | issues
p=$(pr 50 5 $HA); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
state 5 phase=work "started=$NOW" crash_tries=1; last 5 done 'all pushed'
dispatch --once
ok "crash: a done exit clears crash_tries" eq "$(st 5 crash_tries)" ""
env_new crash-no-slot
{ issue 5 in-progress; } | issues
state 5 phase=work "started=$NOW"; last 5 'crashed (exit 1)' boom; touch "$FAKE/refuse"
dispatch --once
ok "crash, no slot: the unit waits for one (phase retry)" eq "$(st 5 phase) $(st 5 crash_tries)" "retry 1"
rm -f "$FAKE/refuse"; dispatch --once
ok "… and runs once there is one" grep -q 'Your earlier run ended without finishing (crashed (exit 1))' "$FAKE/worker.log"

env_new starting-killed
{ issue 5 in-progress; } | issues
state 5 phase=starting prev_phase=needs-you "started=$((NOW - 120))"
dispatch --once
ok "starting, no live run, no exit report → the crash path, killed while starting" \
  grep -qF '#5 the worker stopped (killed while starting); one fresh run with the handoff (try 1 of 1)' "$CANCCU_HOME/dispatch.log"
env_new starting-live
{ issue 5 in-progress; } | issues
state 5 phase=starting prev_phase=needs-you "started=$((NOW - 120))"; live_lock 5
dispatch --once
ok "starting with a live run → left alone" eq "$(st 5 phase) $(grep -c '#5 ' "$CANCCU_HOME/dispatch.log")" "starting 0"

env_new start-refused
{ issue 5 in-progress; } | issues
state 5 phase=limited "started=$((NOW - 3600))"; touch "$FAKE/refuse-5"
dispatch --once
ok "the engine refuses the start (SLOT_REFUSED) → the phase is back to what it was" \
  eq "$(st 5 phase)|$(st 5 prev_phase)|$(st 5 started)" "limited||$((NOW - 3600))"
ok "… the run was asked for" grep -q 'web 5 ' "$FAKE/worker.log"
env_new start-refused-new
{ issue 3 ready; } | issues; touch "$FAKE/refuse-3"
dispatch --once
ok "… a new issue refused: no state left behind" not test -e "$CANCCU_HOME/state/3"
env_new start-ok
{ issue 3 ready; } | issues
dispatch --once
ok "a start: phase work, prev_phase cleared" eq "$(st 3 phase)|$(st 3 prev_phase)" "work|"

# ---------------------------------------------------------------- one PR with its contract change (#152)

# The repo's rules decide whether a contract change needs a contract PR first; with one PR per
# package, the unit's own PR (not on <branch>-contract) carries the contract file and its
# consumers and flows like any other: no draft wait, only a Maintainer accept line asks the user.
CFILES='[{"filename": "docs/contracts/a.md"}, {"filename": "src/a.ts"}]'
env_new contract-one-pr
{ issue 5 in-progress; } | issues
p=$(PR_BRANCH=5-add-screen pr 50 5 $HA); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
json files50.json "$CFILES"; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
state 5 phase=work "started=$NOW" branch=5-add-screen; last 5 done 'PR opened.'
dispatch --once; dispatch --once
ok "contract change in the unit's own PR: from work to review" grep -q -- '--key review-50' "$FAKE/worker.log"
ok "… no draft wait, no contract wait, no needs-you" \
  eq "$(st 5 phase) $(st 5 contract_merged)|$(grep -c needs-you "$FAKE/gh.log")" "review |0"
# cenv <name> <verdict line>: the same PR's posted verdict on HA
cenv() {
  PR_BRANCH=5-add-screen review_env "$1" "$2" review
  json files50.json "$CFILES"; echo branch=5-add-screen >> "$CANCCU_HOME/state/5"
}
cenv contract-one-pr-pass 'Review verdict: pass'
dispatch --once
ok "… its passing review classifies by today's rules: auto before AUTO_MERGE_UNTIL" \
  has gh.log "pr merge 50 -R example-org/web --auto --match-head-commit $HA"
cenv contract-one-pr-maccept $'Maintainer accept: breaks the contract\nReview verdict: pass'
dispatch --once
ok "… with Maintainer accept: breaks the contract → waits for the product owner" \
  eq "$(st 5 phase)|$(grep -c 'pr merge' "$FAKE/gh.log")" "accept|0"
ok "… with the reason" has gh.log "Why you: maintainer accept: breaks the contract"

# ---------------------------------------------------------------- Testing: and Revert: in the PR body (#192)

# benv <name> <body> [branch]: issue 5 in check on its green PR 50 with that body (PR_LINES=0:
# the harness adds no Testing:/Revert: lines of its own)
benv() {
  local p br=${3:-5-thing}
  env_new "$1"
  { issue 5 in-progress; } | issues
  p=$(PR_LINES=0 PR_BRANCH=$br pr 50 5 $HA green "" false "$2"); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
  json files50.json '[{"filename": "src/a.ts"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  state 5 phase=check "check_at=$NOW" pr=50 branch=5-thing
  echo sid > "$WORKERS_DIR/web-5.id"
}
BSEND='PR #50 needs `Testing:` and `Revert:` lines in its body (after Verification run:). Edit the body only (gh pr edit 50 --body-file <file>); no code change, no push.'
benv body-no-testing $'Closes #5\nVerification run: tests/run, green\nRevert: plain revert'
dispatch --once
ok "body lines: a PR body without Testing: → the worker is resumed with the text" grep -qF "$BSEND" "$FAKE/worker.log"
ok "… body_lines is set, no reviewer starts" eq "$(st 5 body_lines) $(grep -c -- '--key review-' "$FAKE/worker.log")" "50 0"
ok "… logged" grep -qF '#5 PR #50: body lacks Testing:/Revert:; the worker adds them' "$CANCCU_HOME/dispatch.log"
ok "… not a fix round" eq "$(st 5 fixes)" ""
: > "$FAKE/worker.log"; sed -i '/^phase=/d' "$CANCCU_HOME/state/5"; echo phase=check >> "$CANCCU_HOME/state/5"
rm -f "$WORKERS_DIR"/web-5.lock
dispatch --once
ok "body lines: the same PR still without it on the next pass → the review, not needs-you" \
  eq "$(grep -c -- '--key review-50' "$FAKE/worker.log") $(st 5 phase) $(grep -c needs-you "$FAKE/gh.log")" "1 review 0"
ok "… no second send-back" not grep -qF "$BSEND" "$FAKE/worker.log"
ok "… the review prompt says the lines are missing: a [criterion] finding" \
  grep -qF 'The PR body lacks a `Testing:` line: raise a `[criterion]` finding for it.' "$FAKE/worker.log"

benv body-both $'Closes #5\n- **Testing:** tests/a.sh failed before, passes now\n- `Revert:` plain revert'
dispatch --once
ok "body lines: a body with both lines (markdown marks too) goes straight to review" \
  eq "$(grep -c -- '--key review-50' "$FAKE/worker.log") $(grep -cF 'needs `Testing:`' "$FAKE/worker.log") $(st 5 body_lines)" "1 0 "

benv body-plan $'Plan for #5\nTier: plan'
dispatch --once
ok "body lines: a plan PR is not sent back" eq "$(grep -cF 'needs `Testing:`' "$FAKE/worker.log") $(st 5 body_lines)" "0 "

# the contract PR 51 beside the unit's draft PR 50 (as tests/canccu-merge.sh's cfix), closing nothing
benv body-contract 'Closes #5' 5-thing
c=$(PR_LINES=0 PR_BRANCH=5-thing-contract pr 51 0 "$HB" green "" false $'Refs #5\nthe unit'"'"'s own PR implements #5' | jq '.closingIssuesReferences = []')
printf '%s\n' "$(PR_LINES=0 PR_BRANCH=5-thing pr 50 5 $HA green "" true 'Closes #5')" "$c" | prs
json pr51.json "$(detail "$c" 2030-11-05T10:00:00Z)"; route 'pr view 51 *' pr51.json
json files51.json '[{"filename": "contracts/a.yaml"}]'; route 'api --paginate repos/example-org/web/pulls/51/files*' files51.json
dispatch --once
ok "body lines: a contract PR is not sent back" \
  eq "$(grep -cF 'needs `Testing:`' "$FAKE/worker.log") $(st 5 body_lines) $(grep -c -- '--key review-51' "$FAKE/worker.log")" "0  1"

# ---------------------------------------------------------------- the containers runs leave (#238)

# ctr <id> <name> <state> <tag label> <compose project>: a line of the fake docker's listing,
# started 3 days before the tests' clock
ctr() { printf '%s\t%s\t%s\t2030-11-02 12:00:00 +0000 UTC\t%s\t%s\n' "$@"; }

# a merge: the unit's worker, answerer and PR reviewer containers go, with the Compose network and
# volume of its run; another unit's and an untagged one stay
env_new ctr-merge
state 5 phase=merging pr=50 how=auto merge_sha=$HA
json pr50.json '{"state": "MERGED", "title": "feat: thing"}'; route 'pr view 50 *' pr50.json
json issue5.json '{"state": "CLOSED", "labels": []}'; route 'issue view 5 *' issue5.json
{ ctr c1 web5-pg running canccu_web_5 ""; ctr c2 web-db-1 running "" canccu_web_review-50
  ctr c3 ans running canccu_web_answer-5 ""; ctr c4 demo-app running "" demo; ctr c5 other running canccu_web_6 ""
  ctr c6 tools-pg running canccu_tools_5 ""; } > "$FAKE/docker.containers"
printf 'v1\tv1\t-\t-\t\tcanccu_web_review-50\nv2\tv2\t-\t-\t\tdemo\n' > "$FAKE/docker.volumes"
printf 'n1\tweb_default\t-\t-\t\tcanccu_web_review-50\n' > "$FAKE/docker.networks"
state 6 phase=work
dispatch --once
ok "containers: a merged unit's go, with their volumes" grep -qx 'rm -f -v c1 c2 c3' "$FAKE/docker.log"
ok "… its Compose network and volume too" eq "$(grep -cx -e 'network rm n1' -e 'volume rm v1' "$FAKE/docker.log")" 2
ok "… logged" grep -qF '#5: removed container web5-pg container web-db-1 container ans network web_default volume v1' "$CANCCU_HOME/dispatch.log"
ok "… an open unit's, an untagged one and another project's stay" eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')" "c4 c5 c6 "
ok "… and the sweep finds nothing more to remove" eq "$(grep -c 'rm ' "$FAKE/docker.log")" 3

# a unit closed without a merge loses its containers too
env_new ctr-closed
state 8 phase=needs-you pr=80
json pr80.json '{"state": "CLOSED", "title": "feat: other"}'; route 'pr view 80 *' pr80.json
json issue8.json '{"state": "CLOSED", "labels": []}'; route 'issue view 8 *' issue8.json
ctr c8 pkg8-pg running canccu_web_8 "" > "$FAKE/docker.containers"
dispatch --once
ok "containers: a unit closed unmerged: they go" eq "$(grep -cx 'rm -f -v c8' "$FAKE/docker.log") $(grep -c '#8: removed container pkg8-pg' "$CANCCU_HOME/dispatch.log")" "1 1"

# canccu-stop --forget drops the unit: its containers go with it
env_new ctr-forget
{ issue 21 needs-you; } | issues
state 21 phase=needs-you pr=70
ctr c9 rev running "" canccu_web_review-70 > "$FAKE/docker.containers"
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-stop" --forget 21 > "$E/out" 2>&1
ok "containers: canccu-stop --forget removes the unit's" grep -qx 'rm -f -v c9' "$FAKE/docker.log"

# the sweep of each pass: a tag no unit, no live run and no planner holds goes (a crashed run of a
# unit dropped since); the others stay. A dry run removes nothing.
env_new ctr-sweep
{ issue 5 in-progress; } | issues
state 5 phase=needs-you pr=50
live_lock 9
printf 'repo=web\nkey=7\nkind=worker\npid=999999\nwindow=\n' > "$WORKERS_DIR/web-7.lock"   # its run crashed
mkdir -p "$WORKERS_DIR/worktrees/web/plan-12"
{ ctr c1 web5-pg running canccu_web_5 ""; ctr c2 rev-db running "" canccu_web_review-50; ctr c3 pkg7-pg exited canccu_web_7 ""
  ctr c4 live running canccu_web_9 ""; ctr c5 plan running canccu_web_plan-12 ""; ctr c6 tools running canccu_tools_7 ""
  ctr c7 demo running "" demo; } > "$FAKE/docker.containers"
printf 'v7\tv7\t-\t-\tcanccu_web_7\t\n' > "$FAKE/docker.volumes"
dispatch --dry-run
ok "sweep: a dry run removes nothing" eq "$(grep -c 'rm ' "$FAKE/docker.log")" 0
ok "… and says what it would" grep -qF 'would: docker rm -f -v c3' "$E/out"
dispatch --once
ok "sweep: a gone unit's container and volume are removed" eq "$(grep -cx -e 'rm -f -v c3' -e 'volume rm v7' "$FAKE/docker.log")" 2
ok "… nothing else" eq "$(grep -c 'rm ' "$FAKE/docker.log")" 2
ok "… logged" grep -qF 'sweep (no unit or run holds them): removed container pkg7-pg volume v7' "$CANCCU_HOME/dispatch.log"
ok "… an open unit's, its reviewer's, a live run's, a planner's, another project's and an untagged one stay" \
  eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')" "c1 c2 c4 c5 c6 c7 "
rm "$FAKE/docker.containers"; PATH="$fb:/usr/bin:/bin" lib containers_sweep
ok "sweep: no docker listing, nothing to do" eq "$(grep -c 'rm ' "$FAKE/docker.log")" 2

# projects whose names differ in _ and -: each one's sweep takes only its own tags (#317)
env_new ctr-names
for p in web_x web-x web--x; do cp -r "$CANCCU_HOME" "$CANCCU_ROOT/projects/$p"; done
{ ctr c1 a running canccu_web_7 ""; ctr c2 b running canccu_web_x_7 ""; ctr c3 c running canccu_web-x_7 ""
  ctr c4 d running canccu_web--x_7 ""; } > "$FAKE/docker.containers"
CANCCU_PROJECT=web_x lib containers_sweep
ok "sweep: web_x removes its own run's container, not web's, web-x's or web--x's" eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')" "c1 c3 c4 "
CANCCU_PROJECT=web lib containers_sweep
ok "… web does not take web_x's tags for its own" eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')" "c3 c4 "
CANCCU_PROJECT=web--x lib containers_sweep
ok "… web--x removes only its own" eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')" "c3 "

# a unit of web_x open at the upgrade from 0.3 has objects under the old tag canccu_web-x_<key>:
# its end removes them too, unless a project web-x owns that tag
env_new ctr-oldtag
cp -r "$CANCCU_HOME" "$CANCCU_ROOT/projects/web_x"
printf 'phase=needs-you\npr=70\n' > "$CANCCU_ROOT/projects/web_x/state/7"
{ ctr c1 a running canccu_web-x_7 ""; ctr c2 b running "" canccu_web-x_review-70; ctr c3 c running canccu_web_x_7 ""; } > "$FAKE/docker.containers"
printf 'v1\tv1\t-\t-\t\tcanccu_web-x_7\n' > "$FAKE/docker.volumes"
CANCCU_PROJECT=web_x lib containers_sweep
ok "old tags: an open unit's objects under the old tag stay at the sweep" eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')" "c1 c2 c3 "
CANCCU_PROJECT=web_x lib unit_containers_rm 7
ok "… the unit's end removes them with the new ones, volume too" eq "$(cut -f1 "$FAKE/docker.containers" | tr '\n' ' ')[$(cat "$FAKE/docker.volumes")]" "[]"
mkdir -p "$CANCCU_ROOT/projects/web-x"
ok "… a project web-x owns the old tag: web_x's unit leaves it alone" eq "$(CANCCU_PROJECT=web_x lib unit_tags 7 | tr '\n' ' ')" "canccu_web_x_7 canccu_web_x_answer-7 canccu_web_x_review-70 "
rm -r "$CANCCU_ROOT/projects/web-x"
ok "… web has no _: no old tag" eq "$(lib unit_tags 5 | tr '\n' ' ')" "canccu_web_5 canccu_web_answer-5 "

echo "canccu-dispatch2 tests: $npass passed, $nfail failed"
(( nfail == 0 ))
