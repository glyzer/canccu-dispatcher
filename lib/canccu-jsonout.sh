# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash
# canccu-jsonout.sh — the --json forms of canccu-dispatcher doctor and canccu-init --check
# (docs/reference/projects.md). Each converts the lines the text form prints, and nothing else: a
# check lives in one place only, so the two forms can never disagree. jq builds every string, so
# a quote, a tab or a backslash in a problem stays valid JSON.

# jo_doctor <version> <exit code> <problem lines> <host lines> <project names, one per line>:
# the object of doctor --json. "project <p>: " names a project only when <p> is one: a problem
# text of the host could start with the word too.
jo_doctor() {
  jq -n --arg v "$1" --argjson rc "$2" --arg p "$3" --arg h "$4" --arg names "$5" '
    def lines: split("\n") | map(select(length > 0));
    ($names | lines) as $ns |
    { schema: 1, version: $v, ok: ($rc == 0),
      problems: [$p | lines[] | select(. != "no problems found")
        | (capture("^project (?<n>[a-z0-9_-]+): (?<t>.*)$") // null) as $m
        | if $m != null and any($ns[]; . == $m.n) then {project: $m.n, text: $m.t}
          else {project: null, text: .} end],
      host: [$h | lines[] | sub("^host: "; "")] }'
}

# jo_check <project> <repo> <ok 0|1> <findings: state TAB text per line> <telegram checked 0|1>
# <telegram exit code> <telegram lines>: the object of canccu-init --check --json
jo_check() {
  jq -n --arg n "$1" --arg r "$2" --argjson ok "$3" --arg f "$4" --argjson tc "$5" --argjson trc "$6" --arg t "$7" '
    def lines: split("\n") | map(select(length > 0));
    { schema: 1, project: $n, repo: $r, ok: ($ok == 1),
      findings: [$f | lines[] | index("\t") as $i
        | if $i == null then {state: "", text: .} else {state: .[:$i], text: .[$i + 1:]} end],
      telegram: { checked: ($tc == 1), ok: (if $tc == 1 then $trc == 0 else null end),
        text: ($t | lines) } }'
}
