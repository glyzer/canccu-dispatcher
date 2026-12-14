# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by it, never run): the `Regression of: #<pr>` line. The
# review brake's numbers count an escaped defect by that line (lib/canccu-brake.sh), so a bug the dispatcher
# files must carry it wherever the faulty PR is known, and a person can list what the brake sees
# (canccu-dispatcher regressions). docs/reference/review-depth.md, "The review brake".

# regression_prs <pr>...: the line for these PRs, each once; nothing when none is known. One
# line with a list: the brake reads every #<pr> right after the label.
regression_prs() {
  local l
  l=$(printf '%s\n' "$@" | grep -E '^[0-9]+$' | awk '!s[$0]++' | sed 's/^/#/' | paste -sd, - | sed 's/,/, /g')
  [ -z "$l" ] || echo "Regression of: $l"
}

# regression_line <text>: the line for the PRs the text names after the label, wherever in a
# line (a reviewer writes it inside an item, which the brake would not see there). Only the #<pr>s
# right after the label: "Regression of: #12 (see #13)" names #12 alone.
regression_line() {
  # shellcheck disable=SC2046  # the numbers, one word each
  regression_prs $(tr -d '*_`' <<<"$1" | grep -oiE 'regression of:[[:space:]]*#[0-9]+([[:space:]]*,[[:space:]]*#[0-9]+)*' |
    grep -oE '#[0-9]+' | tr -d '#')
}

# regression_pairs [pr]: JSON arrays of {number, body} on stdin → "<issue or PR>\t<the PR it names>"
# per `Regression of:` line, as the brake counts them (escaped_refresh, regressions_cmd). A
# `Recurring finding:` issue counts for none: review raised it on each PR, it escaped nothing, and
# the open ones filed before #451 still carry the line. A PR with that title is a real fix and
# counts: the filter is for issues only (an item's own `kind` wins; `pr` says the whole input is
# PRs, as the brake's separate list is).
# shellcheck disable=SC2120  # the brake (another file) passes `pr`
regression_pairs() {
  jq -r --arg k "${1:-issue}" '.[] | select((.kind // $k) != "issue" or ((.title // "") | startswith("Recurring finding:") | not)) | .number as $n | (.body // "") | split("\n")[] | "\($n)\t\(.)"' 2>/dev/null |
    awk -F '\t' '{ n = $1; t = tolower(substr($0, length($1) + 2)); gsub(/[*_`]/, "", t)
      if (t !~ /^[[:space:]>-]*regression of:/) next
      sub(/^[^:]*:/, "", t)
      while (match(t, /^[[:space:],]*#[0-9]+/)) { s = substr(t, 1, RLENGTH); sub(/^[^#]*#/, "", s); print n "\t" s; t = substr(t, RLENGTH + 1) } }'
}

# regressions_cmd [days]: the escaped defects of the last days (default 14): the issues and PRs
# created in that window with a `Regression of:` line, and the brake's state, so its input is
# visible. Read from GitHub, not from the brake's hourly cache: that one holds no dates. Exit 1 on
# a gh error.
regressions_cmd() {
  local days=${1:-14} since i p all n lines="" num prs
  since=$(date -u -d "@$(( $(now) - days * 86400 ))" +%Y-%m-%d)
  i=$(ghj issue list -R "$REPO" -s all -L 1000 --search "\"Regression of\" in:body created:>=$since" --json number,title,state,createdAt,body) &&
    p=$(ghj pr list -R "$REPO" -s all -L 1000 --search "\"Regression of\" in:body created:>=$since" --json number,title,state,createdAt,body) ||
    { echo "canccu-dispatcher: cannot read the escaped defects of $REPO (gh)" >&2; return 1; }
  # each item once, with its kind; the window is checked here too: the search is by day
  all=$(jq -cs --argjson d "$days" --argjson now "$(now)" '
    [(.[0][] | .kind = "issue"), (.[1][] | .kind = "PR")]
    | map(select((.createdAt | fromdateiso8601) >= $now - $d * 86400))' <<<"$i"$'\n'"$p") ||
    { echo "canccu-dispatcher: cannot read the escaped defects of $REPO (gh)" >&2; return 1; }
  n=0
  while IFS=$'\t' read -r num prs; do
    [ -n "$num" ] || continue
    lines+=$(jq -r --argjson n "$num" --arg r "$(sed 's/,/, #/g; s/^/#/' <<<"$prs")" \
      '.[] | select(.number == $n) | "#\(.number) (\(.kind), \(.state | ascii_downcase)) \(.title): regression of \($r)"' <<<"$all")$'\n'
    n=$((n + 1))
  done < <(regression_pairs <<<"$all" | awk -F '\t' '{ if ($1 in o) a[$1] = a[$1] "," $2; else { o[$1] = ++k; ord[k] = $1; a[$1] = $2 } }
      END { for (j = 1; j <= k; j++) print ord[j] "\t" a[ord[j]] }')
  if (( n == 0 )); then echo "no escaped defects in the last $days days"
  else
    echo "$n escaped defect$( ((n == 1)) || echo s) in the last $days days (#<number>: the PR it is a regression of)"
    printf '%s' "$lines"
  fi
  if brake_on; then echo "brake: $(brake_text)"; else echo "brake: off"; fi
}
