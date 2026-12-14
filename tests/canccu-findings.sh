#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Review findings (#73): only blocking findings start a fix round; the non-blocking ones go to one
# follow-up ticket per step (#223; the fast lane shares one); canccu-status --findings counts the common ones.
. "$(dirname "$0")/lib/harness.sh"

ms() { jq -nc --argjson n "$1" --arg t "$2" '{number: $n, title: $t, open_issues: 0, closed_issues: 0, due_on: null}'; }
BLOCK='1. src/a.ts:3 off by one; fix: use <='
NB=$'Non-blocking:\n- src/b.ts:9 the name `x` says nothing; rename it\n- docs/a.md:2 a typo'
# nbenv <name> <verdict> [config...]: PR 50 of issue 5 has a posted review with a blocking finding
# (in a changes verdict) and two non-blocking ones
nbenv() {
  local body
  env_new "$1" "${@:3}"
  { issue 5 in-progress; } | issues
  p=$(pr 50 5 $HA); printf '%s\n' "$p" | prs
  if [ "$2" = pass ]; then body="$NB"$'\n\nReview verdict: pass '"$HA"
  else body="$BLOCK"$'\n\n'"$NB"$'\n\nReview verdict: changes '"$HA"; fi
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z "$body")")"
  route 'pr view 50 *' pr50.json
  json files50.json '[{"filename": "src/a.ts"}]'; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json issue5.json '{"labels": [{"name": "in-progress"}], "comments": []}'; route 'issue view 5 *' issue5.json
  state 5 phase=review pr=50 review_sha=$HA stage=review
}

# ---------------------------------------------------------------- the parsers

env_new parsers

ok "blocking_of: the findings without the Non-blocking section" eq "$(lib blocking_of "$BLOCK"$'\n\n'"$NB"$'\n\nReview verdict: changes x')" "$BLOCK"$'\n\nReview verdict: changes x'
ok "nonblocking_of: the section's items" eq "$(lib nonblocking_of "$BLOCK"$'\n\n'"$NB"$'\n\nReview verdict: changes x')" "${NB#Non-blocking:$'\n'}"
reg=$'- [regression] src/r.sh:4 — the list is empty now\n   Evidence: main prints every row, the PR none'
body=$'Blocking:\nnone\nNon-blocking:\n'"$reg"$'\n- [docs] docs/a.md:2 — a typo\nPre-existing:\nnone\nFindings: 0 blocking, 2 non-blocking, 0 pre-existing\nReview verdict: pass x'
ok "… a [regression] with Evidence: blocks: it does not go to the follow-up (#566)" eq "$(lib nonblocking_of "$body")" "- [docs] docs/a.md:2 — a typo"
ok "… a heading (**Non-blocking:**) and items on its line count" eq "$(lib nonblocking_of $'**Non-blocking:** src/c.sh:1 a nit\n\nMaintainer accept: none')" "src/c.sh:1 a nit"
ok "… none is nothing" eq "$(lib nonblocking_of $'Non-blocking: none.\n\nReview verdict: pass x')" ""
ok "… no section is nothing" eq "$(lib nonblocking_of "$BLOCK")" ""
ok "… a later heading ends the section" eq "$(lib nonblocking_of $'## Non-blocking\n- a nit\n## Notes\nnot an item')" "- a nit"

# ---------------------------------------------------------------- a pass with non-blocking findings

nbenv pass-nb pass
dispatch --once
ok "a pass with non-blocking findings merges (no fix round)" eq "$(grep -c 'pr merge 50' "$FAKE/gh.log") $(wc -l < "$FAKE/worker.log")" "1 0"
ok "… a follow-up issue is created for them" eq "$(grep -c '^issue create -R example-org/web --title Follow-ups: fast lane --body' "$FAKE/gh.log")" 1
ok "… not ready" not grep -q 'issue create.*ready' "$FAKE/gh.log"
ok "… it names the PR and each finding's file:line" grep -q 'issue create.*PR #50.*src/b.ts:9 the name.*docs/a.md:2 a typo' "$FAKE/gh.log"
ok "… and is recorded" eq "$(cat "$CANCCU_HOME/followups")" $'fast\t900\t1'
ok "… logged" grep -q '#5 PR #50: 2 non-blocking finding(s) filed in #900' "$CANCCU_HOME/dispatch.log"

