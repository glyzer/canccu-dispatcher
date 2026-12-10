# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash
# repo_check: what the target repo still lacks of docs/repo-contract.md, read with GET calls only
# (canccu-init --check, canccu-dispatcher doctor --project). Sourced by canccu-common.sh, for the
# project it loaded. It never fixes anything: the project's narrow token may not write settings.

RC_DOCS=https://github.com/glyzer/canccu-dispatcher/blob/main/docs

# _rc_get <gh args...>: one read through ghj; its output in RC_OUT, gh's error in RC_ERR. Not
# called in $(…), which would lose both.
_rc_get() {
  local f rc
  f=$(mktemp 2>/dev/null) || { RC_OUT="" RC_ERR="mktemp failed"; return 1; }
  RC_OUT=$(ghj "$@" 2>"$f"); rc=$?
  RC_ERR=$(<"$f"); rm -f "$f"
  return "$rc"
}
# _rc_code: the HTTP status of the last failed read, or nothing (no answer at all)
_rc_code() { grep -oE 'HTTP [0-9]{3}' <<<"$RC_ERR" | head -1 | cut -c6-; }
_rc_404() { [ "$(_rc_code)" = 404 ]; }
_rc() { printf '%s\t%s\n' "$1" "$2"; }
_rc_unknown() { _rc unknown "$1: unknown ($(oneline 80 "${RC_ERR:-no output}"))"; }
# _rc_blob <file>: its git blob sha, which the contents API gives as .sha; computed here, as git
# hash-object does, so it needs no repo and no git on the way
_rc_blob() { { printf 'blob %s\0' "$(stat -c %s "$1")"; cat "$1"; } | sha1sum | cut -d' ' -f1; }

