# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by canccu-github.sh, never run): the dropped labels on open
# items: listed for canccu-init --check, rewritten once by `canccu-dispatcher migrate-labels`. The
# one place that removes them. Label definitions stay: closed items still carry them.

OLD_LABELS='["in-progress","awaiting-accept","follow-up","dispatcher-claim","plan-ok","checkpoint-ok","manual-accept","needs-work","checkpoint","epic","blocked","fast"]'
# stray_rows: "<issue|pr>\t<n>\t<label>" for each old label on an open item. The raw lists, not
# this pass's: those carry the labels body lines stand for.
stray_rows() {
  local i p
  i=$(ghj issue list -R "$REPO" -s open -L 300 --json number,labels) &&
    p=$(ghj pr list -R "$REPO" -s open -L 300 --json number,labels) || return 1
  # a list at its cap may have more behind it: say so, on stderr (the rows are read from stdout)
  [ "$(jq length <<<"$i")" -lt 300 ] || echo "migrate: issues list hit 300; items past it were not checked" >&2
  [ "$(jq length <<<"$p")" -lt 300 ] || echo "migrate: PRs list hit 300; items past it were not checked" >&2
  jq -rn --argjson i "$i" --argjson p "$p" --argjson old "$OLD_LABELS" '(($i[] | ["issue", .]), ($p[] | ["pr", .]))
    | .[0] as $k | .[1] | .number as $n | .labels[]?.name | select(. as $l | $old | index($l)) | [$k, $n, .] | @tsv'
}
# stray_labels: "#<n> (<label>, …)" per item, on one line
stray_labels() {
  local r; r=$(stray_rows) || return 1
  [ -n "$r" ] || return 0
  awk -F '\t' '{ l[$2] = l[$2] (l[$2] ? ", " : "") $3; if (!($2 in s)) { s[$2] = 1; o[++c] = $2 } }
    END { for (i = 1; i <= c; i++) printf "%s#%s (%s)", (i > 1 ? ", " : ""), o[i], l[o[i]]; print "" }' <<<"$r"
}

# _mig <dry 0|1> <text> <gh args...>: say the change, and make it unless dry
_mig() {
  local dry=$1 text=$2; shift 2
  echo "$text"
  (( dry )) || mut gh "$@" >/dev/null || { echo "  failed: gh $1 $2 $3" >&2; return 1; }
}
# _mig_line <dry> <n> <line> <label>: the line joins the body (read now: a body is written whole),
# then the label goes
_mig_line() {
  local dry=$1 n=$2 line=$3 l=$4 body f
  body=$(ghj issue view "$n" -R "$REPO" --json body | jqr '.body // ""') ||
    body=$(jqr --argjson n "$n" '.[] | select(.number == $n) | .body // ""' <<<"$ISSUES")
  if ! grep -qixF -- "$line" <<<"${body//$'\r'/}"; then
    f=$(mktemp) || return 1
    if [ -n "$body" ]; then printf '%s\n\n%s\n' "$line" "$body" > "$f"; else printf '%s\n' "$line" > "$f"; fi
    _mig "$dry" "#$n: add \`$line\` to the body" issue edit "$n" -R "$REPO" --body-file "$f" || { rm -f "$f"; return 1; }
    rm -f "$f"
  fi
  _mig "$dry" "#$n: remove $l" issue edit "$n" -R "$REPO" --remove-label "$l"
}

# migrate_labels <dry 0|1>: rewrite the open items; what only the user can say again is listed and
# kept. 1 when a change failed.
migrate_labels() {
  local dry=$1 rows kind n l info mine ms body rc=0
  rows=$(stray_rows) || { echo "gh error reading the open issues and PRs" >&2; return 1; }
  [ -n "$rows" ] || { echo "no old label on an open issue or PR"; return 0; }
  while IFS=$'\t' read -r kind n l <&3; do
    case $l in
      plan-ok) echo "#$n: kept plan-ok: it still approves the plan during the compatibility release; use \`accepted\` from now on"; continue ;;
      checkpoint-ok) echo "#$n: kept $l: add \`accepted\` yourself if you still mean it"; continue ;;
      needs-work) echo "#$n: kept needs-work: comment a line \`needs work\` if you still mean it"; continue ;;
    esac
    if [ "$kind" = pr ]; then
      case $l in in-progress|awaiting-accept) _mig "$dry" "#$n: remove $l" pr edit "$n" -R "$REPO" --remove-label "$l" || rc=1 ;;
        *) echo "#$n: kept $l on the PR: it means nothing there" ;; esac
      continue
    fi
    info=$(jqr --argjson n "$n" --arg u "$USER_LOGIN" '.[] | select(.number == $n)
      | [((.author.login // "") == $u), (.milestone != null)] | map(if . then 1 else 0 end) | join(" ")' <<<"$ISSUES")
    read -r mine ms <<<"$info"
    case $l in
      epic|checkpoint|follow-up)
        if [ "$mine" = 1 ]; then _mig_line "$dry" "$n" "Type: $l" "$l" || rc=1
        else echo "#$n: kept $l: a \`Type: $l\` line counts on issues by $USER_LOGIN only"; fi ;;
      manual-accept) _mig_line "$dry" "$n" "Accept: po" "$l" || rc=1 ;;
      in-progress|awaiting-accept) _mig "$dry" "#$n: remove $l" issue edit "$n" -R "$REPO" --remove-label "$l" || rc=1 ;;
      blocked)
        if [ -n "$(blocked_by_refs "$n")" ] || blocked_ours "$n"; then
          _mig "$dry" "#$n: remove blocked" issue edit "$n" -R "$REPO" --remove-label blocked && { (( dry )) || blocked_unmark "$n"; } || rc=1
        else echo "#$n: kept blocked: name its blocker (\`Blocked by: #n\`), or remove \`ready\` to hold it"; fi ;;
      fast)
        [ "$ms" != 1 ] || _mig "$dry" "#$n: remove its milestone (the fast lane is no milestone)" issue edit "$n" -R "$REPO" --remove-milestone || { rc=1; continue; }
        _mig "$dry" "#$n: remove fast" issue edit "$n" -R "$REPO" --remove-label fast || rc=1 ;;
      dispatcher-claim)
        body=$(jqr --argjson n "$n" '.[] | select(.number == $n) | .body // ""' <<<"$ISSUES")
        if [ "$mine" = 1 ] && [[ $body == *"$CLAIM_MARK"* ]]; then
          _mig "$dry" "#$n: remove dispatcher-claim" issue edit "$n" -R "$REPO" --remove-label dispatcher-claim || rc=1
        else echo "#$n: kept dispatcher-claim: not a claim issue of $USER_LOGIN"; fi ;;
    esac
  done 3<<<"$rows"
  return "$rc"
}
