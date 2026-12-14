# shellcheck shell=bash
# act-run.sh: child-process and act-container cleanup shared by pre-commit, pre-push, and run-local-ci.
# Sourced, never run. The caller defines say(), sets TMP and HOOK_NAME, then calls hook_traps.
#
# Knobs:
#   HOOK_STOP_GRACE (seconds between TERM and KILL, default 20; act removes its containers in that window)
#   ACT_MAX_CONTAINER_AGE (seconds before an unlabeled running act-* container is treated as hung, default 1800)

STOP_GRACE=${HOOK_STOP_GRACE:-20}
ACT_MAX_CONTAINER_AGE=${ACT_MAX_CONTAINER_AGE:-1800}
ACT_RUN_LABEL="agy.githook.run=${HOOK_NAME}-$$-$(date +%s)"
ACT_PENDING=0
CUR_PID=""
CUR_WD=""

group_alive() {
  ps -A -o pgid=,stat= 2>/dev/null | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { f = 1 } END { exit !f }'
}

stop_group() {
  local g=$1 i
  group_alive "$g" || return 0
  kill -TERM -- "-$g" 2>/dev/null || true
  for ((i = 0; i < STOP_GRACE * 5; i++)); do
    group_alive "$g" || return 0
    sleep 0.2
  done
  kill -KILL -- "-$g" 2>/dev/null || true
}

spawn() {
  local out=$1 err=$2
  shift 2
  set -m
  if [ "$out" = "$err" ]; then
    "$@" </dev/null >"$out" 2>&1 &
  else
    "$@" </dev/null >"$out" 2>>"$err" &
  fi
  SPAWNED=$!
  set +m
}

run_limited() {
  local limit=$1 out=$2 err=$3 rc=0
  shift 3
  rm -f "$TMP/timedout"
  spawn "$out" "$err" "$@"
  CUR_PID=$SPAWNED
  # shellcheck disable=SC2016
  spawn /dev/null /dev/null bash -c 'sleep "$1" && : >"$2" && kill -TERM -- "-$3" && sleep "$4"
    kill -KILL -- "-$3" 2>/dev/null' _ "$limit" "$TMP/timedout" "$CUR_PID" "$STOP_GRACE"
  CUR_WD=$SPAWNED
  wait "$CUR_PID" 2>/dev/null || rc=$?
  stop_group "$CUR_PID"
  stop_group "$CUR_WD"
  wait "$CUR_WD" 2>/dev/null || true
  CUR_PID=""
  CUR_WD=""
  [ -e "$TMP/timedout" ] && return 124
  return "$rc"
}

act_iso_to_epoch() {
  local iso="${1%%.*}"
  iso="${iso%Z}"
  date -j -u -f '%Y-%m-%dT%H:%M:%S' "$iso" +%s 2>/dev/null \
    || date -u -d "${1}" +%s 2>/dev/null \
    || echo 0
}

# Reap any exited, dead, orphaned (dead host PID or no live `act` process), or hung (> ACT_MAX_CONTAINER_AGE)
# act-* containers and their temporary per-job volumes (preserving act-cache and act-toolcache).
act_reap_orphans() {
  local match_current="${1:-0}"
  command -v docker >/dev/null 2>&1 || return 0
  local all_ids
  all_ids=$(docker ps -aq --filter 'name=^act-' 2>/dev/null || true)
  [ -n "$all_ids" ] || return 0

  local now any_act_alive=0
  now=$(date +%s)
  pgrep -x act >/dev/null 2>&1 && any_act_alive=1

  local reap_ids="" cid cname cstatus ccreated clabel lpid lts cepoch age
  # shellcheck disable=SC2086
  while IFS='|' read -r cid cname cstatus ccreated clabel; do
    [ -n "$cid" ] || continue
    case "$cstatus" in
      exited|dead|created)
        reap_ids="$reap_ids $cid"
        continue
        ;;
    esac
    if [ "$match_current" = "1" ] && [ "$clabel" = "${ACT_RUN_LABEL#agy.githook.run=}" ]; then
      reap_ids="$reap_ids $cid"
      continue
    fi
    if [ -n "$clabel" ] && [ "$clabel" != "<no value>" ]; then
      # Format: <hook>-<pid>-<ts>
      lts="${clabel##*-}"
      lpid="${clabel%-*}"
      lpid="${lpid##*-}"
      case "$lpid" in
        ''|*[!0-9]*) ;;
        *)
          if ! kill -0 "$lpid" 2>/dev/null; then
            reap_ids="$reap_ids $cid"
            continue
          fi
          ;;
      esac
    fi
    if [ "$any_act_alive" -eq 0 ]; then
      reap_ids="$reap_ids $cid"
      continue
    fi
    cepoch=$(act_iso_to_epoch "$ccreated")
    if [ "${cepoch:-0}" -gt 0 ]; then
      age=$((now - cepoch))
      if [ "$age" -gt "$ACT_MAX_CONTAINER_AGE" ] 2>/dev/null; then
        reap_ids="$reap_ids $cid"
        continue
      fi
    fi
  done <<EOF
