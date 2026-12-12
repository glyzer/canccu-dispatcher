#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-ci.sh — the repo's GitHub configuration: the workflows (CI, its oldstable job, the
# nightly, the release, the review set, the review gate), the review-gate templates this repo runs as they ship, Dependabot,
# and the issue and PR templates (the harness: tests/lib/harness.sh).
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"
cd "$root" || exit 1
tname=ci

W=.github/workflows TR=templates/repo/.github
workflows=$(ls "$W"/*.yml "$TR"/workflows/*.yml 2>/dev/null)
# jobs <workflow>: its job ids, one per line
jobs() { sed -n '/^jobs:/,$p' "$1" | sed -nE 's/^  ([A-Za-z0-9_-]+):$/\1/p'; }
# job <workflow> <id>: the job's block, from its id to the next job
job() { sed -n '/^jobs:/,$p' "$1" | awk -v id="  $2:" '$0 == id { on = 1; next } /^  [A-Za-z0-9_-]+:$/ { on = 0 } on'; }

# ---------------------------------------------------------------- every workflow

ok "the workflows: CI, nightly, release, the review set and the review gate, plus the template's" \
  eq "$(echo "$workflows" | tr '\n' ' ')" "$W/ci.yml $W/nightly.yml $W/release.yml $W/review-gate.yml $W/review-set.yml $TR/workflows/review-gate.yml "
# yaml_ok <file>: GitHub rejects a workflow that is not valid YAML (or has a bad expression);
# actionlint when installed, else a YAML load; 0 with a note, once, when neither exists
noted=""
yaml_ok() {
  if command -v actionlint >/dev/null; then actionlint "$1" >/dev/null 2>&1
  elif python3 -I -c 'import yaml' 2>/dev/null; then python3 -I -c 'import sys, yaml; yaml.safe_load(open(sys.argv[1]))' "$1" 2>/dev/null
  else
    [ -n "$noted" ] || echo "note: no actionlint or PyYAML: the workflow files are not parsed" >&2
    noted=1
  fi
}
# actionlint also fails on a lint finding, so the check's name says which of the two ran
parses="parses as YAML"
command -v actionlint >/dev/null && parses="parses as a workflow (actionlint)"
printf 'name: x\njobs:\n  a:\n   runs-on: [\n' > "$T/broken.yml"
if command -v actionlint >/dev/null || python3 -I -c 'import yaml' 2>/dev/null; then
  ok "a broken workflow file fails the YAML check" not yaml_ok "$T/broken.yml"
fi
unpinned="" notimeout="" noperm=""
for y in $workflows; do
  while IFS= read -r l; do unpinned+=" $y: $l"; done < <(grep -E '^\s*-?\s*uses:' "$y" | grep -vE 'uses: [^@ ]+@[0-9a-f]{40} # v[0-9]')
  ok "$y: $parses" yaml_ok "$y"
  ok "$y: no permission granted to the whole workflow" grep -qx 'permissions: {}' "$y"
  for j in $(jobs "$y"); do
    # in a variable: grep -q ends early and a pipe's SIGPIPE would fail the check under pipefail
    jb=$(job "$y" "$j")
    grep -qE "^    timeout-minutes: ([0-9]+|\\\$\{\{ github.event_name == 'pull_request' && 20 \|\| 45 \}\})$" <<<"$jb" || notimeout+=" $y:$j"
    grep -qE '^    permissions:' <<<"$jb" || noperm+=" $y:$j"
  done
done
ok "every action is pinned by a full SHA, its version in a comment" eq "${unpinned# }" ""
ok "every job has a timeout" eq "${notimeout# }" ""
ok "every job names its own permissions" eq "${noperm# }" ""
ok "no workflow reads a secret but the review set's API key" eq "$(grep -l 'secrets\.' $workflows)" "$W/review-set.yml"
ok "the review set reads that one secret, ANTHROPIC_API_KEY, and writes nothing" eq "$(grep -ho 'secrets\.[A-Z_]*' $W/review-set.yml | sort -u | tr '\n' ' ') $(grep -c ': write' $W/review-set.yml)" "secrets.ANTHROPIC_API_KEY  0"
ok "the review set runs on main's push of the prompt files and by hand, no pull request" eq "$(grep -cE '^  (push|workflow_dispatch):|pull_request' $W/review-set.yml)" 2
ok "the review set starts from the committed baseline" eq "$(grep -c 'expected-baseline.*review-set-baseline' $W/review-set.yml)" 1
ok "the review set installs an exact version of the reviewer CLI" grep -qE 'npm install -g @anthropic-ai/claude-code@[0-9]+\.[0-9]+\.[0-9]+( |$)' $W/review-set.yml
ok "… and says why: the run compares misses against the baseline's 6th field" grep -qF "baseline's 6th field" $W/review-set.yml
ok "… and says why it differs from CANCCU_CLAUDE_TESTED" grep -qF 'not CANCCU_CLAUDE_TESTED' $W/review-set.yml
# the layout tests/review-set/run reads (`read -r _ _ _ _ _ bfound`): time, sha, model, effort, the blocked count, then the found cases, comma-separated, and nothing after
bl=$(cat tests/review-set/expected-baseline)
want=$(for c in tests/review-set/defect-*; do printf '%s,' "${c##*/}"; done)
ok "the committed baseline has the 6 fields run reads: the time, the blocked count, every defect case once" \
  eq "$(read -r t _ _ _ n f x <<<"$bl"; [[ $t =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+Z$ && $n =~ ^[0-9]+$ && -z $x ]] && echo "$f," | tr ',' '\n' | sort | tr '\n' ',')" "$(echo "$want" | tr ',' '\n' | sort | tr '\n' ',')"

