# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by canccu-dispatch after canccu-common.sh; never run: the steps (milestones, in order).
# One step runs at a time on the main track (plus Parallel tracks beside it): a planner bundles
# its ready issues into packages, wave by wave; at its end a health pass, then a checkpoint pause.
# State: steps/<m> (m: the milestone number). docs/canccu-dispatch.md, "Work packages per step".

MILESTONES='[]' CHECKPOINTS='[]' CURRENT_STEPS='[]' STEPS_OK=0
declare -gA LOOKAHEAD_FROM=()   # <m> -> the step it starts past, until step_init records it
# shellcheck source=canccu-lookahead.sh
. "$_canccu_lib/canccu-lookahead.sh"

# fetch_steps: the pass's reads for steps (open milestones; issues labelled checkpoint, the open
# ones apart: a list of all, newest first, would drop an open one behind 200 closed ones and end
# its pause or round as gone), then the current steps. A failed read: STEPS_OK=0, no step acts.
fetch_steps() {
  STEPS_OK=0 CURRENT_STEPS='[]'
  local o c s n f=number,title,state,milestone,labels
  MILESTONES=$(ghj api "repos/$REPO/milestones?state=open&per_page=100") && MILESTONES=$(safe_titles <<<"$MILESTONES") &&
    o=$(ghj issue list -R "$REPO" -s open -l checkpoint -L 500 --json $f) &&
    c=$(ghj issue list -R "$REPO" -s closed -l checkpoint -L 200 --json $f) &&
    s=$(ghj issue list -R "$REPO" -s closed --search '"Type: checkpoint" in:body' -L 200 --json $f,body,author) &&
    s=$(typed_issues <<<"$s" | jq -c '[.[] | select(.state == "CLOSED") | del(.body, .author)]') &&
    n=$(jq -c '[.[] | select(any(.labels[]; .name == "checkpoint")) | {number, title, state: "OPEN", milestone, labels}]' <<<"$ISSUES") &&
    CHECKPOINTS=$(jq -s 'add | map(select(any(.labels[]?; .name == "checkpoint"))) | unique_by(.number) | sort_by(-.number)' <<<"$o$n$c$s" | safe_titles) ||
    { MILESTONES='[]' CHECKPOINTS='[]'; return 1; }
  CURRENT_STEPS=$(current_steps_pure "$MILESTONES" "$CHECKPOINTS" "$ISSUES" "$(step_phases)") || { CURRENT_STEPS='[]'; return 1; }
  STEPS_OK=1
  lookahead_extend
}

# step_ids: the number of every step with a state file, in order (steps/ also holds .notes, .visible…)
step_ids() {
  local f
  for f in "$CANCCU_HOME"/steps/*; do [[ ${f##*/} =~ ^[0-9]+$ ]] && [ -f "$f" ] && echo "${f##*/}"; done | sort -n
  return 0
}

# step_phases: {"<m>": {"phase": …, "health": …}} of every step with a state file
step_phases() {
  local f m
  { for f in "$CANCCU_HOME"/steps/*; do
      m=${f##*/}; [[ $m =~ ^[0-9]+$ ]] && [ -f "$f" ] && printf '%s\t%s\t%s\n' "$m" "$(step_get "$m" phase)" "$(step_get "$m" health)"
    done; } | jq -Rn '[inputs | split("\t") | {key: .[0], value: {phase: .[1], health: .[2]}}] | from_entries'
}

