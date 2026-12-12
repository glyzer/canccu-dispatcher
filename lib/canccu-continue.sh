# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by lib/canccu-runs.sh (so every command that loads the common lib has it): a worker
# that stops at its turn or time budget while its PR moves on continues on its own (#127). A big
# build can need several runs, and each needs-you in between is a wait for a person; the unit's
# USD work budget, not the turn count, is the real cap.

# branch_head <K>: the sha of the unit's branch on origin; "none" when the lookup worked and the
# branch is not pushed; "" when it is unknown (no branch name, or ls-remote failed)
branch_head() {
  local b o; b=$(unit_branch "$1"); [ -n "$b" ] || return 0
  o=$(guard 30 git -C "$CLONE" ls-remote origin "refs/heads/$b" 2>/dev/null) || return 0
  o=$(awk 'NR == 1 { print $1 }' <<<"$o"); echo "${o:-none}"
}

# run_mark <K>: at a run's start, what its progress is measured against: its PR's head and draft,
# and, for a unit with no PR, its branch's head on origin (a run that pushed but opened no PR yet
# still made progress). With a PR the branch is never read: budget_stop judges by the PR alone, so
# the ls-remote would be spent for nothing.
run_mark() {
  local p h="" d="" b=""; p=$(pr_for "$1")
  if [ -n "$p" ]; then h=$(pr_get "$p" .headRefOid); d=$(pr_get "$p" .isDraft); else b=$(branch_head "$1"); fi
  st_set "$1" run_head="$h" run_draft="$d" run_branch_head="$b"
}

# used_add <K>: the reaped run's turns, USD and seconds (its exit report's header) added to the
# unit's "used" ("<turns> <usd> <secs>" since it started); an unknown cost counts 0
used_add() {
  local h; h=$(head -1 "$WORKERS_DIR/$REPO_NAME-$1.last" 2>/dev/null) || return 0
  [ -n "$h" ] || return 0
  local u; u=$(awk -F ' · ' -v u="$(st_get "$1" used)" 'NF >= 5 {
    t = $(NF - 2); sub(/ turns$/, "", t); c = $(NF - 1); sub(/^\$/, "", c); s = $NF
    m = s; sub(/m.*/, "", m); sub(/^[0-9]+m/, "", s); sub(/s$/, "", s)
    split(u, o, " ")
    printf "%d %.2f %d\n", o[1] + (t ~ /^[0-9]+$/ ? t : 0), o[2] + (c ~ /^[0-9.]+$/ ? c : 0), o[3] + m * 60 + s
  }' <<<"$h")
  [ -z "$u" ] || st_set "$1" used="$u"   # a header of another shape keeps what is counted
}

# work_full <K>: the unit's work budget (a package's scaled by its size, #216)
work_full() { if [ -n "$(st_get "$1" pkg)" ]; then pkg_budget "$BUDGET_WORK" "$(budget_factor "$1")"; else echo "$BUDGET_WORK"; fi; }
# resume_budget <K>: a follow-up run's budget
resume_budget() { if [ -n "$(st_get "$1" pkg)" ]; then pkg_budget "$BUDGET_RESUME" "$(budget_factor "$1")"; else echo "$BUDGET_RESUME"; fi; }
# work_left <K> [floor]: the work budget less what the unit used, each part at least the floor's
work_left() {
  local f u l; f=$(work_full "$1") u=$(st_get "$1" used) l=${2:-0 0 0}
  awk -v f="$f" -v u="$u" -v l="$l" 'function hi(a, b) { return a > b ? a : b }
    BEGIN { split(f, F, " "); split(u, U, " "); split(l, L, " ")
      printf "%d %s %d\n", hi(F[1] - U[1], L[1]), hi(F[2] - U[2], L[2]) + 0, hi(F[3] - int(U[3] / 60), L[3]) }'
}
# continue_budget <K>: a continuation's: a run's turns and minutes afresh (the budget it stopped
# on is per run), and only the USD the unit has left
continue_budget() {
  local t m u; read -r t _ m <<<"$(work_full "$1")"; read -r _ u _ <<<"$(work_left "$1")"
  echo "$t $u $m"
}

