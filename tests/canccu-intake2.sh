#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-intake2.sh — auto-intake: a request that names its step, the guard with several
# current steps, and the needs-you of a failed run. Harness: tests/lib/harness.sh.
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"
# shellcheck source=lib/intake.sh
. "$(dirname "$0")/lib/intake.sh"

# ---------------------------------------------------------------- a request that names its step (#547)
# failed_env <name>: the intake run of step 12 failed (needs-you, the label on its checkpoint), and the
# parallel step 14 is current beside it
failed_env() {
  ienv "$1" CAP=5 "${@:2}"
  reaped "not json"
  { ms 12 "3 Events"; ms 14 "Parallel tracks"; } | jq -s . > "$FAKE/ms.json"
  printf 'phase=idle\nwave=0\nstarted_at=%s\ntitle=Parallel tracks\ntrack=parallel\n' "$((NOW - 3600))" > "$CANCCU_HOME/steps/14"
  { issue 90 epic "" "3 Events"; issue 95 checkpoint,needs-you "" "3 Events"; issue 101 in-progress "" "3 Events"; issue 102 in-progress "" "3 Events"; issue 141 "" "" "Parallel tracks"; issue 201 follow-up ""; issue 202 follow-up ""; } | issues
  : > "$FAKE/gh.log"; : > "$FAKE/worker.log"
}
ask_intake() { out=$(PATH="$fb:$PATH" "$root/bin/canccu-dispatcher" intake --project web "$@" 2>&1); rc=$?; }
requests() { find "$CANCCU_HOME/intake" -name '*request' | wc -l; }
runs14() { grep -c -- '--key intake-14' "$FAKE/worker.log"; }

failed_env step-guard
ask_intake
ok "two current steps and no --step: exit 1, both listed, nothing written" \
  eq "$rc $(grep -cF 'several steps are current (12 3 Events: needs-you, 14 Parallel tracks: idle): name one with --step <milestone>' <<<"$out") $(requests)" "1 1 0"
ask_intake --step 99
ok "--step of a step that is not current: refused" eq "$rc $(grep -c 'step 99 is not current' <<<"$out") $(requests)" "1 1 0"

failed_env step-run
ask_intake --step 12
ok "--step on a step whose intake failed: asked" eq "$rc $(requests)" "0 1"
dispatch --once
ok "… it starts intake-12, not the other step's run" eq "$(runs_of) $(runs14) $(requests)" "1 0 0"
ended "$GOOD"; dispatch --once
ok "a valid result: the intake needs-you is gone" eq "$(phase12) $(sed -n 's/^ny_reason=//p' "$CANCCU_HOME/steps/12")" "running "
ok "… and its label" grep -q '^issue edit 95 .*--remove-label needs-you' "$FAKE/gh.log"

failed_env step-other
ask_intake --step 14
dispatch --once
ok "--step 14 starts intake-14 only" eq "$rc $(runs_of) $(runs14)" "0 0 1"

failed_env step-again
ask_intake --step 12; dispatch --once; ended "not json"; dispatch --once
ok "a second failed run: the step still needs you" eq "$(phase12)" needs-you
ok "… and the hint names the step" grep -qF 'canccu-dispatcher intake --step 12' "$FAKE/gh.log"

failed_env step-plan
sed -i 's/^ny_reason=.*/ny_reason=the plan of wave 1 is invalid/' "$CANCCU_HOME/steps/12"
ask_intake --step 12
ok "a step that needs you for another reason: refused" eq "$rc $(grep -c 'step 3 Events is needs-you' <<<"$out") $(requests)" "1 1 0"
lib intake_file 12 "$GOOD" >/dev/null
ok "… and a filed result leaves that needs-you" eq "$(phase12)" needs-you

failed_env step-stopped
sed -i 's/^ny_reason=\(.*\)/ny_reason=stopped for a test\nny_kind=stop\nny_from=needs-you\nny_next=\1/; /^ny_kind=$/d' "$CANCCU_HOME/steps/12"
lib intake_file 12 "$GOOD" >/dev/null
ok "filed while the step is stopped: the stop stays, the intake needs-you behind it is gone" \
  eq "$(phase12) $(sed -n 's/^ny_from=//p; s/^ny_next=//p' "$CANCCU_HOME/steps/12" | tr '\n' ,)" "needs-you running,,"

ienv one-failed
reaped "not json"
{ issue 90 epic "" "3 Events"; issue 95 checkpoint,needs-you "" "3 Events"; issue 101 in-progress "" "3 Events"; } | issues
: > "$FAKE/worker.log"; ask_intake
ok "one current step, its intake failed: no --step needed" eq "$rc" 0
dispatch --once
ok "… and the run starts" eq "$(runs_of)" 1

echo "canccu-intake2 tests: $npass passed, $nfail failed"
(( nfail == 0 ))
