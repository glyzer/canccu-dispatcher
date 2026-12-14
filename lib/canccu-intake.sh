# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by it, never run): auto-intake (#471), the part that
# decides: when a run starts, whether its result is valid, which item may be `ready`. The run
# itself, the filing and the answer are lib/canccu-intakerun.sh. docs/reference/intake.md.
# State: $CANCCU_HOME/intake/ (<m>.wave, <m>.ask, <m>.read, ledger, request, <m>.request); intake_new in a
# step's state marks a step intake opened itself (#502).

INTAKE_SECTIONS='["Goal","Change","Acceptance criteria","Depends on / Risk"]'
INTAKE_EXAMPLE='{"schema":1,"step":12,"items":[{"id":1,"title":"Fix the date in the export header","kind":"fix","scope":"technical","risk":"low","evidence":"the command and its output that show the bug","regression_of":null,"body":"## Goal\n…\n\n## Change\n…\n\n## Acceptance criteria\n- [ ] …\n\n## Depends on / Risk\nRisk: low"}],"consumes":[]}'

intake_dir() { echo "$CANCCU_HOME/intake"; }
intake_wave_get() { cat "$(intake_dir)/$1.wave" 2>/dev/null; }
intake_wave_put() { (( CANCCU_DRY )) || { mkdir -p "$(intake_dir)" && echo "$2" > "$(intake_dir)/$1.wave"; }; }

# intake_followups [all]: the numbers of the open follow-up issues the owner wrote; with `all`,
# every author's. Another author's are input for the run to read, but never closed: their text
# is not ours to act on.
intake_followups() {
  jqr --arg u "$USER_LOGIN" --arg a "${1:-}" '.[] | select(any(.labels[]; .name == "follow-up") and ($a == "all" or .author.login == $u)) | .number' <<<"${ISSUES:-[]}"
}

