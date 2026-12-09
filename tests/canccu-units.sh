#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-units.sh — offline tests for units and work packages: unit keys, package runs,
# risk-based classify, the fast lane and the old per-issue state. Harness: tests/lib/harness.sh.
#   bash tests/canccu-units.sh    one line per failure and a summary; exit 1 on failure
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# pkgstate <K> <members> [key=value...]: a package's state file
pkgstate() {
  local k=$1 mem=$2 m=${1#pkg-}; m=${m%%-*}; shift 2
  state "$k" "pkg=${k#pkg-"$m"-}" "step=$m" "members=$mem" "branch=$k" risk=normal "$@"
}
# ppr <n> <closes "a b"> <head> <branch> [ci] [body]: a package PR
ppr() {
  PR_BRANCH=$4 pr "$1" 0 "$3" "${5:-green}" "" false "${6:-}" |
    jq --arg c "$2" '.closingIssuesReferences = ($c | split(" ") | map(select(. != "") | {number: tonumber}))'
}

lf() { lib eval "fetch; $*"; }   # a lib call after the pass's read of issues and PRs

# ---------------------------------------------------------------- unit keys (task 2)

env_new units-keys
{ issue 101 in-progress "" "3 Events"; issue 103 in-progress "" "3 Events"; issue 5 ready; } | issues
pkgstate pkg-12-auth "101 103"
ok "units: lead and members of an issue are the issue" eq "$(lib lead_of 7) $(lib members_of 7)" "7 7"
ok "units: a package's lead is its first open member" eq "$(lf lead_of pkg-12-auth)" 101
{ issue 103 in-progress "" "3 Events"; } | issues
ok "… the first one still open" eq "$(lf lead_of pkg-12-auth)" 103
ok "units: an issue resolves to its package" eq "$(lib unit_of_issue 103) $(lib unit_of_issue 5)" "pkg-12-auth 5"
ok "units: a package is open while a member is" lf unit_open pkg-12-auth
echo '[]' > "$FAKE/issues.json"
ok "… and closed when none is" not lf unit_open pkg-12-auth
ok "units: the budget scales with the issue count" eq "$(BUDGET_PACKAGE_MAX='600 200 360' lib pkg_budget '250 80 150' 2)" "500 160 300"
ok "… capped per part" eq "$(lib pkg_budget '250 80 150' 3)" "600 200 360"
# BUDGET_LINES (#216 D10): a package's factor by its planned lines
bf() { lib eval "BUDGET_LINES=$1; budget_factor 101"; }
state 101 pkg=a step=12 members=101 plan_lines=2000
ok "BUDGET_LINES=500, one issue, 2000 planned lines → factor 4" eq "$(bf 500)" 4
ok "… its budget capped by BUDGET_PACKAGE_MAX" eq "$(lib pkg_budget '250 80 150' "$(bf 500)")" "600 200 360"
ok "… BUDGET_LINES=0 → the issue count" eq "$(bf 0)" 1
state pkg-12-a pkg=a step=12 members="101 102 103" plan_lines=900
ok "… fewer lines than issues → the issue count" eq "$(lib eval "BUDGET_LINES=500; budget_factor pkg-12-a")" 3
rm -f "$CANCCU_HOME/state/pkg-12-a"
state 101 pkg=a step=12 members=101
ok "… no planned lines → the issue count" eq "$(bf 500)" 1
state 101 pkg=a step=12 members=101 plan_lines=x
ok "… a bad value → the issue count" eq "$(bf 500)" 1
rm -f "$CANCCU_HOME/state/101"
ok "units: the window of a package" eq "$(lib unit_window pkg-12-auth) $(lib unit_window 5)" "pkg#auth #5"
ok "units: the branch names the package" eq "$(lib unit_of_branch pkg-12-auth)" pkg-12-auth
j=$(ppr 50 "101 103" "$HA" pkg-12-other)
ok "units: a package PR on another branch is foreign" grep -q 'is not pkg-12-auth' <<<"$(lib pr_foreign "$j" pkg-12-auth)"
j=$(ppr 50 "101 103" "$HA" pkg-12-auth)
ok "… on its branch it is ours" eq "$(lib pr_foreign "$j" pkg-12-auth)" ""
ok "units: two package keys are both managed (no numeric de-dup)" eq "$(pkgstate pkg-12-zz 5; lib managed | tr '\n' ' ')" "pkg-12-auth pkg-12-zz "

# the engine keeps a package's session (--keep-session); without it a word key starts fresh
env_new units-engine
mkdir -p "$E/wt"
ek() {   # ek <key> <keep 0|1>: one inner run of the engine
  printf 'repo=web\nkey=%s\nkind=worker\npid=\nwindow=\n' "$1" > "$WORKERS_DIR/web-$1.lock"
  PATH="$fb:$PATH" CODE_ROOT="$E/code" "$root/libexec/canccu-worker" __run web "$1" 5 1 2 "" "$(pfile)" "$E/wt" "" "$2" > /dev/null 2>&1
}
ek pkg-12-auth 1; ek pkg-12-auth 1
ok "engine: --keep-session resumes the package's session" grep -q -- '--resume ' <<<"$(tail -1 "$FAKE/claude.args")"
ek review-9 0; ek review-9 0
ok "engine: without it a word key starts a fresh session" not grep -q -- '--resume ' <<<"$(tail -1 "$FAKE/claude.args")"

# a package worker starts in the worktree the dispatcher made, with its key and --keep-session
env_new units-start
{ issue 101 ready "" "3 Events"; issue 103 ready "" "3 Events"; } | issues
pkgstate pkg-12-auth "101 103"
lib run_worker pkg-12-auth "do it" "10 1 5"
ok "units: run_worker of a package passes its key, worktree and --keep-session" \
  grep -qF -- "--name pkg#auth --key pkg-12-auth --dir $WORKERS_DIR/worktrees/web/pkg-12-auth --keep-session web pkg-12-auth do it" "$FAKE/worker.log"
ok "… phase work" eq "$(st pkg-12-auth phase)" work

# ---------------------------------------------------------------- package PRs: ours, classify, review (task 6)

# pkgpr <name> <closes> [body] [review comment json]: package pkg-12-auth (101 103), PR 50 on its branch
pkgpr() {
  env_new "$1"
  { issue 101 in-progress "" "3 Events"; issue 103 in-progress "" "3 Events"; } | issues
  pkgstate pkg-12-auth "101 103" risk=normal "risk_reason=a form" phase=review pr=50 "review_sha=$HA"
  p=$(ppr 50 "$2" "$HA" pkg-12-auth green "${3:-}"); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z ${4:+"$4"})"; route 'pr view 50 *' pr50.json
  json files50.json '[{"filename": "src/a.ts"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json i101.json '{"labels": [{"name": "in-progress"}]}'; route 'issue view 101 *' i101.json
  json i103.json '{"labels": [{"name": "in-progress"}]}'; route 'issue view 103 *' i103.json
}
pkgpr pkg-classify "101 103"
ok "packages: our PR closes exactly the members → classified as usual (auto)" eq "$(lf classify 50 pkg-12-auth)" auto
ok "… also found from its branch alone (canccu-classify)" eq "$(lf classify 50)" auto
ok "… it is ours" eq "$(lf not_ours 50)" ""
pkgpr pkg-classify-more "101 103 7"
ok "packages: one more issue → manual" eq "$(lf classify 50 pkg-12-auth)" "manual: PR #50 closes 7 101 103, not the package's 101 103"
pkgpr pkg-closed-member "101 103"
{ issue 103 in-progress "" "3 Events"; } | issues
ok "packages: a member closed by hand: the Closes set still matches" eq "$(lf classify 50 pkg-12-auth)" auto
ok "… and the package still runs (open)" lf unit_open pkg-12-auth
json i103.json '{"labels": [{"name": "manual-accept"}]}'
ok "packages: manual-accept on any member → manual" eq "$(lf classify 50 pkg-12-auth)" "manual: the issue says Accept: po"