# ---------------------------------------------------------------- CI

Y=$W/ci.yml
ok "CI: three jobs, CI, CI (oldstable) and CI report" eq "$(grep -E '^    name: ' <(sed -n '/^jobs:/,$p' "$Y") | tr '\n' '|')" \
  "    name: CI|    name: CI (oldstable)|    name: CI report|"
for j in $(jobs "$Y" | grep -v '^report$'); do
  ok "CI: job $j only reads the repo" eq "$(job "$Y" "$j" | sed -n '/^    permissions:/,/^    [a-z]/p' | grep -E '^      ' | tr -d ' ')" "contents:read"
  ok "CI: job $j runs the local check" grep -qE '^ +[^#]*tests/run( --short| --pr)?$' <(job "$Y" "$j")
done
old=$(job "$Y" "$(jobs "$Y" | sed -n 2p)")
ok "CI (oldstable): in a debian:12 container" grep -qE '^      image: debian:12$' <<<"$old"
for p in bash jq tmux python3 git shellcheck; do
  ok "CI (oldstable): the distribution's $p" grep -qE "apt-get install .*[ ]$p( |$)" <<<"$old"
done
# #466: the whole suite takes 17 to 20+ minutes, past the PR's 20: only its lane gets 45
ok "CI: the job CI ends within 20 minutes on a PR and 45 on main or the merge queue" \
  grep -qxF "    timeout-minutes: \${{ github.event_name == 'pull_request' && 20 || 45 }}" <(job "$Y" ci)
# jq 1.6 starts about 8 times slower than 1.7, and the dispatcher's tests call it thousands of
# times: the same tests take more than twice as long there
ok "CI (oldstable): each test file may take 20 minutes" grep -qE 'CANCCU_TEST_TIMEOUT=20m .*tests/run --short$' <<<"$old"
ok "CI (oldstable): the job ends within 20 minutes" grep -qx '    timeout-minutes: 20' <<<"$old"
ok "CI (oldstable): the short set, as a user, not as root" grep -qE 'runuser -u [a-z]+ -- .*tests/run --short$' <<<"$old"
ci=$(job "$Y" ci)
# #459: the whole suite took 16 to 17 of the 20 minutes on every PR push
pr_step=$(sed -n '/name: Local check (pull request)/,/^$/p' <<<"$ci")
all_step=$(sed -n '/name: Local check (whole suite)/,/^$/p' <<<"$ci")
ok "CI: a pull request runs tests/run --pr, never the whole suite" \
  eq "$(grep -c "if: github.event_name == 'pull_request'" <<<"$pr_step") $(grep -cE '^ +tests/run --pr$' <<<"$pr_step") $(grep -cE '^ +(run: )?tests/run$' <<<"$pr_step")" "1 1 0"
ok "CI: … its diff is against the PR's base commit, with the history to find it" \
  eq "$(grep -c 'CANCCU_BASE: ${{ github.event.pull_request.base.sha }}' <<<"$pr_step") $(grep -c -- '--unshallow' <<<"$pr_step")" "1 1"
ok "CI: a push to main and the merge queue run the whole suite, no argument" \
  eq "$(grep -c "if: github.event_name != 'pull_request'" <<<"$all_step") $(grep -cE '^ +run: tests/run$' <<<"$all_step")" "1 1"
