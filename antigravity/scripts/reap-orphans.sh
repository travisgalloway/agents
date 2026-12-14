#!/usr/bin/env bash
# reap-orphans.sh — sweep orphaned dev-server processes (PPID == 1) and hanging/orphaned
# nektos/act Docker containers left behind by project tooling.
#
# Usage:
#   reap-orphans.sh            dry run — list candidates, kill nothing, exit 0
#   reap-orphans.sh --kill     TERM, brief grace, then KILL (and docker rm -f orphaned act containers)
#   reap-orphans.sh --quiet    suppress the dry-run listing (used by hook wiring)
#
# Exit is always 0.

set -u

_script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd) || _script_dir=""
CONF="${REAP_CONF:-$_script_dir/reap-orphans.conf}"
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"

: "${REAP_ROOTS:=$HOME/github}"
: "${REAP_PROTECT:=claude|gemini|antigravity|agy|mcp@latest|[Dd]ocker|colima|postgres|redis|ssh|tmux|screen}"
: "${REAP_MIN_AGE:=120}"
: "${ACT_MAX_CONTAINER_AGE:=1800}"

DO_KILL=0
QUIET=0
for a in "$@"; do
  case "$a" in
    --kill)  DO_KILL=1 ;;
    --quiet) QUIET=1 ;;
    --help|-h)
      printf 'Usage: reap-orphans.sh [--kill] [--quiet]\n'; exit 0 ;;
  esac
done