pkgpr pkg-review "101 103"
out=$(lf review_prompt 50 pkg-12-auth "$HA" /tmp/f high)
ok "packages: the review prompt names the package and every linked issue" grep -qF "PR #50 (package auth: closes #101, #103)" <<<"$out"
ok "… reads each issue" grep -qF "gh issue view 101 -R example-org/web; gh issue view 103 -R example-org/web" <<<"$out"
ok "… checks every linked issue's criteria" grep -qF "Check every acceptance criterion of every linked issue" <<<"$out"
ok "… asks for the Risk line, never lower" grep -qF "write 'Risk: <low|normal|high> — <why>': confirm the class or raise it, never lower it" <<<"$out"
ok "… the verdict stays the last line" grep -qF "then a final line that is exactly 'Review verdict: pass $HA'" <<<"$out"
out=$(lf review_prompt 50 5 "$HA" /tmp/f high)
ok "packages: an issue's review prompt is unchanged" grep -qF "PR #50 (closes #5), head $HA, checked out in this worktree. You did not write it. Read the issue (gh issue view 5 -R example-org/web), AGENTS.md" <<<"$out"

# ---------------------------------------------------------------- risk-based classify (task 7)

c() { lib classify_pure "$@"; }
ok "risk: max" eq "$(lib risk_max low '' normal low) $(lib risk_max) $(lib risk_max high low)" "normal  high"
ok "risk: max skips an empty class without an error" eq "$( ( PATH="$fb:$PATH"; . "$root/lib/canccu-common.sh"; risk_max '' low '' ) 2>&1)" low
ok "risk: high → manual" eq "$(c src/a.ts "" "" "" example-org/web 0 "high (plan)")" "manual: risk high (plan)"
ok "risk: normal and low → auto" eq "$(c src/a.ts "" "" "" example-org/web 0 normal) $(c src/a.ts "" "" "" example-org/web 0 low)" "auto auto"
ok "risk: the freeze still makes a low-risk PR manual" grep -q '^manual: on or after AUTO_MERGE_UNTIL' <<<"$(CANCCU_NOW=$(date -d 2031-03-02 +%s) c src/a.ts "" "" "" example-org/web 0 low)"
ok "risk: a PR body's Risk: line" eq "$(lib pr_risk_of $'x\n**Risk:** HIGH — sessions\n')" high
pkgpr risk-pr "101 103" $'Package: auth\nRisk: high — touches sessions'
ok "risk: the PR's Risk: high wins over the plan's normal" eq "$(lf classify 50 pkg-12-auth)" "manual: risk high (PR)"
pkgpr risk-rev "101 103" "Risk: low — x" "$(vcomment 2030-11-05T11:00:00Z $'ok\nRisk: high — sessions\nReview verdict: pass '"$HA")"
ok "risk: the reviewer raises it to high → manual" eq "$(lf classify 50 pkg-12-auth)" "manual: risk high (reviewer)"
pkgpr risk-low "101 103" "" "$(vcomment 2030-11-05T11:00:00Z $'ok\nRisk: low — x\nReview verdict: pass '"$HA")"
sed -i 's/^risk=normal/risk=high/' "$CANCCU_HOME/state/pkg-12-auth"
ok "risk: a reviewer's lower class never lowers the plan's" eq "$(lf classify 50 pkg-12-auth)" "manual: risk high (plan)"
pkgpr risk-kept "101 103"; echo review_risk=high >> "$CANCCU_HOME/state/pkg-12-auth"
ok "risk: the full review's class still counts after the fix-check" eq "$(lf classify 50 pkg-12-auth)" "manual: risk high (reviewer)"
pkgpr risk-health "" ""
pkgstate pkg-12-health "" pkg=health health=1 phase=review pr=50 risk=normal
p=$(ppr 50 "" "$HA" pkg-12-health); printf '%s\n' "$p" | prs; json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"
ok "risk: the health pass is normal → auto" eq "$(lf classify 50 pkg-12-health)" auto
json files50.json '[{"filename": "db/migrations/0003.sql"}]'
ok "… high when it touches HIGH_RISK_PATHS" eq "$(lf classify 50 pkg-12-health)" "manual: risk high (paths)"

