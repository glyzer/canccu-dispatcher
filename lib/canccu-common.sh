# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck shell=bash disable=SC2034  # its globals are used by the parts it sources
# Shared by the canccu-* scripts (canccu-dispatch and friends). Sourced, never run. docs/canccu-dispatch.md
# is the spec. Every GitHub read goes through ghj, every write (GitHub, git, the run engine)
# through mut, which only prints under --dry-run (CANCCU_DRY=1).

_canccu_lib=$(dirname "${BASH_SOURCE[0]}")
# shellcheck source=canccu-version.sh
. "$_canccu_lib/canccu-version.sh"
CANCCU_VERSION=$(canccu_version "$_canccu_lib/..")
# ---------------------------------------------------------------- the project (profile)
# shellcheck source=canccu-projects.sh
. "$_canccu_lib/canccu-projects.sh"
_canccu_die() { echo "$(basename "$0"): $*" >&2; exit 1; }
# --help as the command's first argument: its header comment (the usage), and nothing runs
canccu_help() { sed -n '3,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$1"; exit 0; }
[ "${1:-}" = --help ] && canccu_help "$0"
# The calling command's leading --project <name> (or --project=<name>) picks the project; it is
# taken off the command's arguments (a sourced file shifts its caller's). Else CANCCU_PROJECT,
# else default-project, else the only project; otherwise refuse with the list.
while :; do
  case ${1:-} in
    --project) [ $# -ge 2 ] || _canccu_die "--project needs a name"; CANCCU_PROJECT=$2; shift 2 ;;
    --project=*) CANCCU_PROJECT=${1#--project=}; shift ;;
    *) break ;;
  esac
done
_canccu_list=$(canccu_profiles | tr '\n' ' '); _canccu_list=${_canccu_list% }
if [ -z "${CANCCU_PROJECT:-}" ]; then
  CANCCU_PROJECT=$(canccu_default_profile)
  if [ -z "$CANCCU_PROJECT" ]; then
    [ -n "$_canccu_list" ] || _canccu_die "no project in ${CANCCU_ROOT/#$HOME/\~}/projects: canccu-init <name> <owner/repo> creates one"
    _canccu_die "several projects and no ${CANCCU_ROOT/#$HOME/\~}/default-project: pick one with --project <name> (or CANCCU_PROJECT). Projects: $_canccu_list"
  fi
fi
canccu_valid_name "$CANCCU_PROJECT" || _canccu_die "'$CANCCU_PROJECT' is no project name (a-z, 0-9, - and _). Projects: ${_canccu_list:-none}"
[ -f "$CANCCU_ROOT/projects/$CANCCU_PROJECT/config" ] ||
  _canccu_die "no project '$CANCCU_PROJECT' (${CANCCU_ROOT/#$HOME/\~}/projects/$CANCCU_PROJECT/config). Projects: ${_canccu_list:-none}"
CANCCU_HOME=$CANCCU_ROOT/projects/$CANCCU_PROJECT
[ -f "$CANCCU_HOME/rules" ] ||
  _canccu_die "project '$CANCCU_PROJECT' has no rules file (${CANCCU_HOME/#$HOME/\~}/rules); copy $(canccu_tilde "$(realpath -m "$_canccu_lib/..")")/profiles/default/rules there"
# GH_CONFIG_DIR is a project key (the project's own gh login): what the caller's environment
# held is put aside, and only the config files below can set it
_canccu_env_ghdir=${GH_CONFIG_DIR-} _canccu_env_ghdir_set=${GH_CONFIG_DIR+x} _canccu_env_owner=${CANCCU_GH_OWNER:-}
unset GH_CONFIG_DIR CANCCU_GH_OWNER
# the host profile is fixed once, before the config files (lib/canccu-config.sh)
_canccu_hp=$(canccu_host_profile) _canccu_hpf=""
if [ -n "$_canccu_hp" ]; then
  _canccu_hpf=$(canccu_host_conf "$_canccu_hp") ||
    _canccu_die "no host profile '$_canccu_hp' ($(canccu_host_where)). Profiles: $(canccu_host_profiles)"