# another fast-lane PR: the open follow-up issue gains its findings
nbenv pass-nb-shared pass
printf 'fast\t77\n' > "$CANCCU_HOME/followups"
{ issue 5 in-progress; issue 77 ""; } | issues
dispatch --once
ok "the fast lane shares one open follow-up ticket: its body gains the findings" eq "$(grep -c '^issue edit 77 -R example-org/web --body .*PR #50.*src/b.ts:9' "$FAKE/gh.log") $(grep -c 'issue create\|issue comment' "$FAKE/gh.log")" "1 0"

nbenv pass-nb-closed pass
printf 'fast\t77\n' > "$CANCCU_HOME/followups"
dispatch --once
ok "… a closed one is not reused: a new issue" eq "$(grep -c 'issue create' "$FAKE/gh.log") $(tail -1 "$CANCCU_HOME/followups")" $'1 fast\t900\t1'

nbenv pass-nb-once pass
dispatch --once; state 5 phase=review pr=50 review_sha=$HA stage=review "nb_at=$(st 5 nb_at)"
dispatch --once
ok "a verdict's findings are filed once" eq "$(grep -c 'issue create' "$FAKE/gh.log")" 1

# a second verdict on the same head (#214): its items are filed already
nbenv pass-nb-same-head pass
dispatch --once; state 5 phase=review pr=50 review_sha=$HA stage=review "nb_at=$(st 5 nb_at)" "nb_sha=$(st 5 nb_sha)"
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:30:00Z "$NB"$'\n\nReview verdict: pass '"$HA")")"
dispatch --once
ok "a second verdict on a filed head files no follow-up items" eq "$(grep -c 'issue create\|issue edit 900' "$FAKE/gh.log")" 1
ok "… logged" grep -qF "#5 PR #50: non-blocking findings of ${HA:0:7} are filed already; not filed again" "$CANCCU_HOME/dispatch.log"

# the full review after a light one on the same head (a light pass rated high) is a review of its
# own kind: its items are filed too
nbenv pass-nb-light-full pass
mkdir -p "$CANCCU_HOME/reviews"; echo "$HA" > "$CANCCU_HOME/reviews/50.light"
dispatch --once; state 5 phase=review pr=50 review_sha=$HA stage=review "nb_at=$(st 5 nb_at)" "nb_sha=$(st 5 nb_sha)"
rm -f "$CANCCU_HOME/reviews/50.light"
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:30:00Z "$NB"$'\n\nReview verdict: pass '"$HA")")"
dispatch --once
ok "a full verdict after a light one on the same head files its items too" \
  eq "$(grep -c 'issue create\|issue edit 900' "$FAKE/gh.log") $(grep -cF 'are filed already' "$CANCCU_HOME/dispatch.log")" "2 0"

nbenv pass-wave pass
state 5 phase=review pr=50 review_sha=$HA stage=review step=12 wave=2 pkg=one members=5
ms 12 "4 Search" | jq -s . > "$FAKE/ms.json"
dispatch --once
ok "a package's findings go to its step's follow-up ticket, in the step's milestone" \
  grep -q '^issue create -R example-org/web --title Follow-ups: step 4 Search --milestone 4 Search --body' "$FAKE/gh.log"
ok "… recorded per step" eq "$(cut -f1 "$CANCCU_HOME/followups")" "step-12"

nbenv pass-none pass
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z $'Non-blocking: none\n\nReview verdict: pass '"$HA")")"
dispatch --once
ok "no non-blocking findings: no follow-up issue" eq "$(grep -c 'issue create\|issue comment' "$FAKE/gh.log")" 0

