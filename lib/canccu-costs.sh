# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by it, never run): the cost report per issue and per kind
# (canccu-status --costs) and the digest's cost section. It reads workers/spend.log and merged.log
# and keeps no state of its own. docs/reference/state.md ("The spend log").

# costs_runs <since epoch>: one line per run of this repo that ended since then, tab-separated:
# unit, run type, cost ("?" for a lost run), PR title, kind, merged (1 when the unit's PR merged), mode
# (of a review: full, light, fix-check, or "old" when its outcome has none; else empty). A review or fix-check (key review-<pr>) belongs
# to the unit whose PR merged (merged.log); an answerer (answer-<K>) to K. A unit not merged yet has
# no title here (the log keeps none), so it falls under no kind but "other". The title is the
# merged PR's (merged.log keeps no issue title; the report stays offline); the kind comes from
# costs_kinds, matched with grep -iE in the shell so its regex means what rules.md says.
costs_runs() {
  local m="$CANCCU_HOME/merged.log" s="$WORKERS_DIR/spend.log" runs titles kinds name re map=""
  [ -e "$m" ] || m=/dev/null
  [ -e "$s" ] || return 0
  runs=$(awk -F '\t' -v OFS='\t' -v r="$REPO_NAME" -v since="${1:-0}" '
    !spend { if ($2 != "" && $3 != "") { unit[$3] = $2; title[$2] = $5 } next }
    $2 != r || $1 < since { next }
    {
      k = $3; rev = (k ~ /^review-/)
      if (k ~ /^review-/) { p = substr(k, 8); k = (p in unit) ? unit[p] : "PR " p }
      else if (k ~ /^answer-/) k = substr(k, 8)
      ty = ($5 == "" ? "-" : $5)
      mode = ""
      if (rev) { mode = "old"; if (match($15, /(^|,)mode=[a-z-]+/)) { mode = substr($15, RSTART, RLENGTH); sub(/^,?mode=/, "", mode) } }
      print (k ~ /^[0-9]+$/ ? "#" k : k), ty, $4, (k in title ? title[k] : ""), (k in title ? 1 : 0), mode
    }' "$m" spend=1 "$s")
  [ -n "$runs" ] || return 0
  kinds=$(costs_kinds)
  if [ -n "$kinds" ]; then
    titles=$(cut -f4 <<<"$runs" | sort -u)
    while IFS=$'\t' read -r name re; do
      map+=$(grep -iE -e "$re" <<<"$titles" | awk -F '\t' -v n="$name" 'NF { print $0 "\t" n }')$'\n'
    done <<<"$kinds"
  fi
  # the title-to-kind map goes to awk as a file (a pipe), never through the environment: one
  # environment string over 128 KiB keeps awk from starting
  awk -F '\t' -v OFS='\t' '
    !r { if ($1 != "" && !($1 in kind)) kind[$1] = $2; next }
    { print $1, $2, $3, $4, ($4 != "" && ($4 in kind)) ? kind[$4] : "other", $5, $6 }' <(printf '%s' "$map") r=1 <(printf '%s\n' "$runs")
}

# costs_kinds: COST_KINDS (rules: "<name>=<regex>;<name>=<regex>", grep -iE on the PR title) as
# "<name>\t<regex>" lines; a part with no name, or a regex grep rejects, is said once and skipped,
# so one typo never blanks the whole report
costs_kinds() {
  local part name re rc key
  [ -n "${COST_KINDS:-}" ] || return 0
  while IFS= read -r part; do
    [ -n "${part//[[:space:]]/}" ] || continue   # a trailing or doubled ; is no part
    name=${part%%=*} re=${part#*=}
    # one warn_once key per part, so two bad parts are each said once
    key=cost-kinds-$(tr -c 'A-Za-z0-9' - <<<"$name")
    if [ -z "$name" ] || [ "$name" = "$part" ] || [ -z "$re" ]; then warn_once "$key" "COST_KINDS: '$part' is not <name>=<regex>; skipped" >&2; continue; fi
    rc=0; grep -iE "$re" </dev/null >/dev/null 2>&1 || rc=$?
    (( rc == 2 )) && { warn_once "$key" "COST_KINDS: '$name' is not a valid regex; skipped" >&2; continue; }
    printf '%s\t%s\n' "$name" "$re"
  done < <(tr ';' '\n' <<<"$COST_KINDS")
}

# COSTS_KIND_AWK: the awk function both reports share: the issues (order[1..nu], ukind[], ucost[])
# summed by kind into kord[1..nkk], kcost[] and kn[]
COSTS_KIND_AWK='function by_kind(   i, u, k) {
  for (i = 1; i <= nu; i++) {
    u = order[i]; k = ukind[u]
    if (!(k in kcost)) { kord[++nkk] = k; kcost[k] = 0 }
    kcost[k] += ucost[u]; kn[k]++
  }
}'

# costs_report [--since DATE] [--top N]: totals by run type, per issue (its fix rounds and cost),
# the N most expensive issues (default 5) and the cost by kind, over the runs since DATE (UTC;
# default all). A lost run (cost "?") is counted apart, so every sum is a lower bound while one is listed.
costs_report() {
  local since=0 top=5 label=all e
  while (( $# )); do
    case $1 in
      --since) [ -n "${2:-}" ] && e=$(date -u -d "$2" +%s 2>/dev/null) || { echo "canccu-status --costs: --since needs a date (2030-11-01)" >&2; return 2; }
               since=$e label="since $2"; shift 2 ;;
      --top) [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || { echo "canccu-status --costs: --top needs a number" >&2; return 2; }
             top=$2; shift 2 ;;
      *) echo "usage: canccu-status --costs [--since DATE] [--top N]" >&2; return 2 ;;
    esac
  done
  local runs; runs=$(costs_runs "$since")
  [ -n "$runs" ] || { echo "costs ($label): no runs in the spend log"; costs_leader "$since"; return 0; }
  awk -F '\t' -v label="$label" -v top="$top" "$COSTS_KIND_AWK"'
    function money(v) { return sprintf("$%.2f", v) }
    {
      u = $1; ty = $2; c = $3; n++
      if (!(u in ucost)) { order[++nu] = u; ucost[u] = 0 }
      if (!(ty in tcost)) { tord[++nt] = ty; tcost[ty] = 0 }
      if (c ~ /^[0-9]+(\.[0-9]+)?$/) { ucost[u] += c; tcost[ty] += c; total += c } else { lost++; ulost[u]++ }
      truns[ty]++
      if (ty == "fix") rounds[u]++
      if ($4 != "") utitle[u] = $4
      ukind[u] = $5
      if ($6) {
        lb = ($7 != "" ? "review:" ($7 == "old" ? "full" : $7) : ty)
        if ($7 == "old") nomode++
        if (!(lb in mcost)) { mord[++nm] = lb; mcost[lb] = 0 }
        if (c ~ /^[0-9]+(\.[0-9]+)?$/) mcost[lb] += c; else mlost++
        mruns[lb]++
        if (!(u in munit)) { munit[u] = 1; nmu++ }
      }
    }
    END {
      printf "costs (%s) · %s · %d run%s%s\n", label, money(total), n, (n == 1 ? "" : "s"), (lost ? sprintf(" (%d lost, so at least)", lost) : "")
      print "by run type:"
      for (i = 1; i <= nt; i++) printf "  %-10s %4d run%s  %9s\n", tord[i], truns[tord[i]], (truns[tord[i]] == 1 ? " " : "s"), money(tcost[tord[i]])
      # one pass of selection per output line: the lists are short
      for (i = 1; i <= nu; i++) done[order[i]] = 0
      printf "most expensive (top %d):\n", top
      for (j = 1; j <= top && j <= nu; j++) {
        best = ""
        for (i = 1; i <= nu; i++) if (!done[order[i]] && (best == "" || ucost[order[i]] > ucost[best])) best = order[i]
        done[best] = 1
        printf "  %-8s %9s  %d fix round%s  %s\n", best, money(ucost[best]), rounds[best] + 0, (rounds[best] == 1 ? "" : "s"), utitle[best]
      }
      by_kind()
      print "by kind:"
      for (i = 1; i <= nkk; i++) printf "  %-16s %4d issue%s  %9s\n", kord[i], kn[kord[i]], (kn[kord[i]] == 1 ? " " : "s"), money(kcost[kord[i]])
      if (nmu) {
        printf "cost per merged unit (%d merged unit%s)%s:\n", nmu, (nmu == 1 ? "" : "s"), (mlost ? sprintf(" (%d lost, so at least)", mlost) : "")
        for (i = 1; i <= nm; i++) printf "  %-17s %9s %4d run%s\n", mord[i], money(mcost[mord[i]] / nmu), mruns[mord[i]], (mruns[mord[i]] == 1 ? "" : "s")
        if (nomode) printf "%d review%s had no mode: counted as full\n", nomode, (nomode == 1 ? "" : "s")
      }
    }' <<<"$runs"
  costs_leader "$since"
}

# costs_leader <since epoch>: the leader's cost per day (newest first, from the days since then):
# the sum of the costUSD of its transcripts (leader_transcripts), or why there is none. claude
# writes one line per content block of a message, so each message id counts once
costs_leader() {
  local d files day; d=$(leader_transcripts)
  files=$(compgen -G "$d/*.jsonl" 2>/dev/null) || { echo "leader: no transcripts found"; return 0; }
  day=$(date -u -d "@${1:-0}" +%F)
  # shellcheck disable=SC2086  # the file names hold no spaces: claude names them by session id
  jq -Rr 'fromjson? | select(type == "object" and (.costUSD | type) == "number") | "\((.timestamp // "")[:10])\t\(.costUSD)\t\(.message.id? // "")"' $files 2>/dev/null |
    awk -F '\t' -v since="$day" '$1 >= since && ($3 == "" || !seen[$3]++) { c[$1] += $2; n++ }
      END { if (!n) { print "leader: transcripts found, no cost in them (canccu-status --kpi has the tokens)"; exit }
            for (k in c) print k, c[k] | "sort -r"; close("sort -r") }' |
    awk '/^leader:/ { print; next } { s = s (s == "" ? "leader per day: " : " · ") $1 sprintf(" $%.2f", $2) } END { if (s != "") print s }'
}

# costs_digest: the digest's section: today's (24 h) cost by kind, and a line per issue with more
# fix rounds than COST_ROUNDS_ALERT in that time ("- #N: 7 rounds, $X"; 0: no such line). Nothing
# when no run ended today.
costs_digest() {
  local runs alert=${COST_ROUNDS_ALERT:-5}
  [[ $alert =~ ^[0-9]+$ ]] || alert=5
  runs=$(costs_runs $(( $(now) - 86400 )))
  [ -n "$runs" ] || return 0
  awk -F '\t' -v alert="$alert" "$COSTS_KIND_AWK"'
    { if (!($1 in ucost)) { order[++nu] = $1; ucost[$1] = 0 }
      if ($3 ~ /^[0-9]+(\.[0-9]+)?$/) { ucost[$1] += $3; total += $3 }
      ukind[$1] = $5
      if ($2 == "fix") rounds[$1]++ }
    END {
      by_kind()
      s = ""
      for (i = 1; i <= nkk; i++) s = s (s == "" ? "" : ", ") kord[i] " " sprintf("$%.2f", kcost[kord[i]])
      printf "**Cost today:** %s total (%s)\n", sprintf("$%.2f", total), s
      if (alert > 0) for (i = 1; i <= nu; i++) if (rounds[order[i]] > alert) printf "- %s: %d rounds, $%.2f\n", order[i], rounds[order[i]], ucost[order[i]]
    }' <<<"$runs"
}