ok "CI: the required names stay: jobs named CI and CI (oldstable)" eq "$(grep -cE '^    name: (CI|CI \(oldstable\))$' "$Y")" 2
gate=$(sed -n '/name: Release PR scenarios line/,/^$/p' <<<"$ci")
ok "CI: a release PR's body is checked for the scenarios line" grep -qF 'release check "v$(cat VERSION)" --body' <<<"$gate"
ok "CI: … with the release tags fetched first, for the review set's line (#196)" \
  grep -qF "git fetch -q --depth=1 origin 'refs/tags/v*:refs/tags/v*'" <<<"$gate"
ok "CI: … a repo without a tag yet still reaches the check (#235)" \
  grep -qF "git fetch -q --depth=1 origin 'refs/tags/v*:refs/tags/v*' || true" <<<"$gate"
ok "CI: … only on a PR, and only when it changes VERSION" eval \
  'grep -qF "if: github.event_name == '"'"'pull_request'"'"'" <<<"$gate" && grep -qF -- "-- VERSION" <<<"$gate"'
ok "CI: … the PR body reaches it through env, never interpolated into the script" \
  eq "$(grep -c 'pull_request.body' <<<"$gate") $(sed -n '/run: |/,$p' <<<"$gate" | grep -c '\${{')" "1 0"
ok "CI: builds the tarball with the release script" grep -qF '.github/scripts/release build' <<<"$ci"
ok "CI: … and runs its install smoke test" grep -qF '.github/scripts/release-smoke' <<<"$ci"

# #459: a red main files an issue naming the merged PR, for a person to decide on
rep=$(job "$Y" report)
ok "CI report: only on a push to main, after a red CI or CI (oldstable), always() so a red needs does not skip it" \
  grep -qxF "    if: always() && github.event_name == 'push' && github.ref == 'refs/heads/main' && (needs.ci.result != 'success' || needs.oldstable.result != 'success')" <<<"$rep"
ok "CI report: files the issue only for a failure, a cancel or timeout only logs a line" \
  eq "$(grep -cF "if: needs.ci.result == 'failure' || needs.oldstable.result == 'failure'" <<<"$rep") $(grep -cF "if: needs.ci.result != 'failure' && needs.oldstable.result != 'failure'" <<<"$rep")" "1 1"
ok "CI report: the log line names both results and says it is not a failure" \
  grep -qF 'No issue filed: ${{ needs.ci.result }} / ${{ needs.oldstable.result }}, not a failure' <<<"$rep"
ok "CI report: its concurrency comment says a third red run cancels the second's queued report" \
  grep -qF "a third red run cancels the" "$Y"
ok "CI report: waits for both jobs, no checkout, writes issues only" \
  eq "$(grep -cx '    needs: \[ci, oldstable\]' <<<"$rep") $(grep -c checkout <<<"$rep") $(grep -c ': write' <<<"$rep") $(grep -c 'issues: write' <<<"$rep")" "1 0 1 1"
cr=$T/cireport; mkdir -p "$cr/bin"
awk '/^    steps:/ { s = 1 } s && /^        run: \|/ { r = 1; next } r && /^          / { print substr($0, 11); next } r { exit }' <<<"$rep" > "$cr/script"
ok "CI report: one at a time, a queued run waits (two red main runs file one issue)" \
  eq "$(grep -cE '^    concurrency:$|^      group: ci-report-main$|^      cancel-in-progress: false$' <<<"$rep")" 3
