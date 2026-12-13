# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by lib/canccu-followup.sh, never run): known flaky checks.
# A check CI_FLAKY_CHECKS names, or one that turned green on a rerun often enough of late
# (flakes.log, the only record), never costs a fix run.

FLAKY_MIN=2 FLAKY_DAYS=14

# flaky_record <pr> <sha> <check> [how]: the check was red on that head and a rerun turned it green
# (how "requeued": it dropped the PR from the merge queue, which took it back)
flaky_record() {
  (( CANCCU_DRY )) && return 0
  printf '%s\t%s\t%s\t%s\t%s\n' "$(now)" "$1" "$2" "$3" "${4:-rerun-green}" >> "$CANCCU_HOME/flakes.log" || log "PR #$1: cannot write flakes.log"
}

# flaky_known <check>
flaky_known() {
  [ -n "${CI_FLAKY_CHECKS:-}" ] && grep -qE -- "$CI_FLAKY_CHECKS" <<<"$1" && return 0
  # through the environment: awk -v would read a backslash in a check's name as an escape
  CHECK=$1 awk -F'\t' -v since=$(( $(now) - FLAKY_DAYS * 86400 )) -v min="$FLAKY_MIN" \
    '$4 == ENVIRON["CHECK"] && $1 >= since { n++ } END { exit !(n >= min) }' "$CANCCU_HOME/flakes.log" 2>/dev/null
}

# flaky_all_known <pr>: every failed check of the PR's head is flaky_known; 1 with none failed
flaky_all_known() {
  local failed name
  failed=$(ci_failed "$1" | cut -f2); [ -n "$failed" ] || return 1
  while IFS= read -r name; do flaky_known "$name" || return 1; done <<<"$failed"
}

# flaky_note_red <K> <pr> <head>: ci_rerun_red keeps the checks a rerun of the head was for, for
# flaky_green. The head's second rerun adds to them: a check green since the first one flaked too.
flaky_note_red() {
  local k=$1 pr=$2 head=$3 old=""
  [ "$(st_get "$k" ci_rerun2)" = "$head" ] && old=$(st_get "$k" ci_rerun_red)
  st_set "$k" ci_rerun_red="$({ tr '\t' '\n' <<<"$old"; ci_failed "$pr" | cut -f2; } | awk 'NF && !seen[$0]++' | paste -s -)"
}

# flaky_green <K> <pr>: the rerun head is green: one flake per check that was red, recorded once
flaky_green() {
  local k=$1 pr=$2 red sha name
  red=$(st_get "$k" ci_rerun_red); [ -n "$red" ] || return 0
  sha=$(st_get "$k" ci_rerun)
  while IFS= read -r name; do flaky_record "$pr" "$sha" "$name"; done < <(tr '\t' '\n' <<<"$red")
  st_set "$k" ci_rerun_red=
}

# flaky_red <K> <pr> <head>: the head is still red after its rerun. With every failed check known
# flaky it gets the second rerun (ci_rerun2, shared with ci_not_own's), then needs-you, never a fix
# run. 1: not every failed check is known flaky.
flaky_red() {
  local k=$1 pr=$2 head=$3 id names
  flaky_all_known "$pr" || return 1
  # a whole rerun restarts every job: one of no known flake may not have failed yet
  for id in $(ci_failed "$pr" | cut -f1 | grep -E '^[0-9]+$' | sort -u); do
    ci_run_busy "$pr" "$id" || continue
    busy_wait "$k" "$pr" "$id"; return 0
  done
  names=$(ci_names "$pr")
  if [ "$(st_get "$k" ci_rerun2)" != "$head" ]; then
    st_set "$k" ci_rerun2="$head" ci_rerun=
    log "#$k PR #$pr: CI red on ${head:0:7}: every failed check is a known flaky one ($names); rerun again, no fix run"
    ci_rerun "$k" "$pr" "$head" && return 0
  fi
  needs_you "$k" "known flaky check(s) $names still red after two whole reruns" "" "" ci
}