# the unit is the recorded follow-up issue (#111): a comment there would be closed with it by the merge
nbenv pass-nb-self pass
p=$(pr 50 5 $HA | jq -c '.closingIssuesReferences = []'); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z "$NB"$'\n\nReview verdict: pass '"$HA")")"
printf 'fast\t5\n' > "$CANCCU_HOME/followups"
dispatch --once
ok "the unit is the recorded follow-up ticket: a new one, its own body untouched" eq "$(grep -c 'issue create' "$FAKE/gh.log") $(grep -c '^issue edit 5 -R example-org/web --body' "$FAKE/gh.log")" "1 0"
ok "… the new one is recorded" eq "$(tail -1 "$CANCCU_HOME/followups")" $'fast\t900\t1'

nbenv pass-nb-closes pass
p=$(pr 50 5 $HA | jq -c '.closingIssuesReferences += [{number: 77}]'); printf '%s\n' "$p" | prs
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z "$NB"$'\n\nReview verdict: pass '"$HA")")"
printf 'fast\t77\n' > "$CANCCU_HOME/followups"
{ issue 5 in-progress; issue 77 ""; } | issues
dispatch --once
ok "the PR closes the recorded follow-up ticket: a new one, the old body untouched" eq "$(grep -c 'issue create' "$FAKE/gh.log") $(grep -c '^issue edit 77 -R example-org/web --body' "$FAKE/gh.log")" "1 0"
ok "… the new one is recorded" eq "$(tail -1 "$CANCCU_HOME/followups")" $'fast\t900\t1'

# the log counts items, not lines: an item's indented Fix: line is part of it
NB5=$'Non-blocking:'; for i in 1 2 3 4 5; do NB5+=$'\n'"$i. src/b.ts:$i a nit"$'\n   - Fix: rename it'; done
nbenv pass-nb-count pass
json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z "$(vcomment 2030-11-05T11:00:00Z "$NB5"$'\n\nReview verdict: pass '"$HA")")"
dispatch --once
ok "5 numbered items with a Fix: line each: 5 findings logged" grep -q '#5 PR #50: 5 non-blocking finding(s) filed in #900' "$CANCCU_HOME/dispatch.log"

# ---------------------------------------------------------------- one ticket per step (#223)

# fu_pass <K> <pr> <sha> <items>: one pass filing a verdict's items, with the open issues and the
# milestones the fake has
fu_pass() { ISSUES=$(jq -c . "$FAKE/issues.json"); MILESTONES=$(jq -c . "$FAKE/ms.json"); file_nonblocking "$@"; }
# fu_open <n>: the ticket is open, with the body the fake was last sent for it
fu_open() { issue "$1" "" "$(cat "$FAKE/body-$1" 2>/dev/null || cat "$FAKE/created-$1")" "4 Search" | issues; }
MARK='<!-- canccu-dispatch -->'

env_new step-ticket
ms 12 "4 Search" | jq -s . > "$FAKE/ms.json"
state pkg-12-a step=12 wave=1 pkg=a "members=101 102"
state pkg-12-b step=12 wave=2 pkg=b members=103
state pkg-12-health step=12 health=1 pkg=health
lib fu_pass pkg-12-a 60 "$HA" $'- src/a.ts:1 a nit\n   - Fix: rename it\n- src/a.ts:2 another'
fu_open 900
lib fu_pass pkg-12-b 61 "$HB" '1. src/b.ts:1 a typo'
fu_open 900
lib fu_pass pkg-12-health 62 "$HC" '- src/c.ts:1 a name'
b=$(cat "$FAKE/body-900")
ok "two waves and the health pass of a step: one ticket, no comments" \
  eq "$(grep -c '^issue create' "$FAKE/gh.log") $(grep -c '^issue comment' "$FAKE/gh.log") $(grep -c '^issue edit 900 -R example-org/web --body' "$FAKE/gh.log")" "1 0 2"
