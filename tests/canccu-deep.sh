#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-deep.sh — offline tests for the end of a step beyond the health pass (#216): the
# step's deep review (STEP_DEEP_REVIEW), its polish issue, the step tag (STEP_TAG) and cadence
# rounds (CADENCE_DAYS). The step's git reads and the tags go to a real repo with a bare origin;
# the rest to the harness's fakes (tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

ms() { jq -nc --argjson n "$1" --arg t "$2" --argjson c "${3:-0}" --arg d "${4:-}" '{number: $n, title: $t, open_issues: 0, closed_issues: $c, due_on: null, description: $d}'; }
cpi() { jq -nc --argjson n "$1" --arg s "$2" --arg m "$3" --arg l "${4:-}" '{number: $n, title: "Checkpoint \($n)", state: $s, milestone: {title: $m},
  labels: ([{name: "checkpoint"}] + ($l | split(",") | map(select(. != "")) | map({name: .})))}'; }
# rg <git args...>: the real git in CLONE
rg() { GIT_AUTHOR_DATE=2030-11-05T10:00:00Z GIT_COMMITTER_DATE=2030-11-05T10:00:00Z \
         "$FAKE_REAL_GIT" -C "$E/code/web" -c user.name=octo -c user.email=octo@example.com "$@"; }