# ---------------------------------------------------------------- user-visible paths (#78)

uvc() { USER_VISIBLE_PATHS='^web/pages/'; classify_pure "$@"; }
uv() { lib uvc "$@"; }
ok "user-visible: a page → manual, users see it" eq "$(uv web/pages/a.tsx "" "" "" example-org/web 0)" "manual: users see it: web/pages/a.tsx"
ok "… the first matching path that is no test" eq "$(uv $'src/a.ts\nweb/pages/tests/a.test.tsx\nweb/pages/b.tsx' "" "" "" example-org/web 0)" "manual: users see it: web/pages/b.tsx"
ok "… only a page's tests → auto" eq "$(uv web/pages/tests/a.test.tsx "" "" "" example-org/web 0)" auto
ok "… a .spec file beside the page → auto" eq "$(uv web/pages/a.spec.tsx "" "" "" example-org/web 0)" auto
ok "… a gated path and a page: the gated reason" eq "$(uv $'.github/x.yml\nweb/pages/a.tsx' "" "" "" example-org/web 0)" "manual: changes .github/ (.github/x.yml)"
ok "… before the manual-accept label" eq "$(uv web/pages/a.tsx "" manual-accept "" example-org/web 0)" "manual: users see it: web/pages/a.tsx"
ok "… TEST_PATHS is the project's" eq "$(lib eval "USER_VISIBLE_PATHS='^docs/briefs/'; TEST_PATHS='^docs/briefs/drafts/'; classify_pure docs/briefs/drafts/x.md '' '' '' example-org/web 0")" auto
ok "… a pattern grep refuses waits" eq "$(lib eval "USER_VISIBLE_PATHS='(web'; classify_pure src/a.ts '' '' '' example-org/web 0")" "manual: users see it: USER_VISIBLE_PATHS is not a valid pattern"
ok "… a TEST_PATHS grep refuses: no path counts as a test" eq "$(lib eval "USER_VISIBLE_PATHS='^web/'; TEST_PATHS='(t'; classify_pure web/tests/a.ts '' '' '' example-org/web 0")" "manual: users see it: web/tests/a.ts"
ok "USER_VISIBLE_PATHS empty: the answers of today" eq "$(c web/pages/a.tsx "" "" "" example-org/web 0) | $(c web/pages/a.tsx "" manual-accept "" example-org/web 0) | $(c web/pages/a.tsx "" "" "" example-org/web 0 "high (plan)")" "auto | manual: the issue says Accept: po | manual: risk high (plan)"

