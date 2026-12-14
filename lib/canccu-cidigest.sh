# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Part of lib/canccu-common.sh (sourced by lib/canccu-followup.sh, never run): the failure digest
# of a red CI's failing jobs, built by script (no AI), for a CI fix run's task and a release-red's
# comments. The real failures sit far above a log's tail, under compose logs and teardown: a fix
# run given only the tail re-reads the whole log on expensive turns.

# lines of no failure that a digest never shows, neither as a match nor as a line after one:
# docker compose's per-container output and lifecycle lines, Actions' group ends and cleanup, and
# its "##[error]Process completed with exit code 1.", which names no failure.
# A compose line "web-1 | Error: …" is the app's noise, not the check's failure.
CI_DIGEST_NOISE='^[A-Za-z0-9_.-]+-[0-9]+ +\| |^ *(Container|Network|Volume) [^ ]+ +(Creat|Start|Stop|Remov|Kill|Wait|Healthy|Running|Exited)|^##\[endgroup\]|^##\[error\].*exit code|^Post job cleanup|^Cleaning up orphan processes|^Terminate orphan process'
# a test runner's or linter's summary line: kept on its own, first in its job's block, so the cap
# never cuts it (it comes last in the log)
CI_DIGEST_SUMMARY='^ *(Test Files|Tests|Suites) +.*[0-9]+ failed|✖ [0-9]+ problems?|^ *[0-9]+ (failing|failed)([^a-z]|$)'

# ci_log_strip: a job log (stdin) as gh run view --log-failed prints it, without the "<job>\t<step>\t"
# columns, the timestamp, ANSI colour codes and carriage returns; each line cut to 300 characters (a
# minified bundle's line would fill the digest alone). Where the step changes, a "##[group]" line
# (as Actions starts each step's command) marks the boundary for ci_log_digest.
ci_log_strip() {
  awk -F'\t' '{ l = $0; if (NF >= 3) { st = $2; sub(/^[^\t]*\t[^\t]*\t/, "", l) }
                if (NR > 1 && st != prev) print "##[group]"; prev = st; print l }' |
    sed -E $'s/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z ?//; s/\x1b\\[[0-9;?]*[A-Za-z]//g; s/\r//g' |
    cut -c1-300
}

# ci_log_clean: a stripped log without the noise, what ci_log_digest reads
ci_log_clean() { ci_log_strip | grep -vE -- "$CI_DIGEST_NOISE"; }