# report <blocking items...>: the deep review's report of step 4 lands on origin/main
report() {
  local f=$E/code/web/${RPATH:-docs/reports/step-4-deep-review.md} n=$# i b=""
  mkdir -p "${f%/*}"
  for ((i = 1; i <= n; i++)); do b+="$i. [correctness] src/a.ts:$i ${!i}"$'\n'"   Evidence: line $i"$'\n'; done
  { printf '## Architecture\nfine\n## Security\nfine\n## Contracts\nfine\n## Test quality\nfine\n\n'
    if (( n )); then printf 'Blocking:\n%s' "$b"; else echo 'Blocking: none'; fi
    printf 'Non-blocking: none\nPre-existing: none\nFindings: %s blocking, 0 non-blocking, 0 pre-existing\n\nReview verdict: %s %s\n' \
      "$n" "$( (( n )) && echo changes || echo pass)" "$(rg rev-parse HEAD)"; } > "$f"
  rg add -A >/dev/null; rg commit -qm "the deep review's report"; rg push -q origin HEAD:main 2>/dev/null; rg fetch -q origin
}
# denv <name> [config...]: step 4 Search (milestone 12), its work done (3 closed issues), its PRs and a
# follow-up issue recorded; checkpoint 95 open; step 5 Later (13) has a ready issue. CLONE is a
# clone of a bare origin; the git calls the steps make go there ($E/sbin/git)
denv() {
  env_new "$1" "${@:2}"
  jq -s . > "$FAKE/ms.json" < <(ms 12 "4 Search" 3 "$DESC"; ms 13 "5 Later")
  cpi 95 OPEN "4 Search" | jq -s . > "$FAKE/cps.json"
  { issue 90 epic "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
  json c90.json '{"comments": []}'; route 'issue view 90 *' c90.json; route 'api -X PATCH *' empty.json
  rm -rf "$E/code/web" "$E/origin.git"
  "$FAKE_REAL_GIT" init -q --bare -b main "$E/origin.git"; "$FAKE_REAL_GIT" clone -q "$E/origin.git" "$E/code/web" 2>/dev/null
  echo start > "$E/code/web/README.md"; rg add -A; rg commit -qm start; rg push -q origin HEAD:main 2>/dev/null; rg fetch -q origin
  mkdir -p "$CANCCU_HOME/steps" "$E/sbin"
  printf 'pkg-12-a\ta\t1\t101 103\tnormal\t50\tmerged\n104\tb\t1\t104\tlow\t51\tmerged\n' > "$CANCCU_HOME/steps/12.packages"
  printf 'step-12-wave-1\t900\nstep-11-wave-1\t800\nstep-12\t902\t1\n' > "$CANCCU_HOME/followups"
  printf '#!/usr/bin/env bash\ncase " $* " in\n  *" fetch "*|*" rev-parse "*|*" show "*|*" tag "*|*" ls-remote "*|*" push -q origin refs/tags/"*|*" check-ref-format "*)\n    printf "%%s\\n" "$*" >> "$FAKE/git.log"; exec "$FAKE_REAL_GIT" "$@" ;;\nesac\nexec "%s/git" "$@"\n' "$fb" > "$E/sbin/git"
  chmod +x "$E/sbin/git"
}
DESC=""
dpass() { PATH="$E/sbin:$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --once > "$E/out" 2>&1; }
dlib() { ( PATH="$E/sbin:$fb:$PATH"; . "$root/lib/canccu-common.sh"; "$@" ) 2>/dev/null; }
sf() { sed -n "s/^$1=//p" "$CANCCU_HOME/steps/12" | tail -1; }
dlog() { grep -cF -- "$1" "$CANCCU_HOME/dispatch.log"; }

# ---------------------------------------------------------------- the deep review starts

denv deep-start STEP_DEEP_REVIEW=1
dpass
ok "STEP_DEEP_REVIEW=1, every work issue closed → the deep review starts, not the health pass" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log")" "1 0"
ok "… step phase deep, deep running, deep_head origin/main's head" eq "$(sf phase) $(sf deep) $(sf deep_head)" "deep running $(rg rev-parse origin/main)"
ok "… logged" eq "$(dlog '#pkg-12-deep started: the deep review of step 4 Search')" 1
ok "… on its own window, fresh, on BUDGET_DEEP_REVIEW" grep -qE -- '--name deep#12 .*--fresh.* turns=150 cost=40 min=120$' "$FAKE/worker.log"
p=$(grep -- '--key pkg-12-deep' "$FAKE/worker.log")
ok "the prompt names the base (the step's PRs), the head and the issues" \
  grep -qF "from the step's merged PRs #50, #51 (read them with gh pr view <n> -R example-org/web and gh pr diff <n> -R example-org/web) up to origin/main at $(sf deep_head)" <<<"$p"
ok "… the step's issues" grep -qF "The step's issues: #101, #103, #104." <<<"$p"
ok "… its follow-up issues only, the old per-wave ones and the step's ticket (#223)" grep -qF "do not report them again): #900, #902." <<<"$p"
ok "… the report path, its sections and the verdict line" grep -qF "the sections ## Architecture, ## Security, ## Contracts and ## Test quality" <<<"$p"
ok "… no file, no commit and no PR (#431)" grep -qF "Change no file, commit nothing and open no PR" <<<"$p"
dpass
ok "the step stays current while the deep review runs: the next step does not plan" eq "$(grep -c -- '--key plan-13' "$FAKE/worker.log")" 0
ok "… and the deep review starts once" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" 1

# #278: an idle step with no checkpoint issue still gets its deep review
denv deep-no-cp STEP_DEEP_REVIEW=1
echo '[]' > "$FAKE/cps.json"
printf 'phase=idle\nstarted_at=1\nwave=0\n' > "$CANCCU_HOME/steps/12"
echo 6 > "$CANCCU_HOME/state.format"
dpass
ok "no checkpoint issue: the deep review starts, the next step does not plan (#278)" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c -- '--key plan-13' "$FAKE/worker.log") $(sf phase)" "1 0 deep"

denv deep-off
dpass
ok "STEP_DEEP_REVIEW=0: neither a deep review nor a health run (#431)" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(sf health)" "0 0 skipped"

denv deep-tag-base STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-3 HEAD; rg push -q origin refs/tags/step-3 2>/dev/null
dpass
ok "with STEP_TAG the base is the newest tag of its pattern" grep -qF "from the tag step-3 (git diff step-3..<head>) up to origin/main" "$FAKE/worker.log"
# a newer round tag (step-<n>-r<r>) and a tag with more around the number are no match of step-{n}
denv deep-tag-exact STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-3 HEAD; echo later >> "$E/code/web/README.md"; rg add -A
GIT_COMMITTER_DATE=2030-11-06T10:00:00Z "$FAKE_REAL_GIT" -C "$E/code/web" -c user.name=octo -c user.email=octo@example.com commit -qm later
rg tag step-3-r1 HEAD; rg tag xstep-4 HEAD; rg tag step-x HEAD; rg push -q origin --tags 2>/dev/null
dpass
ok "the base matches STEP_TAG exactly, {n} as digits: not a round tag or a longer name" \
  grep -qF "from the tag step-3 (git diff step-3..<head>) up to origin/main" "$FAKE/worker.log"

# parallel tracks: a later step's tag (step-5) and an older step's (step-2) are newer than step-3;
# step 4's base is the highest {n} below its own number
denv deep-tag-tracks STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-3 HEAD; echo later >> "$E/code/web/README.md"; rg add -A
GIT_COMMITTER_DATE=2030-11-06T10:00:00Z "$FAKE_REAL_GIT" -C "$E/code/web" -c user.name=octo -c user.email=octo@example.com commit -qm later
rg tag step-5 HEAD; rg tag step-2 HEAD; rg push -q origin --tags 2>/dev/null
dpass
ok "parallel tracks: the base is the highest {n} below the step's (step-3), not the newest tag" \
  grep -qF "from the tag step-3 (git diff step-3..<head>) up to origin/main" "$FAKE/worker.log"
denv deep-tag-none-below STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-7 HEAD; rg push -q origin --tags 2>/dev/null
dpass
# step-7 belongs to a later step: the base is the step's own merged PRs, from before its first merge
ok "… no tag below it: the step's merged PRs, not a later step's tag" \
  eq "$(grep -c 'from the tag step-7' "$FAKE/worker.log") $(grep -c "from the step's merged PRs #50, #51 (read them" "$FAKE/worker.log")" "0 1"

# the shipped defaults (#242): the deep review is on, at medium effort, under REVIEW_EFFORT_MAX
deff() { awk '/^=== / { h = ($0 ~ /--key pkg-12-deep/) } h && index($0, "WORKER_EFFORT=") == 1 { sub(/^[^=]*=/, ""); print }' "$FAKE/worker.envdump"; }
denv deep-default; new_defaults
dpass
ok "no project setting: a step whose work is done starts pkg-12-deep at effort medium (#242)" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(deff)" "1 medium"
denv deep-capped REVIEW_EFFORT_MAX=low; new_defaults
dpass
ok "… REVIEW_EFFORT_MAX=low caps the deep review to low" eq "$(deff)" low
denv deep-own; new_defaults; echo DEEP_REVIEW_EFFORT=high >> "$CANCCU_HOME/config"
dpass
ok "… a project's own DEEP_REVIEW_EFFORT stays" eq "$(deff)" high
denv deep-own-off; new_defaults; echo STEP_DEEP_REVIEW=0 >> "$CANCCU_HOME/config"
dpass
ok "… and its own STEP_DEEP_REVIEW=0: no deep review, no health run" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log")" "0 0"

# ---------------------------------------------------------------- only the step's range (#434)

denv deep-range STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-3 HEAD; rg push -q origin refs/tags/step-3 2>/dev/null
echo mine >> "$E/code/web/README.md"; rg commit -qam mine; mine=$(rg rev-parse HEAD)
echo later >> "$E/code/web/README.md"; rg commit -qam later; rg push -q origin HEAD:main 2>/dev/null
printf 'phase=running\nahead=12\n' > "$CANCCU_HOME/steps/13"
json m50.json "$(jq -n --arg s "$HA" '{mergeCommit: {oid: $s}, mergedAt: "2030-11-01T10:00:00Z"}')"; route 'pr view 50 *mergeCommit*' m50.json
json m51.json "$(jq -n --arg s "$mine" '{mergeCommit: {oid: $s}, mergedAt: "2030-11-02T10:00:00Z"}')"; route 'pr view 51 *mergeCommit*' m51.json
dpass
ok "#434: a later step has started past it: the deep review reads up to the step's last merge" eq "$(sf deep_head)" "$mine"
ok "… and is told the later merges are out of scope" grep -qF "The step's own PRs are #50, #51; other merges in that range are later work and out of scope." "$FAKE/worker.log"

# ---------------------------------------------------------------- the report without a PR (#431)

# reported <name> [cleanup lines] -- [blocking items...]: the deep review run ended with its report
# as its final message
reported() {
  denv "$1" STEP_DEEP_REVIEW=1; local cl=$2 i b="" n; shift 3; n=$#
  jq -s . > "$FAKE/ms.json" < <(ms 12 "4 Search" 3; ms 13 "5 Later")
  for ((i = 1; i <= n; i++)); do b+="$i. [correctness] src/a.ts:$i ${!i}"$'\n'"   Evidence: line $i"$'\n'; done
  printf 'phase=deep\ndeep=running\ndeep_head=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\nstarted_at=%s\n' "$HA" "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
  state pkg-12-deep pkg=deep step=12 deep=1 branch=pkg-12-deep risk=low phase=work started=$((NOW - 60))
  last pkg-12-deep done "$(printf '## Architecture\nfine\n## Security\nfine\n## Contracts\nfine\n## Test quality\nfine\n## Cleanup\n%s\n\n' "$cl"
    if (( n )); then printf 'Blocking:\n%s' "$b"; else echo 'Blocking: none'; fi
    printf 'Non-blocking: none\nPre-existing: none\nFindings: %s blocking, 0 non-blocking, 0 pre-existing\n\nReview verdict: %s %s\n' "$n" "$( (( n )) && echo changes || echo pass)" "$HA")"
}
creates() { grep -c '^issue create' "$FAKE/gh.log"; }

denv deep-prompt STEP_DEEP_REVIEW=1
dpass
p=$(grep -- '--key pkg-12-deep' "$FAKE/worker.log")
ok "#431: the deep prompt asks for no PR: the report is the final message" \
  grep -qF "Your final message is the report itself" <<<"$p"
ok "… and says open no PR" grep -qF "open no PR" <<<"$p"
ok "… it walks the health checklist under ## Cleanup" grep -qF "## Cleanup" <<<"$p"
ok "… with the quiet line" grep -qF "Health: nothing to do" <<<"$p"