# ---------------------------------------------------------------- the owner of a waiting item (#70)

env_new owner
{ issue 5 ""; issue 6 manual-accept; } | issues
# ow <K> <kind> [settings...]: owner_of with the settings, the pass's issues loaded
ow() { local k=$1 kind=$2; shift 2; lib eval "ISSUES=\$(cat '$FAKE/issues.json'); $*; owner_of $k $kind"; }
rsn() { state "$1" "reason=$2"; }
rows=""
for r in "manual: plan tier" "manual: risk high (plan)" "manual: users see it: x" "manual: on or after AUTO_MERGE_UNTIL (2030-01-01)" \
         "the worker stopped: crashed (exit 1)" "the worker's question needs the product owner (https://x)"; do
  rsn 5 "$r"
  for kind in accept plan question needs-you pr-needs-you checkpoint budget plan-invalid; do
    rows+="$(ow 5 "$kind" "LEADER_ACCEPTS=technical LEADER_ACCEPTS_HIGH_RISK=1") "
  done
done
ok "owner: LEADER=off (the default): po for every kind and reason (rule 1)" eq "$(tr ' ' '\n' <<<"$rows" | sort -u | grep .)" po
L="LEADER=on LEADER_ACCEPTS=technical"
rsn 5 "manual: risk high (plan)"
ok "owner: LEADER=on, technical: risk high → po while LEADER_ACCEPTS_HIGH_RISK=0" eq "$(ow 5 accept "$L")" po
ok "… LEADER_ACCEPTS_HIGH_RISK=1 → leader" eq "$(ow 5 accept "$L LEADER_ACCEPTS_HIGH_RISK=1")" leader
rsn 5 "manual: users see it: x"; ok "… users see it → po" eq "$(ow 5 accept "$L")" po
rsn 5 "manual: plan tier"
ok "… plan tier → po, whatever LEADER_ACCEPTS* say (rule 5)" eq "$(ow 5 accept "$L") $(ow 5 accept "$L LEADER_ACCEPTS_HIGH_RISK=1")" "po po"
ok "… LEADER_ACCEPTS=none: plan tier → po" eq "$(ow 5 accept "LEADER=on LEADER_ACCEPTS=none")" po
rows=""
for r in "manual: changes agent config (CLAUDE.md)" "manual: changes a gated path (a/infra/x)" "manual: changes .github/ (.github/x.yml)" \
         "manual: maintainer accept: breaking contract" "manual: the issue says Accept: po"; do
  rsn 5 "$r"; rows+="$(ow 5 accept "$L LEADER_ACCEPTS_HIGH_RISK=1") "