# STEP_JQ: per open milestone, in milestone order: its track, work issues open and closed, epic,
# checkpoint (the open one, else the newest closed one) and whether it is pending. Its values come
# by --slurpfile (step_jq), each one as [value]. A step's phase is a string or {phase, health}.
# An idle step with work done and no health pass yet is pending (#239): its last issue can close
# after its wave ended, and the step keeps its turn until step_tick sets health-due. That holds
# with or without a checkpoint issue (#278).
STEP_JQ="$MILESTONE_KEY_JQ"'
  def work: [.labels[]?.name] | (index("epic") or index("checkpoint") or index("follow-up")) | not;
  [ $ms[0][] | select(.number != null) | .title as $t
    | ([ $is[0][] | select((.milestone.title // null) == $t) ]) as $mine
    | ([ $cps[0][] | select((.milestone.title // null) == $t) ]) as $cp
    | { milestone: .number, title: $t, k: ($t | milestone_key),
        track: (if ($t | test("^\\s*parallel tracks\\b"; "i")) then "parallel" else "main" end),
        work_open: ([ $mine[] | select(work) ] | length),
        work_closed: ((.closed_issues // 0) - ([ $cp[] | select(.state == "CLOSED") ] | length)),
        epic: ([ $mine[] | select(any(.labels[]?; .name == "epic")) | .number ] | sort | first),
        checkpoint: (([ $cp[] | select(.state == "OPEN") ] | sort_by(.number) | first)
                     // ([ $cp[] ] | sort_by(.number) | last)
                     | if . == null then null else {issue: .number, state: (.state | ascii_downcase)} end),
        st: ($ph[0][(.number | tostring)] // null | if type == "object" then . else {phase: .} end) }
    | .phase = (.st.phase // null)
    | .pending = (.work_open > 0 or (.checkpoint.state == "open")
                  or (.phase | IN("planning", "running", "health-due", "deep", "health", "checkpoint", "needs-you"))
                  or (.phase == "idle" and .work_closed > 0 and ((.st.health // "") == ""))) | del(.st) ]
  | sort_by(.k, .title) | map(del(.k))'

# current_steps_pure <milestones> <checkpoints> <open issues> <step phases> → the current steps:
# the first pending main-track milestone, then Parallel tracks when it is pending. Earlier steps
# are not pending, so their checkpoints are closed: a step waiting for its accept stays
# current, which is the pause.
current_steps_pure() {
  step_jq "$1" "$2" "$3" "$4" '
    | ([ .[] | select(.track == "main" and .pending) ] | .[:1]) + [ .[] | select(.track == "parallel" and .pending) ]
    | map(del(.pending))'
}
# step_list: every open milestone with its step data (for the snapshot), in milestone order
step_list() { step_jq "$MILESTONES" "$CHECKPOINTS" "$ISSUES" "$(step_phases)"; }
# step_jq <milestones> <checkpoints> <open issues> <step phases> [filter]: STEP_JQ, then the
# filter. The values go in as files: the open issues alone can pass the 128 KiB Linux allows one
# command-line argument (MAX_ARG_STRLEN), and jq would not start
step_jq() {
  jq -c -n --slurpfile ms <(printf '%s' "$1") --slurpfile cps <(printf '%s' "$2") --slurpfile is <(printf '%s' "$3") \
    --slurpfile ph <(printf '%s' "$4") "$STEP_JQ${5:-}"
}
current_step_ids() { jqr '.[].milestone' <<<"$CURRENT_STEPS"; }
# cur <m> <jq path>: a field of a current step
cur() { jqr --argjson m "$1" ".[] | select(.milestone == \$m) | $2" <<<"$CURRENT_STEPS"; }
# step_of_issue <n>: the milestone number of an open issue, or nothing
step_of_issue() {
  local t; t=$(jqr --argjson n "$1" '.[] | select(.number == $n) | .milestone.title // empty' <<<"$ISSUES")
  [ -n "$t" ] && jqr --arg t "$t" '.[] | select(.title == $t) | .number' <<<"$MILESTONES"
  return 0
}
# step_title <m>
step_title() { local t; t=$(jqr --argjson m "$1" '.[] | select(.number == $m) | .title' <<<"$MILESTONES"); safe_title "${t:-$(step_get "$1" title)}"; }
step_track() { cur "$1" .track; }
# step_order <m>: the milestone's place in the order (MILESTONE_KEY_JQ)
step_order() { jqr --argjson m "$1" "$MILESTONE_KEY_JQ"'.[] | select(.number == $m) | .title | milestone_key' <<<"$MILESTONES"; }

# step_init <m>: the step's state, made the first time it is current; epic and checkpoint kept fresh
step_init() {
  local m=$1 e c
  [ -n "$(step_get "$m" phase)" ] || { step_set "$m" phase=idle started_at="$(now)" wave=0; log "step $(step_title "$m") is current"; }
  e=$(cur "$m" '.epic // empty'); c=$(cur "$m" '.checkpoint.issue // empty')
  [ -z "${LOOKAHEAD_FROM[$m]:-}" ] || step_set "$m" ahead="${LOOKAHEAD_FROM[$m]}"
  step_set "$m" title="$(step_title "$m")" track="$(step_track "$m")" ${e:+epic="$e"} ${c:+checkpoint="$c"}
}

# ---------------------------------------------------------------- spend and the step budget

# step_spend <m> → "<usd> <runs without a cost>": the exact costs in workers/spend.log of the
# step's runs (steps/<m>.keys) since the step started
step_spend() {
  local s; s=$(step_get "$1" started_at)
  [ -s "$CANCCU_HOME/steps/$1.keys" ] || { echo "0.00 0"; return 0; }
  awk -F '\t' -v a="${s:-0}" -v r="$REPO_NAME" 'FNR == NR { k[$1] = 1; next }
    $1 >= a && $2 == r && ($3 in k) { if ($4 ~ /^[0-9]+(\.[0-9]+)?$/) s += $4; else u++ }
    END { printf "%.2f %d\n", s, u }' "$CANCCU_HOME/steps/$1.keys" "$WORKERS_DIR/spend.log" 2>/dev/null || echo "0.00 0"
}
step_over_budget() { awk -v s="$(step_spend "$1" | cut -d' ' -f1)" -v b="${STEP_BUDGET:-400}" 'BEGIN { exit !(s >= b) }'; }
# step_blocked_to_start <m>: no new run of the step starts (its budget, the weekly drain)
step_blocked_to_start() { step_over_budget "$1" || draining; }
# step_of_unit <K>: the step a unit's runs are charged to (none for a fast-lane or old unit)
step_of_unit() { is_managed "$1" && st_get "$1" step; return 0; }
# unit_held <K>: step_run_held without saying so: the unit's step is at STEP_BUDGET
unit_held() { local m; m=$(step_of_unit "$1"); [ -n "$m" ] && step_over_budget "$m"; }
# unit_check_free <K>: the unit is in check, so the budget lets its next run through: the review
# or fix-check of its open PR (what was spent on it is lost if nobody reviews it)
unit_check_free() { [ "$(st_get "$1" phase)" = check ]; }
# step_run_held <K> <what>: the unit's step is at STEP_BUDGET: no new worker, resume or answer of
# it starts (said once); reviews, fix-checks and merges of its open PRs go on, but a fix run
# after a `changes` verdict is a resume and is held. The weekly drain never holds these: started
# work finishes
step_run_held() {
  unit_held "$1" || return 1
  local m; m=$(step_of_unit "$1")
  warn_once "held-$1" "#$1: $2 held: step $(step_title "$m") reached STEP_BUDGET"
}
# step_charge <K> <run key>: the run is the unit's step's (its budget)
step_charge() { local m; m=$(step_of_unit "$1"); [ -n "$m" ] && step_key "$m" "$2"; return 0; }

# step_ny_clear <m>: drop the checkpoint's needs-you once no cause is left (plan, blockers, budget)
step_ny_clear() {
  local m=$1 i; i=$(step_ask_issue "$m")
  [ "$(step_get "$m" phase)" = checkpoint ] && return 0   # that label asks for the accept
  [ "$(step_get "$m" phase)" = needs-you ] || [ -n "$(step_get "$m" xblock_ny)" ] || [ -n "$(step_get "$m" budget_ny)" ] && return 0
  [ -n "$i" ] && has_label "$i" needs-you && edit_issue "$i" --remove-label needs-you
  return 0
}
# step_ended <m>: no open work and nothing of the step's own left to run: its checkpoint or its
# end follows, so a budget ask would only come after the step is gone (a done step is not
# current, and its hold would never be cleared)
step_ended() {
  local m=$1
  [ "$(cur "$m" .work_open)" = 0 ] || return 1
  case $(step_get "$m" phase) in
    checkpoint|done) return 0 ;;
    health) case $(step_get "$m" health) in merged|skipped|closed) return 0 ;; esac ;;
  esac
  return 1
}
budget_tick() {
  local m=$1 i sp; i=$(step_ask_issue "$m")
  if step_over_budget "$m"; then
    [ -n "$(step_get "$m" budget_ny)" ] && return 0
    step_ended "$m" && return 0
    sp=$(step_spend "$m" | cut -d' ' -f1)
    step_set "$m" budget_ny=1
    log "step $(step_title "$m") reached STEP_BUDGET (\$$sp of \$$STEP_BUDGET): no new run of it starts$(its_url "$( [ -n "$i" ] && issue_url "$i")")"
    feed_open "hold-budget-$m" po ask hold - - "$( [ -n "$i" ] && issue_url "$i")" "step $(step_title "$m") reached STEP_BUDGET (\$$sp of \$$STEP_BUDGET): no new run of it starts"
    [ -n "$i" ] || return 0
    edit_issue "$i" --add-label needs-you
    comment_issue "$i" "**Needs you** (canccu-dispatch): step $(step_title "$m") reached STEP_BUDGET (\$$sp of \$$STEP_BUDGET). Running work finishes; no new worker, resume or answer of this step starts; reviews, fix-checks and merges of its open PRs go on. Raise STEP_BUDGET in the project config: it applies at the next pass."
  elif [ -n "$(step_get "$m" budget_ny)" ]; then
    step_set "$m" budget_ny=; log "step $(step_title "$m") is under STEP_BUDGET again"; step_ny_clear "$m"
    feed_settle "hold-budget-$m" "under STEP_BUDGET again"
  fi
}

# ---------------------------------------------------------------- cross-step blockers

# cross_step_blocks <m>: "<n> <x> <milestone of x>" for each open work issue of the step blocked
# by an open issue of a later step: the step would wait for it forever
cross_step_blocks() {
  local m=$1 t o n x mx
  t=$(step_title "$m"); o=$(step_order "$m")
  for n in $(jqr --arg t "$t" '.[] | select((.milestone.title // null) == $t)
               | select([.labels[].name] | (index("epic") or index("checkpoint")) | not) | .number' <<<"$ISSUES"); do
    for x in $(blockers_open "$n" | grep -E '^[0-9]+$' | sort -u); do
      mx=$(step_of_issue "$x"); [ -n "$mx" ] && [ "$mx" != "$m" ] || continue
      awk -v a="$(step_order "$mx")" -v b="$o" 'BEGIN { exit !(a > b) }' && echo "$n $x $mx"
    done
  done
}
# xblock_tick <m>: needs-you on the checkpoint, one comment per new pair; the label goes once none is left
xblock_tick() {
  local m=$1 f="$CANCCU_HOME/steps/$1.xblock" pairs n x mx i
  pairs=$(cross_step_blocks "$m"); i=$(step_ask_issue "$m")
  if [ -z "$pairs" ]; then
    feed_settle "step-xblock-$m" "no wait on a later step"
    [ -n "$(step_get "$m" xblock_ny)" ] && { step_set "$m" xblock_ny=; (( CANCCU_DRY )) || rm -f "$f"; step_ny_clear "$m"; }
    return 0
  fi
  while read -r n x mx; do
    grep -qx "$n $x" "$f" 2>/dev/null && continue
    (( CANCCU_DRY )) || { mkdir -p "${f%/*}" && echo "$n $x" >> "$f"; }
    log "step $(step_title "$m") waits on #$x in step $(step_title "$mx") (it blocks #$n)$(its_url "$( [ -n "$i" ] && issue_url "$i")")"
    [ -n "$i" ] || continue
    has_label "$i" needs-you || edit_issue "$i" --add-label needs-you
    comment_issue "$i" "**Needs you** (canccu-dispatch): step $(step_title "$m") waits on #$x in step $(step_title "$mx"): it blocks #$n. Move one of them so the step can finish."
  done <<<"$pairs"
  step_set "$m" xblock_ny=1
  [ -n "$i" ] && return 0
  read -r n x mx <<<"$pairs"
  # the two titles share the room the numbers leave
  local mid=" waits on #$x in step " end=" (it blocks #$n)" room
  room=$(LC_ALL=C; t="step $mid$end"; echo $(( 200 - ${#t} )))
  ask_fit "$room" $(( room / 2 )) "$(step_title "$m")" "$(step_title "$mx")"
  step_ask "step-xblock-$m" "$m" "step $FIT_A$mid$FIT_B$end"
}

# ---------------------------------------------------------------- waves

# package_key <m> <name> <issues "a b">: <n> for a package of one, else pkg-<m>-<name>
package_key() { if [[ $3 =~ ^[0-9]+$ ]]; then echo "$3"; else echo "pkg-$1-$2"; fi; }
# plan_packages <m>: "<name>\t<issues>\t<risk>\t<depends on>" per package of the current plan
plan_packages() {
  local f; f=$(step_get "$1" plan); [ -f "$f" ] || return 0
  jqr '.packages[] | [.name, (.issues | map(tostring) | join(" ")), .risk, ((.depends_on // []) | join(" "))] | @tsv' "$f"
}
# package_status <m> <name>: merged, closed (its issues closed without a merged PR), needs-you,
# running, refused (an issue of it is not eligible now: closed, not ready, managed, blocked, …;
# never started), pending (every dependency merged) or blocked (a dependency not merged, or an
# issue whose blockers could not be read: a GitHub blip must not release its issues). Final:
# merged, closed, refused.
package_status() {
  local m=$1 nm=$2 line k d i out rc unread=0
  line=$(plan_packages "$m" | awk -F '\t' -v n="$nm" '$1 == n'); [ -n "$line" ] || { echo unknown; return; }
  k=$(package_key "$m" "$nm" "$(cut -f2 <<<"$line")")
  if is_managed "$k" && [ "$(st_get "$k" step)" = "$m" ]; then
    [ "$(st_get "$k" phase)" = needs-you ] && echo needs-you || echo running; return
  fi
  # the package of this wave (a later wave never reuses a name: plan validation)
  out=$(awk -F '\t' -v k="$k" -v n="$nm" '$1 == k && $2 == n { o = $7 } END { print o }' "$CANCCU_HOME/steps/$m.packages" 2>/dev/null)
  case $out in merged|closed) echo "$out"; return ;; esac
  for i in $(cut -f2 <<<"$line"); do
    eligible_issue "$m" "$i"; rc=$?
    case $rc in 0) ;; 2) unread=1 ;; *) echo refused; return ;; esac
  done
  (( unread )) && { echo blocked; return; }
  for d in $(cut -f4 <<<"$line"); do [ "$(package_status "$m" "$d")" = merged ] || { echo blocked; return; }; done
  echo pending
}
# wave_over <m>: no package of the wave runs or could start: all merged, waiting (for the accept;
# with look-ahead also CI or the gate) or needs-you, or behind one (a waiting package holds only its dependants)
wave_over() {
  local s k
  while IFS=$'\t' read -r _ s _ _ k; do
    case $s in
      pending) return 1 ;;
      running) waiting_phase "$(st_get "$k" phase)" || return 1 ;;
    esac
  done < <(plan_states "$1")
  return 0
}
# wave_can_start <m>: a package of the current plan could start now (pending)
wave_can_start() { plan_states "$1" | cut -f2 | grep -qx pending; }
# wave_rolls <m>: WAVE_ROLLING=1, nothing of the wave waits to start and a run slot is free (the
# count CAP uses): the next wave is planned now. Its plan carries the running packages, and a
# blocked one behind them (carried_packages); a new package overlapping one waits for it
# (plan_validate's running areas). Nothing left to plan: the wave just runs on (no idle step that
# claims to plan)
wave_rolls() {
  [ "${WAVE_ROLLING:-0}" = 1 ] && ! wave_can_start "$1" && ! plan_unread "$1" && (( $(running_count) < CAP )) &&
    issues_added "$1"
}
# issues_added <m>: an issue to plan the last planner run was not given: the planner runs once per
# wave start, and again inside a wave only for new issues (#431)
issues_added() {
  local n seen; seen=" $(step_get "$1" plan_issues) "
  for n in $(planner_issues "$1"); do [[ $seen == *" $n "* ]] || return 0; done
  return 1
}
# plan_states <m>: "<name>\t<status>\t<live 1|0>\t<issues>\t<unit key>" per package of the current plan, one
# package_status each. Live: unfinished and able to run still: running (an accept or needs-you
# included), pending, or blocked while every dependency not merged is live too. A package behind
# a closed, refused or unknown one is not live: its issues are released to the next planner.
plan_states() {
  local nm is d ch order=()
  local -A st=() deps=() iss=() live=()
  while IFS=$'\t' read -r nm is _ d; do
    [ -n "$nm" ] || continue
    order+=("$nm"); st[$nm]=$(package_status "$1" "$nm"); deps[$nm]=$d iss[$nm]=$is
    case ${st[$nm]} in running|needs-you|pending|blocked) live[$nm]=1 ;; *) live[$nm]=0 ;; esac
  done < <(plan_packages "$1")
  ch=1
  while (( ch )); do
    ch=0
    for nm in "${order[@]}"; do
      [ "${st[$nm]}" = blocked ] && [ "${live[$nm]}" = 1 ] || continue
      for d in ${deps[$nm]}; do
        [ "${st[$d]:-unknown}" = merged ] || [ "${live[$d]:-0}" = 1 ] || { live[$nm]=0; ch=1; break; }
      done
    done
  done
  for nm in "${order[@]}"; do printf '%s\t%s\t%s\t%s\t%s\n' "$nm" "${st[$nm]}" "${live[$nm]}" "${iss[$nm]}" "$(package_key "$1" "$nm" "${iss[$nm]}")"; done
}
# held_issues <m>: the issues of the current plan's live packages not started yet (pending or
# blocked): they run in this plan or the next, so no planner is ever handed them
held_issues() {
  plan_states "$1" | awk -F '\t' '$3 == 1 && ($2 == "pending" || $2 == "blocked") { gsub(" ", "\n", $4); print $4 }'
}
# plan_unread <m>: an issue of a live package not started has unreadable blockers this pass. No
# planner starts from such a pass: it would plan around a package whose state is a guess.
plan_unread() {
  local i
  for i in $(held_issues "$1"); do
    eligible_issue "$1" "$i"; (( $? == 2 )) && return 0
  done
  return 1
}
# carried_packages <m>: the current plan's live packages (JSON array), each marked with the wave it
# was planned in (carried_from), its depends_on cut to the other live ones (every dependency of a
# live package is merged or live): the next wave's plan carries them. Fails on an unreadable plan.
carried_packages() {
  local f w live; f=$(step_get "$1" plan); [ -n "$f" ] && [ -f "$f" ] || { echo '[]'; return 0; }
  w=$(step_get "$1" wave)
  live=" $(plan_states "$1" | awk -F '\t' '$3 == 1 { printf "%s ", $1 }')"
  jq -ce --arg live "$live" --argjson w "${w:-0}" '
    def live($n): $live | contains(" \($n) ");
    [.packages[] | select(live(.name)) | .carried_from //= $w | .depends_on = ((.depends_on // []) | map(select(live(.))))]' "$f"
}

# step_unit_finished <K> <PR state> <pr> <PR body> [PR title]: a package or the health pass ended (from finish_unit)
step_unit_finished() {
  local k=$1 m; m=$(st_get "$k" step); [ -n "$m" ] || return 0
  collect_notes "$m" "$3" "$4"
  if is_health "$k"; then
    [ "$2" = MERGED ] && step_set "$m" health=merged health_pr="$3"
    return 0
  fi
  is_deep "$k" && { deep_finished "$k" "$2" "$3"; return 0; }
  [ "$2" = MERGED ] && visible_record "$k" "$3" "${5:-}" "$4"
  (( CANCCU_DRY )) || printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$k" "$(st_get "$k" pkg)" "$(st_get "$k" wave)" "$(st_get "$k" members)" \
    "$(st_get "$k" risk)" "$3" "$([ "$2" = MERGED ] && echo merged || echo closed)" >> "$CANCCU_HOME/steps/$m.packages"
}

# ---------------------------------------------------------------- notes for the lead

# collect_notes <m> <pr> <PR body>: Follow-up: and Roadmap note: lines, kept once per text
collect_notes() {
  local m=$1 pr=$2 f="$CANCCU_HOME/steps/$1.notes" kind text key
  [ -n "$3" ] && (( ! CANCCU_DRY )) || return 0
  mkdir -p "${f%/*}"
  while IFS=$'\t' read -r kind text; do
    [ -n "$text" ] || continue
    key=$(tr '[:upper:]' '[:lower:]' <<<"$text" | tr -s ' \t' ' ')
    awk -F '\t' -v k="$kind" -v t="$key" '$2 == k && tolower($4) == t { f = 1 } END { exit !f }' "$f" 2>/dev/null && continue
    printf '%s\t%s\t%s\t%s\n' "$(now)" "$kind" "$pr" "$(tr -s ' \t' ' ' <<<"$text")" >> "$f"
  done < <(sed -nE 's/\r//; s/^[[:space:]>*_-]*(Follow-up|Roadmap note)[*_]*:[*_]*[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\1\t\2/p' <<<"$3" |
             sed -E 's/^Follow-up/follow-up/; s/^Roadmap note/roadmap/')
}
# notes_tick <m>: the notes of the step's open package PRs
notes_tick() {
  local m=$1 k pr
  for k in $(managed); do
    [ "$(st_get "$k" step)" = "$m" ] || continue
    pr=$(st_get "$k" pr); [ -n "$pr" ] && pr_is_open "$pr" && collect_notes "$m" "$pr" "$(pr_get "$pr" '.body // ""')"
  done
  return 0
}

# digest_steps: one line per current step; digest_notes: the notes of the last 24 h, by step
digest_steps() {
  local m sp
  (( STEPS_OK )) || return 0
  for m in $(current_step_ids); do
    sp=$(step_spend "$m" | cut -d' ' -f1)
    echo "- $(step_title "$m") · $(step_get "$m" phase) · wave $(step_get "$m" wave) · \$$sp of \$$STEP_BUDGET$( [ -n "$(step_get "$m" checkpoint)" ] && echo " · checkpoint #$(step_get "$m" checkpoint)")"
  done
}
digest_notes() {
  local f m
  for f in "$CANCCU_HOME"/steps/*.notes; do
    [ -f "$f" ] || continue; m=${f##*/}; m=${m%.notes}
    awk -F '\t' -v s=$(( $(now) - 86400 )) -v t="$(step_get "$m" title)" '$1 >= s { printf "- %s · %s: %s (PR #%s)\n", t, $2, $4, $3 }' "$f"
  done
}

# shellcheck source=canccu-checkpoint.sh
. "$_canccu_lib/canccu-checkpoint.sh"
