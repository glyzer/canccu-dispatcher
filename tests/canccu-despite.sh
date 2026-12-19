#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-despite.sh — the leader's override: review one head despite a red, non-required check
# (#604; the harness: tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# issue 5 waits in check; PR 50 has a green "test" and a red "screens (head)"; main requires only CI
denv() {
  env_new "$@"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 $HA green | jq '.statusCheckRollup += [{name: "screens (head)", status: "COMPLETED", conclusion: "FAILURE",
      completedAt: "2030-11-05T10:00:00Z", detailsUrl: "https://github.com/example-org/web/actions/runs/700/job/77"}]')
  printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
  state 5 phase=check "check_at=$NOW" pr=50
  json req.json '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"}]}}]'
  route 'api repos/example-org/web/rules/branches/main*' req.json
  route 'api repos/example-org/web/branches/main/protection*' NOTFOUND
}
dcmd() { PATH="$fb:$PATH" timeout 30 "$root/bin/canccu-dispatcher" review --project web "$@"; }

denv base
dispatch --once
ok "without an override the red check holds the review" eq "$(grep -c -- "--key review-50" "$FAKE/worker.log" 2>/dev/null)" 0

denv despite
dcmd 5 --despite "screens" --why "known flake" >/dev/null; rc=$?
ok "the command succeeds and stores the regex, the head and the why" eq "$rc|$(st 5 despite_re)|$(st 5 despite_head)|$(st 5 despite_why)" "0|screens|$HA|known flake"
ok "… and logs one line" eq "$(grep -c 'review despite screens' "$CANCCU_HOME/dispatch.log")" 1
dispatch --once
ok "the next pass starts the review: no rerun, no fix run" eq "$(grep -c -- '--key review-50' "$FAKE/worker.log") $(grep -c '^run rerun' "$FAKE/gh.log") $(grep -c -- '--key fix' "$FAKE/worker.log")" "1 0 0"
ok "the review prompt names the skipped check and why" grep -qF 'screens' <(grep -F 'despite' "$FAKE/worker.log")
ok "… with the leader's why" grep -qF 'known flake' "$FAKE/worker.log"

denv required
dcmd 5 --despite 'test|screens' --why x >/dev/null 2>"$E/err"; rc=$?
ok "a required check is refused with a message" eq "$rc|$(st 5 despite_re)" "1|"
ok "… naming the check" grep -qF 'required on main: test' "$E/err"

denv digit
json req.json '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build2"}]}}]'
dcmd 5 --despite 'build\d' --why x >/dev/null 2>"$E/err"; rc=$?
ok "a required check with a digit is refused for a \\d regex (one engine)" eq "$rc|$(st 5 despite_re)" "1|"
dcmd 5 --despite '(' --why x >/dev/null 2>&1; rc=$?
ok "an invalid regex is refused" eq "$rc" 2

denv head-moves
dcmd 5 --despite 'screens' --why x >/dev/null
p=$(pr 50 5 $HB green | jq '.statusCheckRollup += [{name: "screens (head)", status: "COMPLETED", conclusion: "FAILURE", completedAt: "2030-11-05T11:00:00Z"}]')
printf '%s\n' "$p" | prs; json pr50.json "$(detail "$p" 2030-11-05T11:00:00Z)"
dispatch --once
ok "a new head ends the override: normal gating, no review" eq "$(st 5 despite_re)|$(grep -c -- '--key review-50' "$FAKE/worker.log" 2>/dev/null)" "|0"

denv clear
dcmd 5 --despite 'screens' --why x >/dev/null; dcmd 5 --clear >/dev/null
ok "--clear removes it" eq "$(st 5 despite_re)" ""

dcmd 77 --despite x --why y >/dev/null 2>&1; rc=$?
ok "an unknown unit → exit 2" eq "$rc" 2

echo "canccu-despite tests: $npass passed, $nfail failed"; (( nfail == 0 ))
