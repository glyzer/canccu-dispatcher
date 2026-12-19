#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# tests/canccu-nodupfuncs.sh — no function is defined in two lib files (#605). The dispatcher sources
# the libs into one shell, so the file sourced last silently replaces the other, and a caller written
# for the first one dies with "unbound variable" under set -u.
#   bash tests/canccu-nodupfuncs.sh    one line per failure and a summary; exit 1 on failure
# shellcheck source=lib/harness.sh
. "$(dirname "$0")/lib/harness.sh"

# A definition is a line that starts with `name() {` (the repo's style). Heredoc bodies are skipped:
# canccu-engine.sh writes a hook script whose own `feed()` is text, not a definition of the lib.
dups=$(awk '
  FNR == 1 { tag = "" }
  tag != "" { if ($0 == tag) tag = ""; next }
  match($0, /<<-?[ ]*\x27?[A-Za-z_]+\x27?/) { t = substr($0, RSTART, RLENGTH); gsub(/<<-?[ ]*|\x27/, "", t); tag = t }
  /^[A-Za-z_][A-Za-z0-9_:.-]*\(\)/ {
    name = $0; sub(/\(\).*/, "", name); n = FILENAME; sub(/.*\//, "", n)
    f[name] = f[name] " " n; c[name]++
  }
  END { for (k in c) if (c[k] > 1) print k ":" f[k] }' "$root"/lib/*.sh | sort)
ok "no function is defined in two lib files" eq "$dups" ""

echo "canccu-nodupfuncs tests: $npass passed, $nfail failed"
(( nfail == 0 ))