reported deep-quiet 'Health: nothing to do' --
dpass; dpass
ok "#431: nothing blocking, nothing to clean: zero extra PRs and issues, no health run" \
  eq "$(creates) $(grep -c '^pr create' "$FAKE/gh.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(sf deep) $(sf health)" "0 0 0 merged skipped"
ok "… the report is a comment (no polish or cleanup issue: the step's follow-up issue)" eq "$(grep -c '^issue comment 902 .*## Architecture' "$FAKE/gh.log")" 1
ok "… the step goes on to its checkpoint" eq "$(sf phase)" checkpoint
ok "… the unit is finished, no needs-you" eq "$(test -e "$CANCCU_HOME/state/pkg-12-deep" && echo there) $(grep -c 'add-label needs-you.*pkg-12' "$FAKE/gh.log")" " 0"

reported deep-quiet-bullet '- health: Nothing to do.' --
dpass; dpass
ok "a \`- Health: nothing to do\` bullet is no cleanup item: no issue" eq "$(creates) $(sf phase)" "0 checkpoint"

reported deep-cleanup '- src/a.ts: a dead helper' --
dpass; dpass
ok "#431: cleanup items → one non-blocking cleanup issue in the next milestone" \
  eq "$(grep -c '^issue create -R example-org/web --title Step 4 Search: cleanup (health checklist) --milestone 5 Later --label ready --body ' "$FAKE/gh.log") $(creates)" "1 1"
ok "… listing them" grep -qF "src/a.ts: a dead helper" "$FAKE/gh.log"
ok "… no health run, no PR" eq "$(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(grep -c '^pr create' "$FAKE/gh.log")" "0 0"

reported deep-blocking '- src/a.ts: a dead helper' -- 'the cache is never cleared'
dpass
ok "#431: blocking items → polish and cleanup issues in the step's milestone" \
  eq "$(grep -c -- '--title Step 4 Search: polish (deep review) --milestone 4 Search ' "$FAKE/gh.log") $(grep -c -- '--title Step 4 Search: cleanup (health checklist) --milestone 4 Search ' "$FAKE/gh.log")" "1 1"
ok "… the first fix PR commits the report" grep -qF "docs/reports/step-4-deep-review.md" "$FAKE/gh.log"
ok "… the report is a comment on the polish issue" eq "$(grep -c '^issue comment 900 .*## Architecture' "$FAKE/gh.log")" 1
ok "… step fields" eq "$(sf deep) $(sf polish) $(sf phase)" "merged 900 idle"

reported deep-noverdict 'Health: nothing to do' --
last pkg-12-deep done "I looked around."
dpass
ok "#431: a final message without the verdict line → needs-you" eq "$(st pkg-12-deep phase) $(sf deep)" "needs-you running"

# ---------------------------------------------------------------- its PR merged: polish or health

# merged <name> [blocking items...]: the deep review's PR 60 merged with that report
merged() {
  denv "$1" STEP_DEEP_REVIEW=1; shift
  report "$@"
  printf 'phase=deep\ndeep=running\ndeep_head=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\nstarted_at=%s\n' "$(rg rev-parse HEAD)" "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
  state pkg-12-deep pkg=deep step=12 deep=1 branch=pkg-12-deep risk=low phase=merging pr=60 merge_sha=$HA how=auto
  json pv60.json '{"state": "MERGED", "title": "Step 4 Search: deep review", "body": "Package: deep-review"}'; route 'pr view 60 *' pv60.json
}
merged deep-polish 'the cache is never cleared' 'the search index skips deleted items'
dpass
ok "a merged report with 2 blocking items → one polish issue, ready, in the milestone" \
  eq "$(grep -c '^issue create -R example-org/web --title Step 4 Search: polish (deep review) --milestone 4 Search --label ready --body ' "$FAKE/gh.log")" 1
ok "… it lists the items, the report and the PR" grep -qF 'PR #60, `docs/reports/step-4-deep-review.md`) left 2 blocking finding(s)' "$FAKE/gh.log"
ok "… no PR named: no Regression of line" not grep -q 'Regression of' "$FAKE/created-900"
ok "… step fields and phase idle" eq "$(sf deep) $(sf polish) $(sf deep_blocking) $(sf phase)" "merged 900 2 idle"
ok "… logged" eq "$(dlog 'step 4 Search: the deep review found 2 blocking finding(s); polish issue #900 filed')" 1
ok "… one feed line of kind polish, class info, linking the issue (#39)" \
  eq "$(awk -F '\t' '$5 == "polish" { print $3, $4, $8 }' "$CANCCU_HOME/events")" "- info https://github.com/example-org/web/issues/900"