ok "… three PR sections in its body, in filing order" eq "$(grep -o '^### PR #6[0-9]' <<<"$b" | paste -sd' ')" "### PR #60 ### PR #61 ### PR #62"
ok "… each heading names what the PR closes and its head" \
  eq "$(grep -cxF "### PR #61 (package b: closes #103, ${HB:0:7})" <<<"$b") $(grep -cxF "### PR #62 (the health pass of step 4 Search: closes no issue, ${HC:0:7})" <<<"$b")" "1 1"
ok "… each finding a checklist line, an item's own lines under it" \
  eq "$(grep -c '^- \[ \] ' <<<"$b") $(grep -cxF -- '- [ ] src/b.ts:1 a typo' <<<"$b") $(grep -cxF '  - Fix: rename it' <<<"$b")" "4 1 1"
ok "… the dispatcher's mark once, last" eq "$(grep -cF "$MARK" <<<"$b") $(tail -1 <<<"$b")" "1 $MARK"
ok "… recorded once, as part 1" eq "$(cat "$CANCCU_HOME/followups")" $'step-12\t900\t1'
ok "… logged per filing" eq "$(grep -c 'non-blocking finding(s) filed in #900$' "$CANCCU_HOME/dispatch.log")" 3

env_new step-ticket-part
ms 12 "4 Search" | jq -s . > "$FAKE/ms.json"
state pkg-12-a step=12 wave=1 pkg=a members=101
issue 900 "" "$(head -c 59950 /dev/zero | tr '\0' x)"$'\n\n'"$MARK" "4 Search" | issues
printf 'step-12\t900\t1\n' > "$CANCCU_HOME/followups"; echo 901 > "$FAKE/new-issues"
lib fu_pass pkg-12-a 60 "$HA" '- src/a.ts:1 a nit'
ok "a body that would pass 60000 characters: part 2 opens" \
  grep -q '^issue create -R example-org/web --title Follow-ups: step 4 Search (part 2) --milestone 4 Search --body' "$FAKE/gh.log"
ok "… with the findings, and a link to part 1" eq "$(grep -cxF -- '- [ ] src/a.ts:1 a nit' "$FAKE/created-901") $(grep -c 'part 1 is #900' "$FAKE/created-901")" "1 1"
ok "… the full one links it and gains no findings" \
  eq "$(grep -cxF 'Continued in #901.' "$FAKE/body-900") $(grep -c 'src/a.ts' "$FAKE/body-900") $(tail -1 "$FAKE/body-900")" "1 0 $MARK"
ok "… recorded as part 2" eq "$(tail -1 "$CANCCU_HOME/followups")" $'step-12\t901\t2'
fu_open 901; echo 902 > "$FAKE/new-issues"
lib fu_pass pkg-12-a 61 "$HB" '- src/a.ts:5 one more'
ok "… the next findings go to part 2" eq "$(grep -c '^issue create' "$FAKE/gh.log") $(grep -cxF -- '- [ ] src/a.ts:5 one more' "$FAKE/body-901")" "1 1"

# ---------------------------------------------------------------- changes: only the blocking ones

nbenv changes-nb changes
dispatch --once
l=$(grep -- '--name #5 ' "$FAKE/worker.log" | tail -1)
ok "a changes verdict sends the blocking findings to the fix run" grep -qF 'src/a.ts:3 off by one' <<<"$l"
ok "… not the non-blocking ones" not grep -qF 'src/b.ts:9' <<<"$l"
ok "… the fix-check checks only the blocking ones" eq "$(grep -c 'src/b.ts' "$CANCCU_HOME/reviews/50/$HA.findings.md") $(grep -c 'src/a.ts:3' "$CANCCU_HOME/reviews/50/$HA.findings.md")" "0 1"
ok "… the non-blocking ones go to the follow-up issue" grep -q 'issue create.*src/b.ts:9' "$FAKE/gh.log"

