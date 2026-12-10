# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2154  # globals are shared with the other lib/canccu-*.sh parts
# Sourced by canccu-accepts.sh; never run: VISIBLE_ACCEPT=wave (#433): a step's user-visible PRs
# merge without a per-PR accept and are accepted together. steps/<m>.visible holds one line per
# merged one: wave, pr, unit, title, how to try, state (new, asked, ok, no).
# docs/reference/merging.md, "The wave accept".

wave_mode() { [ "${VISIBLE_ACCEPT:-wave}" = wave ]; }

# visible_record <K> <pr> <PR title> <PR body>: a merged unit's PR users see, unless its accept was
# the product owner's own: they looked at it then
visible_record() {
  local k=$1 m try
  m=$(st_get "$k" step)
  [ -n "$(st_get "$k" visible)" ] && [ "$(st_get "$k" accept_owner)" != po ] && (( ! CANCCU_DRY )) || return 0
  try=$(sed -nE 's/\r//; s/^[[:space:]>*_-]*Try[*_]*:[*_]*[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\1/p' <<<"$4" | head -1)
  [ -n "$try" ] || try="see the PR's Testing: line"
  mkdir -p "$CANCCU_HOME/steps"
  visible_locked "$m" _visible_append "$m" "$(st_get "$k" wave)" "$2" "$k" "$(oneline 100 "$(safe_title "$3")")" "$(oneline 200 "$try")"
}
_visible_append() { printf '%s\t%s\t%s\t%s\t%s\tnew\n' "${@:2}" >> "$CANCCU_HOME/steps/$1.visible"; }

# visible_locked <m> <command>...: runs it under the lock of steps/<m>.visible. The dispatcher's row
# append, wave_mark's rewrite and canccu-ship --wave all write that file: without one lock a row
# appended while the rewrite runs is lost to its rename, and an unaccepted merge goes unasked.
visible_locked() {
  local m=$1; shift
  ( flock -w 30 9 || { echo "steps/$m.visible stayed locked" >&2; exit 1; }; "$@" ) 9>>"$(kv_lock "$CANCCU_HOME/steps/$m.visible")"
}

# visible_path <files>: the first file users see (USER_VISIBLE_PATHS, never a test); 2: the
# pattern is not one grep takes
visible_path() {
  local p t rc
  [ -n "$USER_VISIBLE_PATHS" ] || return 0
  p=$(grep -E "$USER_VISIBLE_PATHS" <<<"$1"); rc=$?
  (( rc > 1 )) && return 2
  if [ -n "$p" ] && [ -n "$TEST_PATHS" ]; then t=$(grep -vE "$TEST_PATHS" <<<"$p"); (( $? > 1 )) || p=$t; fi
  echo "${p%%$'\n'*}"
}
# extra_closes <the PR's issues> <the unit's members>: the issues closed beyond the members,
# nothing when a member is missing
extra_closes() {
  local i x=""
  for i in $2; do [[ " $1 " == *" $i "* ]] || return 0; done
  for i in $1; do [[ " $2 " == *" $i "* ]] || x+="${x:+, }#$i"; done
  echo "$x"
}

# wave_rows <m> <state>: its lines in that state
wave_rows() { awk -F '\t' -v s="$2" '$6 == s' "$CANCCU_HOME/steps/$1.visible" 2>/dev/null; }
# wave_mark <m> <from state> <to> [pr [wave]]: an empty pr matches every row; a wave marks the rows of that wave and the ones before
wave_mark() {
  (( CANCCU_DRY )) && return 0
  visible_locked "$1" _wave_rewrite "$@"
}
_wave_rewrite() {
  local f="$CANCCU_HOME/steps/$1.visible"
  awk -F '\t' -v OFS='\t' -v a="$2" -v b="$3" -v p="${4:-}" -v w="${5:-}" \
    '$6 == a && (p == "" || $2 == p) && (w == "" || $1 + 0 <= w + 0) { $6 = b } 1' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}
wave_steps() {
  local f m
  for f in "$CANCCU_HOME"/steps/*.visible; do
    m=${f##*/}; m=${m%.visible}; [[ $m =~ ^[0-9]+$ ]] && echo "$m"
  done
}
# wave_unaccepted: some change users see still lacks its accept
wave_unaccepted() {
  local m
  for m in $(wave_steps); do [ -n "$(wave_rows "$m" new)$(wave_rows "$m" asked)" ] && return 0; done
  return 1
}
wave_prs() { awk -F '\t' '{ printf "%sPR #%s", (NR > 1 ? ", " : ""), $2 }' <<<"$1"; }
# wave_status: canccu-status's lines
wave_status() {
  local m r
  for m in $(wave_steps); do
    r=$(wave_rows "$m" asked)
    [ -z "$r" ] || echo "wave accept: step $(step_get "$m" title): $(wave_prs "$r") (canccu-ship --wave)"
  done
}

# wave_ready <m> <wave>: that wave's list may be asked for. With a checkpoint: at it. Else once the
# wave is over and none of its units is still open.
wave_ready() {
  local m=$1 w=$2 ph k
  ph=$(step_get "$m" phase)
  case $ph in checkpoint|done) return 0 ;; esac
  [ -z "$(step_get "$m" checkpoint)" ] || return 1
  for k in "$CANCCU_HOME"/state/*; do
    k=${k##*/}; [ "$(st_get "$k" step)" = "$m" ] && ! is_step_run "$k" || continue
    k=$(st_get "$k" wave); (( ${k:-0} <= w )) && return 1
  done
  [ "$ph" = health ] || (( w < $(step_get "$m" wave) )) || [ -n "$(step_get "$m" "w${w}_end")" ]
}

