# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash
# The run engine's plumbing: guard, locks, tmux, repo lookup. Sourced by lib/canccu-common.sh and
# libexec/canccu-worker, never run. CODE_ROOT, WORKERS_DIR and TMUX_SESSION have no defaults here:
# lib/canccu-common.sh derives them from the project, so a value from another context never counts.

WORKER_CAP="${WORKER_CAP:-3}"
WORKER_REPO_CAP="${WORKER_REPO_CAP:-3}"
WORKER_EXCLUSIVE_RE="${WORKER_EXCLUSIVE_RE:-}"   # canccu-worker: issues matching it run one at a time per repo

# cron and fresh tmux servers start with a bare PATH: the host names its own dirs (EXTRA_PATH),
# added in front of PATH in the order named (the first one ends up first), each once, if it exists
_canccu_xp=()
IFS=: read -ra _canccu_xp <<<"${EXTRA_PATH:-}"
for (( _i=${#_canccu_xp[@]}-1; _i>=0; _i-- )); do
  _d=${_canccu_xp[_i]}
  case ":$PATH:" in *":$_d:"*) ;; *) [ -n "$_d" ] && [ -d "$_d" ] && PATH="$_d:$PATH" ;; esac
done
export PATH
[ -n "${WORKERS_DIR:-}" ] && mkdir -p "$WORKERS_DIR"

TAB=$'\t'
# ACT_WHY: the actions log's result when the command tracks itself (act_track)
# shellcheck disable=SC2034
die() { ACT_WHY="$*"; echo "$(basename "$0"): $*" >&2; exit 1; }

# guard <duration> <cmd...>: every gh, jq and python3 call goes through this. A wall-clock
# limit plus a virtual-memory cap, so a runaway kills itself, not the container.
GUARD_VMEM_KB="${GUARD_VMEM_KB:-2000000}"
guard() { ( guard_exec "$@" ); }
# guard_exec: the same, replacing the current (already forked) shell, so its pid is timeout's
guard_exec() {
  local t=$1; shift
  ulimit -v "$GUARD_VMEM_KB" && exec timeout -k 10 "$t" "$@"
}
# timed_exec <duration> <cmd...>: wall-clock limit only, replacing the current shell. For the
# worker's claude -p: ulimit -v breaks the Node test suites it runs (WebAssembly reserves far
# more address space than it uses); its budgets and the container cgroup bound its memory.
timed_exec() {
  local t=$1; shift
  exec timeout -k 10 "$t" "$@"
}

# mut_run <cmd...>: a write under guard's cap and 60 s. With MUT_UNCAPPED_SEC set (a push that fires
# the pre-push hook, #617) there is no ulimit -v: the project's check, a Node lint, reserves far
# more address space than it uses and dies under the 2 GB cap of gh and jq; the limit is its own.
mut_run() {
  if [ -n "${MUT_UNCAPPED_SEC:-}" ]; then ( timed_exec "$MUT_UNCAPPED_SEC" "$@" ); else guard 60 "$@"; fi
}

# prepush_limit <worktree>: the seconds a push there may take, or nothing: a pre-push hook of the
# worktree (written with PRE_PUSH_CMD on) runs in it, so its own PRE_PUSH_MAX_SEC plus a grace (#617).
prepush_limit() {
  local hook max
  [ -n "${PRE_PUSH_CMD:-}" ] || return 0
  hook=$(guard 20 git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)/canccu-hooks/pre-push
  [ -x "$hook" ] || return 0
  max=$(sed -n 's/^export .*PRE_PUSH_MAX_SEC=\([0-9]*\).*/\1/p' "$hook" 2>/dev/null | head -1)
  echo $(( ${max:-${PRE_PUSH_MAX_SEC:-600}} + ${CANCCU_PUSH_GRACE:-120} ))
}

new_uuid() { cat /proc/sys/kernel/random/uuid; }

# worker_settings <libexec>: a worker run's --settings: the nudge hook after each tool call, and,
# while the pre-push check is on, the guard that refuses --no-verify before a Bash call
worker_settings() {
  local pre=""
  [ -z "${WORKER_PRE_PUSH_CMD:-}" ] ||
    pre=",\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"$1/canccu-guard-hook\"}]}]"
  echo "{\"hooks\":{\"PostToolUse\":[{\"matcher\":\"*\",\"hooks\":[{\"type\":\"command\",\"command\":\"$1/canccu-nudge-hook\"}]}]$pre}}"
}

# prepush_setup <dir> <libexec>: a worker worktree's pre-push hook (#328), written at every run so a
# changed PRE_PUSH_CMD holds at once, and removed when it is unset. Set through the worktree's own
# config (extensions.worktreeConfig): the project clone and the leader's pushes keep their hooks.
# The project's own hooks (its hooks dir, .git/hooks or a core.hooksPath like .husky) keep running:
# each gets a forward in the new dir, and its own pre-push runs after the check.
prepush_setup() {
  local dir=$1 gd cd hd od h
  gd=$(git -C "$dir" rev-parse --absolute-git-dir 2>/dev/null) || return 0
  cd=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  [ "$gd" != "$cd" ] || return 0   # the clone itself
  hd=$gd/canccu-hooks
  # only our own setting goes, so the project's hooks dir is read below (and never the clone's)
  [ "$(git -C "$dir" config --get extensions.worktreeConfig 2>/dev/null)" = true ] &&
    [ "$(git -C "$dir" config --worktree --get core.hooksPath 2>/dev/null)" = "$hd" ] &&
    git -C "$dir" config --worktree --unset core.hooksPath
  rm -rf "$hd"
  [ -n "${WORKER_PRE_PUSH_CMD:-}" ] || return 0
  od=$(git -C "$dir" rev-parse --path-format=absolute --git-path hooks 2>/dev/null) || od=""
  mkdir -p "$hd" || return 0
  for h in "$od"/*; do
    [ -n "$od" ] && [ -f "$h" ] && [ -x "$h" ] && [[ ${h##*/} != *.* && ${h##*/} != pre-push ]] || continue
    printf '#!/bin/sh\n# written by canccu-worker: the project'"'"'s own hook\nexec %q "$@"\n' "$h" > "$hd/${h##*/}" && chmod +x "$hd/${h##*/}"
  done
  h=""; [ -n "$od" ] && [ -f "$od/pre-push" ] && [ -x "$od/pre-push" ] && h=$od/pre-push
  { printf '#!/usr/bin/env bash\n# written by canccu-worker at each run (PRE_PUSH_CMD, #328)\n'
    printf 'export PRE_PUSH_CMD=%q PRE_PUSH_MAX_SEC=%q PRE_PUSH_BASE=%q\n' "$WORKER_PRE_PUSH_CMD" "${WORKER_PRE_PUSH_MAX_SEC:-600}" "${WORKER_BASE_BRANCH:-main}"
    printf 'check=%q own=%q\n' "$2/canccu-pre-push" "$h"
    # the refs git sends on stdin go to the check and to the project's own pre-push, which runs after it
    cat <<'HOOK'
refs=$(cat)
feed() { [ -z "$refs" ] || printf '%s\n' "$refs"; }
feed | "$check" "$@" || exit 1
[ -z "$own" ] || feed | "$own" "$@"
HOOK
  } > "$hd/pre-push" && chmod +x "$hd/pre-push" && git -C "$dir" config extensions.worktreeConfig true &&
    git -C "$dir" config --worktree core.hooksPath "$hd"
}

# tree_pids <pid>: the pid and all its descendants. `timeout` puts claude in its own process
# group, so a tmux hangup or a plain `kill <wrapper>` never reaches it; walk the tree instead.
tree_pids() { local k; echo "$1"; for k in $(pgrep -P "$1" 2>/dev/null); do tree_pids "$k"; done; }
# tool_ticks <pid>: "<pid> <cpu ticks>" for each process the run's tools started: the tree below
# claude, the child of the run's `timeout`. Claude's own ticks are left out: it spends CPU while it
# hangs too, a test runner it started spends it only while it works (#26)
tool_ticks() {
  local p c="" f
  for p in $(tree_pids "$1"); do
    [ "$(cat "/proc/$p/comm" 2>/dev/null)" = timeout ] && { c=$(pgrep -P "$p" 2>/dev/null | head -n1); break; }
  done
  [ -n "$c" ] || return 0
  for p in $(tree_pids "$c"); do
    [ "$p" = "$c" ] && continue
    f=$(cat "/proc/$p/stat" 2>/dev/null) || continue
    # the fields after the command, which may hold spaces: utime and stime are the 12th and 13th
    read -ra f <<<"${f##*) }"
    echo "$p $(( f[11] + f[12] ))"
  done
}
# tools_busy <pid> <file>: a tool process of the run is new or spent CPU since the ticks in file
# (rewritten with the current ones)
tools_busy() {
  local now; now=$(tool_ticks "$1")
  printf '%s\n' "$now" > "$2.new"
  [ -n "$now" ] && awk 'FILENAME == ARGV[1] { t[$1] = $2; next } !($1 in t) || $2 > t[$1] { busy = 1 } END { exit !busy }' "$2" "$2.new" 2>/dev/null
  local r=$?; mv -f "$2.new" "$2"; return $r
}
# kill_tree <pid> [secs]: TERM the whole tree, KILL what is left after secs (3) s
kill_tree() {
  local pids; pids=$(tree_pids "$1")
  # shellcheck disable=SC2086
  kill -TERM $pids 2>/dev/null; sleep "${2:-3}"; kill -KILL $pids 2>/dev/null
  return 0
}

# rm_tree <dir>: a run's temp dir, whole. A Go module cache leaves its dirs read-only, which
# rm -rf alone cannot empty; --one-file-system keeps a mount a tool made inside it out of reach.
# Files a container wrote as root fail one by one: one line per tree, not tens of thousands (#320).
rm_tree() {
  local err n
  [ -e "$1" ] || return 0
  chmod -R u+w "$1" 2>/dev/null
  err=$(rm -rf --one-file-system "$1" 2>&1) && return 0
  # what is left, not rm's stderr lines: "Directory not empty" lines are no files
  n=$(find "$1" ! -type d 2>/dev/null | wc -l)
  echo "could not remove $n files under $1${err:+ (first: $(head -1 <<<"$err"))}" >&2
  return 1
}

# --- the run's own tmux server (#344)
# A tool the run starts that calls tmux (canccu-up under test, a dev server in a session) would
# otherwise land on the host's server, the dispatcher's own, and outlive the run there. The socket
# dir is a short one under /tmp, not in the run's temp dir: a unix socket path holds 107 bytes at
# most, which workers/tmp/<repo>-<key>.<pid>/tmux-<uid>/default can pass. The run's temp dir names
# it in .tmux, so the sweep ends the server of a run killed before its EXIT trap.
# run_tmux_start [run_tmp]: TMUX_TMPDIR a new dir of the run's own, in the global run_tmux. TMUX
# goes too: a client inside a pane (the run's window) takes TMUX's socket before TMUX_TMPDIR.
run_tmux_start() {
  unset TMUX TMUX_PANE
  run_tmux=$(mktemp -d /tmp/canccu-tmux.XXXXXX) || { run_tmux=""; return 1; }
  export TMUX_TMPDIR=$run_tmux
  [ -z "${1:-}" ] || printf '%s\n' "$run_tmux" > "$1/.tmux"
}
# tmux_dir_end <dir>: end every tmux server with a socket in dir (a run may name its own, -L x),
# then remove it. Only a dir run_tmux_start makes: a run writes its .tmux and may name any path.
tmux_dir_end() {
  local s
  [[ $1 =~ ^/tmp/canccu-tmux\.[A-Za-z0-9]+$ ]] && [ -d "$1" ] && [ ! -L "$1" ] || return 0
  for s in "$1"/tmux-*/*; do [ -S "$s" ] && timeout 10 tmux -S "$s" kill-server >/dev/null 2>&1; done
  rm -rf "$1"
}

# run_tmp_sweep: remove the temp dirs workers/tmp/<repo>-<key>.<pid> that their run left behind
# (killed before its EXIT trap finished); prints how many went. A dir stays while the lock
# <repo>-<key>.lock names its pid and that pid lives, and while it is younger than an hour: the
# run makes its dir right after it writes its pid to the lock, never before.
run_tmp_sweep() {
  local d name l n=0
  for d in "$WORKERS_DIR"/tmp/*; do
    [ -d "$d" ] || continue
    [ -n "$(find "$d" -maxdepth 0 -mmin +60 2>/dev/null)" ] || continue
    name=${d##*/} l=$WORKERS_DIR/${name%.*}.lock
    [ -e "$l" ] && [ "$(lock_get "$l" pid)" = "${name##*.}" ] && lock_pid_alive "$l" && continue
    tmux_dir_end "$(head -n1 "$d/.tmux" 2>/dev/null)"
    rm_tree "$d" && n=$((n + 1))
  done
  echo "$n"
}