# _rc_md <file> <snippet name> [<state> <heading>]...: the file on the base branch, and each
# heading the prompts name in it. A heading line at any # level that holds the text counts: a
# repo's own CLAUDE.md may say "### `<n>` — take issue n" or name all three in one heading.
_rc_md() {
  local f=$1 s="templates/repo/$2.snippet.md" text size body
  shift 2
  if ! _rc_get api "repos/$REPO/contents/$f?ref=$BASE_BRANCH" --jq '.size, .content'; then
    if _rc_404; then _rc missing "$f is not on $BASE_BRANCH: make it from $s: $RC_DOCS/repo-contract.md"
    else _rc_unknown "$f"; fi
    return 0
  fi
  # the first line is the size. The API gives no content for a file over 1 MB, which says nothing
  # of its sections; an empty file (size 0) has none
  size=${RC_OUT%%$'\n'*} body=${RC_OUT#"$size"}
  [ -n "${body//[[:space:]]/}" ] || [ "$size" = 0 ] || { RC_ERR="no content: a file over 1 MB?"; _rc_unknown "$f"; return 0; }
  # a "#" line in a fenced block is a shell comment, not a heading. A fence ends only at its own
  # mark, at least as long as the one that opened it
  text=$(base64 -d <<<"$body" 2>/dev/null | awk '
    match($0, /^[[:space:]]*(```+|~~~+)/) {
      m = substr($0, 1, RLENGTH); sub(/^[[:space:]]*/, "", m)
      if (open == "") { open = m; next }
      if (index(m, open) == 1 && substr($0, RLENGTH + 1) ~ /^[[:space:]]*$/) { open = ""; next }
    }
    open == ""' | grep -E '^#{1,6}[[:space:]]')
  while [ $# -ge 2 ]; do
    grep -qF -- "$2" <<<"$text" || _rc "$1" "$f has no section $2: copy it from $s: $RC_DOCS/repo-contract.md"
    shift 2
  done
}

# repo_check <tree>: one line per finding, "<state>\t<text>", state missing, unknown or note;
# nothing for a piece that is there. Only a missing line asks for a fix: unknown is what the
# narrow token cannot read (variables, protection), a note what a repo may well have chosen.
repo_check() {
  local tree=$1 d=$RC_DOCS am f p n t rules="" ru="" prot="" pu="" pread=0 miss="" pub=0
  if ! _rc_get api "repos/$REPO" --jq '.allow_auto_merge, .private'; then
    # a rate limit says 403 too, and is no answer about the repo
    if [[ $(_rc_code) =~ ^(401|403|404)$ ]] && ! grep -qi 'rate limit' <<<"$RC_ERR"; then
      _rc missing "the repo $REPO is not reachable with this project's gh login: $d/reference/projects.md#a-narrow-token-per-project"
    else _rc_unknown repo; fi
    return 0
  fi
  am=${RC_OUT%%$'\n'*}
  # only a literal false is public: a missing answer must not ask a private repo for a policy
  [ "${RC_OUT#*$'\n'}" = false ] && pub=1

  if [ -z "$REVIEWER_LOGIN" ]; then
    _rc missing "REVIEWER_LOGIN is not set ($(login_where)): $d/getting-started.md"
  else
    t="$REVIEWER_LOGIN has no write access to $REPO: add it as a collaborator and accept the invitation as the bot: $d/repo-contract.md"
    if _rc_get api "repos/$REPO/collaborators/$REVIEWER_LOGIN/permission" --jq .permission; then
      [[ $RC_OUT =~ ^(write|admin)$ ]] || _rc missing "$t"
    elif _rc_404; then _rc missing "$t"
    else _rc_unknown bot; fi
    if _rc_get api "repos/$REPO/actions/variables/REVIEWER_LOGIN" --jq .value; then
      [ "$RC_OUT" = "$REVIEWER_LOGIN" ] || _rc missing "the repo variable REVIEWER_LOGIN is $RC_OUT, not $REVIEWER_LOGIN: $d/repo-contract.md"
    elif _rc_404; then _rc missing "the repo variable REVIEWER_LOGIN is not set: $d/repo-contract.md"
    else _rc_unknown variable; fi
  fi

  while IFS= read -r f; do
    p=.github/${f#"$tree/templates/repo/.github/"}
    if _rc_get api "repos/$REPO/contents/$p?ref=$BASE_BRANCH" --jq .sha; then
      [ "$RC_OUT" = "$(_rc_blob "$f")" ] || _rc note "$p differs from this version's template (changed by you, or older)"
    elif _rc_404; then _rc missing "$p is not on $BASE_BRANCH: copy it from templates/repo/.github/: $d/repo-contract.md"
    else _rc_unknown "review gate $p"; fi
  done < <(find "$tree/templates/repo/.github" -type f | sort)

  _rc_md CLAUDE.md CLAUDE missing '`<n>`' missing '`execute`' missing '`finish`'
  _rc_md AGENTS.md AGENTS missing 'PR body' note 'Comment rule' note 'File-size rule'

  t="no check named CI on the latest commit of $BASE_BRANCH: $d/repo-contract.md"
  if _rc_get api "repos/$REPO/commits/$BASE_BRANCH/check-runs?check_name=CI" --jq .total_count; then
    [ "$RC_OUT" != 0 ] || _rc missing "$t"
  elif _rc_404; then _rc missing "$t"
  else _rc_unknown CI; fi

  # a check may be required by a ruleset or by the classic protection; the protection is read only
  # for a check the rules lack, as the narrow token often cannot read it
  if _rc_get api "repos/$REPO/rules/branches/$BASE_BRANCH" --jq '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context'; then
    rules=$RC_OUT
  elif ! _rc_404; then ru=$RC_ERR; fi
  for n in $(printf '%s\n' CI $REVIEW_CHECKS | awk 'NF && !s[$0]++'); do
    grep -qxF -- "$n" <<<"$rules" && continue
    if (( ! pread )); then
      pread=1
      if _rc_get api "repos/$REPO/branches/$BASE_BRANCH/protection" --jq '.required_status_checks | ((.contexts // [])[]), ((.checks // [])[].context)'; then
        prot=$RC_OUT
      elif ! _rc_404; then pu=$RC_ERR; fi
    fi
    grep -qxF -- "$n" <<<"$prot" && continue
    if [ -n "$pu$ru" ]; then RC_ERR=${pu:-$ru}; _rc_unknown "required $n"
    else _rc missing "the check $n is not required on $BASE_BRANCH: add it to a ruleset: $d/repo-contract.md"; fi
  done

  # GitHub blocks pull_request_target in a public repo without an event policy for the gate's
  # workflow: the check then never reports and nothing merges
  if (( pub )); then
    if _rc_get api "repos/$REPO/actions/policies" --paginate --jq ".policies[] | select(.name == \"$GP_NAME\") | .id"; then
      [ -n "$RC_OUT" ] || _rc missing "no Actions event policy \"$GP_NAME\" on the public repo $REPO (GitHub blocks pull_request_target without it, so review-gate never reports): create it as an admin: $(gp_command "$REPO"): $d/repo-contract.md"
    else _rc_unknown policy; fi
  fi

  [ "$am" != false ] || _rc note "auto-merge is off: the dispatcher merges directly"

  if _rc_get label list -R "$REPO" -L 300 --json name; then
    f=$(jqr '.[].name' <<<"$RC_OUT")
    for n in $CANCCU_LABELS; do grep -qxF -- "$n" <<<"$f" || miss+=", $n"; done
    [ -z "$miss" ] || _rc missing "labels missing: ${miss#, } (canccu-dispatch creates them on its next pass)"
  else _rc_unknown labels; fi
  if f=$(stray_labels); then
    [ -z "$f" ] || _rc note "old labels on open items: $f (canccu-dispatcher migrate-labels rewrites them)"
  else _rc_unknown "old labels"; fi
  return 0
}
