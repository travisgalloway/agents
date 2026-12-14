#!/usr/bin/env bash
# run-local-ci.sh: 4-tier changed-file-scoped deterministic CI classifier & runner.
# Replaces mandatory nektos/act / Docker runs with native, changed-file-aware verification:
#   Tier 0 — Strict docs-only skip (excludes tests/, fixtures/, src/, .gitignore, .editorconfig).
#   Tier 1 — Repo-local manifest (.agents/ci.json) declaring custom path scopes & commands.
#   Tier 2 — Auto-detected native build-graph / affected runners (turbo, nx, vitest --changed,
#            pytest --testmon, go list rdeps) when available.
#   Tier 3 — Fixed fallback heuristics (pages/api/* before pages/*, monorepo apps/*, *.swift,
#            and RUN_UI=1 gated on repo_has_ui so pure backend/CLI repos never trigger UI checks).
#
# Usage:
#   run-local-ci.sh [--branch <branch>] [--base <base_branch>] [--list-scope] [--dry-run] [--mark-verified]
#
# Never mutates HEAD via git checkout when --list-scope or --dry-run is set.

set -euo pipefail

say() { printf 'local-ci: %s\n' "$*" >&2; }
die() { say "$@"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/changed-scope.sh
. "$SCRIPT_DIR/lib/changed-scope.sh"

BRANCH=""
BASE_BRANCH=""
LIST_SCOPE=0
DRY_RUN=0
MARK_VERIFIED=0

while [ $# -gt 0 ]; do
  case "$1" in
    --branch)
      [ $# -ge 2 ] || die "--branch requires an argument"
      BRANCH="$2"
      shift 2
      ;;
    --base|--integration)
      [ $# -ge 2 ] || die "$1 requires an argument"
      BASE_BRANCH="$2"
      shift 2
      ;;
    --list-scope)
      LIST_SCOPE=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --mark-verified)
      MARK_VERIFIED=1
      shift
      ;;
    -h|--help)
      printf 'usage: %s [--branch <branch>] [--base <base_branch>] [--list-scope] [--dry-run] [--mark-verified]\n' "$0" >&2
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
cd "$REPO_ROOT"

ORIG_BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || true)
ORIG_REF="${ORIG_BRANCH:-$(git rev-parse HEAD 2>/dev/null || true)}"
TARGET_REF="${BRANCH:-HEAD}"
SWITCHED_BRANCH=0

restore_branch() {
  if [ "$SWITCHED_BRANCH" -eq 1 ] && [ -n "$ORIG_REF" ]; then
    git checkout --quiet "$ORIG_REF" 2>/dev/null || true
  fi
}
trap restore_branch EXIT

# Only checkout --branch when we will actually execute tests (not for --list-scope / --dry-run / --mark-verified)
if [ -n "$BRANCH" ] && [ "$BRANCH" != "$ORIG_BRANCH" ] && [ "$LIST_SCOPE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] && [ "$MARK_VERIFIED" -eq 0 ]; then
  git checkout --quiet "$BRANCH" || die "could not checkout branch '$BRANCH' for local CI"
  SWITCHED_BRANCH=1
  TARGET_REF="HEAD"
fi

if [ -z "$BASE_BRANCH" ]; then
  BASE_BRANCH=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)
fi
if [ -z "$BASE_BRANCH" ]; then
  for c in main master; do
    if git show-ref --verify --quiet "refs/heads/$c"; then
      BASE_BRANCH="$c"
      break
    fi
  done
fi

get_changed_files() {
  local base_ref=""
  if [ -n "$BASE_BRANCH" ]; then
    if git rev-parse --verify --quiet "origin/$BASE_BRANCH" >/dev/null 2>&1; then
      base_ref="origin/$BASE_BRANCH"
    elif git rev-parse --verify --quiet "$BASE_BRANCH" >/dev/null 2>&1; then
      base_ref="$BASE_BRANCH"
    fi
  fi
  local committed="" working=""
  if [ -n "$base_ref" ]; then
    committed=$(git diff --name-only "$base_ref...$TARGET_REF" 2>/dev/null || true)
  elif git rev-parse --verify --quiet "${TARGET_REF}~1" >/dev/null 2>&1; then
    committed=$(git diff --name-only "${TARGET_REF}~1..$TARGET_REF" 2>/dev/null || true)
  fi
  if [ "$TARGET_REF" = "HEAD" ] && [ "$SWITCHED_BRANCH" -eq 0 ]; then
    working=$(git status --porcelain 2>/dev/null | sed -E 's/^.. //; s/.* -> //; s/^"(.*)"$/\1/' || true)
  fi
  printf '%s\n%s\n' "$committed" "$working" | awk 'NF' | sort -u
}

