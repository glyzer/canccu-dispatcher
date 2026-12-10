# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash
# The Actions event policy of the review gate. Since 2026-12-02 GitHub blocks pull_request_target
# in a public repo unless a policy lets the workflow file use it; without one the review-gate
# check never reports and nothing merges (docs/repo-contract.md). One body here, so canccu-init,
# its --check and tests/scenarios/setup name the same policy. Plain gh only: the scenario setup
# sources this without a project.

GP_NAME="review-gate events"

gp_body() {
  jq -nc --arg n "$GP_NAME" '{name: $n, enforcement: "active",
    conditions: {workflow_path: {include: [".github/workflows/review-gate.yml"], exclude: []}},
    rules: [{type: "restrict_action_events",
      parameters: {allowed_events: ["pull_request_target", "pull_request", "issue_comment", "merge_group"]}}]}'
}

# gp_command <owner/repo>: the call that makes the policy, for a person with admin on the repo
gp_command() { printf "gh api -X POST repos/%s/actions/policies --input - <<<'%s'" "$1" "$(gp_body)"; }

# gp_apply <owner/repo>: lists first, then updates the policy of that name or creates it, so a
# second run makes no second policy. Leaves created or updated in GP_RES; on failure returns 1
# with GP_ERR set. Never called in $(…), which would lose both.
# shellcheck disable=SC2034  # GP_RES and GP_ERR are read by the callers
gp_apply() {
  local id e
  GP_RES="" GP_ERR=""
  # --paginate: the policy may sit past the first page, and a second one would be made. stderr stays
  # out of the id (a gh notice there would become the id of the PUT); it is the error text on failure.
  e=$(mktemp) || { GP_ERR="mktemp failed"; return 1; }
  id=$(timeout 30 gh api "repos/$1/actions/policies" --paginate --jq ".policies[] | select(.name == \"$GP_NAME\") | .id" 2>"$e") ||
    { GP_ERR=$(<"$e"); rm -f "$e"; return 1; }
  rm -f "$e"
  id=${id%%$'\n'*}
  if [ -n "$id" ]; then
    GP_ERR=$(timeout 30 gh api -X PUT "repos/$1/actions/policies/$id" --input - <<<"$(gp_body)" 2>&1 >/dev/null) || return 1
    GP_RES=updated
  else
    GP_ERR=$(timeout 30 gh api -X POST "repos/$1/actions/policies" --input - <<<"$(gp_body)" 2>&1 >/dev/null) || return 1
    GP_RES=created
  fi
}
