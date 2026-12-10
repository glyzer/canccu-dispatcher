#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-labels.sh — offline tests for the four labels (#435): body lines, the accepted and
# `needs work` signals, state instead of labels, the claim, and the migration.
#   bash tests/canccu-labels.sh    one line per failure and a summary; exit 1 on failure
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

lf() { lib eval "fetch; $*"; }
# dlib <script>: the same with the parts canccu-dispatch sources itself
dlib() { lib eval ". $root/lib/canccu-merge.sh; . $root/lib/canccu-exits.sh; $*"; }
# by <login> <issue json>: that issue authored by login
by() { jq --arg u "$1" '. + {author: {login: $u}}' <<<"$2"; }
# events <n> <label> <login> <at>: the timeline label_by_user reads
events() {
  jq -n --arg l "$2" --arg u "$3" --arg t "$4" '[{event: "labeled", label: {name: $l}, actor: {login: $u}, created_at: $t}]' > "$FAKE/events-$1.json"
  route "api repos/example-org/web/issues/$1/events*" "events-$1.json"
  route "api --paginate repos/example-org/web/issues/$1/events*" "events-$1.json"
  route "api repos/example-org/web/issues/$1/timeline*" "events-$1.json"
  route "api --paginate repos/example-org/web/issues/$1/timeline*" "events-$1.json"
}
log_has() { grep -qF -- "$1" "$CANCCU_HOME/dispatch.log"; }

env_new labels-set
ok "labels: the dispatcher creates four" eq "$(lib eval 'echo $CANCCU_LABELS')" "ready needs-you accepted security"

# ---------------------------------------------------------------- body lines
env_new labels-types
{ by octo "$(issue 1 "" "Type: epic")"; by stranger "$(issue 2 "" "Type: epic")"; by octo "$(issue 3 "" "a Type: epic in a sentence")"
  by stranger "$(issue 4 "" "Accept: po")"; by octo "$(issue 5 "" "Type: follow-up")"; by octo "$(issue 6 ready "Type: checkpoint")"; } | issues
ok "Type: epic by the user is an epic" lf has_label 1 epic
ok "… not by a stranger" not lf has_label 2 epic
ok "… not inside a sentence" not lf has_label 3 epic
ok "Accept: po counts from any author" lf has_label 4 manual-accept
ok "Type: follow-up by the user" lf has_label 5 follow-up
ok "a checkpoint is never queued" eq "$(lf candidates)" ""
ok "classify: Accept: po is manual" grep -q 'manual: .*Accept: po' <<<"$(lib classify_pure x "" manual-accept "" example-org/web)"

ok "the plan-ready needs-you asks for accepted, not plan-ok" eq "$(grep -c 'label this issue \\`accepted\\` to approve' "$root/lib/canccu-pipeline.sh") $(grep -c 'label this issue \\`plan-ok\\`' "$root/lib/canccu-pipeline.sh")" "1 0"

# ---------------------------------------------------------------- state instead of labels
env_new labels-start
{ issue 5 ready; } | issues
dispatch --once
ok "start: the worker starts" started 5
ok "… ready goes" has gh.log "issue edit 5 -R example-org/web --remove-label ready"
ok "… no in-progress is written" hasnt gh.log "in-progress"

env_new labels-adopt-ready
{ issue 5 ready; } | issues
pr 50 5 "$HA" | prs
dispatch --once
ok "a PR on a ready issue's branch is adopted" log_has "#5 adopted (PR #50)"
ok "… no worker starts for it" not started 5
ok "… ready goes" has gh.log "issue edit 5 -R example-org/web --remove-label ready"

env_new labels-accept-mark
{ issue 5; } | issues
pr 50 5 "$HA" | prs
state 5 phase=accept pr=50 "accept_sha=$HA" accept_at="$NOW" owner=po
dispatch --once
ok "an accept the product owner owns marks the PR needs-you" has gh.log "pr edit 50 -R example-org/web --add-label needs-you"
ok "… kept in the state" eq "$(st 5 accept_ny)" 50
pr 50 5 "$HA" green needs-you | prs
: > "$FAKE/gh.log"; dispatch --once
ok "… added once" hasnt gh.log "--add-label needs-you"
ok "… and it is no pr-needs-you event" not grep -q 'pr-needs-you' "$CANCCU_HOME/events" 2>/dev/null
state 5 phase=check pr=50 accept_ny=50
: > "$FAKE/gh.log"; dispatch --once
ok "… removed when the wait ends" has gh.log "pr edit 50 -R example-org/web --remove-label needs-you"

env_new labels-forget
{ issue 5 in-progress; } | issues
pr 50 5 "$HA" | prs
state 5 phase=check pr=50
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-stop" --forget 5 > "$E/out" 2>&1
: > "$FAKE/gh.log"; dispatch --once
ok "forget: the old in-progress does not bring the PR back" eq "$(st 5 phase)" ""
ok "… and is not written" hasnt gh.log "in-progress"
{ issue 5 ready,in-progress; } | issues
dispatch --once
ok "… a fresh ready adopts it again" eq "$(st 5 pr)" 50
ok "… and ends the forget" test ! -e "$CANCCU_HOME/forgot/5"

