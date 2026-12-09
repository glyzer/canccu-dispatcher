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

# gp_list <owner/repo>: the id of the policy of that name (nothing: there is none); fails when
# the list cannot be read, its error left in GP_ERR
gp_list() {
  local out
  out=$(timeout 30 gh api "repos/$1/actions/policies" --jq ".policies[] | select(.name == \"$GP_NAME\") | .id" 2>&1) ||
    { GP_ERR=$out; return 1; }
  printf '%s\n' "$out" | head -1
}

# gp_apply <owner/repo>: lists first, then updates the policy of that name or creates it, so a
# second run makes no second policy; prints created or updated. Fails with GP_ERR set.
gp_apply() {
  local id
  id=$(gp_list "$1") || return 1
  if [ -n "$id" ]; then
    GP_ERR=$(gp_body | timeout 30 gh api -X PUT "repos/$1/actions/policies/$id" --input - 2>&1 >/dev/null) || return 1
    echo updated
  else
    GP_ERR=$(gp_body | timeout 30 gh api -X POST "repos/$1/actions/policies" --input - 2>&1 >/dev/null) || return 1
    echo created
  fi
}