# run_tag <key>: the tag of a run of this project, canccu_<project>_<key> (the project: the
# folder name of CANCCU_HOME, which the worker gets too). Its containers carry it as the label
# canccu.run or as their Compose project's name, which allows only [a-z0-9_-]: both parts are
# lowercased with every other character a "-". The project keeps its "_" and the key has none, so
# the last "_" ends the project and web, web_x and web-x never share a tag (each one's sweep
# would remove the other's containers). The tags before #317 had the project's "_" a "-": run_tag_old.
run_tag() {
  local p=${CANCCU_HOME##*/} k=$1
  p=${p,,} k=${k,,}
  echo "canccu_${p//[^a-z0-9_-]/-}_${k//[^a-z0-9-]/-}"
}

# Every repo under CODE_ROOT (a folder with .git, depth 1 or 2, symlinked folders included),
# relative to it. A repo reached twice is listed once, real folders before symlinks; the fixed
# depth means a symlink cycle cannot loop.
list_repos() {
  local d real pass seen=$'\n'
  for pass in real link; do
    for d in "$CODE_ROOT"/*/ "$CODE_ROOT"/*/*/; do
      [ -e "$d.git" ] || continue
      d=${d%/}
      [[ $pass == link ]] && [ ! -L "$d" ] && continue
      [[ $pass == real ]] && [ -L "$d" ] && continue
      real=$(realpath "$d")
      [[ $seen == *$'\n'"$real"$'\n'* ]] && continue
      seen+="$real"$'\n'
      echo "${d#"$CODE_ROOT"/}"
    done
  done
}

# resolve_repo <repo | workspace/repo> → absolute path. Fails if missing or ambiguous.
resolve_repo() {
  local want=${1%/} rel matches=()
  while read -r rel; do
    [[ $rel == "$want" || ${rel##*/} == "$want" ]] && matches+=("$rel")
  done < <(list_repos)
  case ${#matches[@]} in
    0) echo "no repo named '$want' under $CODE_ROOT" >&2; return 1 ;;
    1) echo "$CODE_ROOT/${matches[0]}" ;;
    *) echo "'$want' is ambiguous (${matches[*]}); use <workspace>/<repo>" >&2; return 1 ;;
  esac
}

# --- locks: key=value lines (repo, key, kind=worker, pid, pstart, window, session, wname, word,
# started, exclusive, isolated). An old install may have left kind=cc locks: they count as alive
# like any other, but are never this engine's to kill.

lock_path() { echo "$WORKERS_DIR/$1-$2.lock"; }
# lock_get <file> <key>: the key's first value. Pure bash: every pass reads every lock many times.
lock_get() {
  local l
  [ -r "$1" ] || return 0
  while IFS= read -r l || [ -n "$l" ]; do
    [[ $l == "$2="* ]] && { printf '%s\n' "${l#"$2="}"; return 0; }
  done < "$1"
  return 0
}

# proc_start <pid>: the process's start time in clock ticks since boot (/proc/<pid>/stat field 22;
# the fields are counted after the last ")", since the command name may contain spaces)
proc_start() {
  local s; { s=$(< "/proc/$1/stat"); } 2>/dev/null || return 1
  s=${s##*) }
  # shellcheck disable=SC2086
  set -- $s; [ -n "${20:-}" ] && echo "${20}"
}

# lock_pid_alive <lock>: its pid runs and, when the lock recorded one, with the same start time,
# so a pid reused after a reboot is not mistaken for the run
lock_pid_alive() {
  local pid ps; pid=$(lock_get "$1" pid); ps=$(lock_get "$1" pstart)
  [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || return 1
  [ -z "$ps" ] || [ "$(proc_start "$pid")" = "$ps" ]
}
# lock_window_alive <lock>: its window id exists and, when the lock recorded them, still has the
# same session and name, so a window id reused after a tmux restart is not mistaken for the run
lock_window_alive() {
  local win ses name; win=$(lock_get "$1" window); ses=$(lock_get "$1" session); name=$(lock_get "$1" wname)
  [ -n "$win" ] || return 1
  tmux list-windows -a -F "#{window_id}${TAB}#{session_name}${TAB}#{window_name}" 2>/dev/null |
    awk -F '\t' -v w="$win" -v s="$ses" -v n="$name" \
      '$1 == w && (s == "" || $2 == s) && (n == "" || $3 == n) { f = 1 } END { exit !f }'
}
# A lock is alive while its process runs or its tmux window still exists.
lock_alive() { lock_pid_alive "$1" || lock_window_alive "$1"; }

# --- tmux

# tmux_env: -e flags that carry this process's settings into a new window. The tmux server's
# environment is the one it started with, so without them a WORKERS_DIR or TMUX_SESSION
# override (canccu-dispatch) is lost inside the run and its state lands in the default dir.
# Credentials never travel this way: GH_TOKEN, GITHUB_TOKEN and the old WORKER_GH_TOKEN_FILE are
# always sent empty, so a value the tmux server inherited when it started is overridden too.
# tmux_gh_env: -e flags for the gh config dir (GH_CONFIG_DIR: a canccu project's own login, a
# path, never a token), its owner (CANCCU_GH_OWNER) and git's environment config
# (GIT_CONFIG_COUNT/KEY_n/VALUE_n: its credential helper). Always sent, empty when unset, so a
# window never inherits another project's from the tmux server. tmux_env and canccu-up use it.
tmux_gh_env() {
  local v
  printf '%s\0' -e "GH_CONFIG_DIR=${GH_CONFIG_DIR:-}" -e "GIT_CONFIG_COUNT=${GIT_CONFIG_COUNT:-}" \
    -e "CANCCU_GH_OWNER=${CANCCU_GH_OWNER:-}"
  for v in $(compgen -v GIT_CONFIG_KEY_) $(compgen -v GIT_CONFIG_VALUE_); do printf '%s\0' -e "$v=${!v}"; done
}
# tmux_token_blanks: -e flags that blank the token variables
tmux_token_blanks() { local v; for v in GH_TOKEN GITHUB_TOKEN WORKER_GH_TOKEN_FILE REVIEWER_TOKEN_FILE; do printf '%s\0' -e "$v="; done; }
tmux_env() {
  local v
  for v in PATH CANCCU_HOME CODE_ROOT WORKERS_DIR TMUX_SESSION GUARD_VMEM_KB $(compgen -v WORKER_); do
    case $v in WORKER_RULES|WORKER_GH_TOKEN_FILE) continue ;; esac
    [ -n "${!v+x}" ] && printf '%s\0' -e "$v=${!v}"
  done
  tmux_gh_env
  tmux_token_blanks
}
# without_gh_env <cmd...>: run it without the gh config dir, its owner and git's environment
# config. For a tmux client that may start the server (new-session): the server keeps that
# client's environment as its global one, which every later session, canccu or not, inherits.
# The new session's own panes get the values through -e.
without_gh_env() {
  local u=(-u GH_CONFIG_DIR -u CANCCU_GH_OWNER -u GIT_CONFIG_COUNT) v
  for v in $(compgen -v GIT_CONFIG_KEY_) $(compgen -v GIT_CONFIG_VALUE_); do u+=(-u "$v"); done
  env "${u[@]}" "$@"
}

# tmux_window <name> <dir> <cmd...>: detached window in session $TMUX_SESSION; prints its window id.
tmux_window() {
  local name=$1 dir=$2 env; shift 2
  mapfile -d '' env < <(tmux_env)
  if tmux has-session -t "=$TMUX_SESSION" 2>/dev/null; then
    tmux new-window -d -P -F '#{window_id}' -t "=$TMUX_SESSION:" -n "$name" -c "$dir" "${env[@]}" "$@"
  else
    without_gh_env tmux new-session -d -P -F '#{window_id}' -s "$TMUX_SESSION" -n "$name" -c "$dir" "${env[@]}" "$@"
  fi
}

window_by_name() {
  tmux list-windows -t "=$TMUX_SESSION" -F '#{window_id} #{window_name}' 2>/dev/null |
    awk -v n="$1" '$2 == n { print $1; exit }'
}

ago() {
  local s=$(( ${CANCCU_NOW:-$(date +%s)} - $1 ))   # CANCCU_NOW: the tests' clock
  if   (( s < 60 ));    then echo "${s}s"
  elif (( s < 3600 ));  then echo "$((s / 60))m"
  elif (( s < 86400 )); then echo "$((s / 3600))h"
  else echo "$((s / 86400))d"; fi
}

# run_cost_share <cost file> <reported cost or ?> <fresh|resume>: the cost the run's spend.log line
# carries. claude's result cost covers the whole session, the earlier runs included, so a resumed
# run logs the reported total minus the total the session's last run reported (the cost file, which
# goes with the session id), never below 0. No such total (a session from before this fix) logs the
# reported cost. The file is left holding this run's total, or removed when the cost is unknown.
run_cost_share() {
  local cfile=$1 cost=$2 how=$3 prior num='^[0-9]+(\.[0-9]+)?$'
  [[ $cost =~ $num ]] || { rm -f "$cfile"; echo "?"; return; }
  prior=$(cat "$cfile" 2>/dev/null) || prior=
  echo "$cost" > "$cfile"
  if [ "$how" = resume ] && [[ $prior =~ $num ]]; then
    awk -v c="$cost" -v p="$prior" 'BEGIN { d = c - p; printf "%.2f\n", (d < 0 ? 0 : d) }'
  else echo "$cost"; fi
}
