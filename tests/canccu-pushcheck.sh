#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# The dispatcher's own push of a merge of main (#617): with a PRE_PUSH_CMD the pre-push hook runs
# in that push, so it gets no ulimit -v (a Node lint dies under the 2 GB cap) and a limit of its
# own (PRE_PUSH_MAX_SEC plus a grace); without one the push keeps the guard's cap and 60 s.
. "$(dirname "$0")/lib/harness.sh"

pushenv() {   # pushenv <name> [config...]: PR 50 on branch 5-thing has red CI and main ahead
  env_new "$@"
  { issue 5 in-progress; } | issues
  pr 50 5 $HA red | jq '.statusCheckRollup[0].detailsUrl = "https://github.com/example-org/web/actions/runs/700/job/77"' | prs
  state 5 phase=check pr=50 "check_at=$NOW"
  mkdir -p "$WORKERS_DIR/worktrees/web/issue-5" && touch "$WORKERS_DIR/worktrees/web/issue-5/.git"
  echo 5-thing > "$FAKE/branch"; echo 3 > "$FAKE/behind"
  printf 'test\tRun tests\t2030-11-05T10:00:00Z FAIL tests/a.sh: expected 2, got 3\n' > "$FAKE/joblog"
  route 'run view --job 77 *' joblog
}

# the limit each push got: a timeout in front of the fake git logs it
tbin=$T/tbin; mkdir -p "$tbin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$FAKE/timeout.log"\nexec %s "$@"\n' "$(command -v timeout)" > "$tbin/timeout"; chmod +x "$tbin/timeout"
export PATH="$tbin:$PATH"

hook() {   # hook <max>: the worktree's pre-push hook, as prepush_setup writes it
  mkdir -p "$FAKE/gitdir/canccu-hooks"
  printf '#!/bin/sh\nexport PRE_PUSH_CMD=lint-it PRE_PUSH_MAX_SEC=%s PRE_PUSH_BASE=main\n' "$1" > "$FAKE/gitdir/canccu-hooks/pre-push"
  chmod +x "$FAKE/gitdir/canccu-hooks/pre-push"
}

pushenv with-check PRE_PUSH_CMD=lint-it PRE_PUSH_MAX_SEC=600 GUARD_VMEM_KB=2000000
hook 600
dispatch --once
ok "a PRE_PUSH_CMD: the push of the merge runs with no ulimit -v" eq "$(cat "$FAKE/push.ulimit")" unlimited
ok "… and the merge was pushed" has git.log "push origin HEAD:refs/heads/5-thing"
ok "… under the check's limit plus the grace, not 60 s" eq "$(grep -c -- '^-k 10 720 git .* push ' "$FAKE/timeout.log")" 1

pushenv no-hook PRE_PUSH_CMD=lint-it PRE_PUSH_MAX_SEC=600 GUARD_VMEM_KB=2000000
dispatch --once
ok "PRE_PUSH_CMD but no hook in the worktree: the push keeps the cap" eq "$(cat "$FAKE/push.ulimit")" 2000000
ok "… and its 60 s" eq "$(grep -c -- '^-k 10 60 git .* push ' "$FAKE/timeout.log")" 1

pushenv no-check GUARD_VMEM_KB=2000000
dispatch --once
ok "no PRE_PUSH_CMD: the push keeps the guard's cap" eq "$(cat "$FAKE/push.ulimit")" 2000000
ok "… and its 60 s" eq "$(grep -c -- '^-k 10 60 git .* push ' "$FAKE/timeout.log")" 1

# a check that outlasts 60 s must not fail the push; one that never ends is killed
pushenv slow-check PRE_PUSH_CMD=lint-it PRE_PUSH_MAX_SEC=10 CANCCU_PUSH_GRACE=0
hook 10
echo 2 > "$FAKE/push-sleep"
dispatch --once
ok "a check that takes its time: the merge is pushed" eq "$(st 5 main_merged)" "$FAKE_MERGED"
pushenv endless-check PRE_PUSH_CMD=lint-it PRE_PUSH_MAX_SEC=10 CANCCU_PUSH_GRACE=0
hook 10
echo 300 > "$FAKE/push-sleep"
t0=$SECONDS
dispatch --once
ok "one that never ends: killed at its limit, not waited for" eq "$(( SECONDS - t0 < 60 ))" 1
ok "… the failed push is the reason in the log" grep -q 'merging main failed' "$CANCCU_HOME/dispatch.log"

echo "canccu-pushcheck tests: $npass passed, $nfail failed"
(( nfail == 0 ))
