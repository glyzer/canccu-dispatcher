# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# lib/canccu-despite.sh — the leader's override (#604): `canccu-dispatcher review <n> --despite <regex>`
# makes the checks it matches count as passed for one PR head, for the review start and the fix runs.
# Sourced by lib/canccu-common.sh. The unit's state holds despite_re, despite_why, despite_head.

# The override reaches the jq prelude CI_CHECKS (lib/canccu-github.sh) as {"<pr>": "<regex>"} in the
# environment: its callers are many, and none of them knows the unit.
export CANCCU_DESPITE_MAP='{}'

despite_clear() { st_set "$1" despite_re= despite_why= despite_head=; }

despite_usage() {
  echo "usage: canccu-dispatcher review [--project <name>] <n> --despite <check regex> --why <text> | review [--project <name>] <n> --clear" >&2
  return 2
}

# despite_required <regex>: the branch's required checks the regex matches, one per line. 2: they
# could not be read: the command then refuses too, as it cannot tell that a merge would not block.
despite_required() {
  local req="" out
  # a ruleset or the classic protection may hold the requirement; a 404 is "none of that kind"
  if out=$(ghj api "repos/$REPO/rules/branches/$BASE_BRANCH" 2>&1); then
    req=$(jqr '.[]? | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' <<<"$out") || return 2
  else grep -q 'HTTP 404\|Not Found' <<<"$out" || return 2; fi
  if out=$(ghj api "repos/$REPO/branches/$BASE_BRANCH/protection" 2>&1); then
    req+=$'\n'$(jqr '.required_status_checks // empty | ((.contexts // [])[]), ((.checks // [])[].context)' <<<"$out") || return 2
  else grep -q 'HTTP 404\|Not Found\|not protected' <<<"$out" || return 2; fi
  # the same engine as the override (jq's test, lib/canccu-github.sh): one regex, one meaning
  jqr -Rn --arg re "$1" '[inputs | select(length > 0 and test($re))] | .[]' <<<"$req" | grep .
}

# despite_cmd <arg...>: the subcommand, its --project already taken off
despite_cmd() {
  local n="" re="" why="" clear=0 k pr head hit rc
  while [ $# -gt 0 ]; do
    case $1 in
      --clear) clear=1 ;;
      --despite) [ -n "${2:-}" ] || { despite_usage; return; }; re=$2; shift ;;
      --why) [ -n "${2:-}" ] || { despite_usage; return; }; why=$(oneline 200 "$2"); shift ;;
      *) [[ $1 =~ ^[0-9]+$ ]] && [ -z "$n" ] || { despite_usage; return; }; n=$1 ;;
    esac
    shift
  done
  [ -n "$n" ] || { despite_usage; return; }
  if (( clear )); then [ -z "$re$why" ] || { despite_usage; return; }
  else [ -n "$re" ] && [ -n "$why" ] || { despite_usage; return; }; fi
  k=$(unit_of_issue "$n")
  is_managed "$k" || { echo "canccu-dispatcher review: no unit of #$n in project $CANCCU_PROJECT" >&2; return 2; }
  if (( clear )); then despite_clear "$k"; log "#$k: the leader's review override is cleared"; return 0; fi
  # the override is matched by jq's test(): an invalid regex there is refused
  rc=0; jq -n --arg r "$re" '"" | test($r) | empty' >/dev/null 2>&1 || rc=$?
  (( rc == 0 )) || { echo "canccu-dispatcher review: not a valid regex: $re" >&2; return 2; }
  pr=$(st_get "$k" pr)
  [ -n "$pr" ] || { echo "canccu-dispatcher review: #$n has no PR yet" >&2; return 1; }
  head=$(ghj pr view "$pr" -R "$REPO" --json headRefOid -q .headRefOid 2>/dev/null) && [ -n "$head" ] ||
    { echo "canccu-dispatcher review: cannot read the head of PR #$pr" >&2; return 1; }
  hit=$(despite_required "$re"); rc=$?
  if (( rc == 2 )); then echo "canccu-dispatcher review: cannot read the required checks of $BASE_BRANCH: refusing, a required one could be skipped" >&2; return 1; fi
  if [ -n "$hit" ]; then
    echo "canccu-dispatcher review: refused: required on $BASE_BRANCH: $(paste -sd, <<<"$hit"): a merge would block on it anyway" >&2
    return 1
  fi
  st_set "$k" despite_re="$re" despite_why="$why" despite_head="$head"
  log "#$k review despite $re on PR #$pr head ${head:0:7}: $why"
  echo "#$k: the review starts despite checks matching $re on ${head:0:7}"
}

# despite_tick: an override ends with a new PR head; the live ones become CANCCU_DESPITE_MAP
despite_tick() {
  local k pr head map='{}'
  for k in $(managed); do
    [ -n "$(st_get "$k" despite_re)" ] || continue
    pr=$(st_get "$k" pr) head=""
    [ -z "$pr" ] || head=$(pr_get "$pr" '.headRefOid // ""')
    if [ -n "$head" ] && [ "$head" != "$(st_get "$k" despite_head)" ]; then
      despite_clear "$k"; log "#$k: new head on PR #$pr, the leader's review override ended"; continue
    fi
    [ -n "$pr" ] && map=$(jqr -c --arg p "$pr" --arg r "$(st_get "$k" despite_re)" '. + {($p): $r}' <<<"$map")
  done
  export CANCCU_DESPITE_MAP=$map
}

# despite_text <pr> <K>: the review prompt's sentence about the skipped checks; nothing without one
despite_text() {
  local k=$2 re
  re=$(st_get "$k" despite_re); [ -n "$re" ] || return 0
  echo " The leader started this review despite red checks matching '$re' ($(st_get "$k" despite_why)): those checks count as passed, and a required one would have been refused; do not raise findings about them."
}
