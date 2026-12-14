#!/usr/bin/env bash
# pre-push: lightweight per-repo push gate. No longer requires nektos/act or Docker.
# Skips docs-only pushes automatically, honors fresh .agents/ci-verified (or legacy
# .agents/act-verified) stamps matching HEAD SHA written by run-local-ci.sh, and runs
# .git/hooks/pre-push.local when present.
#
# Bypasses, all explicit: SKIP_HOOKS=1 (everything).
set -euo pipefail

say() { printf 'pre-push: %s\n' "$*" >&2; }
die() { say "$@"; exit 1; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/prepush.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/changed-scope.sh
. "$SCRIPT_DIR/lib/changed-scope.sh"

CI_VERIFIED_TTL=${CI_VERIFIED_TTL:-14400}
ZERO_SHA=0000000000000000000000000000000000000000

has_fresh_ci_stamp() {
  local common_dir main_root head_sha stamp ts stamp_sha now
  common_dir=$(git rev-parse --git-common-dir 2>/dev/null || true)
  main_root=$(cd "$common_dir/.." 2>/dev/null && pwd || true)
  head_sha=$(git rev-parse HEAD 2>/dev/null || true)
  for stamp in ".agents/ci-verified" "${main_root:+$main_root/.agents/ci-verified}" \
               ".agents/act-verified" "${main_root:+$main_root/.agents/act-verified}"; do
    [ -n "$stamp" ] && [ -f "$stamp" ] || continue
    ts=$(sed -n 's/.*"ts"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$stamp" 2>/dev/null | head -1)
    [[ "${ts:-}" =~ ^[0-9]+$ ]] || continue
    stamp_sha=$(sed -n 's/.*"sha"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$stamp" 2>/dev/null | head -1)
    if [ -n "$head_sha" ] && [ -n "$stamp_sha" ] && [ "$stamp_sha" != "$head_sha" ]; then
      continue
    fi
    now=$(date +%s)
    [ $((now - ts)) -le "$CI_VERIFIED_TTL" ] && return 0
  done
  return 1
}

guard_skip_all() {
  if [ "${SKIP_HOOKS:-0}" = "1" ]; then
    say "SKIP_HOOKS=1 set, skipping every check"
    exit 0
  fi
}

pushes_commits() {
  local _lref lsha _rref _rsha pushing=0
  while read -r _lref lsha _rref _rsha; do
    [ -n "$lsha" ] || continue
    [ "$lsha" = "$ZERO_SHA" ] || pushing=1
  done <"$TMP/stdin"
  [ "$pushing" -eq 1 ]
}

is_docs_only_push() {
  local base_ref changed
  base_ref=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || printf 'origin/main')
  if ! git rev-parse --verify --quiet "$base_ref" >/dev/null 2>&1; then
    base_ref="HEAD~1"
  fi
  changed=$(git diff --name-only "$base_ref...HEAD" 2>/dev/null || true)
  [ -n "$changed" ] || return 1
  printf '%s\n' "$changed" | all_files_docs_only
}

run_local_hook() {
  local hooks_dir
  hooks_dir=$(git rev-parse --git-common-dir 2>/dev/null)/hooks
  if [ -x "$hooks_dir/pre-push.local" ]; then
    "$hooks_dir/pre-push.local" "$@" <"$TMP/stdin"
    exit $?
  fi
}

main() {
  guard_skip_all
  cat >"$TMP/stdin"
  cd "$(git rev-parse --show-toplevel)"
  if has_fresh_ci_stamp; then
    say "local CI already verified for HEAD (.agents/ci-verified); skipping built-in checks"
  elif pushes_commits && is_docs_only_push; then
    say "documentation-only push; skipping built-in CI checks"
  fi
  run_local_hook "$@"
}

main "$@"
