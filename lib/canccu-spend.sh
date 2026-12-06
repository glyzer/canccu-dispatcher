# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by it, never run): the spend log's outcome column and the
# cost-per-merged-PR report. The engine writes each run's line when the run ends
# (libexec/canccu-worker, spend_line); what came of the run (its PR, CI, the verdict) is known only
# when the dispatcher reaps it, so spend_note fills that in afterwards. docs/reference/engine.md.

# spend_note <key> <since epoch> <k=v>...: set fields of the outcome column (15) of the key's newest
# spend.log line that ended since then; a field already there is replaced. No such line (a run
# that never wrote one, or one from before this format): nothing changes. The file is rewritten
# whole under .spend.lock, which the engine's append holds too, so no line is lost in between.
spend_note() {
  local key=$1 since=${2:-0} f="$WORKERS_DIR/spend.log" tmp; shift 2
  (( CANCCU_DRY )) && return 0
  [ -s "$f" ] && (( $# )) || return 0
  tmp="$f.tmp.$$"
  ( flock -w 10 6 || exit 1
    awk -F '\t' -v OFS='\t' -v r="$REPO_NAME" -v k="$key" -v a="$since" -v kv="$*" '
      { line[NR] = $0 } $2 == r && $3 == k && $1 >= a { last = NR }
      END {
        if (!last) exit 3
        for (i = 1; i <= NR; i++) {
          if (i == last) {
            n = split(line[i], c, "\t")
            for (j = n + 1; j <= 15; j++) c[j] = "-"
            if (n < 15) n = 15
            o = (c[15] == "-" || c[15] == "") ? "" : c[15]
            m = split(kv, add, " ")
            for (p = 1; p <= m; p++) {
              f = add[p]; sub(/=.*/, "", f)
              no = ""; q = split(o, have, ",")
              for (h = 1; h <= q; h++) if (have[h] != "" && index(have[h], f "=") != 1) no = no (no == "" ? "" : ",") have[h]
              o = no (no == "" ? "" : ",") add[p]
            }
            c[15] = o; s = c[1]
            for (j = 2; j <= n; j++) s = s OFS c[j]
            line[i] = s
          }
          print line[i]
        }
      }' "$f" > "$tmp" && mv "$tmp" "$f"
    rc=$?; rm -f "$tmp"; exit $(( rc == 3 ? 0 : rc ))
  ) 6>>"$WORKERS_DIR/.spend.lock"
}

# ci_note <n> <check_at> <ci=…>: the CI outcome and ci_wait (seconds since check_at) on the worker's
# line, once per check_at (ci_noted): later passes that wait for a review slot must not grow it; a
# rerun resets check_at, so its note replaces the red one
ci_note() {
  [ "$(st_get "$1" ci_noted)" = "$2" ] && return 0
  spend_note "$1" "$(st_get "$1" started)" "$3" "ci_wait=$(( $(now) - $2 ))"; st_set "$1" ci_noted="$2"
}

# fix_rounds <K>: the fix runs of the unit in spend.log so far (the review's findings, a needs-work)
fix_rounds() {
  awk -F '\t' -v r="$REPO_NAME" -v k="$1" '$2 == r && $3 == k && $5 == "fix" { n++ } END { print n + 0 }' \
    "$WORKERS_DIR/spend.log" 2>/dev/null || echo 0
}

# findings_count <review file> [sha] → "<blocking> <non-blocking>". A file with a valid verdict for
# that head (review_effective): the blocking findings left, and every other item (non-blocking,
# demoted, pre-existing). Else an estimate, for a verdict posted by hand: the top-level list items (1. / 1) /
# - / *) after a "Blocking" heading and before a "Non-blocking" one, and after that. Items before
# any heading count as neither (a passed review lists what it checked there), unless the file has
# no Blocking heading and its verdict is changes: then they are the blocking findings. An
# estimate: it counts what the reviewer listed under the prompt's headings; no file → "0 0".
findings_count() {
  local body e v b n p d
  # read once: the file may be a process substitution
  body=$(cat "$1" 2>/dev/null) || { echo "0 0"; return; }
  e=$(review_effective_body "$body" "${2:-}")
  if [ -n "$e" ]; then read -r v b n p d _ <<<"$e"; echo "$b $(( n + p + d ))"; return; fi
  awk 'BEGIN { b = 0; n = 0; pre = 0; part = 0; seen = 0; changes = 0 }
       # headings in any case, as the parser of a valid file (_REVIEW_AWK) reads them
       { l = tolower($0) }
       # the "Change:" section (three summary lines) is no finding list: skip its "- " items; the
       # first line that is none ends it (a blank line, or the next heading with no blank between).
       # A heading ends at its colon: "* Change: the lock …" is a finding
       l ~ /^[[:space:]*_#]*change:[[:space:]*_]*$/ { inchg = 1; next }
       inchg { if (l ~ /^[[:space:]]*[-*][[:space:]]/) next; inchg = 0; if (l ~ /^[[:space:]]*$/) next }
       l ~ /^[[:space:]*_#]*non-blocking/ { part = 2; next }
       l ~ /^[[:space:]*_#]*blocking/ { seen = 1; if (part == 0) part = 1; next }
       l ~ /^[[:space:]*_]*review verdict:[[:space:]*_]*changes/ { changes = 1; next }
       l ~ /^[[:space:]*_]*(review verdict|maintainer accept|risk):/ { next }
       /^([0-9]+[.)]|[-*])[[:space:]]/ { if (part == 2) n++; else if (part == 1) b++; else pre++ }
       END { if (!seen && changes) b = pre; print b, n }' <<<"$body"
}

# spend_review_note <K> <pr> <review file> <sha> <since>: a review's or fix-check's outcome: its
# verdict (none without a valid one), its findings, the unit's fix rounds so far and its mode
spend_review_note() {
  local v b nb; v=$(file_verdict "$3" "$4"); read -r b nb <<<"$(findings_count "$3" "$4")"
  [ -e "$3" ] && (( $(stat -c %Y "$3") >= $5 )) || { v="" b=0 nb=0; }
  spend_note "review-$2" "$5" "verdict=${v:-none}" "blocking=$b" "nonblocking=$nb" "rounds=$(fix_rounds "$1")" \
    "mode=$(review_cost_mode "$2" "$4")"
}

# review_cost_mode <pr> <sha>: the review's mode for the cost report: fix-check (a fix-check or a
# post-pass), light (a full review whose head was light, reviews/<pr>.light) or full. A deep review
# is no review-<pr> run: its spend line has the run type deep.
review_cost_mode() {
  if is_fixcheck_mode "$(cat "$CANCCU_HOME/reviews/$1.mode" 2>/dev/null)"; then echo fix-check
  elif [ "$(cat "$(light_file "$1")" 2>/dev/null)" = "$2" ]; then echo light
  else echo full; fi
}

# spend_report: the cost of every merged PR (merged.log): every run of its unit (the worker's
# build, fix and merge runs, lost ones too), its reviews and fix-checks (review-<pr>) and its
# answerers (answer-<unit>), grouped by model and run type; then the same over all merged PRs. A
# lost run (cost "?": stopped, stalled, crashed, killed) is counted apart, so a sum is a lower
# bound while one is listed. Lines from before the extra columns count as model and type "-".
spend_report() {
  local m="$CANCCU_HOME/merged.log" s="$WORKERS_DIR/spend.log"
  [ -s "$m" ] || { echo "no merged PR yet (${m/#$HOME/\~})"; return 0; }
  [ -e "$s" ] || s=/dev/null
  awk -F '\t' -v r="$REPO_NAME" '
    function add(g, key, cost) {
      runs[g, key]++; if (!((g, key) in usd)) usd[g, key] = 0
      if (cost ~ /^[0-9]+(\.[0-9]+)?$/) usd[g, key] += cost; else lost[g, key]++
      if (!((g, key) in seen)) { seen[g, key] = 1; keys[g] = keys[g] SUBSEP key }
    }
    function show(g, title,   list, nk, i, k, t, tl, tr, part) {
      nk = split(substr(keys[g], 2), list, SUBSEP)
      t = 0; tl = 0; tr = 0
      for (i = 1; i <= nk; i++) { k = list[i]; t += usd[g, k]; tl += lost[g, k]; tr += runs[g, k] }
      printf "%s · $%.2f · %d run%s%s\n", title, t, tr, (tr == 1 ? "" : "s"), (tl ? sprintf(" (%d lost, so at least)", tl) : "")
      for (i = 1; i <= nk; i++) {
        k = list[i]; split(k, part, "|")
        printf "  %-24s %-10s %3d run%s  $%8.2f%s\n", (part[1] == "-" ? "(default)" : part[1]), part[2],
          runs[g, k], (runs[g, k] == 1 ? " " : "s"), usd[g, k], (lost[g, k] ? sprintf("  %d lost", lost[g, k]) : "")
      }
    }
    FNR == NR { if ($2 == "" || $3 == "") next; np++; unit[np] = $2; pr[np] = $3; at[np] = $1; title[np] = $5; next }
    $2 == r { L[++nl] = $0 }
    END {
      for (p = 1; p <= np; p++) {
        fixes = 0
        for (i = 1; i <= nl; i++) {
          split(L[i], c, "\t")
          if (c[1] > at[p]) continue
          if (c[3] != unit[p] && c[3] != "review-" pr[p] && c[3] != "answer-" unit[p]) continue
          ty = (c[5] == "" ? "-" : c[5]); mo = (c[6] == "" ? "-" : c[6])
          if (ty == "fix") fixes++
          add(p, mo "|" ty, c[4]); add("all", mo "|" ty, c[4])
        }
        if (keys[p] == "") { printf "PR #%s (#%s %s) · no runs in the spend log\n", pr[p], unit[p], title[p]; continue }
        show(p, sprintf("PR #%s (#%s %s) · %d fix round%s", pr[p], unit[p], title[p], fixes, (fixes == 1 ? "" : "s")))
      }
      if (keys["all"] != "") { print ""; show("all", sprintf("all %d merged PR%s", np, (np == 1 ? "" : "s"))) }
    }' "$m" "$s" 2>/dev/null
}

# leader_transcripts: where Claude keeps the leader's sessions: its projects dir, named after the
# leader kit's dir (the project's leader/, where canccu-up starts it) with every character but a
# letter or a digit as "-", as claude names it. CLAUDE_CONFIG_DIR moves ~/.claude, for claude too.
leader_transcripts() {
  local d="$CANCCU_HOME/leader"
  echo "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/${d//[^A-Za-z0-9]/-}"
}

# kpi_report: the leader's tokens, the runs' test times, the pings and the feed lines per day, the
# last 7 days (lib/canccu-kpi.py)
kpi_report() {
  guard 120 python3 -I "$_canccu_lib/canccu-kpi.py" "$(now)" "$REPO_NAME" "$(leader_transcripts)" \
    "$WORKERS_DIR/spend.log" "$CANCCU_HOME/dispatch.log" "$CANCCU_HOME/events"
}

# shellcheck source=canccu-costs.sh
. "$_canccu_lib/canccu-costs.sh"