# ---------------------------------------------------------------- accepted as the plan OK
plan_env() {
  env_new "$1"
  { issue 5 "needs-you,$2"; } | issues
  pr 50 5 "$HA" green "" true "Plan for #5" | prs
  state 5 phase=needs-you ny_kind=plan pr=50 ny_at="$NOW"
  json com.json '{"comments": []}'; route 'issue view 5*--json comments*' com.json; route 'pr view 50*--json comments*' com.json
}
plan_env labels-plan-ok accepted
events 5 accepted octo 2030-11-05T12:01:00Z
dispatch --once
ok "accepted by the user on a waiting plan starts the build" grep -q 'The user approved the plan' "$FAKE/worker.log"
ok "… and is consumed" has gh.log "issue edit 5 -R example-org/web --remove-label accepted"
plan_env labels-plan-old accepted
events 5 accepted octo 2030-11-05T11:00:00Z
dispatch --once
ok "accepted from before the plan request does not count" not grep -q 'approved the plan' "$FAKE/worker.log"
plan_env labels-plan-bot accepted
events 5 accepted review-bot 2030-11-05T12:01:00Z
dispatch --once
ok "… nor one by someone else" not grep -q 'approved the plan' "$FAKE/worker.log"
plan_env labels-plan-legacy plan-ok
dispatch --once
ok "the old plan-ok still starts the build" grep -q 'The user approved the plan' "$FAKE/worker.log"
ok "… and is not removed" hasnt gh.log "--remove-label plan-ok"
rm -f "$WORKERS_DIR/web-5.lock"; state 5 phase=needs-you ny_kind=plan pr=50 ny_at="$NOW" plan_ok=1
: > "$FAKE/worker.log"; dispatch --once
ok "… once" not grep -q 'approved the plan' "$FAKE/worker.log"

env_new labels-plan-merged
{ issue 5; } | issues
state 5 phase=check pr=50
dlib "fetch; plan_back 5 50 5-thing"
ok "a merged plan: ready again" has gh.log "--add-label ready"
ok "… the dispatcher never adds accepted or plan-ok" hasnt gh.log "--add-label accepted"
ok "… nor plan-ok" hasnt gh.log "plan-ok"
ok "… the approval is kept in the state" test -e "$CANCCU_HOME/planok/5"

# ---------------------------------------------------------------- `needs work`
nw_env() {
  env_new "$1"
  { issue 5; } | issues
  local p; p=$(pr 50 5 "$HA" green "${2:-}")
  prs <<<"$p"
  detail "$p" 2030-11-05T09:00:00Z "$(comment 2030-11-05T12:01:00Z "$3" "${4:-octo}")" > "$FAKE/pr50.json"
  route 'pr view 50*' pr50.json
  json icom.json '{"comments": []}'; route 'issue view 5*--json comments*' icom.json
  state 5 phase=accept pr=50 "accept_sha=$HA" accept_at="$NOW"
}
nw_env labels-needs-work "" $'Rename it.\nneeds work'
dispatch --once
ok "a needs work line by the user rejects the PR" grep -q 'The user rejected PR #50' "$FAKE/worker.log"
ok "… no needs-work label is written or removed" hasnt gh.log "needs-work"
rm -f "$WORKERS_DIR/web-5.lock"; : > "$FAKE/worker.log"
state 5 phase=accept pr=50 "accept_sha=$HA" accept_at="$NOW" nw_at="$((NOW + 120))"
dispatch --once
ok "… the same comment counts once" not grep -q 'rejected' "$FAKE/worker.log"
nw_env labels-needs-work-sentence "" "this needs work, I think"
dispatch --once
ok "the words inside a sentence are no rejection" not grep -q 'rejected' "$FAKE/worker.log"
nw_env labels-needs-work-stranger "" "needs work" stranger
dispatch --once
ok "a stranger's line is no rejection" not grep -q 'rejected' "$FAKE/worker.log"
nw_env labels-needs-work-legacy needs-work "see above"
dispatch --once
ok "the old needs-work on the PR still rejects" grep -q 'The user rejected PR #50' "$FAKE/worker.log"
ok "… and stays where it is" hasnt gh.log "needs-work"
ok "… used once" eq "$(st 5 nw_used)" 1

# ---------------------------------------------------------------- blocked
env_new labels-blocked-wait
{ issue 5 "" "Blocked by: #4"; issue 4; } | issues
state 5 phase=work
dlib "fetch; wait_blocked 5 \"blocked: #4\""
ok "a blocked worker waits in the state" eq "$(st 5 phase)" waiting
ok "… no label" hasnt gh.log "blocked --"
ok "… none added" hasnt gh.log "--add-label blocked"
dispatch --once
ok "… while the blocker is open" eq "$(st 5 phase)" waiting
{ issue 5 "" "Blocked by: #4"; } | issues
json i4.json '{"state": "CLOSED"}'; route 'issue view 4 *--json state*' i4.json
dispatch --once
ok "… resumed once it closed" grep -q 'blockers are closed' "$FAKE/worker.log"
env_new labels-blocked-nolink
{ issue 5; } | issues
state 5 phase=waiting reason="blocked: a secret"
dispatch --once
ok "a wait that names no blocker becomes needs-you" eq "$(st 5 phase)" needs-you
ok "… labelled" has gh.log "issue edit 5 -R example-org/web --add-label needs-you"

