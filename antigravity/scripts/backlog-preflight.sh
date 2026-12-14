#!/usr/bin/env bash
# backlog-preflight.sh — the guards /backlog runs before dispatching any stage.
#
# CONTRACT: act on the exit code and on nothing else. Every path prints a one-line reason to
# stdout first. Never parse the prose; it is for the human reading the transcript.
#
#   0   all requested guards pass
#   2   HEAD is not on the integration branch
#   3   working tree is dirty (with --stash: the stash itself failed)
#   4   HEAD is AHEAD of origin/{integration} — a stage committed straight to the base branch
#   5   fast-forward of the integration branch failed
#   6   a stale local branch for issue {N} exists (ANY prefix — see the guard)
#   7   a sentinel belonging to ANOTHER session is present — another run is live
#   8   a declared parent issue is not MERGED
#   9   worktree count does not match what {parallel} implies
#   11  parent state could not be read from gh — UNKNOWN, which is not the same as "fine"
#   12  the info/exclude entries could not be installed — the run's artifacts are committable
#   64  usage error

set -u

_lib_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd) || _lib_dir=""
if [ -n "$_lib_dir" ] && [ -r "$_lib_dir/branch-name.sh" ]; then
  . "$_lib_dir/branch-name.sh" 2>/dev/null || true
fi

usage() {
  cat <<'EOF'
usage: backlog-preflight.sh <issue-number> [options]
       backlog-preflight.sh 0 --run-start [options]

  --parents 9,11      issue numbers that must read MERGED before this issue may be dispatched
  --integration NAME  base branch (default: resolved from origin/HEAD, else main/master)
  --tree PATH         the working tree to examine (default: repo root). Naming a per-issue
                      worktree skips the shared-tree guards 2-6.
  --repo OWNER/NAME   passed to gh as --repo (default: gh auto-detects)
  --stash             on a dirty tree, `git stash push -u` instead of failing. Prints the stash
                      ref for the ledger. NEVER discards: no checkout -f, no reset --hard.
  --worktrees N       expected `git worktree list` count (default: 1)
  --allow-extra-worktrees  allow active sibling Swarm `workspace:"share"` worktrees (checks wt >= N)
  --branch BR         create or stay on shared run branch BR (single-branch workflow)
  --create-branch BR  alias for --branch BR
  --base-branch BR    local branch to base BR on when first created (default: --integration)
  --fetch             force network `git fetch origin <integration>` (default: only on --run-start)
  --run-start         whole-run preflight: guards 2,3,4,5,7,9 only (creates --branch if given)
EOF
}

issue=""; parents=""; integration=""; tree=""; repo=""; stash=0; want_worktrees=1; allow_extra_worktrees=0; run_start=0; create_branch=""; base_branch=""; do_fetch=0

[ $# -ge 1 ] || { usage >&2; exit 64; }
issue="$1"; shift
case "$issue" in ''|*[!0-9]*) printf 'usage: first argument must be an issue number (0 with --run-start)\n'; usage >&2; exit 64 ;; esac

while [ $# -gt 0 ]; do
  case "$1" in
    --parents)
      [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; usage >&2; exit 64; }
      parents="$2"
      for _p in $(printf '%s' "$parents" | tr ',' ' '); do
        case "$_p" in ''|*[!0-9]*)
          printf 'invalid --parents entry: %s (expected comma-separated issue numbers)\n' "$_p"
          exit 64 ;;
        esac
      done
      shift 2 ;;
    --integration)   [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; exit 64; }; integration="$2"; shift 2 ;;
    --tree)          [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; exit 64; }; tree="$2"; shift 2 ;;
    --repo)          [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; exit 64; }; repo="$2"; shift 2 ;;
    --worktrees)     [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; exit 64; }; want_worktrees="$2"; shift 2 ;;
    --allow-extra-worktrees) allow_extra_worktrees=1; shift ;;
    --branch|--create-branch) [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; exit 64; }; create_branch="$2"; shift 2 ;;
    --base-branch)   [ $# -ge 2 ] || { printf 'usage: %s requires an argument\n' "$1"; exit 64; }; base_branch="$2"; shift 2 ;;
    --fetch)         do_fetch=1; shift ;;
    --stash)         stash=1; shift ;;
    --run-start)     run_start=1; shift ;;
    -h|--help)       usage; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1"; usage >&2; exit 64 ;;
  esac