done
ok "… gated, agent config, <dir>/, maintainer accept, manual-accept → po" eq "$rows" "po po po po po "
ok "… a checkpoint, a budget, an invalid plan → po" eq "$(ow 5 checkpoint "$L") $(ow 5 budget "$L") $(ow 5 plan-invalid "$L")" "po po po"
rsn 5 "the worker's question needs the product owner (https://github.com/example-org/web/issues/5#c1)"
ok "… a question the answerer escalated → po" eq "$(ow 5 question "$L")" po
rsn 5 "the worker's question needs the product owner; the answerer stopped: crashed"
ok "… one it did not → leader" eq "$(ow 5 question "$L")" leader
rsn 5 "the worker asks a plan-tier question (always for the product owner)"
ok "… a plan-tier question → po (rule 3)" eq "$(ow 5 question "$L")" po
rsn 5 "the worker's question needs the product owner"
ok "… an escalated question whose comment link was not found → po" eq "$(ow 5 question "$L")" po
rsn 5 "the worker stopped: crashed (exit 1)"
ok "… a needs-you, a PR's needs-you → leader (rule 6)" eq "$(ow 5 needs-you "$L") $(ow 5 pr-needs-you "$L")" "leader leader"
rsn 6 "x"; ok "… a plan → po, with or without manual-accept (rule 5)" eq "$(ow 6 plan "$L") $(ow 5 plan "$L") $(ow 5 plan "$L LEADER_ACCEPTS_HIGH_RISK=1") $(ow 5 plan "LEADER=on LEADER_ACCEPTS=none")" "po po po po"
# a plan item stored with owner=leader by the rule before #361 still goes to the product owner
no() { lib eval "$L; need_owner $1 $2"; }
state 7 phase=accept "reason=manual: plan tier" owner=leader
state 8 phase=needs-you ny_kind=plan owner=leader
state 9 phase=accept "reason=manual: on or after AUTO_MERGE_UNTIL (2030-01-01)" owner=leader
ok "need_owner: a stored owner=leader on a plan tier accept, a plan → po (rule 5)" eq "$(no 7 accept) $(no 8 plan)" "po po"
ok "… another stored owner=leader stays" eq "$(no 9 accept)" leader

# ---------------------------------------------------------------- finishing a package (task 6)

pkgpr pkg-finish "101 103"
echo '[]' > "$FAKE/issues.json"; sed -i 's/^phase=.*/phase=merging/' "$CANCCU_HOME/state/pkg-12-auth"
json i101.json '{"state": "CLOSED", "labels": [{"name": "in-progress"}]}'
json i103.json '{"state": "CLOSED", "labels": [{"name": "in-progress"}, {"name": "needs-you"}]}'
jq '.state = "MERGED" | .body = "Follow-up: a later thing"' "$FAKE/pr50.json" > "$FAKE/m50" && mv "$FAKE/m50" "$FAKE/pr50.json"
mkdir -p "$CANCCU_HOME/steps" "$WORKERS_DIR/worktrees/web/pkg-12-auth/.git"; printf 'title=3 Events\n' > "$CANCCU_HOME/steps/12"
dispatch --once
ok "packages: all members closed and the PR merged → finished: the state goes" test ! -e "$CANCCU_HOME/state/pkg-12-auth"
ok "… needs-you off the member that has it, nothing else" \
  eq "$(grep -cE '^issue edit 10[13] -R example-org/web --remove-label' "$FAKE/gh.log") $(grep -c '^issue edit 103 -R example-org/web --remove-label needs-you$' "$FAKE/gh.log")" "1 1"
ok "… its worktree removed" grep -qF "worktree remove --force $WORKERS_DIR/worktrees/web/pkg-12-auth" "$FAKE/git.log"
ok "… one line in the step's packages" eq "$(cut -f1,2,4,6,7 "$CANCCU_HOME/steps/12.packages" | tr '\t' '|')" "pkg-12-auth|auth|101 103|50|merged"
ok "… its notes kept" grep -q 'a later thing' "$CANCCU_HOME/steps/12.notes"
ok "… merged.log names the package" grep -qP '\tpkg-12-auth\t50\t' "$CANCCU_HOME/merged.log"