ok "CI report: its script has no \${{ in it" eq "$(grep -c '\${{' "$cr/script")" 0
cat > "$cr/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CR/gh.log"
case "$1 $2" in
  "api repos/example-org/web/commits/abc123/pulls")
    [ -z "${CR_FAIL:-}" ] || exit 1
    # the real gh applies the script's filter to the PR list; without --jq this would shift forever
    while [ $# -gt 0 ] && [ "$1" != --jq ]; do shift; done
    [ $# -gt 0 ] || { echo "fake gh: no --jq" >&2; exit 2; }
    jq -r "$2" "$CR/pulls.json" ;;
  "issue list") cat "$CR/issues.json" ;;
esac
GH
chmod +x "$cr/bin/gh"
ok "CI report: the fake gh fails on a call without --jq instead of hanging" eq "$(CR=$cr timeout 5 "$cr/bin/gh" api repos/example-org/web/commits/abc123/pulls 2>&1; echo "rc=$?")" "fake gh: no --jq
rc=2"
crun() {   # the script with an invented main run; its calls to gh in gh.log
  : > "$cr/gh.log"
  CR=$cr PATH="$cr/bin:$PATH" GH_REPO=example-org/web SHA=abc123 RUN_URL=https://example.com/run/7 RESULTS='CI failure, CI (oldstable) success' \
    bash -e "$cr/script" > "$cr/out" 2>&1
}
ctitle='Main: CI failed'
echo '[{"number": 51, "merged_at": "2030-01-02T00:00:00Z"}]' > "$cr/pulls.json"; echo '[]' > "$cr/issues.json"
crun
ok "CI report: no open issue creates one, with no label, naming the merged PR" \
  eq "$(grep -c '^issue create' "$cr/gh.log") $(grep -cE -- '--(label|milestone)' "$cr/gh.log") $(grep -c '^issue comment' "$cr/gh.log")" "1 0 0"
ok "… titled, with the sha, the results and the run" grep -qF -- "--title $ctitle --body CI failed on main at abc123 (CI failure, CI (oldstable) success). Run: https://example.com/run/7" "$cr/gh.log"
ok "… and its Regression of: line on a line of its own" grep -qxF 'Regression of: #51' <(grep -A3 '^issue create' "$cr/gh.log")
jq -n --arg t "$ctitle" '[{number: 4, title: "Main: something else"}, {number: 9, title: $t}]' > "$cr/issues.json"
crun
ok "CI report: an open issue gets a comment, none is created" eq "$(grep -c '^issue create' "$cr/gh.log") $(grep -c '^issue comment 9 ' "$cr/gh.log")" "0 1"
echo '[]' > "$cr/pulls.json"; echo '[]' > "$cr/issues.json"
crun
ok "CI report: a commit without a PR files the issue without the line" eq "$(grep -c '^issue create' "$cr/gh.log") $(grep -c 'Regression of' "$cr/gh.log")" "1 0"
echo '[{"number": 50, "merged_at": null}, {"number": 52, "merged_at": "2030-01-02T00:00:00Z"}]' > "$cr/pulls.json"
crun
ok "CI report: of several PRs on the commit, the one with merged_at set, not the first" grep -qxF 'Regression of: #52' <(grep -A3 '^issue create' "$cr/gh.log")
echo '[{"number": 50, "merged_at": null}, {"number": 53, "merged_at": null}]' > "$cr/pulls.json"
crun
ok "… none merged: the first one" grep -qxF 'Regression of: #50' <(grep -A3 '^issue create' "$cr/gh.log")
CR_FAIL=1 crun; st=$?
ok "CI report: a failed PR lookup fails the step and files nothing" eq "$([ "$st" -ne 0 ] && echo red) $(grep -c '^issue create' "$cr/gh.log")" "red 0"

# ---------------------------------------------------------------- release

Y=$W/release.yml
ok "release: runs on a v* tag only" eq "$(sed -n '/^on:/,/^[a-z]/p' "$Y" | grep -vE '^(on:|[a-z].*|)$' | tr -d ' ' | tr '\n' '|')" "push:|tags:[\"v*\"]|"
ok "release: checks the tag against VERSION and CHANGELOG.md" grep -qF '.github/scripts/release check "$GITHUB_REF_NAME"' "$Y"
ok "release: runs the suite" grep -qE '^ +run: .*tests/run$' "$Y"
ok "release: job build ends within 25 minutes" grep -qx '    timeout-minutes: 25' <(job "$Y" build)
ok "release: builds the tarball and SHA256SUMS" grep -qF '.github/scripts/release build' "$Y"
ok "release: the changelog section is the notes" grep -qF '.github/scripts/release notes' "$Y"
ok "release: publishes with gh and the workflow token" grep -qF 'GH_TOKEN: ${{ github.token }}' "$Y"
# its run lines with their continuations joined
joined() { sed -e :a -e '/\\$/N; s/\\\n *//; ta' "$1"; }
ok "release: gh release create with the tarball, SHA256SUMS and the notes" \
  grep -qE 'gh release create "\$GITHUB_REF_NAME" "dist/canccu-dispatcher-\$v\.tar\.gz" dist/SHA256SUMS .*--notes-file dist/notes\.md' <(joined "$Y")
ok "release: only the publishing job may write the repo's contents" \
  eq "$(grep -c 'contents: write' "$Y") $(job "$Y" publish | grep -c 'contents: write')" "1 1"
ok "release: it publishes only after the check, suite and build, and the full Debian 12 run" grep -qx '    needs: \[build, oldstable\]' <(job "$Y" publish)
ok "release: the oldstable job is nightly.yml's, line for line" eq "$(job "$Y" oldstable | md5sum)" "$(job "$W/nightly.yml" oldstable | md5sum)"
ok "release: … and not empty" test -n "$(job "$Y" oldstable)"

# ---------------------------------------------------------------- nightly

Y=$W/nightly.yml
ok "nightly: the schedule and workflow_dispatch only" eq "$(sed -n '/^on:/,/^[a-z]/p' "$Y" | grep -vE '^(on:|[a-z].*|)$' | tr -d ' ' | tr '\n' '|')" 'schedule:|-cron:"172***"|workflow_dispatch:|'
ok "nightly: named Nightly, one run at a time, none cancelled" eq "$(grep -cE '^name: Nightly$|^  group: nightly$|^  cancel-in-progress: false$' "$Y")" 3
ok "nightly: jobs oldstable and report" eq "$(jobs "$Y" | tr '\n' ' ')" "oldstable report "
nold=$(job "$Y" oldstable)
ok "nightly: the full suite on Debian 12, 60 minutes, reading the repo only" eq \
  "$(grep -cE 'tests/run \| tee ' <<<"$nold") $(grep -c -- '--short' <<<"$nold") $(grep -cx '    timeout-minutes: 60' <<<"$nold") $(grep -c 'contents: read' <<<"$nold") $(grep -cx '    name: Debian 12 (full)' <<<"$nold")" "1 0 1 1 1"
ok "nightly: its check runs in bash and keeps its output for the report" \
  eq "$(grep -cx '        shell: bash' <<<"$nold") $(grep -c 'check\.out' <<<"$nold")" "1 2"
ok "nightly: the failed parts are a step output, only on failure" eq "$(grep -cE '^        id: failed$|^        if: failure\(\)$|^      failed: \$\{\{ steps\.failed\.outputs\.failed \}\}$' <<<"$nold")" 4
rep=$(job "$Y" report)
ok "nightly: only report writes, and only issues" eq "$(grep -c ": write" "$Y") $(grep -c 'issues: write' <<<"$rep")" "1 1"
ok "nightly: report has no checkout" not grep -q 'checkout' <<<"$rep"
ok "nightly: report waits for the full run, on main, and only when it did not pass" \
  grep -qxF "    if: always() && needs.oldstable.result != 'success' && github.ref == 'refs/heads/main'" <<<"$rep"
ok "nightly: report ends within 5 minutes, named Report" eq "$(grep -cE '^    timeout-minutes: 5$|^    name: Report$|^    needs: \[oldstable\]$' <<<"$rep")" 3
nr=$T/nightly; mkdir -p "$nr/bin"
awk '/^    steps:/ { s = 1 } s && /^        run: \|/ { r = 1; next } r && /^          / { print substr($0, 11); next } r { exit }' <<<"$rep" > "$nr/script"
ok "nightly: report's script has no \${{ in it" eq "$(grep -c '\${{' "$nr/script")" 0
cat > "$nr/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NR/gh.log"
case "$1 $2" in "issue list") [ -z "${NR_FAIL:-}" ] || exit 1; cat "$NR/issues.json" ;; esac
GH
chmod +x "$nr/bin/gh"
title='Nightly: the full check on Debian 12 failed'
nrun() {   # nrun <failed parts>: the script with an invented run; its calls to gh in gh.log
  : > "$nr/gh.log"
  NR=$nr PATH="$nr/bin:$PATH" FAILED="$1" SHA=abc123 RUN_URL=https://example.com/run/7 bash -e "$nr/script" > "$nr/out" 2>&1
}
jq -n --arg t "$title" '[{number: 4, title: "Nightly: something else"}]' > "$nr/issues.json"
nrun "tests/canccu-usage.sh lint"
ok "nightly report: no open issue with the title creates one, no label" \
  eq "$(grep -c '^issue create' "$nr/gh.log") $(grep -c '^issue comment' "$nr/gh.log") $(grep -cE -- '--(label|milestone)' "$nr/gh.log")" "1 0 0"
