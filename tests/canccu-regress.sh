#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-regress.sh — the `Regression of: #<pr>` line the review brake counts (#432): the
# line the dispatcher adds to the bugs it files, and canccu-dispatcher regressions, which lists the
# escaped defects of the last days.
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

env_new regress-line
ok "a text with no such line: nothing" eq "$(lib regression_line $'- [correctness] a.sh:1 wrong\n  Evidence: x')" ""
ok "a text that names its PR: one clean line" eq "$(lib regression_line $'- [security] a.sh:1 old\n  Regression of: #31')" "Regression of: #31"
ok "… several PRs, each once, in one line" eq "$(lib regression_line $'1. x\n   regression of: #31, #32\n2. y\n   **Regression of:** #31')" "Regression of: #31, #32"
ok "… only the PRs right after the label" eq "$(lib regression_line $'Regression of: #12 (see #13)')" "Regression of: #12"
ok "regression_prs <numbers>: a line for the known PRs" eq "$(lib regression_prs 51 52 51)" "Regression of: #51, #52"
ok "… none known: nothing" eq "$(lib regression_prs)" ""

# ---------------------------------------------------------------- canccu-dispatcher regressions

env_new regress-cmd
D() { date -u -d "@$((NOW - $1 * 86400))" +%Y-%m-%dT%H:%M:%SZ; }
json regi.json "[{\"number\": 90, \"title\": \"Crash on empty input\", \"state\": \"OPEN\", \"createdAt\": \"$(D 3)\", \"body\": \"It broke.\nRegression of: #103\"},
  {\"number\": 91, \"title\": \"Old bug\", \"state\": \"CLOSED\", \"createdAt\": \"$(D 20)\", \"body\": \"Regression of: #99\"},
  {\"number\": 93, \"title\": \"Two causes\", \"state\": \"OPEN\", \"createdAt\": \"$(D 1)\", \"body\": \"Regression of: #104, #105\"},
  {\"number\": 94, \"title\": \"A mention\", \"state\": \"OPEN\", \"createdAt\": \"$(D 1)\", \"body\": \"see Regression of: #106 in the text\"},
  {\"number\": 96, \"title\": \"Recurring finding: wrong exit in b.sh\", \"state\": \"OPEN\", \"createdAt\": \"$(D 3)\", \"body\": \"Regression of: #109\"}]"
json regp.json "[{\"number\": 92, \"title\": \"Revert the cache\", \"state\": \"MERGED\", \"createdAt\": \"$(D 5)\", \"body\": \"**Regression of:** #107\"},
  {\"number\": 95, \"title\": \"Recurring finding: wrong exit in a.sh\", \"state\": \"MERGED\", \"createdAt\": \"$(D 3)\", \"body\": \"Regression of: #108\"}]"
route 'issue list -R example-org/web -s all *Regression of*' regi.json
route 'pr list -R example-org/web -s all *Regression of*' regp.json
rg() { out=$(PATH="$fb:$PATH" "$root/bin/canccu-dispatcher" regressions --project web "$@" 2>&1); rc=$?; }
rg
ok "regressions: exits 0" eq "$rc" 0
ok "… the count and the window in the first line" eq "$(head -1 <<<"$out")" "4 escaped defects in the last 14 days (#<number>: the PR it is a regression of)"
ok "… an issue, its PR and its state" grep -qxF '#90 (issue, open) Crash on empty input: regression of #103' <<<"$out"
ok "… a PR counts too" grep -qxF '#92 (PR, merged) Revert the cache: regression of #107' <<<"$out"
ok "… a line with two PRs names both" grep -qxF '#93 (issue, open) Two causes: regression of #104, #105' <<<"$out"
ok "… a Recurring finding: PR counts, a Recurring finding: issue does not" eq "$(grep -c '^#95 (PR, merged) Recurring finding: wrong exit in a.sh: regression of #108$' <<<"$out") $(grep -c '#96' <<<"$out")" "1 0"
ok "… older than the window: not listed" not grep -q '#91' <<<"$out"
ok "… a mention inside a sentence is no label" not grep -q '#94' <<<"$out"
ok "… the search is bounded to the window" grep -q "^issue list -R example-org/web -s all -L 1000 --search \"Regression of\" in:body created:>=$(date -u -d "@$((NOW - 14 * 86400))" +%Y-%m-%d)" "$FAKE/gh.log"
ok "… the brake's state last" eq "$(tail -1 <<<"$out")" "brake: off"
rg --days 2
ok "--days 2: the window changes" eq "$(head -1 <<<"$out")" "1 escaped defect in the last 2 days (#<number>: the PR it is a regression of)"
rg --days x
ok "--days x: a usage error" eq "$rc" 2
json regi.json '[]'; json regp.json '[]'

rg
ok "an empty list: exit 0, none said, the brake's state last" eq "$rc|$out" "0|no escaped defects in the last 14 days"$'\n'"brake: off"
: > "$FAKE/routes"; route 'issue list -R example-org/web -s all *Regression of*' FAIL
rg

rg
ok "a gh error: exit 1 and says so" eq "$rc $(grep -c 'cannot read the escaped defects' <<<"$out")" "1 1"

echo "canccu-regress tests: $npass passed, $nfail failed"
(( nfail == 0 ))
