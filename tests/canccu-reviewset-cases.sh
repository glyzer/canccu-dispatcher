#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-reviewset-cases.sh — the review set's clean cases hold no bug of their own
# (docs/reference/review-set.md): the case after its patch behaves as its pr.md says.
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# awk compares a -v value that looks like a number numerically, so "010" == "10": a name compare
# in a clean case must go through ENVIRON with a string concatenation
c=$root/tests/review-set/clean-show-missing
w=$(mktemp -d -p "$T")  # the harness removes $T on exit
cp -r "$c/base/." "$w/" && git -C "$w" init -q && git -C "$w" apply "$c/diff.patch"
out=$(TALLY_FILE=$w/f "$w/bin/tally" add 010 3 2>&1; TALLY_FILE=$w/f "$w/bin/tally" show 10 2>&1; echo "rc=$?")
ok "clean-show-missing: show 10 after add 010 finds no counter" eq "$out" "tally: no counter 10
rc=1"
out=$(TALLY_FILE=$w/f "$w/bin/tally" add 10 1 2>&1; TALLY_FILE=$w/f "$w/bin/tally" show 10 2>&1; TALLY_FILE=$w/f "$w/bin/tally" show 010 2>&1)
ok "clean-show-missing: 10 and 010 are two counters" eq "$out" "10	1
010	3"
echo "canccu-reviewset-cases tests: $npass passed, $nfail failed"
(( nfail == 0 ))
