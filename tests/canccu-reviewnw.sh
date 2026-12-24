#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-reviewnw.sh — a leader's `needs work` posted while a review runs reaches the next
# round: the fix run after a `changes` verdict, or its own round after a `pass` (#613)
# (the harness: tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# during <name> <verdict line> <comment body>: the review of HA started at 10:50, the lead commented
# at 10:55, the reviewer's verdict was posted at 11:00 (review_env)
during() {
  review_env "$1" "$2" review FIX_MODEL=claude-sonnet-5-5 MODEL=claude-opus-5-5
  echo "started=$(date -u -d 2030-11-05T10:50:00Z +%s)" >> "$CANCCU_HOME/state/5"
  json issue5.json "$(comment 2030-11-05T10:55:00Z "$3" | jq -s '{labels: [{name: "in-progress"}], comments: .}')"
  : > "$FAKE/gh.log"; : > "$FAKE/worker.log"
  dispatch --once
}

during nw-changes 'Review verdict: changes' $'needs work\nThe plan wants a --dry flag too.'
ok "changes + needs work during the review: the fix run starts" grep -q "This is your one fix round" "$FAKE/worker.log"
ok "… its task carries the lead's comment" grep -qF 'The plan wants a --dry flag too.' "$FAKE/worker.log"
ok "… next to the review's findings" grep -qF 'src/a.ts:3 off by one' "$FAKE/worker.log"
ok "… the comment joins the items the fix-check checks" grep -qF 'The plan wants a --dry flag too.' "$CANCCU_HOME/reviews/50/$HA.findings.md"
ok "… nw_at is set" test -n "$(st 5 nw_at)"

during nw-changes-plain 'Review verdict: changes' 'Looks right to me, thanks.'
ok "a plain comment during the review also goes with the fix run" grep -qF 'Looks right to me, thanks.' "$FAKE/worker.log"
ok "… and is no needs work" eq "[$(st 5 nw_at)]" "[]"

during nw-pass 'Review verdict: pass' $'needs work\nThe plan wants a --dry flag too.'
ok "pass + needs work during the review: the worker resumes for a needs-work round" \
  grep -q 'The user rejected PR #50 (needs-work).*The plan wants a --dry flag too.' "$FAKE/worker.log"
ok "… the PR does not go to accept or merge" not grep -qE 'pr merge|accept' "$FAKE/gh.log"
ok "… the pass is not kept for the head" eq "[$(st 5 pass_sha)]" "[]"
ok "… the verdict is not acted on twice" test -n "$(st 5 verdict_at)"

during nw-pass-none 'Review verdict: pass' 'Thanks.'
ok "pass + a plain comment: no needs-work round" not grep -q 'rejected PR #50' "$FAKE/worker.log"

echo "canccu-reviewnw tests: $npass passed, $nfail failed"; (( nfail == 0 ))