ok "… the deep unit is finished" test ! -e "$CANCCU_HOME/state/pkg-12-deep"
{ issue 90 epic "" "4 Search"; issue 900 ready "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
dpass
ok "while the polish issue is open: the planner plans it, no health pass" \
  eq "$(grep -c -- '--key plan-12' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(grep -c -- '--key plan-13' "$FAKE/worker.log")" "1 0 0"
rm -f "$WORKERS_DIR/web-plan-12.lock" "$CANCCU_HOME/state/plan-12"; sed -i '/^planner_started=/d; s/^phase=.*/phase=idle/' "$CANCCU_HOME/steps/12"
{ issue 90 epic "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
jq -s . > "$FAKE/ms.json" < <(ms 12 "4 Search" 4; ms 13 "5 Later")
dpass
ok "the polish issue closed → no health run, no second deep review" \
  eq "$(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(sf health) $(sf phase)" "0 0 skipped health"

# #239: the polish wave is over (phase idle) while its PR merges, and the step has no checkpoint
# issue: once the PR closes the polish issue, the step stays current for its health pass
merged deep-polish-reg 'the cache is never cleared (Regression of: #44)' 'the index skips deleted items'
dpass
ok "a blocking item that names its PR: the polish issue carries the line the review brake counts (#432)" \
  grep -qxF 'Regression of: #44' "$FAKE/created-900"
merged deep-polish-nocp 'the cache is never cleared'
echo LOOKAHEAD_WAVES=0 >> "$CANCCU_HOME/config"   # with look-ahead step 5 may start beside it (canccu-lookahead.sh)
echo '[]' > "$FAKE/cps.json"
dpass
{ issue 90 epic "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
jq -s . > "$FAKE/ms.json" < <(ms 12 "4 Search" 4; ms 13 "5 Later")
sed -i 's/^phase=.*/phase=idle/' "$CANCCU_HOME/steps/12"; printf 'wave=11\n' >> "$CANCCU_HOME/steps/12"
dpass
ok "#239: the polish merged, no checkpoint issue → the step stays current; the next step waits" \
  eq "$(sf health) $(grep -c -- '--key plan-13' "$FAKE/worker.log") $(dlog 'step 5 Later is current')" "skipped 0 0"
dpass; dpass
ok "… then the step is done (no checkpoint pause), and only then the next step plans" \
  eq "$(sf phase) $(grep -c -- '--key plan-13' "$FAKE/worker.log")" "done 1"

# … with a checkpoint issue open: the checkpoint pause, the next step waits
merged deep-polish-cp 'the cache is never cleared'
dpass
{ issue 90 epic "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
jq -s . > "$FAKE/ms.json" < <(ms 12 "4 Search" 4; ms 13 "5 Later")
sed -i 's/^phase=.*/phase=idle/' "$CANCCU_HOME/steps/12"
dpass; dpass; dpass
ok "#239: … with a checkpoint open: the checkpoint pause; the next step waits" \
  eq "$(sf phase) $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(grep -c -- '--key plan-13' "$FAKE/worker.log")" "checkpoint 0 0"

# the first polish create fails: the retry files it from deep_tick, and the same pass's stale
# snapshot (no open work) must not start the health pass with the polish issue open
merged deep-polish-retry 'the cache is never cleared'
echo 'fail:issue create' >> "$FAKE/routes"
dpass
ok "the polish create fails → read again next pass, no health pass" \
  eq "$(sf deep) $(sf phase) $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log")" "read deep 0"
sed -i '/^fail:issue create$/d' "$FAKE/routes"
dpass
ok "… the retry files it; the same pass starts no health pass" \
  eq "$(sf deep) $(sf polish) $(sf phase) $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log")" "merged 900 idle 0"

# #372 (S6): a create that errored after GitHub took it: the next pass finds the issue by its
# title before creating, and files no second one
merged deep-polish-twice 'the cache is never cleared'
echo 'fail:issue create' >> "$FAKE/routes"
dpass
sed -i '/^fail:issue create$/d' "$FAKE/routes"
json polish.json '[{"number": 901, "title": "Step 4 Search: polish (deep review)"}]'
route 'issue list -R example-org/web -s open -L 20 --search *' polish.json
n=$(grep -c '^issue create' "$FAKE/gh.log")
dpass
ok "#372: a polish issue polish_lookup finds is used, not created again" \
  eq "$(( $(grep -c '^issue create' "$FAKE/gh.log") - n )) $(sf polish) $(sf deep) $(sf phase)" "0 901 merged idle"

# the create prints no link: the issue is looked up by its title; not found either: logged
merged deep-polish-nourl 'the cache is never cleared'
echo 'nourl:issue create' >> "$FAKE/routes"
json polish.json '[{"number": 901, "title": "Step 4 Search: polish (deep review)"}, {"number": 77, "title": "Step 4 Search: polish (deep review) notes"}]'
route 'issue list -R example-org/web -s open -L 20 --search *' polish.json
dpass
ok "no link from the create → the polish issue found by its title" \
  eq "$(sf polish) $(dlog 'step 4 Search: the deep review found 1 blocking finding(s); polish issue #901 filed')" "901 1"
merged deep-polish-lost 'the cache is never cleared'
echo 'nourl:issue create' >> "$FAKE/routes"
json polish.json '[]'; route 'issue list -R example-org/web -s open -L 20 --search *' polish.json
dpass
ok "… not found either → logged, the polish field empty" \
  eq "$(sf polish)|$(dlog "step 4 Search: the polish issue was filed but gh printed no link and the title finds no open issue; the summary names none")" "|1"

merged deep-clean
dpass
ok "a report with nothing blocking → no issue, the checkpoint follows" \
  eq "$(grep -c 'issue create' "$FAKE/gh.log") $(sf deep) $(sf health) $(dlog 'step 4 Search: the deep review found nothing blocking; the checkpoint follows')" "0 merged skipped 1"
dpass
ok "… no health run" eq "$(grep -c -- '--key pkg-12-health' "$FAKE/worker.log")" 0

merged deep-noreport
git -C "$E/code/web" rm -q -r docs; rg commit -qm gone; rg push -q origin HEAD:main 2>/dev/null
dpass; dpass
ok "a merged PR without the report on main: one warning, read again each pass" \
  eq "$(dlog 'the deep review'"'"'s report docs/reports/step-4-deep-review.md is not on origin/main; read again next pass') $(sf deep) $(sf phase)" "1 read deep"

denv deep-closed STEP_DEEP_REVIEW=1
printf 'phase=deep\ndeep=running\ndeep_head=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$HA" > "$CANCCU_HOME/steps/12"
state pkg-12-deep pkg=deep step=12 deep=1 branch=pkg-12-deep risk=low phase=needs-you pr=60
json pv60.json '{"state": "CLOSED", "title": "x", "body": ""}'; route 'pr view 60 *' pv60.json
dpass; dpass
ok "its PR closed without merging → deep closed, logged, the checkpoint follows" \
  eq "$(sf deep) $(sf health) $(dlog '#pkg-12-deep: PR #60 was closed without merging; the checkpoint follows')" "closed skipped 1"
dpass
ok "… no health run" eq "$(grep -c -- '--key pkg-12-health' "$FAKE/worker.log")" 0

# ---------------------------------------------------------------- the checkpoint summary

denv deep-summary STEP_DEEP_REVIEW=1
printf 'phase=health\ndeep=merged\ndeep_pr=60\ndeep_blocking=2\npolish=900\ntitle=4 Search\n' > "$CANCCU_HOME/steps/12"
ok "checkpoint_summary names the deep review with STEP_DEEP_REVIEW=1" \
  grep -qxF '**Deep review:** PR #60, 2 blocking (polish #900)' <<<"$(dlib eval 'fetch_steps; checkpoint_summary 12')"
ok "… not without it" not grep -q 'Deep review' <<<"$(dlib eval 'fetch_steps; STEP_DEEP_REVIEW=0; checkpoint_summary 12')"
printf 'phase=health\nhealth=skipped\ntitle=4 Search\n' > "$CANCCU_HOME/steps/12"
ok "STEP_DEEP_REVIEW=0: the health line says the checklist was not walked" \
  grep -qxF '**Health pass:** health checklist not walked (STEP_DEEP_REVIEW=0)' <<<"$(dlib eval 'fetch_steps; STEP_DEEP_REVIEW=0; checkpoint_summary 12')"
ok "… with STEP_DEEP_REVIEW=1 it is nothing to do" \
  grep -qxF '**Health pass:** nothing to do' <<<"$(dlib eval 'fetch_steps; STEP_DEEP_REVIEW=1; checkpoint_summary 12')"


# ---------------------------------------------------------------- the step tag

# tagenv <name> [config...]: step 4 Search waits at checkpoint 95, which octo labelled checkpoint-ok
tagenv() {
  denv "$@"
  cpi 95 OPEN "4 Search" checkpoint-ok | jq -s . > "$FAKE/cps.json"
  printf 'phase=checkpoint\nhealth=merged\ncheckpoint_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$NOW" > "$CANCCU_HOME/steps/12"
  json ev95.json "$(jq -n --arg t 2030-11-05T13:00:00Z '[{event: "labeled", label: {name: "checkpoint-ok"}, actor: {login: "octo"}, created_at: $t}]')"
  route 'api --paginate repos/example-org/web/issues/95/events' ev95.json
}
tagenv tag-new "STEP_TAG='step-{n}'"
dpass
h1=$(rg rev-parse origin/main)
ok "checkpoint-ok with STEP_TAG='step-{n}' → step-4 on origin, at origin/main" eq "$(git -C "$E/origin.git" rev-parse step-4 2>/dev/null) $(sf phase)" "$h1 done"
ok "… logged" eq "$(dlog "step 4 Search: tagged step-4 at ${h1:0:7}")" 1
ok "… one tag and one push" eq "$(grep -c ' tag step-4 ' "$FAKE/git.log") $(grep -c 'push -q origin refs/tags/step-4' "$FAKE/git.log")" "1 1"
echo more >> "$E/code/web/README.md"; rg commit -qam more; rg push -q origin HEAD:main 2>/dev/null
rg tag -d step-4 >/dev/null
printf 'phase=checkpoint\nhealth=merged\ncheckpoint_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$NOW" > "$CANCCU_HOME/steps/12"
dpass
ok "a second time, the tag on origin → not moved" eq "$(git -C "$E/origin.git" rev-parse step-4) $(dlog 'step 4 Search: tag step-4 exists already; not moved')" "$h1 1"
tagenv tag-none
dpass
ok "empty STEP_TAG → no git tag call, the step done" eq "$(cat "$FAKE/git.log" 2>/dev/null | grep -c " tag ") $(sf phase)" "0 done"
tagenv tag-bad "STEP_TAG='bad..{n}'"
dpass
ok "STEP_TAG='bad..{n}' → no tag, one warning" \
  eq "$(grep -c ' tag bad' "$FAKE/git.log") $(dlog 'STEP_TAG gives bad..4, which is no valid tag name: no step tag')" "0 1"
tagenv tag-non "STEP_TAG='release'"
dpass
ok "STEP_TAG without {n} → no tag, one warning" eq "$(cat "$FAKE/git.log" 2>/dev/null | grep -c " tag release") $(dlog 'STEP_TAG (release) has no {n}: no step tag')" "0 1"

# a tagged done step with open not-ready work asks origin for its tag once; a tag seen is remembered
denv tag-seen STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-4; rg push -q origin refs/tags/step-4 2>/dev/null
cpi 95 CLOSED "4 Search" | jq -s . > "$FAKE/cps.json"
{ issue 90 epic "" "4 Search"; issue 105 "" "" "4 Search"; } | issues
printf 'phase=done\nhealth=merged\ndeep=merged\ndone_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$((NOW - 60))" > "$CANCCU_HOME/steps/12"
: > "$FAKE/git.log"
dpass; dpass; dpass
ok "a tagged done step with open not-ready work: one ls-remote in three passes" eq "$(grep -c 'ls-remote' "$FAKE/git.log")" 1
ok "… the tag seen is kept in the step's state" eq "$(sf tagged)" 1

# ---------------------------------------------------------------- cadence rounds (#216 D8)

# cenv <name> <days since the step started> [config...]: step 4 Search, marked `Cadence: on`, runs
# wave 1: package a (#101) works, package b (#104) waits for a slot; checkpoint 95 is open
cenv() {
  DESC=$'Search across all items.\nCadence: on' denv "$1" CADENCE_DAYS=14 STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'" "${@:3}"
  { issue 90 epic "" "4 Search"; issue 101 in-progress "" "4 Search"; issue 104 ready "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
  printf '%s\n' '{"schema":1,"step":12,"wave":1,"packages":[{"name":"a","issues":[101],"risk":"normal","risk_reason":"x","areas":[],"depends_on":[]},{"name":"b","issues":[104],"risk":"low","risk_reason":"y","areas":[],"depends_on":[]}]}' > "$CANCCU_HOME/steps/12.plan-1.json"
  printf 'phase=running\nwave=1\nplan=%s\nstarted_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$CANCCU_HOME/steps/12.plan-1.json" "$((NOW - $2 * 86400))" > "$CANCCU_HOME/steps/12"
  : > "$CANCCU_HOME/steps/12.packages"
  state pkg-12-a pkg=a step=12 wave=1 members=101 branch=pkg-12-a risk=normal phase=work; live_lock pkg-12-a
}
cenv cadence-13 13
dpass
ok "a Cadence: on step, 13 days in: no round" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(dlog 'cadence round')" "0 0"
cenv cadence 14
dpass
ok "14 days in: round 1 starts" eq "$(dlog 'step 4 Search: cadence round 1 starts (every 14 days)') $(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" "1 1"
ok "… its deep review reads from the step's PRs, the step stays running" \
  eq "$(grep -c "from the step's merged PRs (read them" "$FAKE/worker.log") $(sf phase) $(sf round) $(sf round_phase)" "1 running 1 deep"
ok "… the wave goes on: package b starts" grep -q -- '--name #104 ' "$FAKE/worker.log"
ok "… the round's own branch, and a prompt of its round" \
  eq "$(st pkg-12-deep branch) $(grep -c -- '--key pkg-12-deep.*This is cadence round 1' "$FAKE/worker.log")" "pkg-12-deep-r1 1"
ok "… its prompt: the step's work goes on, only merged work is reviewed, open issues are no finding" \
  eq "$(grep -- '--key pkg-12-deep' "$FAKE/worker.log" | grep -c 'Every issue of the step is closed') $(grep -- '--key pkg-12-deep' "$FAKE/worker.log" | grep -cF 'This is cadence round 1: the step'"'"'s work goes on. Review only the work merged so far; do not report open issues or work not merged yet as missing.')" "0 1"
# the round's run stops with no PR and is resumed fresh: the whole task again, still the round's
cp "$CANCCU_HOME/state/pkg-12-deep" "$E/deep-state"; cp "$FAKE/worker.log" "$E/deep-wlog"; rm -f "$WORKERS_DIR/web-pkg-12-deep.lock"; : > "$FAKE/worker.log"
( PATH="$E/sbin:$fb:$PATH"; CANCCU_WORKER="$fb/worker"; . "$root/lib/canccu-common.sh"; st_set pkg-12-deep no_pr=1; resume pkg-12-deep "Go on." ) >/dev/null 2>&1
ok "… a fresh resume of the round keeps its round" \
  eq "$(grep -c -- '--fresh --key pkg-12-deep .*This is cadence round 1' "$FAKE/worker.log")" 1
cp "$E/deep-state" "$CANCCU_HOME/state/pkg-12-deep"; cp "$E/deep-wlog" "$FAKE/worker.log"; live_lock pkg-12-deep
h1=$(sf round_head)
# its report is merged with nothing blocking: the summary goes on the open checkpoint
RPATH=docs/reports/step-4-r1-deep-review.md report
rm -f "$WORKERS_DIR/web-pkg-12-deep.lock"; sed -i 's/^phase=.*/phase=merging/' "$CANCCU_HOME/state/pkg-12-deep"; echo pr=60 >> "$CANCCU_HOME/state/pkg-12-deep"
json pv60.json '{"state": "MERGED", "title": "Step 4 Search: deep review", "body": "Package: deep-review"}'; route 'pr view 60 *' pv60.json
touch "$FAKE/comment-urls"
dpass; dpass
ok "the round's report, nothing blocking → summary on the checkpoint, needs-you" \
  eq "$(grep -c '^issue edit 95 -R example-org/web --add-label needs-you' "$FAKE/gh.log") $(grep -c '^issue comment 95 .*Cadence round 1.* of step 4 Search' "$FAKE/gh.log") $(sf round_phase)" "1 1 checkpoint"
ok "… a checkpoint line in the feed" grep -qP '\tpo\task\tcheckpoint\t.*cadence round 1: checkpoint #95 waits for accepted$' "$CANCCU_HOME/events"
ok "… no health pass, the step still running" eq "$(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(sf phase)" "0 running"
cpi 95 OPEN "4 Search" checkpoint-ok,needs-you | jq -s . > "$FAKE/cps.json"
json ev95.json "$(jq -n --arg t 2030-11-05T13:00:00Z '[{event: "labeled", label: {name: "checkpoint-ok"}, actor: {login: "octo"}, created_at: $t}]')"
route 'api --paginate repos/example-org/web/issues/95/events' ev95.json
dpass
ok "checkpoint-ok by octo ends the round: label and needs-you go, the checkpoint stays open" \
  eq "$(grep -c '^issue edit 95 -R example-org/web --remove-label accepted --remove-label needs-you' "$FAKE/gh.log") $(grep -c '^issue close 95' "$FAKE/gh.log")" "1 0"
ok "… the comment, the log, cadence_at" \
  eq "$(grep -c '^issue comment 95 -R example-org/web --body Cadence round 1 OK.' "$FAKE/gh.log") $(dlog 'step 4 Search: cadence round 1 OK') $(sf cadence_at) [$(sf round_phase)]" "1 1 $NOW []"
ok "… tagged step-4-r1" eq "$(git -C "$E/origin.git" rev-parse step-4-r1 2>/dev/null)" "$(rg rev-parse origin/main)"
cpi 95 OPEN "4 Search" | jq -s . > "$FAKE/cps.json"
CANCCU_NOW=$((NOW + 13 * 86400)) dpass
ok "13 days after the round: no round" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" 1
CANCCU_NOW=$((NOW + 14 * 86400)) dpass
ok "14 days after: round 2, from round 1's head" \
  eq "$(dlog 'cadence round 2 starts') $(grep -c "from the head $h1 of an earlier cadence round (git diff $h1..<head>)" "$FAKE/worker.log")" "1 1"
ok "… on a branch of its own" \
  eq "$(st pkg-12-deep branch) $(grep -c 'This is cadence round 2' "$FAKE/worker.log")" "pkg-12-deep-r2 1"

cenv cadence-nocp 20
cpi 95 CLOSED "4 Search" | jq -s . > "$FAKE/cps.json"
dpass; dpass
ok "a round due with no open checkpoint: skipped, one warning, cadence_at kept" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(dlog 'cadence round 1 is due, but the step has no open checkpoint; skipped until one is open') [$(sf cadence_at)]" "0 1 []"
cenv cadence-nodeep 14 STEP_DEEP_REVIEW=0
touch "$FAKE/comment-urls"
dpass
ok "without STEP_DEEP_REVIEW a round is its checkpoint only" \
  eq "$(dlog 'cadence round 1 starts') $(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c '^issue comment 95 .*Cadence round 1.* of step 4 Search' "$FAKE/gh.log") $(grep -c 'Deep review:' "$FAKE/gh.log") $(sf round_phase)" "1 0 1 0 checkpoint"
cenv cadence-off 30 CADENCE_DAYS=0
dpass
ok "CADENCE_DAYS=0: a normal step, no round" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(dlog 'cadence')" "0 0"

# a round whose deep-review PR closed unmerged: its summary says so, not "blocking (none)"
cenv cadence-closed 14
printf 'round=1\nround_phase=checkpoint\nround_pr=60\nround_blocking=\nround_polish=\n' >> "$CANCCU_HOME/steps/12"
s=$(dlib eval 'fetch_steps; round_summary 12')
ok "a round whose deep review's PR closed unmerged: the summary says closed without merging" \
  eq "$(grep -cxF '**Deep review:** PR #60, closed without merging' <<<"$s") $(grep -c 'blocking' <<<"$s")" "1 0"

# CADENCE_DAYS set to 0 while a round waits at its checkpoint, the work closed: checkpoint-ok
# still ends the round, and the step's end (its deep review) follows
DESC=$'Search across all items.\nCadence: on' denv cadence-off-mid CADENCE_DAYS=0 STEP_DEEP_REVIEW=1
printf 'phase=idle\nwave=1\nstarted_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\nround=1\nround_phase=checkpoint\nround_cp=95\nround_cp_at=%s\n' \
  "$((NOW - 20 * 86400))" "$((NOW - 3600))" > "$CANCCU_HOME/steps/12"
cpi 95 OPEN "4 Search" checkpoint-ok,needs-you | jq -s . > "$FAKE/cps.json"
json ev95.json "$(jq -n --arg t 2030-11-05T11:30:00Z '[{event: "labeled", label: {name: "checkpoint-ok"}, actor: {login: "octo"}, created_at: $t}]')"
route 'api --paginate repos/example-org/web/issues/95/events' ev95.json
dpass
ok "CADENCE_DAYS=0 during a round: checkpoint-ok still ends it" \
  eq "$(dlog 'step 4 Search: cadence round 1 OK') [$(sf round_phase)]" "1 []"
dpass
ok "… and once the work is closed the step's end follows: its deep review starts" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(sf deep)" "1 running"

# the step's deep units share one worktree: a round whose PR closed unmerged left it on its branch,
# with its report; the next deep review starts from a fresh one (removed, with that branch)
cenv cadence-wt 14
wt=$WORKERS_DIR/worktrees/web/pkg-12-deep
mkdir -p "$wt/docs/reports"; echo "gitdir: x" > "$wt/.git"; echo old > "$wt/docs/reports/step-4-r1-deep-review.md"
echo pkg-12-deep-r1 > "$FAKE/branch"
dpass; rm -f "$FAKE/branch"
ok "a deep review starts on the shared worktree a closed round left: removed first, with its branch" \
  eq "$(grep -cE "worktree remove --force $wt\$" "$FAKE/git.log") $(grep -cx -- "-C $E/code/web branch -D pkg-12-deep-r1" "$FAKE/git.log") $(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" "1 1 1"
cenv cadence-nowt 14
dpass
ok "… none there: nothing removed" eq "$(grep -c 'worktree remove' "$FAKE/git.log") $(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" "0 1"

# a round waiting at its checkpoint whose checkpoint is gone (label removed, issue transferred or
# deleted): the round ends as a close ends it, else health_due would wait on it for good
cenv cadence-cp-gone 20
printf 'round=1\nround_phase=checkpoint\nround_cp=95\nround_cp_at=%s\ncadence_at=%s\n' "$((NOW - 3600))" "$((NOW - 3 * 86400))" >> "$CANCCU_HOME/steps/12"
echo '[]' > "$FAKE/cps.json"
dpass
ok "a round whose checkpoint is gone ends: round_phase and round_cp_at cleared, cadence_at set" \
  eq "[$(sf round_phase)] [$(sf round_cp_at)] $(sf cadence_at)" "[] [] $NOW"
ok "… one warning; no OK comment, log or round tag" \
  eq "$(dlog "step 4 Search: cadence round 1's checkpoint #95 is gone; the round ends") $(grep -c 'Cadence round 1 OK' "$FAKE/gh.log") $(dlog 'cadence round 1 OK') $(grep -c 'step-4-r1' "$FAKE/git.log")" "1 0 0 0"
dpass
ok "… once: the next pass warns no more" eq "$(dlog "cadence round 1's checkpoint #95 is gone")" 1

# the next round's base: round_from is the head of the last round whose report merged; a round
# whose PR closed unmerged leaves it alone and a fresh base is computed
cenv cadence-base-closed 30
printf 'pkg-12-a\ta\t1\t101\tnormal\t50\tmerged\n' > "$CANCCU_HOME/steps/12.packages"
printf 'round=1\nround_head=%s\nround_pr=60\nround_blocking=\ncadence_at=%s\n' "$(printf 'a%.0s' {1..40})" "$((NOW - 14 * 86400))" >> "$CANCCU_HOME/steps/12"
dpass
ok "after a round whose PR closed unmerged: round 2 reads from the step's base, not round 1's head" \
  eq "$(dlog 'cadence round 2 starts') $(grep -c "from the step's merged PRs #50 (read them" "$FAKE/worker.log") $(grep -c 'of an earlier cadence round' "$FAKE/worker.log")" "1 1 0"
# round 2's PR closes unmerged too; PR #51 merged meanwhile: round 3's base is computed fresh and names it
sed -i 's/^round_phase=.*/round_phase=/; s/^round_blocking=.*/round_blocking=/' "$CANCCU_HOME/steps/12"
echo "cadence_at=$((NOW - 14 * 86400))" >> "$CANCCU_HOME/steps/12"
printf 'pkg-12-a\ta\t1\t101\tnormal\t50\tmerged\n104\tb\t1\t104\tlow\t51\tmerged\n' > "$CANCCU_HOME/steps/12.packages"
st_clear() { rm -f "$CANCCU_HOME/state/pkg-12-deep" "$WORKERS_DIR/web-pkg-12-deep.lock"; }
st_clear; : > "$FAKE/worker.log"
dpass
ok "two closed rounds: a PR merged between them is in round 3's prompt" \
  eq "$(dlog 'cadence round 3 starts') $(grep -c "from the step's merged PRs #50, #51 (read them" "$FAKE/worker.log")" "1 1"
h3=$(sf round_head)
# round 3's report merges (deep_read stores round_from): round 4 reads from its head
sed -i 's/^round_phase=.*/round_phase=/; s/^round_blocking=.*/round_blocking=0/' "$CANCCU_HOME/steps/12"
echo "round_from=$h3" >> "$CANCCU_HOME/steps/12"
echo "cadence_at=$((NOW - 14 * 86400))" >> "$CANCCU_HOME/steps/12"
st_clear; : > "$FAKE/worker.log"
dpass
ok "after a round whose report merged: round 4 reads from its head" \
  eq "$(dlog 'cadence round 4 starts') $(grep -c "from the head $h3 of an earlier cadence round (git diff $h3..<head>)" "$FAKE/worker.log")" "1 1"
sed -i 's/^round_phase=.*/round_phase=/; s/^round_blocking=.*/round_blocking=/' "$CANCCU_HOME/steps/12"
echo "cadence_at=$((NOW - 14 * 86400))" >> "$CANCCU_HOME/steps/12"
st_clear; : > "$FAKE/worker.log"
dpass
ok "… round 4's PR closed unmerged: round 5 still reads from round_from" \
  eq "$(dlog 'cadence round 5 starts') $(grep -c "from the head $h3 of an earlier cadence round" "$FAKE/worker.log")" "1 1"
# deep_read on a merged report sets round_from to the round's head
cenv cadence-from 14
printf 'round=1\nround_phase=read\nround_head=%s\nround_pr=60\n' "$(printf 'b%.0s' {1..40})" >> "$CANCCU_HOME/steps/12"
RPATH=docs/reports/step-4-r1-deep-review.md report
dpass
ok "deep_read of a round's merged report sets round_from to the round's head" eq "$(sf round_from)" "$(printf 'b%.0s' {1..40})"

# ---------------------------------------------------------------- the weekly drain and the upgrade (#277)

# a deep review is new work: under the weekly drain it does not start (the health pass already waits)
denv deep-drain STEP_DEEP_REVIEW=1
d="$CANCCU_ROOT/projects/web/workers"; mkdir -p "$d"
jq -n --argjson at "$((NOW - 60))" --argjson r "$((NOW + 3600))" \
  '{at: $at, info: {status: "allowed", unifiedWindows: {five_hour: {utilization: 0.1, resetsAt: $r}, seven_day: {utilization: 0.92, resetsAt: ($r + 86400)}}}}' > "$d/usage.json"
dpass
ok "weekly usage 92%: the step's deep review does not start (#277)" \
  eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(sf deep)" "0 0 "
rm -f "$d/usage.json"
dpass
ok "… the drain over: it starts on the next pass" eq "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log")" 1

# the migration to format 5 only marks (pre5=1) a step that was idle or health-due with no deep
# review or health pass and no unit of its own; running, tracked and round steps stay unmarked
denv fmt5
sstate() { dlib step_set "$@"; }
sstate 12 phase=idle wave=1 title="4 Search"
sstate 13 phase=health-due title="5 Later"
sstate 14 phase=running wave=1
sstate 15 phase=idle health=merged
sstate 16 phase=idle round_phase=deep
sstate 17 phase=idle
dlib _st_put pkg-17-a step=17 phase=work
ok "state_migrate_5 says what it did" \
  eq "$(dlib state_migrate_5)" "2 step(s) that may be finished marked (pre5); their end passes are decided from their issues"
ok "… an idle and a health-due step are marked, and keep their fields" \
  eq "$(dlib step_get 12 pre5)$(dlib step_get 13 pre5) [$(dlib step_get 12 deep)$(dlib step_get 13 health)]" "11 []"
ok "… running, with a health pass, in a round, with a unit of its own: not marked" \
  eq "[$(for m in 14 15 16 17; do dlib step_get "$m" pre5; done)]" "[]"

# step_tick decides on the step's issues (#277): finished steps go on to their checkpoint or end
# without a deep review or health pass, and the next step then starts
pre5env() { # <name> <phase> <checkpoint 0|1>
  denv "$1" STEP_DEEP_REVIEW=1
  (( $3 )) || echo '[]' > "$FAKE/cps.json"
  printf 'phase=%s\npre5=1\nwave=1\ntitle=4 Search\nepic=90\n' "$2" > "$CANCCU_HOME/steps/12"
}
runs() { echo "$(grep -c -- '--key pkg-12-deep' "$FAKE/worker.log") $(grep -c -- '--key pkg-12-health' "$FAKE/worker.log") $(grep -c -- '--key plan-13' "$FAKE/worker.log")"; }
for ph in idle health-due; do
  pre5env "pre5-$ph-cp" "$ph" 1
  dpass
  ok "#277: $ph, work done, checkpoint open: no run, the summary is posted, the next step waits" \
    eq "$(sf phase) $(sf deep) $(sf health) [$(sf pre5)] $(runs)" "checkpoint skipped skipped [] 0 0 0"
  cpi 95 CLOSED "4 Search" | jq -s . > "$FAKE/cps.json"
  dpass; dpass
  ok "#277: … the checkpoint closed: the step is done and step 5 starts ($ph)" eq "$(sf phase) $(runs)" "done 0 0 1"
  pre5env "pre5-$ph-nocp" "$ph" 0
  dpass; dpass
  ok "#277: $ph, work done, no checkpoint: the step is done without runs and step 5 starts" eq "$(sf phase) $(runs)" "done 0 0 1"
done
# open work: not finished; the marker goes and the deep review comes after the work
pre5env pre5-open idle 1
{ issue 90 epic "" "4 Search"; issue 44 ready "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
dpass
ok "#277: a step with open work loses the marker and is not marked skipped" eq "[$(sf pre5)] [$(sf deep)] [$(sf health)]" "[] [] []"
{ issue 90 epic "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
sed -i 's/^phase=.*/phase=idle/' "$CANCCU_HOME/steps/12"
dpass
ok "#277: … its work closed later, the deep review starts" eq "$(sf phase) $(runs)" "deep 1 0 0"

# #307: a step finished before 0.3, at format 3, its spend over STEP_BUDGET, no checkpoint issue:
# the upgrade ends it without a budget ask on its epic
oldenv() {
  denv "$1" STEP_BUDGET=10
  echo '[]' > "$FAKE/cps.json"
  printf 'phase=idle\nstarted_at=1\nwave=1\ntitle=4 Search\nepic=90\n' > "$CANCCU_HOME/steps/12"
  echo run-12-a > "$CANCCU_HOME/steps/12.keys"
  mkdir -p "$WORKERS_DIR"; printf '%s\tweb\trun-12-a\t25.00\tbuild\n' "$((NOW - 600))" > "$WORKERS_DIR/spend.log"
  echo 3 > "$CANCCU_HOME/state.format"
}
oldenv old-over
dpass
ok "#307: an ended step over STEP_BUDGET: done, no budget hold" eq "$(sf phase) [$(sf budget_ny)]" "done []"
ok "… no needs-you and no comment on its epic" eq "$(grep -cE 'issue (edit 90 .*needs-you|comment 90)' "$FAKE/gh.log")" 0
ok "… no hold-budget-12 feed item" eq "$(cat "$CANCCU_HOME/feed.open" 2>/dev/null | grep -c hold-budget-12)" 0
oldenv old-over-open
{ issue 90 epic "" "4 Search"; issue 44 ready "" "4 Search"; issue 41 ready "" "5 Later"; } | issues
dpass
ok "#307: the same step with open work: the budget hold opens" \
  eq "$(sf budget_ny) $(grep -cE 'issue edit 90 .*needs-you' "$FAKE/gh.log") $(grep -c hold-budget-12 "$CANCCU_HOME/feed.open")" "1 1 1"
oldenv old-over-dry
before=$(cat "$CANCCU_HOME/steps/12")
PATH="$E/sbin:$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-dispatch" --dry-run > "$E/out" 2>&1
ok "#307: --dry-run applies the migrations in memory: the step would end" \
  eq "$(grep -c 'finished before the upgrade' "$E/out") $(grep -c 'is done' "$E/out") $(grep -c 'reached STEP_BUDGET' "$E/out")" "1 1 0"
ok "… and writes nothing" eq "$(cat "$CANCCU_HOME/state.format") $([ "$(cat "$CANCCU_HOME/steps/12")" = "$before" ] && echo same)" "3 same"

# #307: at format 5, a step at its checkpoint or past a merged or closed health pass, no open
# work, its spend over STEP_BUDGET: no budget hold either
for st in "phase=checkpoint" "phase=health health=merged" "phase=health health=closed"; do
  oldenv "ended-${st//[ =]/-}"
  echo 6 > "$CANCCU_HOME/state.format"
  cpi 95 OPEN "4 Search" | jq -s . > "$FAKE/cps.json"
  printf '%s\ncheckpoint=95\ncheckpoint_at=%s\n' "${st// /$'\n'}" "$NOW" >> "$CANCCU_HOME/steps/12"
  sed -i '/^phase=idle$/d' "$CANCCU_HOME/steps/12"
  dpass
  ok "#307: $st, no open work, over STEP_BUDGET: no budget hold" \
    eq "[$(sf budget_ny)] $(grep -cE 'issue edit 90 .*needs-you' "$FAKE/gh.log") $(cat "$CANCCU_HOME/feed.open" 2>/dev/null | grep -c hold-budget-12)" "[] 0 0"
done

# ---------------------------------------------------------------- a done step reopens (#440)

# reopened: step 4 was done with a deep review read at h0; new ready work 105 joined it
denv deep-reopen STEP_DEEP_REVIEW=1
h0=$(rg rev-parse origin/main)
cpi 95 CLOSED "4 Search" | jq -s . > "$FAKE/cps.json"
{ issue 90 epic "" "4 Search"; issue 105 ready "" "4 Search"; } | issues
printf 'phase=done\nhealth=merged\ndeep=merged\ndeep_head=%s\ndone_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$h0" "$((NOW - 60))" > "$CANCCU_HOME/steps/12"
dpass
ok "reopen: new ready work in an untagged done step → not done any more, planned" \
  eq "$(sf done_at)|$(sf deep)|$(sf deep_prev)|$(grep -c -- '--key plan-12' "$FAKE/worker.log")" "||$h0|1"
echo more >> "$E/code/web/README.md"; rg commit -qam "the new work"; rg push -q origin HEAD:main 2>/dev/null; rg fetch -q origin
{ issue 90 epic "" "4 Search"; } | issues
jq -s . > "$FAKE/ms.json" < <(ms 12 "4 Search" 4 "$DESC"; ms 13 "5 Later")
printf 'phase=idle\nhealth=\ndeep_prev=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$h0" > "$CANCCU_HOME/steps/12"
dpass
p=$(grep -- '--key pkg-12-deep' "$FAKE/worker.log")
ok "… once it is merged, the deep review reads from the last reviewed head only" \
  eq "$(grep -cF "from the head $h0 of the step's earlier deep review (git diff $h0..<head>) up to" <<<"$p") $(sf deep_prev)|" "1 |"

# a tagged done step: the new work is a stop that names the way out
denv deep-tagged STEP_DEEP_REVIEW=1 "STEP_TAG='step-{n}'"
rg tag step-4; rg push -q origin refs/tags/step-4 2>/dev/null
cpi 95 CLOSED "4 Search" | jq -s . > "$FAKE/cps.json"
{ issue 90 epic "" "4 Search"; issue 105 ready "" "4 Search"; } | issues
printf 'phase=done\nhealth=merged\ndeep=merged\ndone_at=%s\ntitle=4 Search\nepic=90\ncheckpoint=95\n' "$((NOW - 60))" > "$CANCCU_HOME/steps/12"
dpass
ok "tagged done step with new ready work → a stop for a new milestone, not reopened" \
  eq "$(sf phase) $(grep -c '^issue comment 90 .*use a new milestone: the step was done and is tagged, and has new open work: #105' "$FAKE/gh.log") $(sf done_at | grep -c .)" "needs-you 1 1"

echo "canccu-deep tests: $npass passed, $nfail failed"
(( nfail == 0 ))