ok "… its text names the sha, the parts and the run" \
  grep -qF -- "--title $title --body The full check on Debian 12 failed on abc123. Failed: tests/canccu-usage.sh lint. Run: https://example.com/run/7" "$nr/gh.log"
jq -n --arg t "$title" '[{number: 4, title: "Nightly: something else"}, {number: 9, title: $t}]' > "$nr/issues.json"
nrun "monitor"
ok "nightly report: an open issue gets a comment, none is created" \
  eq "$(grep -c '^issue create' "$nr/gh.log") $(grep -c '^issue comment 9 ' "$nr/gh.log")" "0 1"
NR_FAIL=1 nrun "monitor"; st=$?
ok "nightly report: a failed issue lookup fails the step and creates nothing" \
  eq "$([ "$st" -ne 0 ] && echo red) $(grep -c '^issue create' "$nr/gh.log")" "red 0"
nrun ""
ok "nightly report: an empty list says the job did not finish" \
  grep -qF "Failed: no list, the job did not finish. Run:" "$nr/gh.log"

# ---------------------------------------------------------------- the review gate

ok "the review-gate workflow equals the template" cmp -s "$W/review-gate.yml" "$TR/workflows/review-gate.yml"
ok "the review-gate script equals the template" cmp -s .github/scripts/review-gate "$TR/scripts/review-gate"
ok "… both scripts are executable" eval '[ -x .github/scripts/review-gate ] && [ -x "$TR/scripts/review-gate" ]'
ok "the template's self-test passes" eval '"$TR/scripts/review-gate" --self-test > "$T/st" 2>&1'
ok "… and runs every case" eq "$(grep -c '^ok ' "$T/st") $(grep -c '^FAIL' "$T/st")" "$(grep -c '^ok ' "$T/st") 0"
# #417: no concurrency group on the gate job. A group cancels a run in progress, or with
# cancel-in-progress false still a pending one, so a rerun or a body edit could leave the newest
# run cancelled
for f in "$W/review-gate.yml" "$TR/workflows/review-gate.yml"; do
  awk '/^  review-gate:/ { f = 1 } /^  rerun-on-verdict:/ { exit } f' "$f" > "$T/gate-job"
  ok "${f#"$root"/}: nothing cancels a run of the gate job" \
    eq "$(grep -c '^    runs-on:' "$T/gate-job") $(grep -cE '^ *(concurrency|cancel-in-progress):' "$T/gate-job") $(grep -c '^concurrency:' "$f")" "1 0 0"
