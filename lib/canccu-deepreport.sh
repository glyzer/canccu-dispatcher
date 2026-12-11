# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by it, never run): the deep review's report. It is the
# run's final message, so a step costs no report PR and no review of one (#431); it is kept in
# the step's state, posted as an issue comment, and its findings and checklist items become issues.

# deep_saved <m> [round]: where the report is kept
deep_saved() { echo "$CANCCU_HOME/steps/$1.deep${2:+-r$2}.md"; }

# deep_delivered <K>: the deep review run ended without a PR: take its final message as the
# report. 1 when it has no verdict line for the head it was to read.
deep_delivered() {
  local k=$1 m r msg
  m=$(st_get "$k" step) r=$(st_get "$k" round)
  msg=$(run_msg "$k" | tr -d '\r')
  grep -qE "^Review verdict: (pass|changes) $(deep_head_of "$k")[[:space:]]*$" <<<"$msg" || return 1
  (( CANCCU_DRY )) && return 0
  printf '%s\n' "$msg" > "$(deep_saved "$m" "$r")"
  st_set "$k" skipped=1
  # read by this pass's step tick, which then starts nothing on its stale issue snapshot
  if [ -n "$r" ]; then step_set "$m" round_phase=read round_pr=
  else step_set "$m" deep=read deep_pr=; fi
  return 0
}

# cleanup_of <report>: the checklist items of its ## Cleanup section; a `- Health: nothing to do`
# bullet is the quiet line in list form, no item
cleanup_of() { awk '/^## / { on = ($0 ~ /^## Cleanup/); next } /^Blocking:/ { on = 0 } on && /^([-*]|[0-9]+[.)]|  )[[:space:]]*[^[:space:]]/ && tolower($0) !~ /^[-*][[:space:]]*health:[[:space:]]*nothing to do/' <<<"$1"; }

# next_milestone <m>: the open milestone with the next higher leading number, or nothing
next_milestone() {
  jqr --arg n "$(step_n "$1")" '[.[] | (.title | capture("^\\s*(?<n>[0-9]+)").n | tonumber) as $k
    | select($k > ($n | tonumber)) | {k: $k, t: .title}] | sort_by(.k) | .[0].t // empty' <<<"$MILESTONES"
}

# deep_issue <title> <milestone or empty> <body>: files a ready issue, or takes the open one of
# this title (a create that errored after GitHub took it is never filed twice). Sets DEEP_ISSUE.
deep_issue() {
  DEEP_ISSUE=$(polish_lookup "$1")
  [ -n "$DEEP_ISSUE" ] && return 0
  mut_out gh issue create -R "$REPO" --title "$1" ${2:+--milestone "$2"} --label ready --body "$3"$'\n\n'"$CANCCU_MARK" || return 1
  (( CANCCU_DRY )) && return 0
  DEEP_ISSUE=$(grep -oE '/issues/[0-9]+' <<<"$MUT_OUT" | grep -oE '[0-9]+$' | tail -1)
  [ -n "$DEEP_ISSUE" ] || DEEP_ISSUE=$(polish_lookup "$1")
}

# deep_read <m> [round]: the report: the saved final message, else the file a report PR merged
# (a review started before #431). Checklist items become one cleanup issue, in the next wave: the
# step's own when it gets a polish list, else the next milestone's. Blocking items: one polish
# issue in the step's milestone, labelled ready, and the step goes back to idle. None: its
# checkpoint follows. A report not there (yet), or a failed create: again next pass.
deep_read() {
  local m=$1 r="" t f body items b ms cl c="" pr how
  [ -z "${2:-}" ] || r=$(step_get "$m" round)
  t=$(step_title "$m") f=$(deep_report "$m" "$r")
  body=$(cat "$(deep_saved "$m" "$r")" 2>/dev/null)
  if [ -z "$body" ]; then
    mut git -C "$CLONE" fetch -q origin "$BASE_BRANCH"
    body=$(guard 20 git -C "$CLONE" show "origin/$BASE_BRANCH:$f" 2>/dev/null)
  fi
  [ -n "$body" ] || { warn_once "deep-report-$m" "step $t: the deep review's report $f is not on origin/$BASE_BRANCH; read again next pass"; return 0; }
  items=$(blocking_of "$body")
  b=$(grep -cE '^[[:space:]]*[0-9]+[.)][[:space:]]' <<<"$items")
  ms=$(jqr --argjson m "$m" '.[] | select(.number == $m) | .title' <<<"$MILESTONES")
  cl=$(cleanup_of "$body")
  if [ -n "$cl" ]; then
    local cms=${ms:-$t}; (( b )) || cms=$(next_milestone "$m")
    deep_issue "Step $t: cleanup (health checklist)" "$cms" "The deep review of step $t walked the health checklist. Non-blocking; change no behaviour:"$'\n\n'"$(home_tilde "$cl")" ||
      { log "step $t: filing the cleanup issue failed (gh); retrying next pass"; return 0; }
    c=$DEEP_ISSUE
    [ -n "${2:-}" ] || step_set "$m" cleanup="$c"
  fi
  if [ -n "${2:-}" ]; then pr=$(step_get "$m" round_pr); else pr=$(step_get "$m" deep_pr); fi
  if (( b == 0 )); then
    deep_post "$m" "$pr" "" "$c" "$body"
    if [ -n "${2:-}" ]; then
      step_set "$m" round_blocking=0 round_phase=checkpoint round_from="$(step_get "$m" round_head)"
      log "step $t: the deep review of cadence round $r found nothing blocking"; return 0
    fi
    step_set "$m" deep=merged deep_blocking=0 phase=health health=skipped
    log "step $t: the deep review found nothing blocking; the checkpoint follows"; return 0
  fi
  if [ -n "$pr" ]; then how="(PR #$pr, \`$f\`)"; else how="(its report is a comment below)"; fi
  local ask=""; [ -n "$pr" ] || ask=" The first fix PR also commits that report as \`$f\`."
  # an item that names the PR it is a regression of (the reviewer knows it) gets the brake's line
  local reg; reg=$(regression_line "$items"); [ -z "$reg" ] || reg=$'\n\n'"$reg"
  deep_issue "Step $t: polish (deep review)" "${ms:-$t}" "The deep review of step $t $how left $b blocking finding(s). Fix them in this issue:$ask"$'\n\n'"$(home_tilde "$items")$reg" ||
    { log "step $t: filing the polish issue failed (gh); retrying next pass"; return 0; }
  (( CANCCU_DRY )) && return 0
  [ -n "$DEEP_ISSUE" ] || log "step $t: the polish issue was filed but gh printed no link and the title finds no open issue; the summary names none"
  deep_post "$m" "$pr" "$DEEP_ISSUE" "$c" "$body"
  deep_polish_filed "$m" "$b" "$DEEP_ISSUE" "${2:-}"
}