# budget_stop <K> <status>: a run stopped at a budget. At its turn or time budget with progress
# (its PR's head moved, or the PR left draft, or its branch on origin moved, since the run
# started) it continues: phase
# continue, which resume_step starts like any resume. Otherwise needs-you, saying which: no
# progress, CONTINUE_MAX used, the USD work budget used, or a cost-budget stop.
budget_stop() {
  local n=$1 s=$2 max=${CONTINUE_MAX:-3} c p h="" d="" what fu uu bh sh moved=0 what_pushed
  [[ $max =~ ^[0-9]+$ ]] || max=3
  case $s in "stopped: turn"*) what="turn budget" ;; "stopped: time budget"*) what="time budget" ;; *) what="" ;; esac
  if [ -z "$what" ] || (( max == 0 )) || is_deep "$n"; then needs_you "$n" "the worker stopped: ${s#stopped: }" "$(run_msg "$n")"; return; fi
  c=$(st_get "$n" cont); [[ $c =~ ^[0-9]+$ ]] || c=0
  # the pass read the list before the run's last push
  fetch_prs; p=$(pr_for "$n")
  [ -z "$p" ] || { h=$(pr_get "$p" .headRefOid); d=$(pr_get "$p" .isDraft); }
  # only a unit with no PR is judged by its branch (run_mark reads the start value only then). It
  # moved when the start value is a sha or "none" (not pushed) and the head now is a sha that differs
  # from it; an empty start or end is an unknown head, which counts as no progress, never as a push.
  bh=$(branch_head "$n"); sh=$(st_get "$n" run_branch_head)
  [ -n "$p" ] || { [ -z "$sh" ] || [ -z "$bh" ] || [ "$bh" = none ] || [ "$bh" = "$sh" ] || moved=1; }
  if [ -z "$p" ]; then
    [ "$moved" = 1 ] || {
      # an empty bh with a branch name is a failed ls-remote: the pushed commits are unknown, not absent
      if [ -z "$bh" ] && [ -n "$(unit_branch "$n")" ]; then what_pushed="pushed commits unknown (ls-remote failed)"; else what_pushed="no new pushed commits"; fi
      needs_you "$n" "the worker stopped: ${s#stopped: }, with no PR and $what_pushed" "$(run_msg "$n")"; return; }
  elif [ "$h" = "$(st_get "$n" run_head)" ] && ! { [ "$(st_get "$n" run_draft)" = true ] && [ "$d" = false ]; }; then
    needs_you "$n" "the worker stopped: ${s#stopped: }, with no new pushed commits on PR #$p" "$(run_msg "$n")"; return
  fi
  if (( c >= max )); then needs_you "$n" "the worker stopped: ${s#stopped: }; its $max continuations (CONTINUE_MAX) are used" "$(run_msg "$n")"; return; fi
  read -r _ fu _ <<<"$(work_full "$n")"; read -r _ uu _ <<<"$(st_get "$n" used)"
  if awk -v f="$fu" -v u="${uu:-0}" 'BEGIN { exit !(u >= f) }'; then
    needs_you "$n" "the worker stopped: ${s#stopped: }; the work budget of \$$fu is used (\$$uu)" "$(run_msg "$n")"; return
  fi
  c=$((c + 1))
  handoff_keep "$n" "$(run_msg "$n")"
  st_set "$n" phase=continue cont="$c" cont_why="$what" run_branch_head="$bh"
  if [ -n "$p" ]; then log "#$n stopped at its $what with progress (PR #$p at ${h:0:7}); continuation $c of $max"
  else log "#$n stopped at its $what with progress (no PR yet, branch at ${bh:0:7}); continuation $c of $max"; fi
}

continue_task() {
  local h t; h=$(cat "$(handoff_file "$1")" 2>/dev/null)
  t="Your earlier run stopped at its $(st_get "$1" cont_why) while it made progress: this is continuation $(st_get "$1" cont) of ${CONTINUE_MAX:-3}. It ended with this handoff: $(oneline 3000 "${h:-none; read the git log of the branch and the PR}"). Continue the task from where the branch and this handoff leave it; push at least every 30 turns.$(continue_pr_line "$1")"
  # a fresh session does not see the first prompt's "stop once the PR is open and ready"; a package's
  # task already says when its PR is ready. Not checked against the text: it holds the handoff, whose
  # own words must not drop the line
  if [ -z "$(st_get "$1" pkg)" ]; then t+=" Mark the PR ready when done."; fi
  echo "$t"
}

# continue_pr_line <K>: a unit with no PR yet is told to open it first; from then on progress is
# measured on the PR
continue_pr_line() {
  [ -n "$(pr_for "$1")" ] || echo " The branch has no PR yet: open the PR (draft is fine) before anything else."
}