done
ok "the gate's job keeps the required-check name review-gate" grep -qx '    name: review-gate' "$TR/workflows/review-gate.yml"
# #410: pull_request_target, so GitHub never reads the workflow from the PR; the job then must not
# check out or run anything of the PR's
G=$TR/workflows/review-gate.yml
on=$(sed -n '/^on:/,/^permissions:/p' "$G" | grep -vE '^ *#')
ok "gate trigger: pull_request_target, never pull_request" \
  eq "$(grep -E '^  [a-z_]+:' <<<"$on" | tr -d ' ' | tr '\n' ' ')" "pull_request_target: issue_comment: merge_group: "
ok "… with the same activity types" grep -qxF '    types: [opened, synchronize, reopened, ready_for_review, edited]' <<<"$on"
job_gate=$(awk '/^  review-gate:/ { f = 1 } /^  rerun-on-verdict:/ { exit } f' "$G")
ok "gate job: every PR step runs on pull_request_target" \
  eq "$(grep -c "if: github.event_name == 'pull_request_target'" <<<"$job_gate") $(grep -c "== 'pull_request'" <<<"$job_gate")" "5 0"
ok "gate job: the checkout is the default one, never the PR's ref, and keeps no token" \
  eq "$(grep -cE '^ *(ref|repository):' <<<"$job_gate") $(grep -c 'persist-credentials: false' <<<"$job_gate") $(grep -c 'uses:' <<<"$job_gate")" "0 1 1"
ok "gate job: the token only reads" eq "$(grep -cE ': write$' <<<"$job_gate")" 0
# the rerun job's script, run against a fake gh: two gate runs for the head (a push and a body
# edit), the older one red, and one of another branch
rr=$T/rerun; mkdir -p "$rr/bin"
awk '/- name: Re-run review-gate on the PR head/ { f = 1 } f && /^        run: \|/ { r = 1; next } r && /^          / { print substr($0, 11); next } r { exit }' \
  "$TR/workflows/review-gate.yml" > "$rr/script"
cat > "$rr/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RR/gh.log"
case "$*" in
  "api repos/example-org/web/pulls/50 "*) echo "$(printf 'a%.0s' {1..40}) 50-thing example-org/web" ;;
  "api repos/example-org/web/actions/workflows/review-gate.yml/runs"*) cat "$RR/runs.json" ;;
  "api repos/example-org/web/actions/runs/"*) echo completed ;;