env_new labels-accept-given
{ issue 5; } | issues
pr 50 5 "$HA" green accepted | prs
state 5 phase=accept pr=50
dlib "fetch; accept_ny_tick"
ok "a PR already accepted waits for nobody: no needs-you" hasnt gh.log "--add-label needs-you"

# ---------------------------------------------------------------- the claim
env_new labels-claim
rm -f "$FAKE/claim.json"; echo '[]' > "$FAKE/claim.json"
lib claim_tick
ok "claim: created without a label" grep -q 'issue create .*--title Dispatcher claim' "$FAKE/gh.log"
ok "… none" hasnt gh.log "--label"
env_new labels-claim-foreign-author
json s.json '[{"number": 7, "title": "Dispatcher claim", "author": {"login": "stranger"}, "body": "<!-- canccu-claim -->\nhost: deadbeefdeadbeef\nat: 2030-11-05T12:00:00Z"}]'
route 'issue list*in:title*' s.json
echo '[]' > "$FAKE/claim.json"
lib claim_tick
ok "claim: a stranger's issue claims nothing: ours is created" grep -q 'issue create .*--title Dispatcher claim' "$FAKE/gh.log"

# ---------------------------------------------------------------- migration
env_new labels-migrate
{ by octo "$(issue 1 epic "Order: #2")"; issue 2 manual-accept "Do it."; issue 3 in-progress,awaiting-accept,ready
  issue 4 plan-ok,needs-you; issue 5 fast "" "2 Next"; issue 6 blocked "Blocked by: #2"; issue 7 blocked; by stranger "$(issue 8 follow-up)"; } | issues
pr 50 3 "$HA" green needs-work | prs
ok "stray: the old labels are listed" grep -qF '#2 (manual-accept)' <<<"$(lib eval 'fetch; stray_labels')"
dry=$(lib eval 'fetch; migrate_labels 1' 2>&1)
ok "migrate --dry-run: says what it would do" grep -qF '#2: add `Accept: po`' <<<"$dry"
ok "… writes nothing" hasnt gh.log "issue edit"
out=$(lib eval 'fetch; migrate_labels 0' 2>&1)
ok "migrate: epic becomes a Type: line" grep -qxF 'Type: epic' "$FAKE/body-1"
ok "… keeping the body" grep -qxF 'Order: #2' "$FAKE/body-1"
ok "… and the label goes" has gh.log "issue edit 1 -R example-org/web --remove-label epic"
ok "migrate: manual-accept becomes Accept: po" grep -qxF 'Accept: po' "$FAKE/body-2"
ok "migrate: state labels go" has gh.log "issue edit 3 -R example-org/web --remove-label in-progress"
ok "migrate: plan-ok is reported, kept" hasnt gh.log "--remove-label plan-ok"
ok "… for the product owner" grep -q '#4: .*plan-ok.*accepted' <<<"$out"
ok "… accepted is never added" hasnt gh.log "--add-label accepted"
ok "migrate: fast on a milestoned issue drops the milestone" has gh.log "issue edit 5 -R example-org/web --remove-milestone"
ok "migrate: blocked with a blocker line goes" has gh.log "issue edit 6 -R example-org/web --remove-label blocked"
ok "… without one it stays" hasnt gh.log "issue edit 7 "
ok "migrate: a stranger's follow-up keeps its label" hasnt gh.log "issue edit 8 "
ok "migrate: a PR's needs-work is reported" grep -q '#50: .*needs work' <<<"$out"
ok "migrate: no label definition is deleted" hasnt gh.log "label delete"

# a list at its cap of 300 says that items past it were not checked
env_new labels-migrate-cap
libe() { ( PATH="$fb:$PATH"; CANCCU_WORKER="$fb/worker"; . "$root/lib/canccu-common.sh"; "$@" ) 2>&1; }
jq -n '[range(1; 301) | {number: ., labels: []}]' > "$FAKE/cap.json"
echo '[]' > "$FAKE/none.json"
route 'issue list -R example-org/web -s open -L 300*' cap.json; route 'pr list -R example-org/web -s open -L 300*' none.json
out=$(libe stray_rows)
ok "migrate: an issue list at its cap says so" eq "$out" "migrate: issues list hit 300; items past it were not checked"
: > "$FAKE/routes"; route 'issue list -R example-org/web -s open -L 300*' none.json; route 'pr list -R example-org/web -s open -L 300*' cap.json
out=$(libe stray_rows)
ok "… a PR list too" eq "$out" "migrate: PRs list hit 300; items past it were not checked"
: > "$FAKE/routes"; route 'issue list -R example-org/web -s open -L 300*' none.json; route 'pr list -R example-org/web -s open -L 300*' none.json
ok "… a short list: nothing said" eq "$(libe stray_rows)" ""

echo "canccu-labels tests: $npass passed, $nfail failed"
(( nfail == 0 ))