# ---------------------------------------------------------------- the report

env_new report
mkdir -p "$CANCCU_HOME/reviews/50" "$CANCCU_HOME/reviews/51" "$CANCCU_HOME/reviews/52"
printf '1. **Missing test** — src/a.ts:3 the new branch has no test\n\nNon-blocking:\n- src/b.ts:9 Comment restates the code.\n\nReview verdict: changes %s\n' "$HA" > "$CANCCU_HOME/reviews/50/$HA.md"
printf '1. src/c.ts:12 missing test: the error path\n- lib/x.sh:4: comment restates the code\n\nReview verdict: changes %s\n' "$HB" > "$CANCCU_HOME/reviews/51/$HB.md"
printf 'Non-blocking:\n- src/a.ts:8 comment restates the code\n\nReview verdict: pass %s\n' "$HC" > "$CANCCU_HOME/reviews/52/$HC.md"
echo 'not a review' > "$CANCCU_HOME/reviews/50/$HA.findings.md"
out=$(PATH="$fb:$PATH" "$root/bin/canccu-status" --findings 2>&1)
ok "canccu-status --findings: the most common finding first, with its count and PRs" grep -qx '  3× comment restates the code (#50, #51, #52)' <<<"$(sed -n 2p <<<"$out")"
ok "… then the next" grep -qx '  2× missing test (#50, #51)' <<<"$(sed -n 3p <<<"$out")"
ok "… the files cited most" grep -qx '  2× src/a.ts' <<<"$out"
ok "… the review records only (not the saved findings)" not grep -q 'not a review' <<<"$out"
env_new report-tagged
mkdir -p "$CANCCU_HOME/reviews/50" "$CANCCU_HOME/reviews/51"
printf '1. [correctness] src/a.sh:10 — the loop never ends on empty input\n- [docs] src/a.sh:11 — a stale example\n\nReview verdict: changes %s\n' "$HA" > "$CANCCU_HOME/reviews/50/$HA.md"
printf '1. [correctness] src/b.sh:4 — a missing quote splits the path\n- [docs] src/b.sh:5 — a stale heading\n\nReview verdict: changes %s\n' "$HB" > "$CANCCU_HOME/reviews/51/$HB.md"
out=$(PATH="$fb:$PATH" "$root/bin/canccu-status" --findings 2>&1)
ok "--findings: a §8 block's [class] tag is not the finding: the text is" grep -qx '  1× the loop never ends on empty input (#50)' <<<"$out"
ok "… the tag alone is never counted" not grep -q '× \[\?\(correctness\|docs\)\]\? (' <<<"$out"
env_new report-change
mkdir -p "$CANCCU_HOME/reviews/50"
printf 'Change:\n- adds the change block\n- renames a flag\n- drops a file\n\n1. [correctness] bin/canccu-status:33 — extless text\n3. [test] a.sh:10,12 — two lines text\n\nReview verdict: changes %s\n' "$HA" > "$CANCCU_HOME/reviews/50/$HA.md"
out=$(PATH="$fb:$PATH" "$root/bin/canccu-status" --findings 2>&1)
ok "--findings: the Change: lines are no findings and cite no files" not grep -qE 'adds the change block|renames a flag|drops a file' <<<"$out"
ok "… a cited file without an extension is a ref: its text is the gist, the file is counted" \
  eq "$(grep -c '1× extless text (#50)' <<<"$out") $(grep -c '1× bin/canccu-status$' <<<"$out")" "1 1"
ok "… a list of lines is removed whole: the text is the gist" grep -qF '1× two lines text (#50)' <<<"$out"
env_new report-empty
ok "… no review records: says so" grep -q 'no review records' <<<"$(PATH="$fb:$PATH" "$root/bin/canccu-status" --findings 2>&1)"