# wave_ask <m> <wave>: one `ask wave-accept` for every change listed and not yet accepted. Rows
# up to wave <wave> become asked: a later wave still running keeps its rows for its own ask.
wave_ask() {
  local m=$1 t i r u="" how="\`canccu-ship --wave\`"
  t=$(step_get "$m" title) i=$(step_get "$m" checkpoint)
  [ -n "$i" ] || i=$(step_get "$m" epic)
  wave_mark "$m" new asked "" "$2"
  # the label the last wave accept left would make this one's answer an old event: label_by_user
  # needs a new labelling after va_at
  [ -n "$i" ] && [ "$i" = "$(step_get "$m" checkpoint)" ] && has_label "$i" accepted &&
    mut gh issue edit "$i" -R "$REPO" --remove-label accepted
  r=$(wave_rows "$m" asked)
  if [ -n "$i" ]; then
    accept_channel label && [ "$i" = "$(step_get "$m" checkpoint)" ] && how="label this issue \`accepted\`, or $how"
    comment_issue_url "$i" "$(printf '**Wave accept** for step %s: what users see, merged since the last one\n\n' "$t"
      awk -F '\t' '{ printf "- PR #%s: %s · try: %s\n", $2, $4, $5 }' <<<"$r"
      printf '\nAccept all: %s. Reject one: comment a line `no #<pr> <why>`; it becomes a fix issue. No release is tagged until this is answered.' "$how")"
    u=$COMMENT_URL
    [ -n "$u" ] || u=$(issue_url "$i")
  fi
  step_set "$m" va_at="$(now)" va_issue="$i"
  feed_settle "wave-accept-$m" "listed again"
  feed_open "wave-accept-$m" po ask wave-accept - - "${u:--}" "step $t: accept what users see: $(wave_prs "$r") (canccu-ship --wave)"
  log "step $t: wave accept asked for $(wave_prs "$r")${u:+ · $u}"
}

# wave_accept <m> <how>
wave_accept() {
  local r; r=$(wave_rows "$1" asked); [ -n "$r" ] || return 0
  wave_mark "$1" asked ok
  feed_settle "wave-accept-$1" "accepted"
  log "step $(step_get "$1" title): $(wave_prs "$r") accepted ($2)"
}

# wave_no <m> <pr> <why>: the rejected change becomes a fix issue of the next wave
wave_no() {
  local m=$1 pr=$2 why=$3 ms f
  [ -n "$(wave_rows "$m" asked | awk -F '\t' -v p="$pr" '$2 == p')" ] || return 1
  ms=$(step_get "$m" title)
  if [ "$(step_get "$m" phase)" = "done" ]; then
    for f in $(step_ids); do
      [ "$(step_get "$f" phase)" != "done" ] && { ms=$(step_get "$f" title); break; }
    done
  fi
  deep_issue "Fix: PR #$pr was not accepted" "$ms" "The product owner did not accept PR #$pr: ${why:-no reason given}" || return 1
  wave_mark "$m" asked no "$pr"
  [ -n "$(wave_rows "$m" asked)" ] || feed_settle "wave-accept-$m" "answered"
  log "step $(step_get "$m" title): PR #$pr not accepted; fix issue #${DEEP_ISSUE:-?}"
}

# wave_answers <m>: the product owner's `accepted` label or `no #<pr>` comment on the ask's issue
wave_answers() {
  local m=$1 i at j pr why
  i=$(step_get "$m" va_issue) at=$(step_get "$m" va_at)
  [ -n "$i" ] || return 0
  j=$(ghj issue view "$i" -R "$REPO" --json comments) || return 0
  while read -r pr why; do
    [ -n "$pr" ] && wave_no "$m" "$pr" "$why"
  done < <(jqr --arg u "$USER_LOGIN" --arg s "$(iso "${at:-0}")" --arg mk "$CANCCU_MARK" '
    .comments[] | select(.author.login == $u and .createdAt > $s and (.body | contains($mk) | not)) | .body' <<<"$j" |
    sed -nE 's/\r//; s/^[[:space:]*_-]*[Nn]o[[:space:]]+#([0-9]+)[[:space:]:,]*(.*)$/\1 \2/p')
  [ -n "$(wave_rows "$m" asked)" ] && [ "$i" = "$(step_get "$m" checkpoint)" ] && accept_channel label &&
    label_by_user "$i" accepted "$at" && wave_accept "$m" "the \`accepted\` label on #$i"
  return 0
}

# release_tag <m> <tag>: step_tag, held while a wave accept is open: nothing is released on silence.
# The held tag keeps the commit it was due on.
release_tag() {
  local m=$1 t=$2 sha
  wave_unaccepted || { step_tag "$m" "$t"; return 0; }
  mut git -C "$CLONE" fetch -q origin "$BASE_BRANCH"
  sha=$(guard 20 git -C "$CLONE" rev-parse "origin/$BASE_BRANCH" 2>/dev/null)
  t="$(step_get "$m" tag_held) $t:$sha"
  step_set "$m" tag_held="${t# }"
  log "step $(step_get "$m" title): tag $2 waits for the wave accept"
}
release_held() {
  local m h x
  wave_unaccepted && return 0
  for m in $(step_ids); do
    h=$(step_get "$m" tag_held); [ -n "$h" ] || continue
    step_set "$m" tag_held=
    for x in $h; do step_tag "$m" "${x%%:*}" "${x#*:}"; done
  done
}

# wave_accept_tick: once per pass, done steps included
wave_accept_tick() {
  local m w top
  for m in $(wave_steps); do
    top=
    for w in $(wave_rows "$m" new | cut -f1 | sort -nu); do
      wave_ready "$m" "$w" && top=$w
    done
    [ -z "$top" ] || wave_ask "$m" "$top"
    [ -z "$(wave_rows "$m" asked)" ] || wave_answers "$m"
  done
  release_held
}
