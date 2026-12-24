# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by canccu-github.sh, never run): the four labels (ready,
# needs-you, accepted, security) and what stands in for the dropped ones. A body line or a signal
# is added to this pass's lists as a label of the old name, so every reader asks one question; the
# old labels themselves are read for one release and never written (canccu-migrate.sh).

# Type: lines count on the user's own issues only: on a public repo a stranger's body must not turn
# an issue into an epic or a checkpoint. Accept: po only makes a merge stricter: any author.
TYPE_JQ='def typed($u): (.body // "" | split("\n")) as $l
  | ([ (if (.author.login // "") == $u then ("epic", "checkpoint", "follow-up") as $t
          | select($l | any(test("^\\s*Type:\\s*\($t)\\s*$"; "i"))) | $t else empty end),
       (select($l | any(test("^\\s*Accept:\\s*po\\s*$"; "i"))) | "manual-accept") ]) as $v
  | .labels = ((.labels // []) as $h | $h + [$v[] | . as $n | select([$h[].name] | index($n) | not) | {name: $n}])
  # the claim issue is never work, whatever is put on it
  | if .body // "" | contains("<!-- canccu-claim -->") then .labels |= map(select(.name != "ready")) else . end;'
# typed_issues: a JSON list of issues (body, author, labels) with the labels their lines stand for
typed_issues() { guard 20 jq -c --arg u "$USER_LOGIN" "$TYPE_JQ"' map(typed($u))'; }

# label_mem <n> add|del <label>: this pass's issue list only
label_mem() {
  [ -n "$1" ] || return 0
  ISSUES=$(jq -c --argjson n "$1" --arg o "$2" --arg l "$3" 'map(if .number == $n then
    .labels |= (map(select(.name != $l)) + (if $o == "add" then [{name: $l}] else [] end)) else . end)' <<<"$ISSUES")
}

# ---------------------------------------------------------------- accepted, needs work

# a line that is just `needs work`, marked like `full review` (full_review_asked)
needs_work_line() { grep -qiE '^[[:space:]*_`]*needs work[[:space:]*_`.!]*$' <<<"$1"; }

# signals_tick: the user's plan OK and rejection of each managed unit at rest, before anything
# reserves a run for them
signals_tick() {
  local k l
  for k in $(managed); do
    is_open "$k" && ! run_alive "$k" || continue
    l=$(lead_of "$k"); [ -n "$l" ] || continue
    plan_signal "$k" "$l"
    needs_work_signal "$k" "$l"
  done
  return 0
}

# plan_signal <K> <lead>: `accepted` is a plan OK only while the unit waits for one, added by the
# user after the request
plan_signal() {
  local k=$1 l=$2
  if has_label "$k" plan-ok; then
    # the old label stays on the issue: used once
    [ "$(st_get "$k" plan_ok)" != 1 ] || label_mem "$l" del plan-ok
    return 0
  fi
  [ "$(st_get "$k" phase)" = needs-you ] && [ "$(st_get "$k" ny_kind)" = plan ] && has_label "$k" accepted || return 0
  label_by_user "$l" accepted "$(st_get "$k" ny_at)" ||
    { warn_once "planok-$l" "#$l: \`accepted\` was not added by $USER_LOGIN after the plan request; ignored"; return 0; }
  label_mem "$l" add plan-ok
}

needs_work_signal() {
  local k=$1 l=$2 pr old=0 c
  pr=$(st_get "$k" pr)
  has_label "$k" needs-work && old=1
  [ -n "$pr" ] && pr_has_label "$pr" needs-work && old=1
  if (( old )); then
    [ "$(st_get "$k" nw_old)" = 1 ] || st_set "$k" nw_old=1
    if [ "$(st_get "$k" nw_used)" != 1 ]; then label_mem "$l" add needs-work; return 0; fi
    label_mem "$l" del needs-work
  elif [ -n "$(st_get "$k" nw_old)" ]; then st_set "$k" nw_old= nw_used=
  fi
  [ -n "$pr" ] || return 0
  case $(st_get "$k" phase) in check|accept|needs-you|merging) ;; *) return 0 ;; esac
  c=$(user_comments "$k" "$pr" "$(newest_of "$(st_get "$k" nw_at)" "$(st_get "$k" started)")") || return 0
  needs_work_line "$c" && label_mem "$l" add needs-work
  return 0
}

# needs_work_done <K>: the rejection is taken: comments up to now and the old label count no more
needs_work_done() {
  st_set "$1" nw_at="$(now)" nw_used="$(st_get "$1" nw_old)"
  label_mem "$(lead_of "$1")" del needs-work
}

# checkpoint_labelled <label names>; checkpoint_ok <issue> <since> <label names>: the user's yes on a
# checkpoint, after its summary
checkpoint_labelled() { grep -qxE 'accepted|checkpoint-ok' <<<"$1"; }
checkpoint_ok() {
  local l
  for l in accepted checkpoint-ok; do grep -qx "$l" <<<"$3" && label_by_user "$1" "$l" "$2" && return 0; done
  return 1
}

# a merged plan's approval, until the build starts: the dispatcher never adds `accepted` itself
planok_mark() { (( CANCCU_DRY )) || { mkdir -p "$CANCCU_HOME/planok" && : > "$CANCCU_HOME/planok/$1"; }; }
planok_held() { [ -e "$CANCCU_HOME/planok/$1" ]; }
planok_clear() { (( CANCCU_DRY )) || rm -f "$CANCCU_HOME/planok/$1"; }
# canccu-stop --forget: an old in-progress label stays (old labels are never written), so the
# state remembers that it no longer makes the issue's PR adoptable; a fresh `ready` ends that
forgot_mark() { mkdir -p "$CANCCU_HOME/forgot" && : > "$CANCCU_HOME/forgot/$1"; }
forgot_held() { [ -e "$CANCCU_HOME/forgot/$1" ]; }
forgot_clear() { (( CANCCU_DRY )) || rm -f "$CANCCU_HOME/forgot/$1"; }

# ---------------------------------------------------------------- needs-you on a waiting PR

# accept_ny_tick: a PR that waits for the product owner's accept carries `needs-you` while it waits
# (state accept_ny: the one the dispatcher added, so it never takes another's)
accept_ny_tick() {
  local k pr have want
  for k in $(managed); do
    pr=$(st_get "$k" pr) have=$(st_get "$k" accept_ny) want=""
    [ "$(st_get "$k" phase)" = accept ] && [ -n "$pr" ] && [ "$(need_owner "$k" accept)" = po ] && ! pr_has_label "$pr" accepted && want=$pr
    [ "$have" != "$want" ] || continue
    [ -z "$have" ] || accept_ny_drop "$k"
    [ -n "$want" ] && pr_is_open "$want" && ! pr_has_label "$want" needs-you || continue
    mut gh pr edit "$want" -R "$REPO" --add-label needs-you && st_set "$k" accept_ny="$want"
  done
  return 0
}
accept_ny_drop() {
  local pr; pr=$(st_get "$1" accept_ny); [ -n "$pr" ] || return 0
  mut gh pr edit "$pr" -R "$REPO" --remove-label needs-you
  st_set "$1" accept_ny=
  PRS=$(jq -c --argjson p "$pr" 'map(if .number == $p then .labels |= map(select(.name != "needs-you")) else . end)' <<<"$PRS")
}
# accept_ny_pr <pr>: its `needs-you` is the accept's, no event of its own
accept_ny_pr() {
  local k
  for k in $(managed); do [ "$(st_get "$k" accept_ny)" = "$1" ] && return 0; done
  return 1
}