done

say()  { printf '%s\n' "$1"; }
fail() { printf '%s\n' "$2"; exit "$1"; }

if [ -z "$tree" ]; then
  tree=$(git rev-parse --show-toplevel 2>/dev/null || true)
  [ -n "$tree" ] || fail 64 "not inside a git repository and no --tree given"
  shared_tree=1
else
  git_dir_check=$(git -C "$tree" rev-parse --path-format=absolute --git-dir 2>/dev/null || true)
  [ -n "$git_dir_check" ] || fail 64 "--tree is not a git working tree: $tree"
  git_common_check=$(git -C "$tree" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
  if [ -n "$git_common_check" ] && [ "$git_dir_check" != "$git_common_check" ]; then
    shared_tree=0
  else
    shared_tree=1
  fi
fi

git_common=$(git -C "$tree" rev-parse --git-common-dir 2>/dev/null || true)
case "$git_common" in
  /*) ;;
  "") git_common="$tree/.git" ;;
  *)  git_common="$tree/$git_common" ;;
esac
main_root=$(cd "$git_common/.." 2>/dev/null && pwd || printf '%s' "$tree")

if [ -z "$integration" ]; then
  integration=$(git -C "$tree" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)
fi
if [ -z "$integration" ]; then
  for c in main master; do
    if git -C "$tree" show-ref --verify --quiet "refs/heads/$c"; then integration="$c"; break; fi
  done
fi
[ -n "$integration" ] || fail 64 "could not resolve the integration branch; pass --integration"

ensure_excludes() {
  local ex="$git_common/info/exclude" p
  mkdir -p "$git_common/info" 2>/dev/null \
    || fail 12 "could not create $git_common/info — the info/exclude entries this run depends on cannot be installed, so an exec stage's 'git add .' would commit the ledger and plan files into a PR."
  [ -f "$ex" ] || : > "$ex"
  for p in '.worktrees/' '.agents/plans/' '.agents/audit/' '.agents/qa/' '.agents/work-active*' '.agents/automerge-active*' '.agents/swarm-active*' '.agents/claude-active' '.agents/ci-verified' '.agents/act-verified' '.agents/copilot-followups.jsonl' '.agents/reviews-pending*'; do
    if ! grep -qxF "$p" "$ex" 2>/dev/null; then
      printf '%s\n' "$p" >> "$ex" \
        || fail 12 "could not append '$p' to $ex — see above; the run's artifacts are not excluded."
    fi
  done
  # Exclude ephemeral .planning/ scratchpads only when not already tracked by git in this repo
  if [ -z "$(git -C "$tree" ls-files .planning 2>/dev/null || true)" ]; then
    if ! grep -qxF '.planning/' "$ex" 2>/dev/null; then
      printf '.planning/\n' >> "$ex" 2>/dev/null || true
    fi
  fi
}
ensure_excludes

if [ "$shared_tree" -eq 1 ]; then

  head_branch=$(git -C "$tree" symbolic-ref --short HEAD 2>/dev/null || true)
  if [ "$run_start" -eq 1 ]; then
    if [ "$head_branch" != "$integration" ]; then
      fail 2 "HEAD is on '${head_branch:-detached}', expected '$integration' — a previous stage was torn down without checking out the base branch. Resolve by hand; do NOT checkout while the tree is dirty."
    fi
  else
    if [ "$head_branch" != "$integration" ] && { [ -z "$create_branch" ] || [ "$head_branch" != "$create_branch" ]; } && { [ -z "$base_branch" ] || [ "$head_branch" != "$base_branch" ]; }; then
      fail 2 "HEAD is on '${head_branch:-detached}', expected '$integration'${create_branch:+ or '$create_branch'} — a previous stage was torn down without checking out the base or run branch. Resolve by hand; do NOT checkout while the tree is dirty."
    fi
  fi

  dirty=$(git -C "$tree" status --porcelain 2>/dev/null || true)
  if [ -n "$dirty" ]; then
    if [ "$stash" -eq 1 ]; then
      label="backlog-orphan-$(git -C "$tree" rev-parse --short HEAD 2>/dev/null || echo unknown)"
      if git -C "$tree" stash push -u -m "$label" >/dev/null 2>&1; then
        ref=$(git -C "$tree" stash list --format='%gd %gs' 2>/dev/null | head -1)
        say "guard 3: stashed orphaned changes — $ref (recoverable; never dropped automatically)"
      else
        fail 3 "working tree is dirty and 'git stash push -u' failed — resolve by hand. NEVER checkout -f or reset --hard here; that discards a stage's work."
      fi
    else
      fail 3 "working tree is dirty — an earlier stage left edits behind. They would be carried onto the next issue's commit by 'git add .'. Re-run with --stash, or resolve by hand."
    fi
  fi

  if git -C "$tree" rev-parse --verify --quiet "origin/$integration" >/dev/null 2>&1; then
    ahead=$(git -C "$tree" rev-list --count "origin/$integration..$integration" 2>/dev/null || echo 0)
    if [ "${ahead:-0}" -gt 0 ]; then
      fail 4 "HEAD of '$integration' is $ahead commit(s) AHEAD of origin/$integration — a stage committed directly to the base branch. Stop the run and resolve this; do not bury it."
    fi
  else
    say "guard 4: origin/$integration not present locally — skipped (no remote tracking ref)"
  fi

  if [ "$run_start" -eq 1 ] || [ "$do_fetch" -eq 1 ]; then
    if git -C "$tree" remote get-url origin >/dev/null 2>&1; then
      if git -C "$tree" fetch --quiet origin "$integration" 2>/dev/null; then
        if [ "$head_branch" = "$integration" ]; then
          if ! git -C "$tree" merge --ff-only --quiet "origin/$integration" 2>/dev/null; then
            fail 5 "fast-forward of '$integration' from origin failed — the local base branch has diverged. A plain 'git pull' here would create a merge commit on the base branch."
          fi
        fi
      else
        say "guard 5: could not fetch origin/$integration — skipped (offline?); the base branch may be stale"
      fi
    else
      say "guard 5: no 'origin' remote — skipped"
    fi
  fi

  if [ "$run_start" -eq 0 ]; then
    if command -v branch_refs_issue_shaped >/dev/null 2>&1; then
      stale=$(branch_refs_issue_shaped "$tree" "$issue" 2>/dev/null || true)
    else
      stale=$(git -C "$tree" for-each-ref --format='%(refname:short)' "refs/heads/feature/$issue-*" 2>/dev/null || true)
      say "guard 6: scripts/branch-name.sh unreadable — scanned only 'feature/$issue-*', NOT every conventional prefix"
    fi
    if [ -n "$stale" ] && [ -n "$create_branch" ]; then
      stale=$(printf '%s\n' "$stale" | grep -vxF "$create_branch" || true)
    fi
    if [ -n "$stale" ]; then
      fail 6 "stale local branch(es) for issue #$issue: $(printf '%s' "$stale" | tr '\n' ' ')— a plan stage would latch onto old work and report it as already done. Confirm the PR state with 'gh pr list --head', and delete only what reads MERGED."
    fi
  fi
fi

mine_session="${AGY_SESSION_ID:-${CONVERSATION_ID:-}}"
removed=""
for s in "$main_root"/.agents/work-active-* "$main_root"/.agents/automerge-active "$main_root"/.agents/automerge-active-*; do
  [ -f "$s" ] || continue
  case "$s" in *.rewakes|*.capped|*.progress) continue ;; esac
  owner_session=$(sed -n 's/.*"session"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$s" 2>/dev/null | head -1)
  if [ -n "$owner_session" ] && [ -n "$mine_session" ] && [ "$owner_session" != "$mine_session" ]; then
    fail 7 "sentinel $(basename "$s") belongs to session $owner_session, not this one — another /backlog or /work run is live on this repo. Only one run per repo at a time."
  fi
  rm -f "$s" "$s.rewakes" "$s.capped" "$s.progress"
  removed="$removed $(basename "$s")"
done
for s in "$main_root"/.agents/swarm-active "$main_root"/.agents/swarm-active-*; do
  [ -f "$s" ] || continue
  case "$s" in *.rewakes|*.capped|*.progress) continue ;; esac
  owner_session=$(sed -n 's/.*"session"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$s" 2>/dev/null | head -1)
  if [ -n "$owner_session" ] && [ -n "$mine_session" ] && [ "$owner_session" != "$mine_session" ]; then
    fail 7 "sentinel $(basename "$s") belongs to session $owner_session, not this one — another Swarm run is live on this repo. Only one run per repo at a time."
  fi
  if [ "$run_start" -eq 1 ]; then
    rm -f "$s" "$s.rewakes" "$s.capped" "$s.progress"
    removed="$removed $(basename "$s")"
  fi
done
[ -n "$removed" ] && say "guard 7: removed leaked sentinel(s) and their .rewakes/.capped/.progress:$removed"

wt=$(git -C "$tree" worktree list 2>/dev/null | wc -l | tr -d ' ')
if [ "$allow_extra_worktrees" -eq 1 ]; then
  if [ "${wt:-0}" -lt "$want_worktrees" ]; then
    fail 9 "expected at least $want_worktrees worktree(s), found ${wt:-0}"
  fi
elif [ "${wt:-0}" -ne "$want_worktrees" ]; then
  fail 9 "expected $want_worktrees worktree(s), found ${wt:-0} — a previous issue's worktree was never released. Inspect with 'git worktree list'; release with 'git worktree remove' (NO --force) then 'git worktree prune'."
fi

resolved_parent_branches=""
if [ "$run_start" -eq 0 ] && [ -n "$parents" ]; then
  repo_flag=""
  [ -n "$repo" ] && repo_flag="--repo $repo"
  check_ref="HEAD"
  if [ -n "$create_branch" ] && git -C "$tree" show-ref --verify --quiet "refs/heads/$create_branch"; then
    check_ref="$create_branch"
  elif [ -n "$base_branch" ] && git -C "$tree" show-ref --verify --quiet "refs/heads/$base_branch"; then
    check_ref="$base_branch"
  fi
  for p in $(printf '%s' "$parents" | tr ',' ' '); do
    # 1a. Check if parent #$p was already committed on the active run branch ($integration..$check_ref)
    if git -C "$tree" log --format='%s' "$integration..$check_ref" 2>/dev/null | grep -Eq "(^|[^0-9])#${p}([^0-9]|$)"; then
      continue
    fi
    # 1b. Check if parent #$p is recorded as local-done / committed / merged in _run-ledger.jsonl
    if [ -f "$main_root/.agents/plans/_run-ledger.jsonl" ] && grep -Eq "\"issue\"[[:space:]]*:[[:space:]]*${p}([^0-9]|$)" "$main_root/.agents/plans/_run-ledger.jsonl" 2>/dev/null; then
      if grep -E "\"issue\"[[:space:]]*:[[:space:]]*${p}([^0-9]|$)" "$main_root/.agents/plans/_run-ledger.jsonl" 2>/dev/null | grep -Eq '"status"[[:space:]]*:[[:space:]]*"(local-done|committed|merged)"'; then
        continue
      fi
    fi
    # 1c. Check if parent #$p was committed on a local branch in this repo
    parent_branch=""
    if command -v branch_refs_strict >/dev/null 2>&1; then
      parent_branch=$(branch_refs_strict "$tree" "$p" 2>/dev/null | head -1 || true)
    else
      parent_branch=$(git -C "$tree" for-each-ref --format='%(refname:short)' "refs/heads/*/$p-*" 2>/dev/null | head -1 || true)
    fi
    if [ -n "$parent_branch" ]; then
      p_ahead=$(git -C "$tree" rev-list --count "$integration..$parent_branch" 2>/dev/null || echo 0)
      if [ "${p_ahead:-0}" -gt 0 ]; then
        resolved_parent_branches="${resolved_parent_branches:+$resolved_parent_branches,}$parent_branch"
        continue
      fi
    fi

    # 2. Otherwise check GitHub issue state
    command -v gh >/dev/null 2>&1 || fail 11 "parents declared for #$issue but gh is unavailable — parent state is UNKNOWN, which is not the same as satisfied."
    # shellcheck disable=SC2086
    state=$(gh issue view "$p" $repo_flag --json state,stateReason -q '(.state // "") + " " + (.stateReason // "")' 2>/dev/null || true)
    if [ -z "$state" ]; then
      fail 11 "could not read issue #$p from gh — parent state is UNKNOWN. An unreadable source is never resolved to the optimistic answer."
    fi
    case "$state" in
      CLOSED*COMPLETED*|CLOSED*completed*) ;;
      CLOSED*) fail 8 "parent #$p is CLOSED but not completed ($state) — #$issue depends on work that was abandoned." ;;
      *)       fail 8 "parent #$p is neither committed locally nor closed on GitHub — #$issue must not be dispatched until #$p is completed. Record #$issue as skipped and continue." ;;
    esac
  done
  say "guard 8: parents ($parents) all satisfied (run branch commit, local branch, or closed on GitHub)"