# deep_post <m> <report PR> <polish> <cleanup> <report>: the report as a comment, unless a PR holds
# it: on the polish issue, else the step's follow-up issue, the cleanup issue, checkpoint or epic
deep_post() {
  local i text
  [ -z "$2" ] || return 0
  i=${3:-$(awk -F '\t' -v k="step-$1" '$1 == k { n = $2 } END { print n }' "$CANCCU_HOME/followups" 2>/dev/null)}
  i=${i:-${4:-$(step_issue "$1")}}
  [ -n "$i" ] || { log "step $(step_title "$1"): no issue takes the deep review's report; it stays in $(deep_saved "$1")"; return 0; }
  text=$(home_tilde "$5")
  mut gh issue comment "$i" -R "$REPO" --body "Deep review of step $(step_title "$1"):"$'\n\n'"${text:0:60000}"$'\n\n'"$CANCCU_MARK" ||
    log "step $(step_title "$1"): posting the deep review's report on #$i failed (gh); it stays in the step's state"
}
# deep_polish_filed <m> <blocking> <polish issue or empty> [round]: the step goes on with its polish issue
deep_polish_filed() {
  local m=$1 b=$2 i=$3 t; t=$(step_title "$m")
  if [ -n "${4:-}" ]; then step_set "$m" round_blocking="$b" round_polish="$i" round_phase=polish round_from="$(step_get "$m" round_head)"
  else step_set "$m" deep=merged deep_blocking="$b" polish="$i" phase=idle; fi
  log "step $t: the deep review found $b blocking finding(s); polish issue #${i:-?} filed"
  [ -z "$i" ] || feed - info polish - - "https://github.com/$REPO/issues/$i" "step $t: the deep review found $b blocking finding(s); polish issue #$i filed" >/dev/null
}
# polish_lookup <title>: the newest open issue with exactly this title (before the create, and after
# one that printed no link)
polish_lookup() {
  ghj issue list -R "$REPO" -s open -L 20 --search "\"$1\" in:title" --json number,title 2>/dev/null |
    jqr --arg t "$1" '[.[] | select(.title == $t) | .number] | max // empty' 2>/dev/null
  return 0
}
# deep_line <pr> <blocking> <polish>: a summary's deep-review line; no blocking count: closed unmerged
deep_line() {
  local p=${1:+"PR #$1, "}
  if [ -z "$2" ]; then printf '**Deep review:** %sclosed without merging\n\n' "$p"
  else printf '**Deep review:** %s%s blocking (%s)\n\n' "$p" "$2" "$( [ -n "${3:-}" ] && echo "polish #$3" || echo none)"; fi
}
# deep_summary <m>: the checkpoint summary's line, only with STEP_DEEP_REVIEW=1
deep_summary() {
  local m=$1
  [ "${STEP_DEEP_REVIEW:-0}" = 1 ] || return 0
  case $(step_get "$m" deep) in
    merged) deep_line "$(step_get "$m" deep_pr)" "$(step_get "$m" deep_blocking)" "$(step_get "$m" polish)" ;;
    closed) deep_line "$(step_get "$m" deep_pr)" "" ;;
    *) printf '**Deep review:** none\n\n' ;;
  esac
}
