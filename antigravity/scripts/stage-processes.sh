#!/usr/bin/env bash
# stage-processes.sh — record the process table before a /work or /backlog stage, then find and
# end the OS processes that stage orphaned.
#
# CONTRACT: act on the exit code.
#   0   sweep complete (finding nothing is also success)
#   3   orphans found outside the tree and left alone — report them, decide by hand
#   5   could not observe: no snapshot, or lsof unavailable. BLIND, not clean.
#   64  usage error
#
# Output is one line per action taken, for the ledger and the transcript.

set -u

AGY_HOME="${AGY_HOME:-$HOME/.gemini/antigravity-cli}"
RUN_DIR="$AGY_HOME/run"

usage() {
  cat <<'EOF'
usage: stage-processes.sh snapshot <label>
       stage-processes.sh sweep <label> [options]

  snapshot   record the current PID set before dispatching a stage
  sweep      end the processes that stage orphaned, and report the rest

sweep options:
  --tree PATH   the stage's working tree. Orphans whose cwd is inside it are ended;
                orphans elsewhere are reported and left alone. Without it, nothing is
                ended and every orphan is reported.
  --dry-run     report what would be ended, end nothing
  --keep        do not delete the snapshot afterwards (default is to delete it)

<label> is the issue number for /work and /backlog. It names the snapshot file at
$AGY_HOME/run/stage-pids-<label>.txt
EOF
}

say() { printf '%s\n' "$1"; }

[ $# -ge 1 ] || { usage >&2; exit 64; }
cmd="$1"; shift
case "$cmd" in -h|--help) usage; exit 0 ;; esac

[ $# -ge 1 ] || { printf 'a <label> is required\n'; usage >&2; exit 64; }
label="$1"; shift
case "$label" in
  ''|*[!A-Za-z0-9._-]*) printf 'label must be alphanumeric with . _ - only: %s\n' "$label"; exit 64 ;;
esac

snapshot_file="$RUN_DIR/stage-pids-$label.txt"

current_pids() { ps -Ao pid= 2>/dev/null | tr -d ' ' | grep -E '^[0-9]+$' || true; }

case "$cmd" in
  snapshot)
    [ $# -eq 0 ] || { printf 'snapshot takes no options\n'; usage >&2; exit 64; }
    mkdir -p "$RUN_DIR" || { printf 'cannot create %s\n' "$RUN_DIR"; exit 5; }
    pids=$(current_pids)
    [ -n "$pids" ] || { say "BLIND: ps returned nothing — snapshot not written for $label"; exit 5; }
    printf '%s\n' "$pids" > "$snapshot_file"
    say "snapshot $label: $(printf '%s\n' "$pids" | wc -l | tr -d ' ') pids recorded"
    exit 0
    ;;
  sweep) ;;
  -h|--help) usage; exit 0 ;;
  *) printf 'unknown subcommand: %s\n' "$cmd"; usage >&2; exit 64 ;;
esac

tree=""; dry=0; keep=0
while [ $# -gt 0 ]; do
  case "$1" in
    --tree)    tree="${2:-}"; shift 2 ;;
    --dry-run) dry=1; shift ;;
    --keep)    keep=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1"; usage >&2; exit 64 ;;
  esac
done

if [ ! -r "$snapshot_file" ]; then
  say "BLIND: no snapshot at $snapshot_file — cannot tell this stage's processes from yours. Nothing swept."
  exit 5
fi
if ! command -v lsof >/dev/null 2>&1; then
  say "BLIND: lsof not available — cannot attribute orphans by working directory. Nothing swept."
  exit 5
fi

before_count=$(grep -cE '^[0-9]+$' "$snapshot_file" 2>/dev/null || true)
[ "${before_count:-0}" -gt 0 ] 2>/dev/null || { say "BLIND: snapshot $snapshot_file is empty. Nothing swept."; exit 5; }

now=$(ps -Ao pid=,ppid= 2>/dev/null || true)
[ -n "$now" ] || { say "BLIND: ps returned nothing. Nothing swept."; exit 5; }

tree_real=""
if [ -n "$tree" ]; then
  tree_real=$(cd "$tree" 2>/dev/null && pwd -P) || tree_real=""
  if [ -z "$tree_real" ]; then
    say "BLIND: --tree $tree does not resolve to a directory. Nothing swept."
    exit 5
  fi
fi

self=$$
parent=$PPID
candidates=$(
  printf '%s\n' "$now" | awk -v self="$self" -v parent="$parent" '
    NR == FNR { if ($1 ~ /^[0-9]+$/) seen[$1 + 0] = 1; next }
    { pid = $1 + 0; ppid = $2 + 0 }
    ppid != 1 { next }
    pid == self || pid == parent { next }
    !(pid in seen) { print pid }
  ' "$snapshot_file" -
) || { say "BLIND: could not compare the snapshot against the process table. Nothing swept."; exit 5; }

if [ -z "$candidates" ]; then
  say "sweep $label: no orphaned processes"
  [ "$keep" -eq 1 ] || rm -f "$snapshot_file"
  exit 0
fi

rc=0
ended=0
foreign=0
unreadable=0

for pid in $candidates; do
  cmdline=$(ps -o command= -p "$pid" 2>/dev/null || true)
  [ -n "$cmdline" ] || continue

  cwd=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1 || true)

  # Ignore macOS launchd system services (cwd=/ or unreadable root/daemon cwd, and Apple system binary paths)
  if [ "$cwd" = "/" ] || [ -z "$cwd" ]; then
    case "$cmdline" in
      /System/*|/usr/libexec/*|/usr/sbin/*|/Library/Apple/*|/sbin/*)
        continue
        ;;
    esac
  fi

  if [ -z "$cwd" ]; then
    say "UNREADABLE cwd, left alone: pid $pid — ${cmdline}"
    unreadable=$((unreadable + 1))
    rc=3
    continue
  fi

  in_tree=0
  if [ -n "$tree_real" ]; then
    case "$cwd" in
      "$tree_real"|"$tree_real"/*) in_tree=1 ;;
    esac
  fi

  if [ "$in_tree" -eq 0 ]; then
    say "NOT THIS STAGE, left alone: pid $pid cwd=$cwd — ${cmdline}"
    foreign=$((foreign + 1))
    rc=3
    continue
  fi

  if [ "$dry" -eq 1 ]; then
    say "would end: pid $pid cwd=$cwd — ${cmdline}"
    ended=$((ended + 1))
    continue
  fi

  kill -TERM "$pid" 2>/dev/null || true
  sleep 1
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null || true
    sleep 1
  fi
  if kill -0 "$pid" 2>/dev/null; then
    say "COULD NOT END: pid $pid cwd=$cwd — ${cmdline}"
    rc=3
  else
    say "ended orphan: pid $pid cwd=$cwd — ${cmdline}"
    ended=$((ended + 1))
  fi
done

say "sweep $label: ended $ended, left alone $((foreign + unreadable))"
[ "$keep" -eq 1 ] || rm -f "$snapshot_file"
exit "$rc"
