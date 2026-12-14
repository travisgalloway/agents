#!/usr/bin/env bash
# changed-scope.sh — Shared changed-file classification helpers for run-local-ci.sh,
# pre-commit.sh, and pre-push.sh.
#
# Strict docs-only predicate: excludes tests/, fixtures/, src/, prompts/, .gitignore, .editorconfig
# so test fixtures (*.txt) or prompt templates (*.md inside src/) never skip CI or review.

is_doc_file() {
  local f="$1"
  case "$f" in
    tests/*|*/tests/*|*fixtures*|*testdata*|src/*|*/src/*|prompts/*|*/prompts/*)
      return 1
      ;;
    docs/*|openspec/*|.planning/*|LICENSE|LICENSE.*|README|README.*|CHANGELOG.md|CONTRIBUTING.md)
      return 0
      ;;
    */*)
      # Nested markdown/rst/txt only counts as doc if under docs/openspec/.planning (handled above)
      # or if it's a README/CHANGELOG/CONTRIBUTING file
      case "$(basename "$f")" in
        README|README.*|CHANGELOG.md|CONTRIBUTING.md|LICENSE|LICENSE.*) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    *.md|*.txt|*.rst)
      # Top-level markdown/text/rst files
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

all_files_docs_only() {
  local f any=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    any=1
    is_doc_file "$f" || return 1
  done
  [ "$any" -eq 1 ]
}

# Detect whether the repository actually has a UI workspace/framework so pure backend/CLI
# repos (Go, Rust, Python CLI) do not falsely set RUN_UI=1 or trigger Live UI/UX critique.
repo_has_ui() {
  local root="${1:-.}"
  if [ -d "$root/ui" ] || [ -d "$root/web" ] || [ -d "$root/frontend" ] || [ -d "$root/client" ] \
    || [ -d "$root/apps/web" ] || [ -d "$root/apps/ui" ] || [ -d "$root/packages/ui" ] || [ -d "$root/packages/web" ]; then
    return 0
  fi
  if [ -f "$root/package.json" ] && grep -qE '"(react|react-dom|next|svelte|@sveltejs/kit|vue|nuxt|vite|astro|solid-js|@angular/core|playwright|@playwright/test)"' "$root/package.json" 2>/dev/null; then
    return 0
  fi
  return 1
}
