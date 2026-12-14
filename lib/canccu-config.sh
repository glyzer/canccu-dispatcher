# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash
# _canccu_lib, _canccu_hp, _canccu_hpf and _canccu_cfg_ghdir are canccu-common.sh's; the keys set
# here are read by the files that source it
# shellcheck disable=SC2154,SC2034
# Reading the config files, at load and again when one changed (docs/reference/config.md, "When a
# change applies"). Sourced by canccu-common.sh, which sets _canccu_lib, _canccu_hp and
# _canccu_hpf (the host profile and its file) before it calls canccu_load_config.

# canccu_load_config: the defaults, the host profile, ~/.canccu/config, the project's rules, its
# config. TOTAL_CAP is the global files' (a project cannot raise it); HOST_PROFILE is fixed
# before any of them: neither a profile nor a later file changes it.
canccu_load_config() {
  local total
  # shellcheck source=canccu-config.default
  . "$_canccu_lib/canccu-config.default"
  # shellcheck source=/dev/null
  [ -n "$_canccu_hpf" ] && . "$_canccu_hpf"
  # shellcheck source=/dev/null
  [ -f "$CANCCU_ROOT/config" ] && . "$CANCCU_ROOT/config"
  total=$TOTAL_CAP
  # shellcheck source=/dev/null
  . "$CANCCU_HOME/rules"
  # shellcheck source=/dev/null
  . "$CANCCU_HOME/config"
  TOTAL_CAP=$total HOST_PROFILE=$_canccu_hp
  # an emptied BASE_BRANCH would make every origin/<branch> a bare origin/
  BASE_BRANCH=${BASE_BRANCH:-main}
}
# canccu_cfg_files: the four files a user edits (the defaults change only with an update, which
# restarts the dispatcher anyway)
canccu_cfg_files() { printf '%s\n' "$_canccu_hpf" "$CANCCU_ROOT/config" "$CANCCU_HOME/rules" "$CANCCU_HOME/config"; }
# Keys a release removed. A stale line is harmless (the files are sourced), so it only warns.
CANCCU_RETIRED_KEYS="CONTEXT_PACK_MODEL BUDGET_PACK REVIEW_BRAKE"
# canccu_retired_lines [key]: one warning per retired key and config file that sets it
canccu_retired_lines() {
  local k f
  for k in ${1:-$CANCCU_RETIRED_KEYS}; do
    while IFS= read -r f; do
      [ -n "$f" ] && [ -f "$f" ] && grep -qE "(^|;)[[:space:]]*(export[[:space:]]+)?$k=" "$f" &&
        echo "$(canccu_tilde "$f"): $k was removed in 1.2; delete the line (it has no effect)"
    done < <(canccu_cfg_files)
  done
}
# one line per key: with the key in two files, two texts under one warn_once key would log every pass
retired_keys_warn() {
  local k l
  for k in $CANCCU_RETIRED_KEYS; do
    l=$(canccu_retired_lines "$k" | head -n1)
    [ -z "$l" ] || warn_once "retired-$k" "$l"
  done
}
# canccu_cfg_stamp: their inodes and modification times to the nanosecond, 0 for a file that is
# not there: whole seconds missed a `config set` in the second of the last read
canccu_cfg_stamp() {
  local f
  while IFS= read -r f; do
    if [ -n "$f" ] && [ -f "$f" ]; then stat -c '%i:%y' "$f" | tr ' ' _; else echo 0; fi
  done < <(canccu_cfg_files) | tr '\n' ' '
}
# canccu_reload_config: read the files again when one changed since the last read, between two
# passes. A file with a syntax error keeps every value as it is (a half-read config is worse than
# an old one). REPO, CLONE and the gh login were used to set up this process: a change to them is
# undone and needs a restart. GH_CONFIG_DIR is compared as the files set it (_canccu_cfg_ghdir);
# the variable itself holds the dir canccu-common.sh derived and exported from it.
canccu_reload_config() {
  local stamp f repo=$REPO clone=$CLONE gh=${GH_CONFIG_DIR-} gh_set=${GH_CONFIG_DIR+x} k
  stamp=$(canccu_cfg_stamp)
  [ "$stamp" = "$CANCCU_CFG_STAMP" ] && return 0
  CANCCU_CFG_STAMP=$stamp
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    bash -n "$f" 2>/dev/null && continue
    warn_once config-syntax "$(canccu_tilde "$f"): syntax error; the dispatcher keeps the values it has"
    return 0
  done < <(canccu_cfg_files)
  canccu_load_config
  for k in REPO CLONE GH_CONFIG_DIR; do
    case $k in
      REPO) [ "$REPO" = "$repo" ] && continue; REPO=$repo ;;
      CLONE) [ "$CLONE" = "$clone" ] && continue; CLONE=$clone ;;
      GH_CONFIG_DIR) [ "${GH_CONFIG_DIR-}" = "$_canccu_cfg_ghdir" ] && continue ;;
    esac
    warn_once "config-restart-$k" "$k changed in the config: restart the dispatcher to apply it"
  done
  if [ -n "$gh_set" ]; then GH_CONFIG_DIR=$gh; else unset GH_CONFIG_DIR; fi
  log "config read again"
}