fi

if [ "$run_start" -eq 1 ]; then
  if [ -n "$create_branch" ] && [ "$shared_tree" -eq 1 ]; then
    base_ref="${base_branch:-$integration}"
    if git -C "$tree" show-ref --verify --quiet "refs/heads/$create_branch"; then
      git -C "$tree" checkout "$create_branch" --quiet \
        || fail 2 "could not checkout existing branch '$create_branch'"
    else
      git -C "$tree" checkout -b "$create_branch" "$base_ref" --quiet \
        || fail 2 "could not create branch '$create_branch' from '$base_ref'"
    fi
  fi
  say "preflight OK (run start) — tree clean, on '${create_branch:-$integration}', no leaked sentinels, $wt worktree(s)"
else
  # Pre-compute repo-map freshness, issue metadata, and living-doc line numbers into
  # .agents/plans/issue-$issue.preflight.json so stages skip redundant gh/grep calls and
  # skip work-scout when the repo map is already warm or the issue names explicit file paths.
  mkdir -p "$main_root/.agents/plans" 2>/dev/null || true
  preflight_file="$main_root/.agents/plans/issue-$issue.preflight.json"
  repo_map_path=""
  stale_out="FULL"
  stale_count=999
  if [ -n "$_lib_dir" ] && [ -x "$_lib_dir/repo-map.sh" ]; then
    repo_map_path=$(cd "$tree" && "$_lib_dir/repo-map.sh" path 2>/dev/null || true)
    stale_out=$(cd "$tree" && "$_lib_dir/repo-map.sh" stale-paths 2>/dev/null || echo "FULL")
    if [ "$stale_out" != "FULL" ] && [ -n "$repo_map_path" ] && [ -f "$repo_map_path" ]; then
      if [ -z "$stale_out" ]; then
        stale_count=0
      else
        stale_count=$(printf '%s\n' "$stale_out" | grep -c . 2>/dev/null || true)
        case "$stale_count" in ''|*[!0-9]*) stale_count=0 ;; esac
      fi
    fi
  fi

  issue_json="{}"
  has_explicit_files=0
  if command -v gh >/dev/null 2>&1; then
    repo_flag=""
    [ -n "$repo" ] && repo_flag="--repo $repo"
    # shellcheck disable=SC2086
    issue_json=$(cd "$tree" && gh issue view "$issue" $repo_flag --json number,title,body,url 2>/dev/null || echo "{}")
    if printf '%s\n' "$issue_json" | grep -Eq '[A-Za-z0-9_./-]+\.(ts|tsx|js|jsx|svelte|py|rs|go|swift|sh|yml|yaml|json|sql|css|html)([^A-Za-z0-9_]|$)'; then
      has_explicit_files=1
    fi
  fi

  base_ref="${base_branch:-$integration}"
  if [ -n "$create_branch" ] && [ "$shared_tree" -eq 1 ]; then
    if git -C "$tree" show-ref --verify --quiet "refs/heads/$create_branch"; then
      git -C "$tree" checkout "$create_branch" --quiet \
        || fail 2 "could not checkout existing branch '$create_branch'"
    else
      git -C "$tree" checkout -b "$create_branch" "$base_ref" --quiet \
        || fail 2 "could not create branch '$create_branch' from '$base_ref'"
    fi
    if [ -n "$resolved_parent_branches" ]; then
      for pb in $(printf '%s' "$resolved_parent_branches" | tr ',' ' '); do
        if [ -n "$pb" ] && [ "$pb" != "$create_branch" ]; then
          if ! git -C "$tree" merge --no-edit --quiet "$pb"; then
            git -C "$tree" merge --abort 2>/dev/null || true
            fail 3 "merge conflict incorporating parent branch '$pb' into '$create_branch'"
          fi
        fi
      done
    fi
  fi
  base_tip=$(git -C "$tree" rev-parse HEAD 2>/dev/null || echo "")
  run_commits_ahead=$(git -C "$tree" rev-list --count "$integration..HEAD" 2>/dev/null || echo 0)

  skip_scout=0
  if [ -n "$repo_map_path" ] && [ -f "$repo_map_path" ]; then
    if [ "$stale_count" -lt 15 ] || [ "$has_explicit_files" -eq 1 ] || [ "${run_commits_ahead:-0}" -gt 0 ]; then
      skip_scout=1
    fi
  elif [ "$has_explicit_files" -eq 1 ]; then
    skip_scout=1
  fi

  fm_lines=$(grep -nE "(#$issue([^0-9]|$)|\\b$issue\\b)" "$tree/docs/feature-matrix.md" 2>/dev/null | head -n 5 | cut -d: -f1 | tr '\n' ',' | sed 's/,$//' || true)
  tp_lines=$(grep -nE "(#$issue([^0-9]|$)|\\b$issue\\b)" "$tree/docs/test-plan.md" 2>/dev/null | head -n 5 | cut -d: -f1 | tr '\n' ',' | sed 's/,$//' || true)
  fm_rows=$(grep -nE "(#$issue([^0-9]|$)|\\b$issue\\b)" "$tree/docs/feature-matrix.md" 2>/dev/null | head -n 5 || true)
  tp_rows=$(grep -nE "(#$issue([^0-9]|$)|\\b$issue\\b)" "$tree/docs/test-plan.md" 2>/dev/null | head -n 5 || true)

  # Extract candidate source & test paths from issue title/body + matched living-doc rows,
  # and auto-pair source stems with existing test files in the repository.
  raw_mentions=$(printf '%s\n%s\n%s\n' "$issue_json" "$fm_rows" "$tp_rows" \
    | grep -oE '[A-Za-z0-9_./-]+\.(ts|tsx|js|jsx|svelte|py|rs|go|swift|sh|yml|yaml|json|sql|css|html)' \
    | awk '!seen[$0]++' | head -n 20 || true)
  repo_tracked=$(git -C "$tree" ls-files 2>/dev/null || true)
  cand_files=""
  cand_tests=""
  for m in $raw_mentions; do
    resolved_m=""
    if [ -f "$tree/$m" ]; then
      resolved_m="$m"
    elif [ -n "$repo_tracked" ]; then
      resolved_m=$(printf '%s\n' "$repo_tracked" | grep -E "(^|/)${m}$" | head -n 1 || true)
    fi
    target_m="${resolved_m:-$m}"
    case "$target_m" in
      *test*|*spec*|tests/*|__tests__/*)
        cand_tests="${cand_tests:+$cand_tests,}$target_m"
        ;;
      *)
        cand_files="${cand_files:+$cand_files,}$target_m"
        stem=$(basename "$target_m" | sed -E 's/\.[^.]+$//')
        if [ -n "$stem" ] && [ -n "$repo_tracked" ]; then
          paired_test=$(printf '%s\n' "$repo_tracked" | grep -iE "(test|spec).*${stem}|${stem}.*(test|spec)" | head -n 2 | tr '\n' ',' | sed 's/,$//' || true)
          [ -n "$paired_test" ] && cand_tests="${cand_tests:+$cand_tests,}$paired_test"
        fi
        ;;
    esac
  done
  cand_files=$(printf '%s' "$cand_files" | tr ',' '\n' | awk 'NF && !seen[$0]++' | paste -sd ',' - || true)
  cand_tests=$(printf '%s' "$cand_tests" | tr ',' '\n' | awk 'NF && !seen[$0]++' | paste -sd ',' - || true)

  recent_run_files=""
  recent_run_commits=""
  if [ "${run_commits_ahead:-0}" -gt 0 ]; then
    recent_run_files=$(git -C "$tree" diff --name-only "$integration..HEAD" 2>/dev/null | head -n 30 | paste -sd ',' - || true)
    recent_run_commits=$(git -C "$tree" log --oneline -n 10 "$integration..HEAD" 2>/dev/null || true)
  fi

  [ -n "$issue_json" ] || issue_json="{}"
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$issue_json" | jq -e 'type == "object"' >/dev/null 2>&1 || issue_json="{}"
    jq -cn \
      --argjson issue_num "$issue" \
      --argjson issue_data "$issue_json" \
      --arg repo_map "$repo_map_path" \
      --argjson stale_count "$stale_count" \
      --argjson has_explicit_files "$has_explicit_files" \
      --argjson skip_scout "$skip_scout" \
      --arg parent_branches "$resolved_parent_branches" \
      --arg branch "$create_branch" \
      --arg base_branch "$base_ref" \
      --arg base_tip "$base_tip" \
      --arg fm_lines "$fm_lines" \
      --arg tp_lines "$tp_lines" \
      --arg fm_rows "$fm_rows" \
      --arg tp_rows "$tp_rows" \
      --arg cand_files "$cand_files" \
      --arg cand_tests "$cand_tests" \
      --arg recent_files "$recent_run_files" \
      --arg recent_commits "$recent_run_commits" \
      '{
        issue: $issue_num,
        title: ($issue_data.title // ""),
        body: ($issue_data.body // ""),
        url: ($issue_data.url // ""),
        repo_map_path: $repo_map,
        stale_count: $stale_count,
        has_explicit_files: ($has_explicit_files == 1),
        skip_scout: ($skip_scout == 1),
        branch: $branch,
        base_branch: $base_branch,
        base_tip: $base_tip,
        parent_branches: (if $parent_branches == "" then [] else ($parent_branches | split(",")) end),
        candidate_files: (if $cand_files == "" then [] else ($cand_files | split(",")) end),
        candidate_tests: (if $cand_tests == "" then [] else ($cand_tests | split(",")) end),
        recent_run_files: (if $recent_files == "" then [] else ($recent_files | split(",")) end),
        recent_run_commits: (if $recent_commits == "" then [] else ($recent_commits | split("\n")) end),
        doc_lines: {
          feature_matrix: $fm_lines,
          test_plan: $tp_lines
        },
        doc_rows: {
          feature_matrix: (if $fm_rows == "" then [] else ($fm_rows | split("\n")) end),
          test_plan: (if $tp_rows == "" then [] else ($tp_rows | split("\n")) end)
        }
      }' > "$preflight_file" 2>/dev/null || true
  fi

  say "preflight OK for #$issue — tree clean, on '${create_branch:-$integration}' (base_tip=${base_tip:0:7}), no stale branch, parents satisfied, skip_scout=$skip_scout, preflight=$preflight_file"
fi
exit 0