# intake_validate <result json> <follow-up numbers, space separated> → the errors, one line, or nothing
intake_validate() {
  jq -r --argjson max "${INTAKE_ISSUES_MAX:-8}" --argjson secs "$INTAKE_SECTIONS" --arg fu " $2 " '
    [ (if (.schema? != 1) then "schema must be 1" else empty end),
      (if ((.items? | type) != "array") or ((.items | length) == 0) then "items must be a list with at least one item" else empty end),
      (if ((.items? // []) | length) > $max then "more than \($max) items" else empty end),
      ((.items? // []) | map(.id) | group_by(.)[] | select(length > 1 and .[0] != null) | "item \(.[0]): the id is used twice"),
      ((.items? // [])[] | . as $i | "item \($i.id // "?")" as $n |
        (if ($i.id | type) != "number" then "\($n): id must be a number" else empty end),
        (if (($i.title // "") | type) != "string" or (($i.title // "") | length) == 0 then "\($n): no title" else empty end),
        (if ($i.kind | IN("fix", "bug", "feature", "chore")) | not then "\($n): kind must be fix, bug, feature or chore" else empty end),
        (if ($i.scope | IN("technical", "product")) | not then "\($n): scope must be technical or product" else empty end),
        (if ($i.risk | IN("low", "normal", "high")) | not then "\($n): risk must be low, normal or high" else empty end),
        ($secs[] as $s | if ((($i.body // "") | split("\n")) | any(. == "## \($s)")) then empty else "\($n): the body lacks the section \"## \($s)\"" end)),
      ((.consumes? // [])[] | tostring as $c | if ($fu | contains(" \($c) ")) then empty else "consumes #\($c), which is no open follow-up" end)
    ] | join("; ")' <<<"$1" 2>/dev/null || echo "not a valid result object"
}

# intake_ready <item json>: the item may be labelled `ready` by the dispatcher itself. Only the
# fields the dispatcher checks decide, never what an issue's text says: a technical fix or bug,
# low or normal risk, with evidence, and a bug names the PR it regressed (R8).
intake_ready() {
  jq -e '(.kind | IN("fix", "bug")) and .scope == "technical" and (.risk | IN("low", "normal"))
    and ((.evidence // "") | length) > 0 and (if .kind == "bug" then (.regression_of | type) == "number" else true end)' <<<"$1" >/dev/null 2>&1
}
# intake_pr_merged <pr>: the PR a bug names is a merged one
intake_pr_merged() { [ "$(ghj pr view "$1" -R "$REPO" --json state 2>/dev/null | jqr -r '.state // empty')" = MERGED ]; }

# intake_due <m>: the queue is low on this step: its wave runs and nothing ready is left behind
# it (the condition of the queue-low line), no run was started for this wave, and no item of an
# earlier run waits for the owner (the run would draft the same work again). An idle step
# is due too once a wave has run (wave > 0): its packages are merged and nothing is left to
# start, the step where the queue is lowest. Wave 0 is a step that has not planned yet.
intake_due() {
  local m=$1 w ph
  ph=$(step_get "$m" phase)
  w=$(step_get "$m" wave) && [ -n "$w" ] || return 1
  [ "$ph" = running ] || { [ "$ph" = idle ] && (( w > 0 )); } || return 1
  # WAVE_ROLLING sets a step idle while the packages of its plan still run
  [ "$ph" != idle ] || wave_over "$m" || return 1
  [ -z "$(ready_left)" ] || return 1
  [ ! -s "$(intake_dir)/$m.ask" ] || return 1
  [ "$(intake_wave_get "$m")" != "$w" ]
}
# intake_tick <m> <go>: once per pass and current step. A person's request (canccu-dispatcher
# intake) starts a run even with INTAKE=off or in a wave that had one; the budget, the pause and
# the slots still apply. It waits for the wave's packages like the automatic run.
intake_tick() {
  local m=$1 go=$2 req=0
  (( go )) || return 0
  [ -e "$(intake_dir)/request" ] || [ -e "$(intake_dir)/$m.request" ] && req=1
  step_get "$m" intake_started | grep -q . && return 0
  [ -s "$(intake_dir)/$m.result" ] && return 0
  if (( req )); then
    # an idle step may still have rolling packages running (WAVE_ROLLING): the request stays
    intake_can_run "$m" || return 0
    [ "$(step_get "$m" phase)" != idle ] || wave_over "$m" || return 0
  else [ "${INTAKE:-off}" = on ] && intake_due "$m" || return 0; fi
  start_intake "$m" && (( ! CANCCU_DRY )) && rm -f "$(intake_dir)/request" "$(intake_dir)/$m.request"
  return 0
}

# the start of a failed run's ny_reason: what tells its needs-you from every other one
INTAKE_NY="The intake run of this step failed: "
# intake_ny <m>: the step needs you because its intake run failed, and for no other reason
intake_ny() {
  [ "$(step_get "$1" phase)" = needs-you ] && [ "$(step_get "$1" ny_kind)" != stop ] &&
    [[ $(step_get "$1" ny_reason) == "$INTAKE_NY"* ]]
}
# intake_can_run <m>: a person's request may start a run on the step
intake_can_run() { case $(step_get "$1" phase) in running|idle) return 0 ;; esac; intake_ny "$1"; }

# intake_request [<m>]: canccu-dispatcher intake: asks for a run on the step <m>, else on the only
# current one; with none current, on a new step. Exit 1 when the step cannot take a run, or
# several are current and none is named: the pass would pick one on its own.
intake_request() {
  local m=${1:-} cur x ph all="" can=0
  cur=$(current_step_ids)
  if [ -n "$m" ]; then
    grep -qx "$m" <<<"$cur" || { echo "step $m is not current${cur:+ (current: ${cur//$'\n'/, })}" >&2; return 1; }
    ph=$(step_get "$m" phase)
    intake_can_run "$m" || { echo "step $(step_title "$m") is ${ph:-unknown}: intake runs on a step that is running or idle, or whose last intake run failed" >&2; return 1; }
    intake_cmd "$m"; return
  fi
  [ -n "$cur" ] || { intake_cmd new; return; }
  for x in $cur; do ! intake_can_run "$x" || can=1; done
  if (( ! can )); then
    for x in $cur; do ph=$(step_get "$x" phase); all+="${all:+, }$(step_title "$x"): ${ph:-unknown}"; done
    echo "no current step is running or idle ($all): intake waits until one is" >&2; return 1
  fi
  if [[ $cur == *$'\n'* ]]; then
    for x in $cur; do ph=$(step_get "$x" phase); all+="${all:+, }$x $(step_title "$x"): ${ph:-unknown}"; done
    echo "several steps are current ($all): name one with --step <milestone>" >&2; return 1
  fi
  intake_cmd
}
# intake_cmd [new|<m>]: writes the request the next pass reads; new: no step is current
intake_cmd() {
  local what="starts a run for the current step" f=request
  case ${1:-} in
    new) what="opens a new step and starts a run for it; its items wait for your accept" ;;
    ?*) what="starts a run for step $(step_title "$1")" f=$1.request ;;
  esac
  mkdir -p "$(intake_dir)" && date +%s > "$(intake_dir)/$f" &&
    echo "intake requested: the next pass $what"
}

# intake_ny_clear <m>: a run's result is filed: the needs-you of an earlier failed run is over.
# running after a wave has started, whatever ran before: step_tick sets idle again if it should.
intake_ny_clear() {
  local m=$1 to=idle
  (( $(step_get "$m" wave) > 0 )) 2>/dev/null && to=running
  if intake_ny "$m"; then step_set "$m" phase="$to" ny_reason=
  # a stop came on top of it: the step goes back to <to>, not to the needs-you, once resolved
  elif [ "$(step_get "$m" ny_kind)" = stop ] && [ "$(step_get "$m" ny_from)" = needs-you ] &&
       [[ $(step_get "$m" ny_next) == "$INTAKE_NY"* ]]; then step_set "$m" ny_from="$to" ny_next=
  else return 0; fi
  step_ny_clear "$m"
  feed_settle "step-ny-$m" "the intake run succeeded"
  log "step $(step_title "$m"): the intake run succeeded; its needs-you is over"
}

# intake_new_step <m>: a step intake opened that has not planned yet, so the owner has OK'd
# nothing of it: none of its items may start on its own
intake_new_step() { [ -n "$(step_get "$1" intake_new)" ] && [ "$(step_get "$1" wave)" = 0 ]; }

# intake_empty_step: an open milestone of an earlier request that never got an issue (its run
# failed): taken again, so failures do not pile up milestones. The title finds one whose state is lost.
intake_empty_step() {
  local m t
  while IFS=$'\t' read -r m t; do
    [ -n "$m" ] || continue
    if intake_new_step "$m" || [[ $t =~ ^[0-9]+\ Intake$ ]]; then echo "$m"; return 0; fi
  done < <(jqr '.[] | select(.open_issues == 0 and .closed_issues == 0) | "\(.number)\t\(.title)"' <<<"$MILESTONES")
  return 1
}

# intake_open_step: a new milestone "<n> Intake", <n> one after the highest number of any milestone,
# closed ones too; its number in INTAKE_STEP. Only the dispatcher makes it, never the run.
intake_open_step() {
  local all title n
  INTAKE_STEP=""
  all=$(ghj api --paginate "repos/$REPO/milestones?state=all&per_page=100") || return 1
  title=$(jq -rs '([.[][].title | (capture("^\\s*(?<d>[0-9]+)") | .d | tonumber)] | max // 0) + 1 | "\(.) Intake"' <<<"$all") || return 1
  mut_out gh api -X POST "repos/$REPO/milestones" -f title="$title" || return 1
  n=$(grep '^{' <<<"$MUT_OUT" | jqr '.number // empty')
  [[ $n =~ ^[0-9]+$ ]] || return 1
  MILESTONES=$(jq -c --argjson n "$n" --arg t "$title" '. + [{number: $n, title: $t, open_issues: 0, closed_issues: 0}]' <<<"$MILESTONES")
  INTAKE_STEP=$n
  log "step $title: intake opened it, no step was current"
}

# intake_new_tick <go>: once per pass. A new step's milestone is empty until its items are filed,
# so it is not current and the loop over current steps misses its run: reap it here. A request
# with no current step opens one.
intake_new_tick() {
  local go=$1 m cur open
  cur=$(current_step_ids) open=$(jqr '.[].number' <<<"$MILESTONES")
  for m in $(step_ids); do
    intake_new_step "$m" && ! grep -qx "$m" <<<"$cur" && reap_intake "$m"
  done
  (( go )) && [ -e "$(intake_dir)/request" ] && [ -z "$cur" ] || return 0
  ! backing_off || return 0   # a reap just above may have hit the usage limit: go predates it
  # one new step at a time: a run or an unfiled result of one goes first
  for m in $(step_ids); do
    intake_new_step "$m" && grep -qx "$m" <<<"$open" || continue
    step_get "$m" intake_started | grep -q . && return 0
    [ -s "$(intake_dir)/$m.result" ] && return 0
  done
  # checked before the milestone is made: nothing is opened that could not start
  draining && return 0
  take_slot intake-new || return 0
  if ! m=$(intake_empty_step); then intake_open_step || return 0; m=$INTAKE_STEP; fi
  (( CANCCU_DRY )) && return 0
  step_set "$m" intake_new=1 phase=idle wave=0 track=main title="$(step_title "$m")"
  [ -n "$(step_get "$m" started_at)" ] || step_set "$m" started_at="$(now)"
  start_intake "$m" && rm -f "$(intake_dir)/request"
  return 0
}

# shellcheck source=canccu-intakerun.sh
. "$_canccu_lib/canccu-intakerun.sh"