# ci_log_digest <max lines>: the failure lines of a cleaned log (stdin): its summary lines, then
# each line CI_DIGEST_PATTERN matches with its next 8 lines, in the log's order, no line twice and
# no blank one; the lines after a match end where a step's command starts ("##[group]": the next
# step is teardown, not the failure). Empty when nothing matches or CI_DIGEST_PATTERN is empty (the
# caller falls back to the tail).
ci_log_digest() {
  local max=$1 log hits sums
  log=$(cat)
  [ -n "${CI_DIGEST_PATTERN:-}" ] || return 0
  hits=$(grep -nE -- "$CI_DIGEST_PATTERN" <<<"$log" | cut -d: -f1)
  sums=$(grep -nE -- "$CI_DIGEST_SUMMARY" <<<"$log" | cut -d: -f1)
  [ -n "$hits$sums" ] || return 0
  awk -v hits="$hits" -v sums="$sums" -v max="$max" '
    BEGIN { n = split(hits, h, "\n"); for (i = 1; i <= n; i++) hit[h[i]] = 1
            m = split(sums, s, "\n"); for (i = 1; i <= m; i++) sum[s[i]] = 1 }
    { line[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        if (line[i] ~ /^##\[group\]/) left = 0
        else if (i in hit) { keep[i] = 1; left = 8 }
        else if (left > 0) { keep[i] = 1; left-- }
      }
      for (i = 1; i <= NR && out < max; i++) if (i in sum && !(line[i] in seen)) { seen[line[i]] = 1; print line[i]; out++ }
      for (i = 1; i <= NR && out < max; i++) {
        if (!(i in keep) || line[i] ~ /^[ \t]*$/ || (line[i] in seen)) continue
        seen[line[i]] = 1; print line[i]; out++
      }
    }' <<<"$log"
}

# ci_digest_jobs: the digest of the failing jobs named on stdin ("<name>\t<job id>\t<url>" per
# line), each job's log read once, into CI_DIGEST_TEXT (not run in $(…)): one block per job under
# "== <name> (<url>) ==", the job's failure lines or, where none matched, the tail of its log
# (CI_LOG_LINES, the tail a fix run was given before the digest). The tail comes from the log
# before the noise filter: a runner run under compose prints its failure behind a "<service>-1 |"
# prefix, which the filter drops whole. At most CI_DIGEST_LINES lines in all, shared out among the
# jobs, so a second job's failures are not cut by the first's. CI_DIGEST_TEXT is empty when no log could be
# read; DIGEST_MATCHED=1 when a job's lines matched. DIGEST_INFRA is the first log line
# CI_INFRA_PATTERN matches (a registry pull, a lost runner, a network timeout): a release-red that
# turns green on a rerun then files no flaky check.
ci_digest_jobs() {
  local jobs name jid url raw log d n cap per out=""
  jobs=$(awk -F'\t' '$2 != ""')
  CI_DIGEST_TEXT="" DIGEST_MATCHED=0 DIGEST_INFRA=""
  [ -n "$jobs" ] || return 0
  cap=${CI_DIGEST_LINES:-120}; [[ $cap =~ ^[0-9]+$ ]] && (( cap >= 4 )) || cap=120
  n=$(wc -l <<<"$jobs"); per=$(( cap / n )); (( per >= 2 )) || per=2
  while IFS=$'\t' read -r name jid url; do
    raw=$(ghj run view --job "$jid" -R "$REPO" --log-failed 2>/dev/null | ci_log_strip)
    [ -n "$raw" ] || continue
    log=$(grep -vE -- "$CI_DIGEST_NOISE" <<<"$raw")
    [ -z "$DIGEST_INFRA" ] && [ -n "${CI_INFRA_PATTERN:-}" ] && DIGEST_INFRA=$(grep -m1 -iE -- "$CI_INFRA_PATTERN" <<<"$log")
    d=$(ci_log_digest $(( per - 1 )) <<<"$log")
    if [ -n "$d" ]; then DIGEST_MATCHED=1
    else d=$(grep -vx '##\[group\]' <<<"$raw" | tail -n "${CI_LOG_LINES:-60}" | tail -n $(( per - 1 ))); fi
    out+="== $name${url:+ ($url)} =="$'\n'"$d"$'\n'
  done <<<"$jobs"
  [ -n "$out" ] && CI_DIGEST_TEXT=$(head -n "$cap" <<<"${out%$'\n'}")
  return 0
}

# ci_jobs_of: ci_digest_jobs' input from ci_failed's lines (stdin); ci_failed_jobs <pr>: for the
# PR's failed GitHub Actions jobs
ci_jobs_of() { awk -F'\t' -v r="$REPO" '$4 != "" { print $2 "\t" $4 "\thttps://github.com/" r "/actions/runs/" $1 "/job/" $4 }'; }
ci_failed_jobs() { ci_failed "$1" | ci_jobs_of; }

# ci_not_own <pr>: NOT_OWN (not run in $(…)) says why the head's red looks like no fault of the PR
# (a log phrase); empty when the PR may have caused it. Checked from the cheapest: every failed
# check timed out or was cancelled (a hung or lost runner); a failed check is red on main's head too
# (its newest run there); a failed job's log has an infra line (DIGEST_INFRA). A main that cannot be
# read counts as not red. The digest read for the infra line is left for ci_digest (DIGEST_OF).
ci_not_own() { ci_not_own_of "$(ci_failed "$1")" "$1"; }

# ci_not_own_of <failed> [pr]: ci_not_own's judgement of any failed checks, in ci_failed's lines (a
# merge group's too). <pr>: they are its head's, so the digest read is kept for it
ci_not_own_of() {
  local failed=$1 main name
  NOT_OWN=""
  [ -n "$failed" ] || return 0
  if awk -F'\t' '$3 != "TIMED_OUT" && $3 != "CANCELLED" { exit 1 }' <<<"$failed"; then
    NOT_OWN="every failed job timed out or was cancelled"; return 0
  fi
  main=$(ghj api "repos/$REPO/commits/$BASE_BRANCH/check-runs?per_page=100" -q '[.check_runs[]?
      | {n: .name, c: (.conclusion // ""), t: (.completed_at // .started_at // "")}] | group_by(.n) | map(max_by(.t)) | .[]
      | select(.c | IN("failure", "timed_out", "cancelled", "startup_failure")) | .n' 2>/dev/null)
  while IFS=$'\t' read -r _ name _ _; do
    [ -n "$main" ] && grep -qxF -- "$name" <<<"$main" && { NOT_OWN="$name is red on main too"; return 0; }
  done <<<"$failed"
  ci_digest_jobs < <(ci_jobs_of <<<"$failed"); DIGEST_OF=${2:-}
  [ -z "$DIGEST_INFRA" ] || NOT_OWN="infra: $(oneline 160 "$DIGEST_INFRA")"
  return 0
}

# ci_digest <pr>: what a CI fix run is given of the PR's red CI: the digest of every failing GitHub
# Actions job, under its name (ci_digest_jobs, or the one ci_not_own read this pass); with no log
# read, how to read them. With <K>, a digest over 3,000 characters goes whole to
# workers/<repo>-<K>.ci.md, its start inline: cut inside the prompt, it took the handoff with it (E4)
ci_digest() {
  local pr=$1 what d f
  [ "${DIGEST_OF:-}" = "$pr" ] || ci_digest_jobs < <(ci_failed_jobs "$pr")
  DIGEST_OF=""
  if [ -z "$CI_DIGEST_TEXT" ]; then
    printf 'Read the failing checks with gh pr checks %s -R %s and their logs with gh run view --log-failed.' "$pr" "$REPO"; return
  fi
  if (( DIGEST_MATCHED )); then what="CI gave this failure digest of the failing jobs (built by script: the lines matching CI_DIGEST_PATTERN with the lines after them, a log's tail where none matched)"
  else what="No line of the failing jobs' logs matched CI_DIGEST_PATTERN; the tail of each"; fi
  # the lines stay apart: the task is one line, and a failure block read as one run-on line is lost
  d=$(oneline 100000 "${CI_DIGEST_TEXT//$'\n'/ ⏎ }")
  if [ -n "${2:-}" ] && (( ${#d} > 3000 )); then
    f="$WORKERS_DIR/$REPO_NAME-$2.ci.md"
    (( CANCCU_DRY )) || printf '%s\n' "$CI_DIGEST_TEXT" > "$f" || log "#$2: cannot write $f"
    d="${d:0:3000} The digest is cut here; read all of it in $f."
  else d=$(oneline 12000 "$d"); fi
  printf '%s, lines separated by ⏎: %s' "$what" "$d"
}