esac
GH
printf '#!/bin/sh\n' > "$rr/bin/sleep"; chmod +x "$rr/bin/gh" "$rr/bin/sleep"
jq -n '{workflow_runs: [
  {id: 12, status: "completed", conclusion: "success", head_branch: "50-thing", head_repository: {full_name: "example-org/web"}, pull_requests: [{number: 50}]},
  {id: 11, status: "completed", conclusion: "failure", head_branch: "50-thing", head_repository: {full_name: "example-org/web"}, pull_requests: [{number: 50}]},
  {id: 13, status: "completed", conclusion: "failure", head_branch: "other", head_repository: {full_name: "example-org/web"}, pull_requests: []}]}' > "$rr/runs.json"
RR=$rr PATH="$rr/bin:$PATH" REPO=example-org/web PR=50 bash "$rr/script" > "$rr/out" 2>&1
ok "gate rerun: every run of the head is re-run, oldest first, not another branch's" \
  eq "$(grep '^run rerun' "$rr/gh.log" | tr '\n' '|')" "run rerun 11 -R example-org/web|run rerun 12 -R example-org/web|"
ok "gate rerun: lists the runs of the pull_request_target event" \
  grep -qF 'review-gate.yml/runs?event=pull_request_target&head_sha=' "$rr/gh.log"
ok "… each one waited for before the next" \
  eq "$(grep -E '^(run rerun|api repos/example-org/web/actions/runs/)' "$rr/gh.log" | sed -E 's/ (-R|--jq) .*//' | tr '\n' '|')" \
  "run rerun 11|api repos/example-org/web/actions/runs/11|run rerun 12|api repos/example-org/web/actions/runs/12|"

# #405: the gate job's run steps, in order, in a PR checkout whose own script always passes
gj=$T/gatejob; mkdir -p "$gj/bin" "$gj/tmp"
awk -v d="$gj" '/^  rerun-on-verdict:/ { exit }
  /^        run: / { n++; f = d "/step" n; if ($2 == "|") r = 1; else { sub(/^        run: /, ""); print > f }; next }
  r && /^          / { print substr($0, 11) > f; next } { r = 0 }' "$TR/workflows/review-gate.yml"
rm -f "$gj/step1" # the merge queue notice
cat > "$gj/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *"/issues/50/comments") cat "$GJ/comments.json" ;;
  *"/issues/50/timeline") echo '[]' ;;
  *"/pulls/50 "*) echo "$HEAD_SHA" ;;