$(docker inspect -f '{{.Id}}|{{.Name}}|{{.State.Status}}|{{.Created}}|{{index .Config.Labels "agy.githook.run"}}' $all_ids 2>/dev/null)
EOF

  # Also include any container created after act_snapshot for this run
  if [ "$match_current" = "1" ] && [ -e "$TMP/act.before" ]; then
    local after_ids
    after_ids=$(printf '%s\n' "$all_ids" | sort -u | comm -23 - "$TMP/act.before" 2>/dev/null || true)
    if [ -n "$after_ids" ]; then
      reap_ids="$reap_ids $after_ids"
    fi
  fi

  reap_ids=$(printf '%s\n' $reap_ids | grep -v '^$' | sort -u || true)
  [ -n "$reap_ids" ] || return 0

  local vols count
  count=$(printf '%s\n' "$reap_ids" | wc -l | tr -d ' ')
  # shellcheck disable=SC2086
  vols=$(docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{end}}{{end}}' $reap_ids 2>/dev/null |
    tr ' ' '\n' | grep -E '^act-' | grep -vxE 'act-toolcache|act-cache' | sort -u || true)
  say "removing $count leftover/orphaned act container(s)"
  # shellcheck disable=SC2086
  docker rm -f $reap_ids >/dev/null 2>&1 || say "WARNING docker rm failed for: $(printf '%s ' $reap_ids)"
  # shellcheck disable=SC2086
  [ -z "$vols" ] || docker volume rm $vols >/dev/null 2>&1 || true
}

act_run() {
  local log=$1 limit=$2 rc=0
  shift 2
  ACT_PENDING=1
  act_reap_orphans 0
  act_snapshot
  run_limited "$limit" "$log" "$log" act --rm --container-options "--label $ACT_RUN_LABEL -v act-cache:/root/.cache" "$@" || rc=$?
  act_sweep
  ACT_PENDING=0
  return "$rc"
}

act_snapshot() {
  if docker ps -aq --filter 'name=^act-' 2>/dev/null >"$TMP/act.before"; then
    sort -u -o "$TMP/act.before" "$TMP/act.before"
  else
    rm -f "$TMP/act.before"
  fi
}

act_prune_volumes() {
  command -v docker >/dev/null 2>&1 || return 0
  local running_ids in_use vols filtered="" v count
  running_ids=$(docker ps -q --filter 'name=^act-' 2>/dev/null || true)
  in_use=""
  if [ -n "$running_ids" ]; then
    # shellcheck disable=SC2086
    in_use=$(docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{end}}{{end}}' $running_ids 2>/dev/null | tr ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' ' || true)
  fi
  vols=$(docker volume ls -q --filter 'name=^act-' 2>/dev/null | grep -vxE 'act-toolcache|act-cache' || true)
  for v in $vols; do
    case " $in_use " in
      *" $v "*) continue ;;
    esac
    filtered="${filtered:+$filtered
}$v"
  done
  vols="$filtered"
  if [ -n "$vols" ]; then
    count=$(printf '%s\n' "$vols" | wc -l | tr -d ' ')
    say "removing $count leftover act volume(s)"
    # shellcheck disable=SC2086
    docker volume rm $vols >/dev/null 2>&1 || say "WARNING docker volume rm failed for: $(printf '%s ' $vols)"
  fi
}

act_sweep() {
  act_reap_orphans 1
  act_prune_volumes
}

hook_cleanup() {
  if [ -n "$CUR_PID" ]; then stop_group "$CUR_PID"; fi
  if [ -n "$CUR_WD" ]; then stop_group "$CUR_WD" ; fi
  if [ "$ACT_PENDING" = 1 ]; then act_sweep; fi
  rm -rf "$TMP"
}

hook_traps() {
  trap hook_cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
}
