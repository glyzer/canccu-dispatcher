#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-highrisk.sh — offline tests for merge rule 8 on every unit (#581): the issue body's,
# the PR's and the passing review's Risk: line (the harness: tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# fast <name> <issue body> <PR body> <review lines> [config...]: fast-lane issue 5 whose PR 50 has a
# passing review on HA
fast() {
  local ib=$2 pb=$3 rv=$4
  env_new "$1" "${@:5}"
  { issue 5 in-progress "$ib"; } | issues
  p=$(pr 50 5 "$HA" green "" false "$pb"); printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z "$rv"$'\n'"Review verdict: pass $HA")")"
  route 'pr view 50 *' pr50.json
  json files50.json '[{"filename": "src/a.ts"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json issue5.json "$(jq -n --arg b "$ib" '{labels: [{name: "in-progress"}], body: $b, comments: []}')"
  route 'issue view 5 *' issue5.json
  state 5 phase=review pr=50 "review_sha=$HA" stage=review
}
merges() { grep -c '^pr merge' "$FAKE/gh.log"; }

fast reviewer-high '' '' 'Risk: high — relaxes a rule'
dispatch --once
ok "a fast-lane issue, the passing review's Risk: high → no auto-merge" eq "$(merges)" 0
ok "… the accept is asked" eq "$(st 5 phase): $(st 5 accept_reason)" "accept: manual: risk high (reviewer)"
ok "… of the product owner" eq "$(st 5 accept_owner)" po
# a later head with no verdict of its own (a merge of main) still has the class
ok "… the review's class is kept in the state" eq "$(st 5 review_risk)" high

fast issue-high $'## Bug\nx\n\nRisk: high — sessions' '' 'fine'
dispatch --once
ok "the issue body's Risk: high, the review silent on risk → accept, not auto" \
  eq "$(merges) $(st 5 accept_reason)" "0 manual: risk high (issue)"

fast pr-high '' 'Risk: high — sessions' 'Risk: normal — small'
dispatch --once
ok "the PR's Risk: high, the review says normal → accept, not auto" \
  eq "$(merges) $(st 5 accept_reason)" "0 manual: risk high (PR)"

fast all-normal 'Risk: normal — small' 'Risk: low — small' 'Risk: normal — small'
dispatch --once
ok "a normal-risk fast-lane issue merges automatically" eq "$(merges) [$(st 5 accept_reason)]" "1 []"

fast leader-high '' '' 'Risk: high — sessions' LEADER=on LEADER_ACCEPTS=technical LEADER_ACCEPTS_HIGH_RISK=1
dispatch --once
ok "LEADER_ACCEPTS_HIGH_RISK=1: the leader's accept" eq "$(st 5 accept_reason) $(st 5 accept_owner)" \
  "manual: risk high (reviewer) leader"

# a package planned low whose member issue says high
fast pkg-issue-high 'Risk: high — sessions' '' 'fine'
state pkg-12-a pkg=a step=12 wave=1 members=5 branch=5-thing risk=low phase=review pr=50
ok "a package planned low, a member's body says Risk: high → manual" \
  eq "$(lib eval 'fetch; classify 50 pkg-12-a')" "manual: risk high (issue)"

echo "canccu-highrisk tests: $npass passed, $nfail failed"
(( nfail == 0 ))
