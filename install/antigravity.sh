#!/usr/bin/env bash
# antigravity.sh — install this repository's Antigravity workflow-suite plugin into
# ~/.gemini/config/plugins/workflow-suite.
#
# Mirrors install/claude.sh:
# - Real directories are created at the destination so directory walkers that do not
#   follow directory symlinks still discover every skill, agent, rule, and script.
# - Every file without __GEMINI_HOME__ is symlinked back to ~/github/agents/antigravity
#   so edits in either place stay live.
# - Any file carrying __GEMINI_HOME__ is rendered with this machine's ~/.gemini path.
#
#   install [--link|--copy] [--dry-run] [--force]   repo  -> ~/.gemini/config/plugins/workflow-suite
#   capture [--dry-run]                             live  -> repo (re-tokenized)
#   diff                                            report drift, exit 1 if any
#   uninstall [--dry-run]                           remove what install placed
#
# GEMINI_HOME overrides ~/.gemini; ANTIGRAVITY_PLUGIN_DEST overrides the full plugin path.

set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO_ROOT/antigravity"
GEMINI_ROOT="${GEMINI_HOME:-$HOME/.gemini}"
DEST="${ANTIGRAVITY_PLUGIN_DEST:-$GEMINI_ROOT/config/plugins/workflow-suite}"
TOKEN='__GEMINI_HOME__'

MODE=link
DRY=0
FORCE=0
CMD="${1:-}"
case "$CMD" in
  --link|--copy|--dry-run|--force)
    CMD="install"
    ;;
  *)
    [ $# -gt 0 ] && shift || true
    ;;
esac

for a in "$@"; do
  case "$a" in
    --link)    MODE=link ;;
    --copy)    MODE=copy ;;
    --dry-run) DRY=1 ;;
    --force)   FORCE=1 ;;
    *) printf 'unknown option: %s\n' "$a" >&2; exit 64 ;;
  esac
done

[ -d "$SRC" ] || { printf 'no antigravity/ tree at %s\n' "$SRC" >&2; exit 64; }

# ---------------------------------------------------------------- helpers

files() { (cd "$SRC" && find . -type f ! -name '.DS_Store' ! -path './tests/*' | sed 's|^\./||' | LC_ALL=C sort); }

needs_render() {
  [ "$MODE" = copy ] && return 0
  grep -q "$TOKEN" "$SRC/$1" 2>/dev/null
}

render() { TOKEN="$TOKEN" DEST="$GEMINI_ROOT" perl -pe 's/\Q$ENV{TOKEN}\E/$ENV{DEST}/g' "$1"; }

tokenize() { TOKEN="$TOKEN" DEST="$GEMINI_ROOT" perl -pe 's/\Q$ENV{DEST}\E/$ENV{TOKEN}/g' "$1"; }

BACKUP=""
BACKED_UP=0
stash() {
  local rel="$1"
  [ -n "$BACKUP" ] || BACKUP="$GEMINI_ROOT/backups/workflow-suite-$(date -u +%Y%m%dT%H%M%SZ)"
  if [ $DRY -eq 0 ]; then
    mkdir -p "$BACKUP/$(dirname "$rel")"
    mv "$DEST/$rel" "$BACKUP/$rel"
  fi
  BACKED_UP=$((BACKED_UP+1))
}

say() { printf '  %-9s %s\n' "$1" "$2"; }

sync_global_hooks() {
  local global_hooks="$GEMINI_ROOT/config/hooks.json"
  local plugin_hooks="$SRC/hooks.json"
  [ -f "$plugin_hooks" ] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  if [ $DRY -eq 1 ]; then
    say hooks "$global_hooks (dry run)"
    return 0
  fi
  mkdir -p "$(dirname "$global_hooks")"
  local tmp rendered_hooks
  tmp=$(mktemp)
  rendered_hooks=$(mktemp)
  DEST="$DEST" perl -pe 's|\$HOME/\.gemini/config/plugins/workflow-suite|$ENV{DEST}|g' "$plugin_hooks" > "$rendered_hooks"
  if [ -f "$global_hooks" ] && [ -s "$global_hooks" ]; then
    if ! jq -s '.[0] * .[1]' "$global_hooks" "$rendered_hooks" > "$tmp"; then
      rm -f "$tmp" "$rendered_hooks"
      return 1
    fi
  else
    if ! jq '.' "$rendered_hooks" > "$tmp"; then
      rm -f "$tmp" "$rendered_hooks"
      return 1
    fi
  fi
  rm -f "$rendered_hooks"
  mv "$tmp" "$global_hooks"
  say hooks "$global_hooks"
}

# ---------------------------------------------------------------- install