# ---------------------------------------------------------------- a contract-first PR (#63)

# the repo's rule "a contract change is its own PR and merges first": the package's worker opens it
# on <branch>-contract with only Refs lines, beside the package's draft
cpr() {   # cpr <name>: package pkg-12-auth, its draft PR 50 and its contract PR 51
  env_new "$1"
  { issue 101 in-progress "" "3 Events"; issue 103 in-progress "" "3 Events"; } | issues
  pkgstate pkg-12-auth "101 103" "risk_reason=a form" phase=check pr=50 "check_at=$NOW"
  p=$(ppr 50 "101 103" "$HA" pkg-12-auth green "" | jq '.isDraft = true')
  c=$(ppr 51 "" "$HB" pkg-12-auth-contract green $'Refs #101\nPackage: auth\nRisk: normal — the contract')
  printf '%s\n' "$p" "$c" | prs
  json pr51.json "$(detail "$c" 2030-11-05T10:00:00Z)"; route 'pr view 51 *' pr51.json
  json files51.json '[{"filename": "contracts/a.yaml"}]'; route 'api --paginate repos/example-org/web/pulls/51/files*' files51.json
  json i101.json '{"labels": [{"name": "in-progress"}]}'; route 'issue view 101 *' i101.json
  json i103.json '{"labels": [{"name": "in-progress"}]}'; route 'issue view 103 *' i103.json
}
cpr contract-ours
ok "contract: a PR on the package's <branch>-contract is ours" eq "$(lib pr_foreign "$c" pkg-12-auth)" ""
ok "… its branch names the package" eq "$(lib unit_of_branch pkg-12-auth-contract)" pkg-12-auth
ok "… not another package's" eq "$(lib unit_of_branch pkg-12-auth-contract-x)" ""
ok "… it is the unit's PR while it is open (it merges first)" eq "$(lf pr_for pkg-12-auth)" 51
ok "… not listed as not ours" eq "$(lf not_ours 51)" ""
ok "… classified as usual though it closes no issue" eq "$(lf classify 51 pkg-12-auth)" auto
ok "… also from its branch alone" eq "$(lf classify 51)" auto
c=$(jq '.closingIssuesReferences = [{number: 101}]' <<<"$c"); json pr51.json "$(detail "$c" 2030-11-05T10:00:00Z)"
ok "… one that closes a member is no contract PR → manual" grep -q '^manual: PR #51 closes 101' <<<"$(lf classify 51 pkg-12-auth)"
cpr contract-review
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-review" 51 > "$E/out" 2>&1
ok "contract: canccu-review accepts it" grep -q -- '--key review-51 ' "$FAKE/worker.log"
out=$(lf review_prompt 51 pkg-12-auth "$HB" /tmp/f high)
ok "contract: the review prompt checks only the contract's part of the criteria" grep -qF "This is the unit's contract-first PR: it closes no issue" <<<"$out"
ok "… the draft's prompt is unchanged" grep -qF "Check every acceptance criterion of every linked issue" <<<"$(lf review_prompt 50 pkg-12-auth "$HA" /tmp/f high)"
cpr contract-pass
dispatch --once
ok "contract: a pass reviews it, not the draft" eq "$(grep -c -- '--key review-51 ' "$FAKE/worker.log") $(st pkg-12-auth pr)" "1 51"
ok "… no needs-you for the draft" hasnt gh.log "needs-you"

cpr contract-merged
p=$(ppr 50 "101 103" "$HA" pkg-12-auth green "" | jq '.isDraft = true'); printf '%s\n' "$p" | prs
pkgstate pkg-12-auth "101 103" phase=merging pr=51 "merge_sha=$HB" how=auto "merge_at=$((NOW - 600))" stage=fixcheck "reviewed_sha=$HC"
json pr51.json '{"state": "MERGED", "body": "Refs #101", "closingIssuesReferences": [], "headRefName": "pkg-12-auth-contract"}'
echo sid > "$WORKERS_DIR/web-pkg-12-auth.id"
dispatch --once
ok "contract: once it merged → back to check on the draft, no needs-you" eq "$(st pkg-12-auth phase) $(st pkg-12-auth pr)" "check 50"
ok "… its review round is over" eq "$(st pkg-12-auth stage)|$(st pkg-12-auth reviewed_sha)|$(st pkg-12-auth merge_sha)" "||"
ok "… logged" grep -q 'pkg-12-auth PR #51: the contract PR merged; the package goes on in PR #50' "$CANCCU_HOME/dispatch.log"
dispatch --once
ok "… the next pass resumes the package's worker on its draft" grep -q -- '--key pkg-12-auth .*contract PR #51 merged' "$FAKE/worker.log"
ok "… once" eq "$(dispatch --once; grep -c -- '--key pkg-12-auth ' "$FAKE/worker.log")" 1

