#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-waveaccept.sh — VISIBLE_ACCEPT (#433): what users see is accepted once per wave.
. "$(dirname "$0")/lib/harness.sh"

# cenv <name> <files json> <labels> <closes> [config...]: PR 50 of package pkg-12-a (issue 101)
cenv() {
  local name=$1 files=$2 labels=$3 closes=$4 p; shift 4
  env_new "$name" 'USER_VISIBLE_PATHS=^web/' "$@"
  { issue 101 in-progress "" "3 Events"; } | issues
  state pkg-12-a pkg=a step=12 wave=1 members=101 branch=pkg-12-a risk=normal phase=check pr=50
  p=$(PR_BRANCH=pkg-12-a pr 50 101 "$HA" | jq --arg c "$closes" '.closingIssuesReferences = ($c | split(" ") | map({number: tonumber}))
    | .body = ($c | split(" ") | map("Closes #\(.)") | join("\n")) + "\n" + .body')
  printf '%s\n' "$p" | prs
  json pr50.json "$(detail "$p" 2030-11-05T10:00:00Z)"; route 'pr view 50 *' pr50.json
  json files50.json "$files"; route 'api --paginate repos/example-org/web/pulls/50/files*' files50.json
  json i101.json "$(jq -nc --arg l "$labels" '{labels: ($l | split(",") | map(select(. != "") | {name: .}))}')"; route 'issue view 101 *' i101.json
}
cls() { lib classify 50 pkg-12-a; }
WEB='[{"filename": "web/page.html"}]'

cenv vis "$WEB" "" 101
ok "wave (default): a user-visible PR of a step merges without a per-PR accept" eq "$(cls)" auto
ok "… and is marked for the wave's list" eq "$(st pkg-12-a visible)" web/page.html
cenv vis-pr "$WEB" "" 101 VISIBLE_ACCEPT=pr
ok "VISIBLE_ACCEPT=pr: the per-PR accept, as before" eq "$(cls)" "manual: users see it: web/page.html"
cenv vis-sec "$WEB" security 101
ok "a security issue keeps its per-PR accept" eq "$(cls)" "manual: users see it: web/page.html"
cenv vis-manual "$WEB" manual-accept 101
ok "manual-accept stays per PR" eq "$(cls)" "manual: the issue says Accept: po"
cenv vis-lone "$WEB" "" 101; state pkg-12-a members=101 branch=pkg-12-a phase=check pr=50
ok "no step (no wave): per PR" eq "$(cls)" "manual: users see it: web/page.html"

cenv hosts '[{"filename": "hosts/box"}]' "" 101 "GATED_PATHS='^(hosts|\\.github)/'" LEADER=on LEADER_ACCEPTS=technical
ok "hosts/ keeps an accept …" eq "$(cls)" "manual: changes hosts/ (hosts/box)"
state pkg-12-a "reason=manual: changes hosts/ (hosts/box)"
ok "… the leader's" eq "$(lib owner_of pkg-12-a accept)" leader
cenv hosts-pr '[{"filename": "hosts/box"}]' "" 101 "GATED_PATHS='^(hosts|\\.github)/'" LEADER=on LEADER_ACCEPTS=technical VISIBLE_ACCEPT=pr
state pkg-12-a "reason=manual: changes hosts/ (hosts/box)"
ok "… the product owner's with VISIBLE_ACCEPT=pr" eq "$(lib owner_of pkg-12-a accept)" po
cenv hosts-gh '[{"filename": "hosts/box"}, {"filename": ".github/x.yml"}]' "" 101 "GATED_PATHS='^(hosts|\\.github)/'"
ok "… .github/ beside it wins" eq "$(cls)" "manual: changes .github/ (.github/x.yml)"
cenv hosts-manual '[{"filename": "hosts/box"}]' manual-accept 101 "GATED_PATHS='^(hosts|\\.github)/'"
ok "… so does manual-accept" eq "$(cls)" "manual: the issue says Accept: po"

cenv extra '[{"filename": "src/a.ts"}]' "" "101 200"
ok "closing an issue outside the package: still an accept" eq "$(cls)" "manual: PR #50 closes 101 200, not the package's 101"
state pkg-12-a "reason=manual: PR #50 closes 101 200, not the package's 101"
cenv extra-gated '[{"filename": ".github/x.yml"}]' "" "101 200" "GATED_PATHS='^\\.github/'"
ok "… a product owner's reason wins over it" eq "$(cls)" "manual: changes .github/ (.github/x.yml)"
cenv extra-review '[{"filename": "src/a.ts"}]' "" "101 200"
ok "… the reviewer is asked to confirm the extra Closes lines" \
  grep -qF 'also closes #200, outside the package: confirm' <<<"$(lib eval 'PRS=$(cat "$FAKE/prs.json"); review_prompt 50 pkg-12-a "$HA" /dev/null')"

# ---------------------------------------------------------------- the wave's list and its accept
TAB=$'\t'
# wenv <name> [checkpoint] [config...]: step 12's wave 1 is over; its visible PR 71 has merged
wenv() {
  local name=$1 cp=${2:-}; shift; (( $# )) && shift
  env_new "$name" "$@"
  mkdir -p "$CANCCU_HOME/steps"
  printf 'phase=idle\nwave=1\ntitle=3 Events\nepic=90\nw1_end=%s\n' "$((NOW - 60))" > "$CANCCU_HOME/steps/12"
  [ -z "$cp" ] || echo "checkpoint=$cp" >> "$CANCCU_HOME/steps/12"
  printf '1\t71\tpkg-12-a\tNew page\topen /events\tnew\n' > "$CANCCU_HOME/steps/12.visible"
  json c90.json '{"comments": []}'; route 'issue view 90 *' c90.json; route 'issue view 95 *' c90.json
  json ev.json '[]'; route 'api --paginate repos/example-org/web/issues/*/events' ev.json
}
asks() { cat "$CANCCU_HOME/events" 2>/dev/null | grep -c "${TAB}wave-accept${TAB}"; }
row() { cut -f6 "$CANCCU_HOME/steps/12.visible" | paste -sd, -; }
accepted_label() { json ev.json "[{\"event\": \"labeled\", \"label\": {\"name\": \"accepted\"}, \"actor\": {\"login\": \"$1\"}, \"created_at\": \"2030-11-05T13:00:00Z\"}]"; }

wenv wave-ask
lib wave_accept_tick; lib wave_accept_tick
ok "the end of a wave: one ask wave-accept" eq "$(asks)" 1
ok "… it lists PR, line and how to try on the step's issue" grep -qF -- '- PR #71: New page · try: open /events' "$FAKE/comment-90"
ok "… the release waits" lib wave_unaccepted
ok "… canccu-status shows it" grep -qF 'wave accept: step 3 Events: PR #71' <<<"$(lib wave_status)"

# a later wave still running keeps its rows: only the wave asked is marked
wenv wave-later
printf '2\t72\tpkg-12-b\tLater page\topen /later\tnew\n' >> "$CANCCU_HOME/steps/12.visible"
lib wave_accept_tick
ok "asking wave 1 leaves a row of wave 2 new" eq "$(row)" "asked,new"
ok "… and the ask does not list it" not grep -qF 'PR #72' "$FAKE/comment-90"

# a row appended while wave_mark rewrites the file is kept (the appender and the rewrite share a lock)
wenv wave-race
state pkg-12-x pkg=x step=12 wave=2 members=102 visible=web/x.html
mkfifo "$E/blocked-or-done" "$E/done"
# between awk and the rename, the rewrite waits until the appender is blocked on the lock (or, with no
# lock to block it, has appended); then the test waits for the append, a grandchild `wait` cannot see
lib eval 'exec 7<>"$E/blocked-or-done" 8<>"$E/done"
  awk() {
    command awk "$@"
    ( flock() { command flock -n "${@: -1}" && return; echo >&7; command flock "$@"; }
      visible_record pkg-12-x 73 "Raced page" "Try: open /x"; echo >&7; echo >&8 ) 9>&- &
    read -r -t 30 -u 7
  }
  wave_mark 12 new asked; read -r -t 30 -u 8'
ok "a row appended during the rewrite is kept" eq "$(row)" "asked,new"

# an accepted label an earlier wave accept left on the checkpoint goes when the next is asked
wenv wave-relabel 95
{ issue 95 checkpoint,accepted; } | issues
sed -i 's/^phase=idle/phase=checkpoint/' "$CANCCU_HOME/steps/12"
json il.json "$(cat "$FAKE/issues.json")"; route 'issue list *' il.json
lib eval 'fetch; wave_accept_tick'
ok "asking again removes the old accepted label from the checkpoint" eq "$(grep -c '^issue edit 95 .*--remove-label accepted' "$FAKE/gh.log")" 1

# at a checkpoint every wave is ready: one ask for all their rows, not one ask per wave
wenv wave-cp-all 95
printf '2\t72\tpkg-12-b\tLater page\topen /later\tnew\n' >> "$CANCCU_HOME/steps/12.visible"
sed -i 's/^phase=idle/phase=checkpoint/' "$CANCCU_HOME/steps/12"
lib wave_accept_tick; lib wave_accept_tick
ok "a checkpoint asks once for waves 1 and 2" eq "$(asks) $(row)" "1 asked,asked"

# no checkpoint, waves 1 and 2 both over before the tick: one ask lists both, the wave 3 row waits
wenv wave-several
sed -i 's/^wave=1/wave=3/' "$CANCCU_HOME/steps/12"
printf '2\t72\tpkg-12-b\tLater page\topen /later\tnew\n3\t73\tpkg-12-c\tThird page\topen /third\tnew\n' >> "$CANCCU_HOME/steps/12.visible"
sed -i 's/^wave=3/wave=3\nw2_end=1/' "$CANCCU_HOME/steps/12"
lib wave_accept_tick; lib wave_accept_tick
ok "several waves ready at once: one ask, rows of waves 1 and 2 asked, wave 3 new" eq "$(asks) $(row)" "1 asked,asked,new"
ok "… the one ask lists PRs 71 and 72" eq "$(grep -c 'PR #7[12]' "$FAKE/comment-90")" 2

wenv wave-running; state pkg-12-b pkg=b step=12 wave=1 members=102 phase=check
lib wave_accept_tick
ok "a unit of the wave still open: no ask yet" eq "$(asks)" 0

wenv wave-cp 95
lib wave_accept_tick
ok "a step with a checkpoint asks at the checkpoint, not at the wave's end" eq "$(asks)" 0
sed -i 's/^phase=idle/phase=checkpoint/' "$CANCCU_HOME/steps/12"
lib wave_accept_tick
ok "… there it asks, on the checkpoint" eq "$(asks) $(grep -c 'PR #71' "$FAKE/comment-95")" "1 1"
accepted_label someone; lib wave_accept_tick
ok "… another login's accepted label does not count" eq "$(row)" asked
accepted_label octo; lib wave_accept_tick
ok "… accepted by the product owner closes it" eq "$(row)" ok
ok "… and the release is free" not lib wave_unaccepted

wenv wave-no
lib wave_accept_tick
json c90.json "{\"comments\": [$(comment 2030-11-05T13:00:00Z 'no #71 the title is wrong')]}"
lib wave_accept_tick; lib wave_accept_tick
ok "a no on an item files one fix issue" eq "$(grep -c '^issue create .*--milestone 3 Events --label ready .*the title is wrong' "$FAKE/gh.log")" 1
ok "… and that item is answered" eq "$(row)" no

ship() { PATH="$fb:$PATH" CANCCU_WORKER="$fb/worker" "$root/bin/canccu-ship" "$@" > "$E/out" 2>&1; }
wenv ship-wave
lib wave_accept_tick
CANCCU_ACTOR=leader ship --wave
ok "canccu-ship --wave: refused for the leader" eq "$? $(row)" "1 asked"
CANCCU_ACTOR=run ship --wave
ok "… and for a run" eq "$? $(row)" "1 asked"
ship --wave
ok "canccu-ship --wave accepts the wave" eq "$? $(row)" "0 ok"
wenv ship-no
lib wave_accept_tick
ship --wave --no 71 too slow
ok "canccu-ship --wave --no <pr> files the fix issue" eq "$? $(row) $(grep -c '^issue create .*too slow' "$FAKE/gh.log")" "0 no 1"

wenv tag-held "" 'STEP_TAG=step-{n}'
lib release_tag 12 step-3
ok "a release tag waits for the wave accept" eq "$(grep -c 'tag ' "$FAKE/git.log" 2>/dev/null) $(sed -n 's/^tag_held=//p' "$CANCCU_HOME/steps/12" | cut -d: -f1)" "0 step-3"
lib wave_accept_tick; ship --wave; lib wave_accept_tick
ok "… and is made once accepted" eq "$(sed -n 's/^tag_held=//p' "$CANCCU_HOME/steps/12")" ""
ok "… the tag is pushed (the fake git already knows the tag, so only the push shows)" eq "$(grep -c "push .*step-3" "$FAKE/git.log")" 1

# ---------------------------------------------------------------- what goes on the list
env_new record
mkdir -p "$CANCCU_HOME/steps"; echo title=x > "$CANCCU_HOME/steps/12"
state pkg-12-a pkg=a step=12 wave=2 members=101 visible=web/a.html
lib step_unit_finished pkg-12-a MERGED 72 $'Testing: t\nTry: open /a' 'Add a'
ok "a merged visible PR goes on the wave's list" eq "$(cat "$CANCCU_HOME/steps/12.visible")" "2${TAB}72${TAB}pkg-12-a${TAB}Add a${TAB}open /a${TAB}new"
state pkg-12-b pkg=b step=12 wave=2 members=102 visible=web/b.html accept_owner=po
lib step_unit_finished pkg-12-b MERGED 73 'Testing: t' 'Add b'
ok "… not one the product owner accepted itself" eq "$(grep -c . "$CANCCU_HOME/steps/12.visible")" 1

# a product-owner accept belongs to the head it was given for: a requeue or a new cycle forgets it
state pkg-12-c pkg=c step=12 wave=2 members=103 visible=web/c.html accept_owner=po phase=accept accept_sha=aaa
lib eval ". $root/lib/canccu-merge.sh; drop_accepted() { :; }; requeue pkg-12-c 74 'new push'"
ok "requeue forgets the product owner's accept" eq "$(st pkg-12-c accept_owner)" ""
state pkg-12-d pkg=d step=12 wave=2 members=104 visible=web/d.html accept_owner=po
lib new_cycle pkg-12-d
ok "new_cycle forgets it too" eq "$(st pkg-12-d accept_owner)" ""
lib step_unit_finished pkg-12-c MERGED 74 'Testing: t' 'Add c'
ok "po accept, requeue, auto merge: the PR is on the list" eq "$(grep -c "${TAB}74${TAB}" "$CANCCU_HOME/steps/12.visible")" 1

echo "canccu-waveaccept tests: $npass passed, $nfail failed"
(( nfail == 0 ))