# ---------------------------------------------------------------- recurring findings (Q1, #194)

DAY=86400
# rmerged <pr> <age in days> [item...]: PR pr's acted-on review (reviews.log) lists the items (default:
# a non-blocking [correctness] in lib/a.sh), and the PR merges that many days before NOW
rmerged() {
  local pr=$1 t=$((NOW - $2 * DAY)) sha body nb=0 b=0 p=0 i; shift 2
  (( $# )) || set -- "N- [correctness] lib/a.sh:$pr — the guard is off by one"
  sha=$(printf '%040d' "$pr"); body=$'Blocking:'
  for i; do [ "${i:0:1}" = B ] && { body+=$'\n'"${i:1}"$'\n   Evidence: x gives y'; b=$((b + 1)); }; done
  body+=$'\nNon-blocking:'; for i; do [ "${i:0:1}" = N ] && { body+=$'\n'"${i:1}"; nb=$((nb + 1)); }; done
  body+=$'\nPre-existing:'; for i; do [ "${i:0:1}" = P ] && { body+=$'\n'"${i:1}"; p=$((p + 1)); }; done
  body+=$'\n'"Findings: $b blocking, $nb non-blocking, $p pre-existing"$'\n'"Review verdict: $( (( b )) && echo changes || echo pass) $sha"
  mkdir -p "$CANCCU_HOME/reviews/$pr"; printf '%s\n' "$body" > "$CANCCU_HOME/reviews/$pr/$sha.md"
  printf '%s\t%s\t%s\tfull\tpass\t0\t1\t0\t0\t-\n' "$(lib iso "$t")" "$pr" "$sha" >> "$CANCCU_HOME/reviews.log"
  CANCCU_NOW=$t mlib unit_merged "$pr" "$pr" "Issue $pr" > /dev/null
}
# mlib: lib with the after-merge part (unit_merged), which canccu-dispatch sources
mlib() { ( PATH="$fb:$PATH"; . "$root/lib/canccu-common.sh"; . "$root/lib/canccu-aftermerge.sh"; "$@" ) 2>/dev/null; }
creates() { grep -c '^issue create' "$FAKE/gh.log"; }

env_new recur-3
json open900.json '{"state": "OPEN"}'; route 'issue view 900 *' open900.json
rmerged 51 20; rmerged 52 10
ok "two merged PRs with [correctness] lib/a.sh: no issue yet" eq "$(creates)" 0
ok "… their keys are in findings.log, one line per key per PR" \
  eq "$(cut -f2- "$CANCCU_HOME/findings.log")" $'51\tcorrectness\tlib/a.sh\n52\tcorrectness\tlib/a.sh'
rmerged 53 0
ok "the third in 30 days files one issue" grep -qx 'issue create -R example-org/web --title Recurring finding: correctness in lib/a.sh .*' "$FAKE/gh.log"
ok "… once" eq "$(creates)" 1
ok "… not ready" not grep -q 'issue create.*--label' "$FAKE/gh.log"
ok "… its body lists the three PRs with their findings' lines" \
  grep -q 'issue create.*#51.*lib/a.sh:51 — the guard is off by one.*#52.*lib/a.sh:52.*#53.*lib/a.sh:53' "$FAKE/gh.log"
ok "… no Regression of: line: a recurring finding is not an escaped defect (#451)" not grep -q 'Regression of' "$FAKE/created-900"
ok "… the proposal to fix it at the source" grep -q 'issue create.*AGENTS.md.*REVIEW.md.*worker prompt.*lint.*test' "$FAKE/gh.log"
ok "… the product owner decides with LEADER=off" grep -q 'issue create.*the product owner decides' "$FAKE/gh.log"
ok "… recorded in recurring" eq "$(cat "$CANCCU_HOME/recurring")" $'correctness\tlib/a.sh\t900'
ok "… logged" grep -q 'recurring finding correctness in lib/a.sh: #900$' "$CANCCU_HOME/dispatch.log"
rmerged 54 0
ok "a fourth comments on the open issue, no new one" eq "$(creates) $(grep -c '^issue comment 900 .*PR #54.*lib/a.sh:54' "$FAKE/gh.log")" "1 1"
rmerged 54 0
ok "… a merge recorded again comments no second time" eq "$(grep -c '^issue comment 900 ' "$FAKE/gh.log")" 1
issue 900 "" | issues
out=$(cd "$E" && PATH="$fb:$PATH" "$root/bin/canccu-status" 2>&1)
ok "canccu-status lists the open recurring-finding issues on one line" \
  grep -qx 'recurring findings (a person decides): #900 correctness in lib/a.sh' <<<"$out"

env_new recur-40
json open900.json '{"state": "OPEN"}'; route 'issue view 900 *' open900.json
rmerged 51 40; rmerged 52 20; rmerged 53 0
ok "three such PRs over 40 days: no issue" eq "$(creates)" 0

env_new recur-off FINDINGS_RECUR=0
rmerged 51 2; rmerged 52 1; rmerged 53 0
ok "FINDINGS_RECUR=0: no issue" eq "$(creates)" 0
ok "… nothing counted" test ! -e "$CANCCU_HOME/findings.log"

env_new recur-keys
rmerged 51 0 "B1. [correctness] lib/b.sh:3 — wrong" "N- [style] lib/b.sh:4 — a name" "P- [security] lib/c.sh:9 — old" \
  "N- [style] lib/b.sh:8 — another name" "N- lib/d.sh:1 — no class"
ok "the keys: Blocking:, Non-blocking: and Pre-existing: items, each key once per PR, none without a class" \
  eq "$(cut -f3- "$CANCCU_HOME/findings.log")" $'correctness\tlib/b.sh\nstyle\tlib/b.sh\nsecurity\tlib/c.sh'

env_new recur-closed
json closed900.json '{"state": "CLOSED"}'; route 'issue view 900 *' closed900.json
printf 'correctness\tlib/a.sh\t900\n' > "$CANCCU_HOME/recurring"
rmerged 51 2; rmerged 52 1; rmerged 53 0
ok "a recorded issue that is closed: a new one, recorded" eq "$(creates) $(cat "$CANCCU_HOME/recurring")" $'1 correctness\tlib/a.sh\t900'

env_new recur-gh-error
echo 'fail:issue create' >> "$FAKE/routes"
rmerged 51 2; rmerged 52 1; rmerged 53 0
ok "a gh error is logged; the merge goes on" \
  eq "$(grep -c 'recurring finding correctness in lib/a.sh: creating the issue failed (gh)' "$CANCCU_HOME/dispatch.log") $(grep -c '53 merged' "$CANCCU_HOME/dispatch.log")" "1 1"

env_new recur-retry
json open900.json '{"state": "OPEN"}'; route 'issue view 900 *' open900.json
rmerged 51 20; rmerged 52 10
printf '%s\t53\tcorrectness\tlib/a.sh\n' "$((NOW - 1))" >> "$CANCCU_HOME/findings.log"
rmerged 53 0
ok "a kill between the findings.log rows and the issue: the next pass of the PR still files it" eq "$(creates)" 1
ok "… without a second row for the PR" eq "$(awk -F '\t' '$2 == 53' "$CANCCU_HOME/findings.log" | wc -l | tr -d ' ')" 1

env_new recur-mention
json open900.json '{"state": "OPEN"}'; route 'issue view 900 *' open900.json
for p in 51 52 53; do rmerged "$p" 0 "N- [correctness] lib/a.sh:$p — ping @octo about it"; done
ok "an item's text cannot mention a user in the issue" not grep -q 'issue create.*@octo' "$FAKE/gh.log"

echo "canccu-findings tests: $npass passed, $nfail failed"
(( nfail == 0 ))
