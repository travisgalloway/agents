#!/usr/bin/env bash
# run-all.sh — Run all Antigravity workflow-suite test suites.
set -u
cd "$(dirname "$0")" || exit 1

ESC=$(printf '\033')
rc=0
total=0
unknown=""

SUITES="lint-skills-and-agents hooks-guards subagent-watchdog backlog-and-work-pipeline wait-and-ship-pr"

for t in $SUITES; do
  printf '\033[1m━━ %s\033[0m\n' "$t"
  out=$(bash "$t.sh" 2>&1)
  src=$?
  printf '%s\n' "$out" | sed 's/^/  /'
  [ "$src" -eq 0 ] || rc=1

  n=$(printf '%s\n' "$out" | sed "s/${ESC}\[[0-9;]*m//g" \
        | sed -nE 's/^(PASS|FAIL) ([0-9]+) passed.*/\2/p' | tail -1)
  if [ -n "$n" ]; then
    total=$((total + n))
  else
    unknown="$unknown $t"
  fi
  printf '\n'
done

if [ -n "$unknown" ]; then
  printf '\033[33m━━ assertion total ≥ %d (no tally parsed from:%s)\033[0m\n' "$total" "$unknown"
  rc=1
else
  printf '━━ %d assertions\n' "$total"
fi

if [ "$rc" -eq 0 ]; then
  printf '\033[32m━━ ALL SUITES PASS\033[0m\n'
else
  printf '\033[31m━━ SOME SUITES FAILED\033[0m\n'
fi
exit "$rc"