do_install() {
  printf '%s -> %s  (%s mode%s)\n\n' "$SRC" "$DEST" "$MODE" "$([ $DRY -eq 1 ] && printf ', dry run')"
  local rel src dst tmp linked=0 rendered=0 skipped=0
  while IFS= read -r rel; do
    src="$SRC/$rel"; dst="$DEST/$rel"

    if needs_render "$rel"; then
      tmp=$(mktemp); render "$src" > "$tmp"
      if [ -e "$dst" ] && [ ! -L "$dst" ] && ! cmp -s "$tmp" "$dst"; then
        if [ $FORCE -eq 0 ] && [ -f "$dst" ]; then
          say REFUSED "$rel  (local edit; run capture, or pass --force)"
          skipped=$((skipped+1)); rm -f "$tmp"; continue
        fi
      fi
      if [ -e "$dst" ] || [ -L "$dst" ]; then
        if [ -f "$dst" ] && cmp -s "$tmp" "$dst"; then
          say ok "$rel"; rendered=$((rendered+1)); rm -f "$tmp"; continue
        fi
        stash "$rel"
      fi
      if [ $DRY -eq 0 ]; then
        mkdir -p "$(dirname "$dst")"
        cat "$tmp" > "$dst"
        chmod "$(stat -f '%Lp' "$src")" "$dst"
      fi
      rm -f "$tmp"
      say rendered "$rel"
      rendered=$((rendered+1))
    else
      if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
        say ok "$rel"; linked=$((linked+1)); continue
      fi
      if [ -e "$dst" ] || [ -L "$dst" ]; then
        stash "$rel"
      fi
      if [ $DRY -eq 0 ]; then
        mkdir -p "$(dirname "$dst")"
        ln -s "$src" "$dst"
      fi
      say linked "$rel"
      linked=$((linked+1))
    fi
  done < <(files)

  sync_global_hooks

  printf '\n%d linked, %d rendered, %d refused, %d backed up' "$linked" "$rendered" "$skipped" "$BACKED_UP"
  [ -n "$BACKUP" ] && printf ' to %s' "$BACKUP"
  printf '\n'
  [ $skipped -gt 0 ] && printf '\nRefused files keep their local edits. Run `capture` to pull them into the repo.\n'

  if command -v agy >/dev/null 2>&1; then
    local target_dir="$DEST"
    [ $DRY -eq 1 ] && target_dir="$SRC"
    printf '\n'
    agy plugin validate "$target_dir" --strict
  fi
  return 0
}

# ---------------------------------------------------------------- capture

do_capture() {
  printf '%s -> %s  (re-tokenizing%s)\n\n' "$DEST" "$SRC" "$([ $DRY -eq 1 ] && printf ', dry run')"
  local rel src dst tmp changed=0 same=0 missing=0
  while IFS= read -r rel; do
    src="$SRC/$rel"; dst="$DEST/$rel"
    [ -e "$dst" ] || { say missing "$rel"; missing=$((missing+1)); continue; }
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then same=$((same+1)); continue; fi
    tmp=$(mktemp); tokenize "$dst" > "$tmp"
    if cmp -s "$tmp" "$src"; then same=$((same+1)); rm -f "$tmp"; continue; fi
    [ $DRY -eq 0 ] && cat "$tmp" > "$src"
    rm -f "$tmp"
    say captured "$rel"
    changed=$((changed+1))
  done < <(files)
  printf '\n%d captured, %d unchanged, %d missing from %s\n' "$changed" "$same" "$missing" "$DEST"
  return 0
}

# ---------------------------------------------------------------- diff

do_diff() {
  local rel src dst tmp drift=0 ok=0
  while IFS= read -r rel; do
    src="$SRC/$rel"; dst="$DEST/$rel"
    if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then say MISSING "$rel"; drift=$((drift+1)); continue; fi
    if [ -L "$dst" ]; then
      if [ "$(readlink "$dst")" = "$src" ]; then ok=$((ok+1)); else say FOREIGN "$rel -> $(readlink "$dst")"; drift=$((drift+1)); fi
      continue
    fi
    tmp=$(mktemp); render "$src" > "$tmp"
    if cmp -s "$tmp" "$dst"; then ok=$((ok+1)); else say DRIFT "$rel"; drift=$((drift+1)); fi
    rm -f "$tmp"
  done < <(files)
  printf '\n%d in sync, %d drifted\n' "$ok" "$drift"
  [ "$drift" -eq 0 ]
}

# ---------------------------------------------------------------- uninstall

do_uninstall() {
  printf 'removing managed files from %s%s\n\n' "$DEST" "$([ $DRY -eq 1 ] && printf '  (dry run)')"
  local rel src dst tmp removed=0 kept=0
  while IFS= read -r rel; do
    src="$SRC/$rel"; dst="$DEST/$rel"
    [ -e "$dst" ] || [ -L "$dst" ] || continue
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
      [ $DRY -eq 0 ] && rm -f "$dst"; say removed "$rel"; removed=$((removed+1)); continue
    fi
    if [ -L "$dst" ]; then
      say kept "$rel  (foreign symlink -> $(readlink "$dst"))"
      kept=$((kept+1)); continue
    fi
    tmp=$(mktemp); render "$src" > "$tmp"
    if cmp -s "$tmp" "$dst"; then
      [ $DRY -eq 0 ] && rm -f "$dst"; say removed "$rel"; removed=$((removed+1))
    else
      say kept "$rel  (modified locally)"; kept=$((kept+1))
    fi
    rm -f "$tmp"
  done < <(files)

  local global_hooks="$GEMINI_ROOT/config/hooks.json"
  if [ -f "$global_hooks" ] && command -v jq >/dev/null 2>&1; then
    if [ $DRY -eq 0 ]; then
      tmp=$(mktemp)
      if ! jq 'del(.["workflow-session-init"], .["workflow-command-guard"], .["workflow-stop-guard"])' "$global_hooks" > "$tmp"; then
        rm -f "$tmp"
        return 1
      fi
      mv "$tmp" "$global_hooks"
    fi
    say unhooked "$global_hooks"
  fi

  printf '\n%d removed, %d kept because they differ from the repo\n' "$removed" "$kept"
  local newest
  newest=$(ls -1d "$GEMINI_ROOT"/backups/workflow-suite-* 2>/dev/null | tail -1 || true)
  [ -n "$newest" ] && printf 'newest backup: %s\n' "$newest"
  return 0
}

# ---------------------------------------------------------------- dispatch

case "$CMD" in
  install)   do_install ;;
  capture)   do_capture ;;
  diff)      do_diff ;;
  uninstall) do_uninstall ;;
  ""|-h|--help|help)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *) printf 'unknown command: %s\n' "$CMD" >&2; exit 64 ;;
esac