# ---------------------------------------------------------------- the fast lane and the old state (task 10)

env_new fast
{ issue 5 ready; issue 6 ready,fast "" "3 Events"; issue 7 ready "" "3 Events"; } | issues
dispatch --once
ok "fast lane: a ready issue with no milestone runs alone at once" started 5
ok "fast lane: a ready issue labelled fast in a step runs alone" started 6
ok "fast lane: a ready step issue without fast is not started alone" not started 7

env_new old-state
{ issue 7 in-progress "" "3 Events"; issue 8 ready "" "3 Events"; issue 90 epic "" "3 Events"; } | issues
jq -nc '{number: 12, title: "3 Events", open_issues: 2, closed_issues: 0}' | jq -s . > "$FAKE/ms.json"
json c90.json '{"comments": []}'; route 'issue view 90 *' c90.json
p=$(pr 70 7 "$HA"); printf '%s\n' "$p" | prs; json pr70.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 70 *' pr70.json
state 7 phase=check pr=70 stage=fixing "reviewed_sha=$HB" "check_at=$NOW"
dispatch --once
ok "old state: an in-progress per-issue unit (fixing) goes on under the per-issue flow (its fix-check)" grep -qF 'fix-check' "$E/out"
ok "… its issue is never in the planner's input" eq "$(pissues)" "#8"
env_new old-adopt
{ issue 7 in-progress "" "3 Events"; } | issues; pr 70 7 "$HA" | prs
dispatch --once
ok "old state: adopt still adopts an <n>-… PR of an in-progress issue in no package" eq "$(st 7 phase) $(st 7 pr)" "check 70"

env_new member-moved
{ issue 101 in-progress,fast; issue 103 in-progress "" "4 Later"; } | issues
pkgstate pkg-12-auth "101 103" phase=work; live_lock pkg-12-auth
{ issue 101 ready,fast; issue 103 ready "" "4 Later"; } | issues
dispatch --once
ok "members: relabelled fast or moved to another milestone mid-wave → never started alone" eq "$(grep -cE -- '--name #(101|103) ' "$FAKE/worker.log")" 0

env_new member-commands
{ issue 101 in-progress "" "3 Events"; issue 103 in-progress "" "3 Events"; } | issues
pkgstate pkg-12-auth "101 103" phase=needs-you pr=50
PR_BRANCH=pkg-12-auth pr 50 101 "$HA" | prs
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-run" 103 go on > "$E/out" 2>&1
ok "canccu-run <member> resumes the package, never a run of the issue alone" \
  eq "$(grep -c -- '--key pkg-12-auth' "$FAKE/worker.log") $(grep -c -- '--name #103' "$FAKE/worker.log")" "1 0"
ok "… with the budget's three numbers" grep -qE -- '--key pkg-12-auth.*turns=[0-9]+ cost=[0-9.]+ min=[0-9]+' "$FAKE/worker.log"
ok "… and no command missing" not grep -q 'command not found' "$E/out"
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-stop" 103 > "$E/out" 2>&1
ok "canccu-stop <member> stops the package" grep -q -- '--kill web pkg-12-auth' "$FAKE/worker.log"
# a head with a review pass: canccu-ship arms only such a head (an unreviewed one gets its fix-check first)
echo "pass_sha=$HA" >> "$CANCCU_HOME/state/pkg-12-auth"
PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" 101 > "$E/out" 2>&1
ok "canccu-ship <member> ships the package's PR" grep -q "^pr merge 50 -R example-org/web --auto --match-head-commit $HA" "$FAKE/gh.log"

echo "canccu-units tests: $npass passed, $nfail failed"
(( nfail == 0 ))
