#!/usr/bin/env bash
# Shared test assertions for antigravity/tests/*.sh
# Source this file; do not execute it directly.

PASS=0
FAIL=0

_g() { printf '\033[32m%s\033[0m' "$1"; }
_r() { printf '\033[31m%s\033[0m' "$1"; }
_d() { printf '\033[2m%s\033[0m' "$1"; }

ok() {
  PASS=$((PASS + 1))
  printf '  %s %s\n' "$(_g ✓)" "$1"
}

bad() {
  FAIL=$((FAIL + 1))
  printf '  %s %s\n' "$(_r ✗)" "$1"
  if [ -n "${2:-}" ]; then
    printf '      %s\n' "$(_d "$(printf '%s' "$2" | tr '\n' ' ' | cut -c1-180)")"
  fi
  return 0
}

assert_eq() {
  if [ "$2" = "$3" ]; then
    ok "$1"
  else
    bad "$1" "expected [$2] got [$3]"
  fi
}

assert_rc() {
  local label="$1" want="$2"
  shift 2
  local out got
  out=$("$@" 2>&1)
  got=$?
  if [ "$got" = "$want" ]; then
    ok "$label"
  else
    bad "$label" "expected rc=$want got rc=$got — $out"
  fi
}

assert_contains() {
  case "$2" in
    *"$3"*) ok "$1" ;;
    *) bad "$1" "missing [$3] in [$2]" ;;
  esac
}

assert_not_contains() {
  case "$2" in
    *"$3"*) bad "$1" "unexpectedly found [$3] in [$2]" ;;
    *) ok "$1" ;;
  esac
}

section() {
  printf '\n\033[1m%s\033[0m\n' "$1"
}

summary() {
  printf '\n'
  if [ "$FAIL" -eq 0 ]; then
    printf '%s %d passed\n' "$(_g PASS)" "$PASS"
    return 0
  else
    printf '%s %d passed, %d failed\n' "$(_r FAIL)" "$PASS" "$FAIL"
    return 1
  fi
}
