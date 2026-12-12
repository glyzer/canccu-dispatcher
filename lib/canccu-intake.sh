# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by it, never run): auto-intake (#471), the part that
# decides: when a run starts, whether its result is valid, which item may be `ready`. The run
# itself, the filing and the answer are lib/canccu-intakerun.sh. docs/reference/intake.md.
# State: $CANCCU_HOME/intake/ (<m>.wave, <m>.ask, <m>.read, ledger, request).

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
# it (the condition of the queue-low line), and no run was started for this wave. An idle step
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
  [ "$(intake_wave_get "$m")" != "$w" ]
}
# intake_tick <m> <go>: once per pass and current step. A person's request (canccu-dispatcher
# intake) starts a run even with INTAKE=off or in a wave that had one; the budget, the pause and
# the slots still apply.
intake_tick() {
  local m=$1 go=$2 req=0
  (( go )) || return 0
  [ -e "$(intake_dir)/request" ] && req=1
  step_get "$m" intake_started | grep -q . && return 0
  [ -s "$(intake_dir)/$m.result" ] && return 0
  if (( req )); then step_get "$m" phase | grep -qxE 'running|idle' || return 0
  else [ "${INTAKE:-on}" = on ] && intake_due "$m" || return 0; fi
  start_intake "$m" && (( ! CANCCU_DRY )) && rm -f "$(intake_dir)/request"
  return 0
}

# intake_cmd: canccu-dispatcher intake: asks the next pass for a run
intake_cmd() {
  mkdir -p "$(intake_dir)" && date +%s > "$(intake_dir)/request" &&
    echo "intake requested: the next pass starts a run for the current step"
}

# shellcheck source=canccu-intakerun.sh
. "$_canccu_lib/canccu-intakerun.sh"