etime_secs() {
  local e="$1" d=0 h=0 m=0 s=0 rest
  case "$e" in
    *-*) d="${e%%-*}"; rest="${e#*-}" ;;
    *)   rest="$e" ;;
  esac
  local IFS=:
  # shellcheck disable=SC2086
  set -- $rest
  case $# in
    3) h="$1"; m="$2"; s="$3" ;;
    2) m="$1"; s="$2" ;;
    1) s="$1" ;;
    *) echo 0; return ;;
  esac
  echo $(( 10#${d:-0} * 86400 + 10#${h:-0} * 3600 + 10#${m:-0} * 60 + 10#${s:-0} ))
}

under_root() {
  local text="$1" root
  for root in $REAP_ROOTS; do
    [ -n "$root" ] || continue
    case "$text" in *"$root"/*|*"$root") return 0 ;; esac
  done
  return 1
}

iso_to_epoch() {
  local iso="${1%%.*}"
  iso="${iso%Z}"
  date -j -u -f '%Y-%m-%dT%H:%M:%S' "$iso" +%s 2>/dev/null \
    || date -u -d "${1}" +%s 2>/dev/null \
    || echo 0
}

# 1. Sweep hanging/orphaned act-* Docker containers
reap_act_containers() {
  command -v docker >/dev/null 2>&1 || return 0
  local all_ids
  all_ids=$(docker ps -aq --filter 'name=^act-' 2>/dev/null || true)
  [ -n "$all_ids" ] || return 0

  local now any_act_alive=0
  now=$(date +%s)
  pgrep -x act >/dev/null 2>&1 && any_act_alive=1

  local reap_ids="" reap_rows="" cid cname cstatus ccreated clabel lpid cepoch age reason
  # shellcheck disable=SC2086
  while IFS='|' read -r cid cname cstatus ccreated clabel; do
    [ -n "$cid" ] || continue
    cname="${cname#/}"
    cepoch=$(iso_to_epoch "$ccreated")
    age=0
    [ "${cepoch:-0}" -gt 0 ] && age=$((now - cepoch))
    reason=""

    case "$cstatus" in
      exited|dead|created)
        reason="status=$cstatus"
        ;;
      *)
        if [ -n "$clabel" ] && [ "$clabel" != "<no value>" ]; then
          lpid="${clabel%-*}"
          lpid="${lpid##*-}"
          case "$lpid" in
            ''|*[!0-9]*) ;;
            *)
              if ! kill -0 "$lpid" 2>/dev/null; then
                reason="dead-hook-pid=$lpid"
              fi
              ;;
          esac
        fi
        if [ -z "$reason" ] && [ "$any_act_alive" -eq 0 ]; then
          reason="no-live-act-process"
        fi
        if [ -z "$reason" ] && [ "$age" -gt "$ACT_MAX_CONTAINER_AGE" ] 2>/dev/null; then
          reason="hung>${ACT_MAX_CONTAINER_AGE}s"
        fi
        ;;
    esac

    if [ -n "$reason" ]; then
      reap_ids="$reap_ids $cid"
      reap_rows="${reap_rows}$(printf '  %-14s %-10s %-22s %s\n' "${cid:0:12}" "$(printf '%dh%02dm' $((age/3600)) $(((age%3600)/60)))" "$reason" "$cname")"$'\n'
    fi
  done <<EOF
$(docker inspect -f '{{.Id}}|{{.Name}}|{{.State.Status}}|{{.Created}}|{{index .Config.Labels "agy.githook.run"}}' $all_ids 2>/dev/null)
EOF

  reap_ids=$(printf '%s\n' $reap_ids | grep -v '^$' | sort -u || true)
  [ -n "$reap_ids" ] || return 0

  local ccount vols
  ccount=$(printf '%s\n' "$reap_ids" | wc -l | tr -d ' ')

  if [ "$DO_KILL" -eq 0 ]; then
    [ "$QUIET" -eq 1 ] && return 0
    printf 'reap-orphans: %d orphaned/hanging act Docker container(s) — dry run, nothing removed\n\n' "$ccount"
    printf '  %-14s %-10s %-22s %s\n' CONTAINER AGE REASON NAME
    printf '%s\n' "$reap_rows"
    return 0
  fi

  # shellcheck disable=SC2086
  vols=$(docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{end}}{{end}}' $reap_ids 2>/dev/null |
    tr ' ' '\n' | grep -E '^act-' | grep -vxE 'act-toolcache|act-cache' | sort -u || true)
  # shellcheck disable=SC2086
  docker rm -f $reap_ids >/dev/null 2>&1 || true
  # shellcheck disable=SC2086
  [ -z "$vols" ] || docker volume rm $vols >/dev/null 2>&1 || true
  echo "reap-orphans: removed $ccount orphaned/hanging act Docker container(s)"
}

reap_act_containers

# 2. Sweep orphaned host processes (PPID == 1)
myuid=$(id -u)
candidates=""
count=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  line=${line#"${line%%[![:space:]]*}"}
  pid=${line%% *};  line=${line#* }; line=${line#"${line%%[![:space:]]*}"}
  ppid=${line%% *}; line=${line#* }; line=${line#"${line%%[![:space:]]*}"}
  uid=${line%% *};  line=${line#* }; line=${line#"${line%%[![:space:]]*}"}
  etime=${line%% *}; cmd=${line#* }

  case "$pid$ppid$uid" in ''|*[!0-9]*) continue ;; esac
  [ "$ppid" = 1 ] || continue
  [ "$uid" = "$myuid" ] || continue
  [ "$pid" != "$$" ] || continue

  [[ $cmd =~ $REAP_PROTECT ]] && continue
  under_root "$cmd" || continue

  age=$(etime_secs "$etime")
  [ "$age" -gt "$REAP_MIN_AGE" ] 2>/dev/null || continue

  candidates="$candidates$pid $age $cmd"$'\n'
  count=$((count + 1))
done <<EOF
$(ps -Ao pid=,ppid=,uid=,etime=,command= 2>/dev/null)
EOF

[ "$count" -gt 0 ] || exit 0

if [ "$DO_KILL" -eq 0 ]; then
  [ "$QUIET" -eq 1 ] && exit 0
  printf 'reap-orphans: %d orphaned process(es) under [%s] — dry run, nothing killed\n\n' \
    "$count" "$REAP_ROOTS"
  printf '  %-8s %-12s %-6s %s\n' PID AGE PORTS COMMAND
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    p=${row%% *}; r=${row#* }; a=${r%% *}; c=${r#* }
    ports=$(lsof -a -nP -p "$p" -iTCP -sTCP:LISTEN 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
    printf '  %-8s %-12s %-6s %s\n' "$p" "$(printf '%dh%02dm' $((a/3600)) $(((a%3600)/60)))" \
      "${ports:-0}" "$(printf '%s' "$c" | cut -c1-88)"
  done <<EOF
$candidates
EOF
  printf '\nRun with --kill to reap them.\n'
  exit 0
fi

pids=$(printf '%s' "$candidates" | awk 'NF{print $1}')
[ -n "$pids" ] || exit 0

threads=0
for p in $pids; do
  t=$(ps -M -p "$p" 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
  case "$t" in ''|*[!0-9]*) t=0 ;; esac
  threads=$((threads + t))
done

# shellcheck disable=SC2086
kill -TERM $pids 2>/dev/null

sleep 2
still=""
for p in $pids; do
  kill -0 "$p" 2>/dev/null && still="$still $p"
done
# shellcheck disable=SC2086
[ -n "$still" ] && kill -KILL $still 2>/dev/null

reaped=0
for p in $pids; do
  kill -0 "$p" 2>/dev/null || reaped=$((reaped + 1))
done

[ "$reaped" -gt 0 ] && echo "reap-orphans: reaped $reaped orphaned process(es), ~$threads threads"
exit 0