fi
# shellcheck source=canccu-config.sh
. "$_canccu_lib/canccu-config.sh"
canccu_load_config
CANCCU_CFG_STAMP=$(canccu_cfg_stamp) _canccu_cfg_ghdir=$GH_CONFIG_DIR
[ -n "$REPO" ] && [ -n "$CLONE" ] || _canccu_die "project '$CANCCU_PROJECT': REPO and CLONE must be set in ${CANCCU_HOME/#$HOME/\~}/config"

# ---------------------------------------------------------------- the project's gh credential
# docs/canccu-dispatch.md, "A narrow token per project". CANCCU_GH_DIR: the gh config dir this
# project's gh and git calls use, logged in with its own fine-grained token: GH_CONFIG_DIR from
# its config, else ~/.canccu/projects/<name>/gh when that dir exists. It is exported, so every
# gh call of this process and of every run it starts (through the engine and tmux_env) uses it,
# and git reaches GitHub through gh's credential helper for it. Empty: no config dir, today's
# default gh login (canccu-status warns).
# canccu_git_via_gh: git's GitHub credential is gh's for GH_CONFIG_DIR, whatever helper the
# user's git config names (the empty value resets that list), and an ssh remote of github.com
# goes over https, so a push uses the project's token too. Through git's environment config
# (GIT_CONFIG_COUNT/KEY_n/VALUE_n, after what is there), never a config file. The entries are
# known by key and value (CANCCU_GIT_KV): canccu_git_strip takes them out again, so they are
# added once and never outlive the project that set them.
CANCCU_GIT_KV='credential.https://github.com.helper=
credential.https://github.com.helper=!gh auth git-credential
url.https://github.com/.insteadOf=git@github.com:
url.https://github.com/.insteadOf=ssh://git@github.com/'
canccu_git_strip() {
  local n=${GIT_CONFIG_COUNT:-0} i k v keys=() vals=()
  [[ $n =~ ^[0-9]+$ ]] || n=0
  for ((i = 0; i < n; i++)); do
    k=GIT_CONFIG_KEY_$i v=GIT_CONFIG_VALUE_$i
    grep -qxF -- "${!k:-}=${!v:-}" <<<"$CANCCU_GIT_KV" || { keys+=("${!k:-}"); vals+=("${!v:-}"); }
    unset "$k" "$v"
  done
  for ((i = 0; i < ${#keys[@]}; i++)); do export "GIT_CONFIG_KEY_$i=${keys[i]}" "GIT_CONFIG_VALUE_$i=${vals[i]}"; done
  if (( ${#keys[@]} )); then export GIT_CONFIG_COUNT=${#keys[@]}; else unset GIT_CONFIG_COUNT; fi
}
canccu_git_via_gh() {
  local n kv
  canccu_git_strip; n=${GIT_CONFIG_COUNT:-0}
  while IFS= read -r kv; do
    export "GIT_CONFIG_KEY_$n=${kv%%=*}" "GIT_CONFIG_VALUE_$n=${kv#*=}"; n=$((n + 1))
  done <<<"$CANCCU_GIT_KV"
  export GIT_CONFIG_COUNT=$n
}
# CANCCU_GH_OWNER marks GH_CONFIG_DIR and the git entries as a canccu project's: it travels with
# them (tmux_env, canccu-up), so a project that inherits another one's drops them, wherever
# that dir lives.
CANCCU_GH_DIR=${GH_CONFIG_DIR:-}
[ -z "$CANCCU_GH_DIR" ] && [ -d "$CANCCU_HOME/gh" ] && CANCCU_GH_DIR=$CANCCU_HOME/gh
if [ -n "$CANCCU_GH_DIR" ]; then
  export GH_CONFIG_DIR=$CANCCU_GH_DIR CANCCU_GH_OWNER=$CANCCU_PROJECT
  # a token in the environment would win over the config dir (the reviewer's is set per call)
  unset GH_TOKEN GITHUB_TOKEN
  canccu_git_via_gh
else
  unset GH_CONFIG_DIR
  # today's default login. What a canccu project set (marked by its owner, or a dir under
  # projects/: a tmux server another project's dispatcher started) is never this project's:
  # its dir and its git entries go; a GH_CONFIG_DIR of the user's own stays.
  if [ -n "$_canccu_env_owner" ] || [[ $_canccu_env_ghdir == "$CANCCU_ROOT"/projects/* ]]; then canccu_git_strip
  elif [ -n "$_canccu_env_ghdir_set" ]; then export GH_CONFIG_DIR=$_canccu_env_ghdir; fi
fi
# the engine resolves the repo by folder name under CODE_ROOT
TMUX_SESSION=$(canccu_session "$CANCCU_PROJECT")
export CANCCU_HOME WORKERS_DIR="$CANCCU_HOME/workers" TMUX_SESSION CODE_ROOT
CODE_ROOT=$(dirname "$CLONE")
# shellcheck source=canccu-actionslog.sh
. "$_canccu_lib/canccu-actionslog.sh"
# shellcheck source=canccu-engine.sh
. "$_canccu_lib/canccu-engine.sh"

CANCCU_WORKER=${CANCCU_WORKER:-$_canccu_lib/../libexec/canccu-worker}
CANCCU_DRY=${CANCCU_DRY:-0}
CANCCU_MARK='<!-- canccu-dispatch -->'
REPO_NAME=$(basename "$CLONE")
DRY_STARTED=0

now() { echo "${CANCCU_NOW:-$(date +%s)}"; }
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
# iso_epoch <ISO time>: its epoch; nothing for an empty or unreadable time (date -d "" is today)
iso_epoch() { [ -n "$1" ] && date -u -d "$1" +%s 2>/dev/null; return 0; }
# newest_of <epoch...>: the largest of the non-empty ones; nothing when all are empty
newest_of() { printf '%s\n' "$@" | grep -E '^[0-9]+$' | sort -n | tail -1; }
# A JSON value that can grow with the repo (issues, PRs, milestones, plans...) goes to jq by
# --slurpfile x <(printf '%s' "$v") or stdin, never --argjson: Linux caps one argument at 128 KiB
# (MAX_ARG_STRLEN). --slurpfile binds [value]: read $x[0], not $x.
jqr() { guard 20 jq -r "$@"; }
# safe_title <text>: a GitHub title fit for a terminal, a tmux title or a log line. Its C0 and C1
# control characters go (a tab becomes a space): a title could otherwise retitle a window, clear
# the screen or forge a log line. C1 is matched in its UTF-8 form only: a lone byte 0x80-0x9f is
# part of another character, and gh's JSON never holds invalid UTF-8 (jq turns it into U+FFFD).
safe_title() {
  local LC_ALL=C s=${1//$'\t'/ }
  s=${s//[$'\x01'-$'\x1f'$'\x7f']/}
  printf '%s\n' "${s//$'\xc2'[$'\x80'-$'\x9f']/}"
}
# safe_titles: a gh read (issues, PRs, milestones) on stdin with safe_title applied to each title
# and milestone title, so that every reader of the pass's lists sees the same clean titles (a
# step's title is matched against its issues' milestone titles)
safe_titles() {
  guard 20 jq -c 'def safe: if type == "string" then explode | map(if . == 9 then 32 else . end
                     | select(. >= 32 and (. < 127 or . > 159))) | implode else . end;
                  map(.title |= safe | if (.milestone | type) == "object" then .milestone.title |= safe else . end)'
}
# ghj: a gh read. Its stderr passes through, and a failed read that names a rate limit holds the
# passes (gh_limit_seen).
ghj() {
  local ef rc
  ef=$(mktemp 2>/dev/null) || { guard 30 gh "$@"; return; }
  guard 30 gh "$@" 2>"$ef"; rc=$?
  (( rc == 0 )) || gh_limit_seen "$(cat "$ef")"
  cat "$ef" >&2; rm -f "$ef"
  return "$rc"
}

# log <text>: a line with the time (UTC, as iso writes it), to stdout and dispatch.log. On a terminal (and without
# NO_COLOR) the leading #<n> has the issue's colour, and needs-you lines are red, waiting lines
# yellow, merges green; the file always gets the plain line.
log() {
  local line; line="$(iso "$(now)") $*"
  if colour_on; then colour_line "$line"; else echo "$line"; fi
  (( CANCCU_DRY )) || echo "$line" >> "$CANCCU_HOME/dispatch.log"
}
# colour_on: stdout takes colour (CANCCU_FORCE_COLOR=1 is for the tests only)
colour_on() { [ -z "${NO_COLOR:-}" ] && { [ -t 1 ] || (( ${CANCCU_FORCE_COLOR:-0} )); }; }
colour_line() {
  local ts=${1:0:20} rest=${1:21} head="" tone="" c on off=$'\e[0m'
  case $rest in
    *needs-you*|*" failed"*) tone=31 ;;
    *"awaiting accept"*|*paused*|*back-off*|*"usage limit"*) tone=33 ;;
    *" merged "*|*"auto-merge enabled"*) tone=32 ;;
  esac
  if [[ $rest =~ ^#([0-9]+)(.*)$ ]]; then
    c=$(color_code "${BASH_REMATCH[1]}"); rest=${BASH_REMATCH[2]}
    if [ -n "$c" ]; then head=$'\e[38;5;'"${c}m#${BASH_REMATCH[1]}$off"; else head="#${BASH_REMATCH[1]}"; fi
  fi
  if [ -n "$tone" ]; then on=$'\e['"${tone}m"; printf '%s %s%s%s%s\n' "$ts" "$head" "$on" "$rest" "$off"
  else printf '%s %s%s\n' "$ts" "$head" "$rest"; fi
}

# mut <cmd...>: a write. Prints it instead under --dry-run. In the dispatcher (CANCCU_MUT_TO_LOG=1)
# the command's own output (gh's URLs, "Deleted branch …") goes to dispatch.log only, each line
# prefixed "  │ ", never to its pane: the pane shows the dispatcher's own log lines.
mut() {
  if (( CANCCU_DRY )); then echo "  would: $*"; return 0; fi
  (( ${CANCCU_MUT_TO_LOG:-0} )) || { guard 60 "$@"; return; }
  mut_out "$@"
}

# mut_out <cmd...>: mut, also keeping the command's output (stdout and stderr together) in MUT_OUT,
# for a caller that reads its error, and its status in MUT_RC (124 or 137: killed by guard's
# timeout, with no output to read); mut in the dispatcher is this. Not run in $(…). The output
# goes where mut_show puts it. Under --dry-run MUT_OUT is empty.
mut_out() {
  MUT_OUT="" MUT_RC=0
  if (( CANCCU_DRY )); then echo "  would: $*"; return 0; fi
  local rc; MUT_OUT=$(guard 60 "$@" 2>&1); rc=$?; MUT_RC=$rc
  mut_show "$MUT_OUT"
  (( rc == 0 )) || gh_limit_seen "$MUT_OUT"
  return $rc
}
# mut_transient: the last mut_out failed in a way a later try may not: killed by its timeout, or
# a gh_transient error
mut_transient() { [[ ${MUT_RC:-} =~ ^(124|137)$ ]] || gh_transient "${MUT_OUT:-}"; }
# mut_show <output>: a write's captured output: in the dispatcher to dispatch.log, each line
# prefixed "  │ "; else to stderr (stdout and stderr were captured together)
mut_show() {
  [ -n "$1" ] || return 0
  if (( ${CANCCU_MUT_TO_LOG:-0} )); then sed 's/^/  │ /' <<<"$1" >> "$CANCCU_HOME/dispatch.log"; else echo "$1" >&2; fi
}

# oneline <max> <text>: newlines and tabs to spaces, cut to max chars. The engine reads its
# words with `read`, so a prompt must be one line.
oneline() {
  local s; s=$(tr '\n\r\t' '   ' <<<"$2" | tr -s ' '); s=${s# }; s=${s% }
  (( ${#s} > $1 )) && s="${s:0:$1}…"
  printf '%s' "$s"
}

# gh_transient <output>: gh's error looks like a passing GitHub or network fault (a 5xx, a timeout,
# a dropped connection), worth the same call again later; a refusal (checks, rules, a stale head)
# matches none of these and must stop at once
gh_transient() {
  grep -qiE 'HTTP 5[0-9][0-9]|status code: 5[0-9][0-9]|Bad Gateway|Service Unavailable|Gateway Timeout|timed out|timeout|connection reset|EOF|TLS handshake' <<<"$1"
}

# quote <max> <text>: a markdown blockquote of the text, cut to max chars
quote() {
  local s=$2; (( ${#s} > $1 )) && s="${s:0:$1}…"
  sed 's/^/> /' <<<"$s"
}

# home_tilde_stream / home_tilde <text>: $HOME shown as ~. Everything the tool posts to GitHub
# goes through one of these: a public comment never names the host's home directory.
home_tilde_stream() {
  local h=${HOME%/} e
  [ -n "$h" ] || { cat; return; }
  e=$(printf '%s' "$h" | sed 's/[][\\/.^$*+?(){}|#]/\\&/g')
  # a sentence's full stop ends the path too; "$HOME.bak" or "${HOME}2" are other paths
  sed -E "s#${e}(/|[^A-Za-z0-9_.-]|\\.([^A-Za-z0-9_-]|\$)|\$)#~\\1#g"
}
home_tilde() { printf '%s' "$1" | home_tilde_stream; }

slug() {
  tr '[:upper:]' '[:lower:]' <<<"$1" | sed -E 's/[^a-z0-9]+/ /g' |
    awk '{ for (i = 1; i <= NF && i <= 4; i++) printf "%s%s", (i > 1 ? "-" : ""), $i }'
}

# ---------------------------------------------------------------- state (~/.canccu/state/<n>)

# shellcheck source=canccu-kv.sh
. "$_canccu_lib/canccu-kv.sh"
st_file() { echo "$CANCCU_HOME/state/$1"; }
# st_get <K> <key>, st_set <K> key=value...: a unit's state (K: an issue number or a package key);
# values are single-line
st_get() { kv_get "$(st_file "$1")" "$1" "$2"; }
# A write of phase= runs unit_moved after it (the owner, the feed); _st_put never does.
st_set() {
  local k=$1 a new="" moved=0 old=""; shift
  for a; do [[ $a == phase=* ]] && new=${a#phase=} moved=1; done
  (( moved )) && old=$(st_get "$k" phase)
  _st_put "$k" "$@" || return
  (( ! moved )) || unit_moved "$k" "$old" "$new"
}
_st_put() { local k=$1; shift; kv_set "$(st_file "$k")" "$k" "$@"; }
# st_rm <K> [new state]: takes the file's lock too, and keeps the lock file: a writer waiting on
# it never runs beside one that would lock a new one. A waiting item the unit still holds (its
# feed line, its idle line) settles first: no phase write announces a state that goes.
st_rm() {
  local f id; f=$(st_file "$1")
  (( CANCCU_DRY )) && return 0
  for id in $(st_get "$1" ev_id) $(st_get "$1" idle_ev); do feed_closed "$id" "${2:-gone}" "$1"; done
  ( flock -w 30 9 && rm -f "$f" ) 9>>"$(kv_lock "$f")"
}
# step_get <m> <key>, step_set <m> key=value...: a step's state, steps/<milestone number>
step_file() { echo "$CANCCU_HOME/steps/$1"; }
step_get() { kv_get "$(step_file "$1")" "@s$1" "$2"; }
step_set() { local m=$1; shift; kv_set "$(step_file "$m")" "@s$m" "$@"; }
# managed: every unit with a state file; issue numbers in order, package keys first
managed() {
  local f
  { for f in "$CANCCU_HOME"/state/*; do [ -f "$f" ] && echo "${f##*/}"; done
    for f in "${!DRY_ST[@]}"; do [[ $f == *. && $f != @* ]] && echo "${f%.}"; done; } | sort -u | sort -s -n
}
is_managed() { [ -f "$(st_file "$1")" ] || [ -n "${DRY_ST[$1.]+x}" ]; }

# the usage-limit back-off is global: every project runs on the same Claude account
backoff_until() { local b; b=$(cat "$CANCCU_ROOT/backoff" 2>/dev/null); [[ $b =~ ^[0-9]+$ ]] && echo "$b" || echo 0; }
backing_off() { (( $(backoff_until) > $(now) )); }
paused() { [ -e "$CANCCU_HOME/paused" ]; }
# pause_holds: the pause holds every new run, a resume, review or answer too (#215): it is how the
# product owner stops spending. `finish` in the file (canccu-pause --finish) is the old pause, for a
# host move: work in flight still gets its reviews, answers and resumes. A pending upgrade holds as it does (#20); pause_file_holds is the file alone.
pause_holds() { pause_file_holds || upgrade_holds; }; pause_file_holds() { paused && [ "$(cat "$CANCCU_HOME/paused" 2>/dev/null)" != finish ]; }

# ---------------------------------------------------------------- spend and progress

# spend_today: "<USD> <runs without a cost>" for this project's runs that ended today (UTC), from
# the engine's spend.log ("<epoch> <repo> <key> <cost or ?> …" (canccu-worker: spend_line), one line per finished run). The USD
# are the exact costs claude reported; a run it reported none for (stopped at a budget, stalled,
# crashed) is counted apart, so the sum is a lower bound then. A live run has no cost yet.
spend_today() {
  local d0; d0=$(date -u -d "$(date -u -d "@$(now)" +%F)" +%s)
  awk -F '\t' -v a="$d0" -v b="$((d0 + 86400))" -v r="$REPO_NAME" \
    '$1 >= a && $1 < b && $2 == r { if ($4 ~ /^[0-9]+(\.[0-9]+)?$/) s += $4; else u++ }
     END { printf "%.2f %d\n", s, u }' "$WORKERS_DIR/spend.log" 2>/dev/null || echo "0.00 0"
}
# run_progress <key>: "<turns> <turn cap> <minute cap>" of the run's latest attempt, from its log
# (the engine's "=== … · budget <t>t/$<usd>/<m>m" header and the [tN] lines after it); nothing
# without a header
run_progress() {
  awk 'match($0, /^=== .* · budget [0-9]+t\/\$[0-9.]+\/[0-9]+m/) {
         b = $0; sub(/^.* · budget /, "", b); split(b, x, /[^0-9.]+/); tc = x[1]; mc = x[3]; t = 0; next }
       match($0, /^\[t[0-9]+\]/) { t = substr($0, 3, RLENGTH - 3) + 0 }
       END { if (tc != "") print t, tc, mc }' "$WORKERS_DIR/$REPO_NAME-$1.log" 2>/dev/null
  return 0
}

# ---------------------------------------------------------------- the parts
# shellcheck source=canccu-holds.sh
. "$_canccu_lib/canccu-holds.sh"
# shellcheck source=canccu-colour.sh
. "$_canccu_lib/canccu-colour.sh"
# shellcheck source=canccu-usage.sh
. "$_canccu_lib/canccu-usage.sh"
# shellcheck source=canccu-pace.sh
. "$_canccu_lib/canccu-pace.sh"
# shellcheck source=canccu-stateformat.sh
. "$_canccu_lib/canccu-stateformat.sh"
# shellcheck source=canccu-feed.sh
. "$_canccu_lib/canccu-feed.sh"
# shellcheck source=canccu-telegram.sh
. "$_canccu_lib/canccu-telegram.sh"
# shellcheck source=canccu-notify.sh
. "$_canccu_lib/canccu-notify.sh"
# shellcheck source=canccu-units.sh
. "$_canccu_lib/canccu-units.sh"
# shellcheck source=canccu-leadtools.sh
. "$_canccu_lib/canccu-leadtools.sh"
# shellcheck source=canccu-deep.sh
. "$_canccu_lib/canccu-deep.sh"
# shellcheck source=canccu-runs.sh
. "$_canccu_lib/canccu-runs.sh"
# shellcheck source=canccu-verdict.sh
. "$_canccu_lib/canccu-verdict.sh"
# shellcheck source=canccu-norepeat.sh
. "$_canccu_lib/canccu-norepeat.sh"
# shellcheck source=canccu-depth.sh
. "$_canccu_lib/canccu-depth.sh"
# shellcheck source=canccu-brakestate.sh
. "$_canccu_lib/canccu-brakestate.sh"
# shellcheck source=canccu-brake.sh
. "$_canccu_lib/canccu-brake.sh"
# shellcheck source=canccu-spend.sh
. "$_canccu_lib/canccu-spend.sh"
# shellcheck source=canccu-accepts.sh
. "$_canccu_lib/canccu-accepts.sh"
# shellcheck source=canccu-mainmerge.sh
. "$_canccu_lib/canccu-mainmerge.sh"
# shellcheck source=canccu-skills.sh
. "$_canccu_lib/canccu-skills.sh"
# shellcheck source=canccu-share.sh
. "$_canccu_lib/canccu-share.sh"
# shellcheck source=/dev/null  # canccu-claim.sh, canccu-upgrade.sh, canccu-repocheck.sh, canccu-gatepolicy.sh, canccu-regress.sh, canccu-ack.sh, canccu-despite.sh (#15, #20, #17, #429, #432, #564, #604): each is linted on its own
for _canccu_f in claim upgrade repocheck gatepolicy regress ack despite; do . "$_canccu_lib/canccu-$_canccu_f.sh"; done
# shellcheck source=canccu-answer.sh
. "$_canccu_lib/canccu-answer.sh"
# shellcheck source=canccu-github.sh
. "$_canccu_lib/canccu-github.sh"
# shellcheck source=canccu-queue.sh
. "$_canccu_lib/canccu-queue.sh"
# shellcheck source=canccu-actions.sh
. "$_canccu_lib/canccu-actions.sh"
# shellcheck source=canccu-mergecall.sh
. "$_canccu_lib/canccu-mergecall.sh"
# shellcheck source=canccu-followup.sh
. "$_canccu_lib/canccu-followup.sh"
# shellcheck source=canccu-findings.sh
. "$_canccu_lib/canccu-findings.sh"
# shellcheck source=canccu-recurring.sh
. "$_canccu_lib/canccu-recurring.sh"
# shellcheck source=canccu-ask.sh
. "$_canccu_lib/canccu-ask.sh"
# shellcheck source=canccu-ping.sh
. "$_canccu_lib/canccu-ping.sh"
# shellcheck source=canccu-steps.sh
. "$_canccu_lib/canccu-steps.sh"
# shellcheck source=canccu-planner.sh
. "$_canccu_lib/canccu-planner.sh"
# shellcheck source=canccu-packages.sh
. "$_canccu_lib/canccu-packages.sh"