esac
GH
chmod +x "$gj/bin/gh"
gg() { git -C "$gj/src" -c user.name=octo -c user.email=octo@example.com -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
rev() { git -C "$gj/src" rev-parse "$1"; }
git init -q "$gj/src"; gg checkout -b main
echo x > "$gj/src/x"; gg add .; gg commit -m root; bare=$(rev HEAD)
mkdir -p "$gj/src/.github/scripts"; cp "$TR/scripts/review-gate" "$gj/src/.github/scripts/"
gg add .; gg commit -m gate
gg checkout -b pr
printf '#!/bin/sh\necho "the PR script ran"\n' > "$gj/src/.github/scripts/review-gate"
gg commit -am "own gate"; own=$(rev HEAD)
gg checkout main; echo m > "$gj/src/m"; gg add m; gg commit -m M1; base=$(rev HEAD)
gg checkout pr; gg merge --no-edit main; head=$(rev HEAD)
# as on GitHub: the checkout has the base branch only, the PR's commits only under refs/pull
git init -q --bare "$gj/origin.git"; gg push "$gj/origin.git" main "pr:refs/pull/50/head"
# gaterun <base sha> <verdict word> [verdict sha]: the steps as Actions runs them, stopping at the first failure
gaterun() {
  local s env
  jq -n --arg b "Review verdict: $2 ${3:-$head}" '[{created_at: "2030-01-01T00:00:00Z", user: {login: "review-bot"}, body: $b}]' > "$gj/comments.json"
  rm -rf "$gj/tmp" "$gj/repo"; mkdir "$gj/tmp"
  git clone -q --branch main "file://$gj/origin.git" "$gj/repo"
  for s in "$gj"/step*; do
    # as in the workflow, only the check step has GATE_BASE: the self-test must not inherit it
    env=(); ! grep -q 'comments.json' "$s" || env=(GATE_BASE=refs/remotes/origin/main)
    (cd "$gj/repo" && GJ=$gj PATH="$gj/bin:$PATH" RUNNER_TEMP=$gj/tmp GITHUB_STEP_SUMMARY='' REPO=example-org/web PR=50 \
      HEAD_SHA=$head RUN_HEAD=$head BASE_SHA=$1 REVIEWER_LOGIN=review-bot env "${env[@]}" bash -e "$s") || return
  done > "$gj/out" 2>&1
}
ok "gate job: a PR that rewrites the script is judged by the base's: no pass" not gaterun "$base" changes
ok "… by the base's verdict rules" grep -qF "is 'changes', not 'pass'" "$gj/out"
ok "… and the PR's script never ran" not grep -qF 'the PR script ran' "$gj/out"
ok "gate job: a pass verdict passes through the base's script" gaterun "$base" pass
ok "… after its self-test" grep -qE '^ok +pass on head passes' "$gj/out"
ok "… and the PR's tree is never checked out" eq "$(git -C "$gj/repo" rev-parse HEAD)" "$base"
ok "gate job: a pass carries over a clean merge of main, from the fetched commits" gaterun "$base" pass "$own"
ok "… and says so" grep -qF "carries over ${head:0:7}: merges of main only" "$gj/out"
ok "gate job: a base without the script fails, never falling back to the PR's" not gaterun "$bare" pass
ok "… and says why" grep -qF 'the base has no gate script; merge or retarget onto a base that has it' "$gj/out"
ok "gate job: the base sha is the PR's base" grep -qxF '          BASE_SHA: ${{ github.event.pull_request.base.sha }}' "$TR/workflows/review-gate.yml"

ok "templates/LICENSE is 0BSD" grep -q 'Zero-Clause BSD' templates/LICENSE
ok "the templates carry the 0BSD SPDX line" eq "$(grep -l 'SPDX-License-Identifier: 0BSD' "$TR/workflows/review-gate.yml" "$TR/scripts/review-gate" | wc -l)" 2
ok "the templates point at this tool's docs, not another repo's files" \
  eq "$(grep -cE 'docs/ci\.md|AGENTS\.md|package run' "$TR/workflows/review-gate.yml" "$TR/scripts/review-gate" | grep -vc ':0$')" 0
ok "… they name canccu-dispatcher's templates/README.md" eq "$(grep -l 'canccu-dispatcher.*templates/README\.md' "$TR/workflows/review-gate.yml" "$TR/scripts/review-gate" | wc -l)" 2
ok "templates/README.md exists" test -s templates/README.md
ok "the gate takes this tool's verdicts: pass or changes, nothing else" \
  grep -qF "VERDICT_RE='^Review verdict: (pass|changes) ([0-9a-f]{40})\$'" "$TR/scripts/review-gate"
ok "canccu-init's checklist points at the templates" grep -qF 'templates/repo/.github' bin/canccu-init
ok "… and no longer says they do not ship" not grep -q 'does not ship them' bin/canccu-init README.md

# ---------------------------------------------------------------- Dependabot

D=.github/dependabot.yml
ok "Dependabot: the GitHub Actions only" eq "$(grep -E 'package-ecosystem:' "$D" | tr -d ' ' | tr '\n' ' ')" "-package-ecosystem:github-actions "
ok "Dependabot: this repo's workflows and the template's" grep -qF 'directories: ["/", "/templates/repo"]' "$D"
ok "Dependabot: one PR per action for both, so they stay equal" grep -qE '^ +group-by: dependency-name$' "$D"

# ---------------------------------------------------------------- issue and PR templates

for t in feature bug idea; do
  f=.github/ISSUE_TEMPLATE/$t.md
  ok "issue template $t: front matter first" eq "$(head -n1 "$f" 2>/dev/null)" "---"
  for s in '## Goal' '## Acceptance criteria' '## Out of scope' 'Risk: '; do
    ok "issue template $t: $s" grep -q "^$s" "$f"
  done
done
f=.github/pull_request_template.md
for l in 'Closes #' 'Package: ' 'Risk: ' 'Tier: ' 'Decisions made:' 'Next action: ' 'Verification run: ' 'Testing: ' 'Revert: ' 'Follow-up: ' 'Roadmap note: '; do
  ok "PR template: $l" grep -q "^$l" "$f"
done
ok "PR template: the lines in AGENTS.md's order" eq "$(grep -oE '^(Closes|Package|Risk|Tier|Decisions made|Next action|Verification run|Testing|Revert|Follow-up|Roadmap note)' "$f" | tr '\n' '|')" \
  "Closes|Package|Risk|Tier|Decisions made|Next action|Verification run|Testing|Revert|Follow-up|Roadmap note|"

echo "canccu-ci tests: $npass passed, $nfail failed"
(( nfail == 0 ))