CHANGED_FILES=$(get_changed_files)
FILE_COUNT=$(printf '%s\n' "$CHANGED_FILES" | awk 'NF' | wc -l | tr -d ' ')

HAS_DOCS=0
HAS_UI=0
HAS_API=0
HAS_CONFIG=0
HAS_OTHER=0

while IFS= read -r f; do
  [ -n "$f" ] || continue
  if is_doc_file "$f"; then
    HAS_DOCS=1
    continue
  fi
  case "$f" in
    .github/workflows/*|package.json|pnpm-lock.yaml|package-lock.json|yarn.lock|pnpm-workspace.yaml|pyproject.toml|uv.lock|poetry.lock|Cargo.toml|Cargo.lock|go.mod|go.sum|Makefile|tsconfig*.json|docker-compose*.yml|Dockerfile*|.gitignore|.editorconfig)
      HAS_CONFIG=1
      ;;
    # API / backend / contracts / DB (checked BEFORE UI so pages/api/* and app/api/* classify as API)
    pages/api/*|*/pages/api/*|app/api/*|*/app/api/*|api/*|*/api/*|apps/api/*|backend/*|*/backend/*|server/*|*/server/*|services/*|db/*|migrations/*|prisma/*|schema/*|contracts/*|shared/*|common/*|packages/api/*|packages/server/*|packages/shared/*|*.py|*.go|*.rs|*.sql|*.proto|*.graphql|openapi.*)
      HAS_API=1
      ;;
    # UI / frontend
    ui/*|*/ui/*|web/*|*/web/*|apps/web/*|apps/ui/*|frontend/*|*/frontend/*|client/*|*/client/*|components/*|*/components/*|pages/*|*/pages/*|styles/*|public/*|packages/ui/*|packages/web/*|*.tsx|*.jsx|*.svelte|*.vue|*.css|*.scss|*.html)
      HAS_UI=1
      ;;
    *.swift|*.kt|*.java|*.rb)
      HAS_OTHER=1
      ;;
    *)
      HAS_OTHER=1
      ;;
  esac
done <<<"$CHANGED_FILES"

REPO_UI=0
if repo_has_ui "$REPO_ROOT" || [ "$HAS_UI" -eq 1 ]; then
  REPO_UI=1
fi

RUN_API=0
RUN_UI=0
RUN_ALL=0
SKIP_CI=0
CI_SCOPE="none"

if [ "$FILE_COUNT" -eq 0 ]; then
  SKIP_CI=1
  CI_SCOPE="no-changes"
elif [ "$HAS_API" -eq 0 ] && [ "$HAS_UI" -eq 0 ] && [ "$HAS_CONFIG" -eq 0 ] && [ "$HAS_OTHER" -eq 0 ] && [ "$HAS_DOCS" -eq 1 ]; then
  SKIP_CI=1
  CI_SCOPE="docs-only"
elif [ "$HAS_CONFIG" -eq 1 ]; then
  RUN_API=1
  RUN_UI="$REPO_UI"
  RUN_ALL=1
  CI_SCOPE="full"
elif [ "$HAS_API" -eq 1 ]; then
  # API / backend / shared / contract changes test API + UI (only if repo has UI)
  RUN_API=1
  RUN_UI="$REPO_UI"
  if [ "$REPO_UI" -eq 1 ]; then
    CI_SCOPE="api+ui"
  else
    CI_SCOPE="api"
  fi
elif [ "$HAS_UI" -eq 1 ] && [ "$HAS_OTHER" -eq 0 ]; then
  RUN_UI=1
  CI_SCOPE="ui"
else
  RUN_API=1
  RUN_UI="$REPO_UI"
  RUN_ALL=1
  CI_SCOPE="scoped"
fi

# Tier 2 hint: detect native affected runner if present
AFFECTED_TOOL="none"
if [ -f "$REPO_ROOT/.agents/ci.json" ]; then
  AFFECTED_TOOL="manifest:.agents/ci.json"
elif [ -f "$REPO_ROOT/turbo.json" ]; then
  AFFECTED_TOOL="turbo"
elif [ -f "$REPO_ROOT/nx.json" ]; then
  AFFECTED_TOOL="nx"
elif [ -f "$REPO_ROOT/pants.toml" ]; then
  AFFECTED_TOOL="pants"
elif [ -f "$REPO_ROOT/vitest.config.ts" ] || [ -f "$REPO_ROOT/vitest.config.js" ]; then
  AFFECTED_TOOL="vitest"
elif [ -f "$REPO_ROOT/go.mod" ]; then
  AFFECTED_TOOL="go"
elif [ -f "$REPO_ROOT/pyproject.toml" ]; then
  AFFECTED_TOOL="pytest"
fi

write_verified_stamp() {
  mkdir -p "$REPO_ROOT/.agents"
  printf '{"ts":%s,"sha":"%s","branch":"%s","scope":"%s"}\n' \
    "$(date +%s)" "$(git rev-parse "$TARGET_REF" 2>/dev/null || echo unknown)" \
    "${BRANCH:-$(git symbolic-ref --short HEAD 2>/dev/null || echo detached)}" "$CI_SCOPE" \
    >"$REPO_ROOT/.agents/ci-verified"
}

printf 'CI_SCOPE=%s\n' "$CI_SCOPE"
printf 'CHANGED_FILES=%s\n' "$FILE_COUNT"
printf 'SKIP_CI=%s\n' "$SKIP_CI"
printf 'RUN_API=%s\n' "$RUN_API"
printf 'RUN_UI=%s\n' "$RUN_UI"
printf 'RUN_ALL=%s\n' "$RUN_ALL"
printf 'AFFECTED_TOOL=%s\n' "$AFFECTED_TOOL"

if [ "$MARK_VERIFIED" -eq 1 ]; then
  write_verified_stamp
  say "marked $TARGET_REF verified in .agents/ci-verified (scope=$CI_SCOPE)"
  exit 0
fi

if [ "$LIST_SCOPE" -eq 1 ]; then
  exit 0
fi

if [ "$SKIP_CI" -eq 1 ]; then
  say "scope=$CI_SCOPE ($FILE_COUNT file(s)); skipping CI/test runs"
  [ "$DRY_RUN" -eq 1 ] || write_verified_stamp
  exit 0
fi

say "scope=$CI_SCOPE (files=$FILE_COUNT, run_api=$RUN_API, run_ui=$RUN_UI, run_all=$RUN_ALL, tool=$AFFECTED_TOOL)"

if [ "$DRY_RUN" -eq 1 ]; then
  say "dry-run enabled; skipping test execution"
  exit 0
fi

# Tier 1: Optional repo-local .agents/ci.json ({ "commands": { "ui": "...", "api": "...", "api+ui": "...", "full": "..." } })
ran_any=0
if [ -f "$REPO_ROOT/.agents/ci.json" ] && command -v jq >/dev/null 2>&1; then
  manifest_cmd=$(jq -r --arg s "$CI_SCOPE" '.commands[$s] // .commands.full // empty' "$REPO_ROOT/.agents/ci.json" 2>/dev/null || true)
  if [ -n "$manifest_cmd" ]; then
    say "running .agents/ci.json command for scope=$CI_SCOPE"
    bash -c "$manifest_cmd"
    ran_any=1
  fi
fi

# Built-in self-tests for this agents repository
if [ "$ran_any" -eq 0 ]; then
  if [ -x "$REPO_ROOT/antigravity/tests/run-all.sh" ] && printf '%s\n' "$CHANGED_FILES" | grep -q '^antigravity/'; then
    say "running antigravity/tests/run-all.sh"
    bash "$REPO_ROOT/antigravity/tests/run-all.sh"
    ran_any=1
  fi
  if [ -x "$REPO_ROOT/claude/tests/run-all.sh" ] && printf '%s\n' "$CHANGED_FILES" | grep -q '^claude/'; then
    say "running claude/tests/run-all.sh"
    bash "$REPO_ROOT/claude/tests/run-all.sh"
    ran_any=1
  fi
fi

if [ "$ran_any" -eq 1 ]; then
  write_verified_stamp
  say "changed-file-scoped local CI verified (scope=$CI_SCOPE)"
else
  say "no built-in runner matched (tool=$AFFECTED_TOOL); run stack-specific verification for scope=$CI_SCOPE (RUN_API=$RUN_API, RUN_UI=$RUN_UI) and invoke --mark-verified"
fi
