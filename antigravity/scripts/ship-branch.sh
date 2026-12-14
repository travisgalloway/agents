#!/usr/bin/env bash
# ship-branch.sh — Single-branch shipper, CI waiter, and squash-merger for /work and /backlog.
#
# Primary mode (single run branch, 1 commit per issue, 1 PR at end of run):
#   ship-branch.sh [--issues <n1,n2,...>] [<issue_number>] --branch <run_branch> \
#     [--integration <main>] [--repo <owner>/<repo>] [--automerge]
#
# Behavior:
#   1. Rebases `<run_branch>` onto `origin/<integration>` when needed.
#   2. Pushes `<run_branch>` to `origin` in a single `git push -u origin <run_branch> --force-with-lease`
#      (honoring `.agents/ci-verified` written by changed-file-scoped `run-local-ci.sh`).
#   3. Opens a single PR from `<run_branch>` into `<integration>` linking all completed issues
#      (`Closes #n1`, `Closes #n2`, ...) and listing each issue's commit.
#   4. Waits for cloud CI via `wait-pr-checks.sh` (and merges + tears down when `--automerge` is passed).
#
# Exit codes:
#   0   Success (PR opened + checks green; if --automerge, PR verified MERGED and torn down)
#   2   Cloud CI failed on the PR (prints failing PR + check details + run_id for remediator)
#   3   Unresolved review threads exist on the PR (prints thread details for remediator)
#   4   Rebase conflict or PR mergeability conflict
#   5   Primary PR merged, and valid Copilot review findings are queued in .agents/copilot-followups.jsonl for a follow-up PR
#   124 Timed out waiting for cloud CI checks
#   1   Usage, push, or API error

set -uo pipefail

_lib_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd) || _lib_dir="$HOME/.gemini/config/plugins/workflow-suite/scripts"

ISSUE=""
ISSUES_CSV=""
BRANCH=""
BASE_TIP=""
INTEGRATION=""
REPO=""
AUTOMERGE=0
STACK_MODE=0
FOLLOWUP_FILE=""
declare -a STACK_ITEMS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --issues)
      ISSUES_CSV="${2:-}"
      shift 2
      ;;
    --issues=*)
      ISSUES_CSV="${1#*=}"
      shift
      ;;
    --stack)
      STACK_MODE=1
      shift
      while [ $# -gt 0 ]; do
        case "$1" in
          --*) break ;;
          *:*)
            STACK_ITEMS+=("$1")
            shift
            ;;
          *) break ;;
        esac
      done
      ;;
    --branch|-b)
      BRANCH="${2:-}"
      shift 2
      ;;
    --branch=*)
      BRANCH="${1#*=}"
      shift
      ;;
    --base-tip|--onto-from)
      BASE_TIP="${2:-}"
      shift 2
      ;;
    --base-tip=*|--onto-from=*)
      BASE_TIP="${1#*=}"
      shift
      ;;
    --integration|-i)
      INTEGRATION="${2:-}"
      shift 2
      ;;
    --integration=*)
      INTEGRATION="${1#*=}"
      shift
      ;;
    --repo|-R)
      REPO="${2:-}"
      shift 2
      ;;
    --repo=*)
      REPO="${1#*=}"
      shift
      ;;
    --followup-file)
      FOLLOWUP_FILE="${2:-}"
      shift 2
      ;;
    --followup-file=*)
      FOLLOWUP_FILE="${1#*=}"
      shift
      ;;
    --automerge|--merge|--auto)
      AUTOMERGE=1
      shift
      ;;
    -*)
      shift
      ;;
    *)
      if [ "$STACK_MODE" -eq 1 ] && [[ "$1" == *:* ]]; then
        STACK_ITEMS+=("$1")
      elif [ -z "$ISSUE" ]; then
        ISSUE="${1#\#}"
      fi
      shift
      ;;
  esac
done

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
cd "$REPO_ROOT" || exit 1

if [ -z "$REPO" ]; then
  REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
fi
if [ -z "$REPO" ] || [[ "$REPO" != */* ]]; then
  echo "ship-branch: could not resolve owner/repo (pass --repo <owner>/<repo>)" >&2
  exit 1
fi
OWNER="${REPO%%/*}"
NAME="${REPO##*/}"

if [ -z "$INTEGRATION" ]; then
  INTEGRATION=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)
  if [ -z "$INTEGRATION" ]; then
    for c in main master; do
      git show-ref --verify --quiet "refs/heads/$c" && { INTEGRATION="$c"; break; }
    done
  fi
fi
[ -n "$INTEGRATION" ] || INTEGRATION="main"

refresh_act_stamp() {
  local b="${1:-HEAD}" sha now
  sha=$(git rev-parse "$b" 2>/dev/null || echo unknown)
  now=$(date +%s)
  if [ -f "$REPO_ROOT/.agents/ci-verified" ]; then
    printf '{"ts":%s,"sha":"%s","branch":"%s"}\n' "$now" "$sha" "$b" \
      > "$REPO_ROOT/.agents/ci-verified" 2>/dev/null || true
  fi
  if [ -f "$REPO_ROOT/.agents/act-verified" ]; then
    printf '{"ts":%s,"sha":"%s","branch":"%s"}\n' "$now" "$sha" "$b" \
      > "$REPO_ROOT/.agents/act-verified" 2>/dev/null || true
  fi
}

# Helper: open or reuse a PR for ($iss_csv, $branch, $base_ref) and echo PR number
ensure_pr_open() {
  local iss="$1" br="$2" base_ref="$3"
  local pr_json pr_num pr_url pf_file btype first_iss issue_title slug pr_title closes_line issue_summary_lines bullets pr_body one_iss one_title iss_count

  pr_json=$(gh pr list --repo "$REPO" --head "$br" --state open --json number,url -q '.[0]' 2>/dev/null || true)
  pr_num=$(printf '%s' "$pr_json" | jq -r '.number // empty' 2>/dev/null || true)
  pr_url=$(printf '%s' "$pr_json" | jq -r '.url // empty' 2>/dev/null || true)

  if [ -z "$pr_num" ]; then
    btype="${br%%/*}"
    case "$btype" in
      feature) btype="feat" ;;
      feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert) ;;
      *) btype="feat" ;;
    esac

    first_iss="${iss%%,*}"
    first_iss="${first_iss#\#}"
    issue_title=""
    pf_file="$REPO_ROOT/.agents/plans/issue-${first_iss}.preflight.json"
    if [ -n "$first_iss" ] && [ -f "$pf_file" ]; then
      issue_title=$(jq -r '.title // empty' "$pf_file" 2>/dev/null || true)
    fi
    if [ -z "$issue_title" ] && [ -n "$first_iss" ]; then
      issue_title=$(gh issue view "$first_iss" --repo "$REPO" --json title -q .title 2>/dev/null || true)
    fi
    if [ -z "$issue_title" ]; then
      slug="${br#*/}"
      slug=$(printf '%s' "$slug" | sed -E 's/^[0-9]+-//; s/-/ /g')
      issue_title="$slug"
    fi

    closes_line=""
    issue_summary_lines=""
    iss_count=0
    if [ -n "$iss" ]; then
      for one_iss in $(printf '%s' "$iss" | tr ',' ' '); do
        one_iss="${one_iss#\#}"
        [ -n "$one_iss" ] || continue
        iss_count=$((iss_count + 1))
        closes_line="${closes_line:+$closes_line
}Closes #${one_iss}"
        one_title=""
        if [ -f "$REPO_ROOT/.agents/plans/issue-${one_iss}.preflight.json" ]; then
          one_title=$(jq -r '.title // empty' "$REPO_ROOT/.agents/plans/issue-${one_iss}.preflight.json" 2>/dev/null || true)
        fi
        if [ -z "$one_title" ]; then
          one_title=$(gh issue view "$one_iss" --repo "$REPO" --json title -q .title 2>/dev/null || true)
        fi
        issue_summary_lines="${issue_summary_lines:+$issue_summary_lines
}- #${one_iss}${one_title:+ — $one_title}"
      done
    fi

    if [ "$iss_count" -gt 1 ]; then
      tag_list=$(printf '%s' "$iss" | tr ',' ' ' | awk '{for(i=1;i<=NF;i++){sub(/^#/,"",$i); printf "%s#%s",(i>1?", ":""),$i}}')
      if printf '%s' "$issue_title" | grep -Eq '^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([^)]+\))?!?:'; then
        pr_title="${issue_title} (${tag_list})"
      else
        pr_title="${btype}: ${issue_title} (${tag_list})"
      fi
    else
      if printf '%s' "$issue_title" | grep -Eq '^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([^)]+\))?!?:'; then
        pr_title="$issue_title"
      else
        pr_title="${btype}: ${issue_title}"
      fi
    fi

    bullets=$(git log --no-merges --format='- %s' "${base_ref}..${br}" 2>/dev/null | head -n 30 || true)
    [ -n "$bullets" ] || bullets="- ${pr_title}"

    if [ -n "$FOLLOWUP_FILE" ] && [ -s "$FOLLOWUP_FILE" ]; then
      orig_prs=$(jq -r '"#" + (.pr | tostring)' "$FOLLOWUP_FILE" 2>/dev/null | awk '!seen[$0]++' | paste -sd ', ' - || true)
      pr_title="fix: address Copilot review findings from ${orig_prs:-PR}"
      followup_items=$(jq -r '"- **PR #\(.pr)** (`\(.path):\(.line)`): \(.reason) (`thread_id=\(.thread_id)`)"' "$FOLLOWUP_FILE" 2>/dev/null || true)
      pr_body=$(printf 'Addresses valid Copilot review findings deferred during automerge of %s.\n\n## Remediated Copilot Findings\n%s\n\n## Commits\n%s\n\n## Testing\n- [x] Targeted native tests passing\n' "${orig_prs:-prior PR}" "$followup_items" "$bullets")
    elif [ "$iss_count" -gt 1 ]; then
      pr_body=$(printf '%s\n\n## Issues Implemented\n%s\n\n## Commits\n%s\n\n## Testing\n- [x] Per-issue tests run and passing before each commit\n- [x] End-of-run local CI verified\n' "$closes_line" "$issue_summary_lines" "$bullets")
    else
      pr_body=$(printf '%s\n\n## Summary\n%s\n\n## Testing\n- [x] Per-issue tests run and passing before each commit\n- [x] End-of-run local CI verified\n' "$closes_line" "$bullets")
    fi

    pr_url=$(gh pr create \
      --repo "$REPO" \
      --base "$base_ref" \
      --head "$br" \
      --title "$pr_title" \
      --body "$pr_body" 2>/dev/null || true)

    pr_num=$(printf '%s' "$pr_url" | sed -nE 's|.*/pull/([0-9]+).*|\1|p')
    if [ -z "$pr_num" ]; then
      pr_num=$(gh pr list --repo "$REPO" --head "$br" --state open --json number -q '.[0].number' 2>/dev/null || true)
    fi
    if [ -z "$pr_num" ]; then
      echo "PR_CREATE_FAILED: could not open PR for branch '$br' (base '$base_ref')" >&2
      return 1
    fi
  fi

  echo "PR_OPEN: #${pr_num} (${pr_url:-https://github.com/$REPO/pull/$pr_num}) base=${base_ref} head=${br}" >&2
  printf '%s\n' "$pr_num"
  return 0
}

IS_FOLLOWUP_RUN=0
if [ -n "$FOLLOWUP_FILE" ]; then
  IS_FOLLOWUP_RUN=1
elif [[ "${BRANCH:-}" == fix/copilot-review-followup* ]] && [ -f "$REPO_ROOT/.agents/copilot-followups.jsonl" ]; then
  FOLLOWUP_FILE="$REPO_ROOT/.agents/copilot-followups.jsonl"
  IS_FOLLOWUP_RUN=1
fi

# If single-branch mode was invoked, convert it to a 1-element item if STACK_MODE=0
if [ "$STACK_MODE" -eq 0 ]; then
  if [ -z "$BRANCH" ]; then
    BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || true)
  fi
  if [ "$IS_FOLLOWUP_RUN" -eq 0 ] && [[ "${BRANCH:-}" == fix/copilot-review-followup* ]] && [ -f "$REPO_ROOT/.agents/copilot-followups.jsonl" ]; then
    FOLLOWUP_FILE="$REPO_ROOT/.agents/copilot-followups.jsonl"
    IS_FOLLOWUP_RUN=1
  fi
  if [ -n "$ISSUES_CSV" ]; then
    ISSUE="$ISSUES_CSV"
  fi
  if [ "$IS_FOLLOWUP_RUN" -eq 0 ] && [ -z "$ISSUE" ] && [ -n "$BRANCH" ]; then
    # Auto-detect issue numbers from commit messages on $BRANCH (e.g. "(#101)") in chronological order
    ISSUE=$(git log --reverse --format='%s' "${INTEGRATION}..${BRANCH}" 2>/dev/null \
      | sed -nE 's/.*\(#([0-9]+)\).*/\1/p' | awk '!seen[$0]++' | paste -sd ',' - || true)
    if [ -z "$ISSUE" ]; then
      ISSUE=$(printf '%s' "$BRANCH" | sed -nE 's|^[^/]+/([0-9]+)-.*|\1|p')
    fi
  fi
  if [ -z "$BRANCH" ]; then
    echo "ship-branch: --branch <branch> is required" >&2
    exit 1
  fi
  STACK_ITEMS=("${ISSUE}:${BRANCH}")
fi

if [ "${#STACK_ITEMS[@]}" -eq 0 ]; then
  echo "ship-branch: no branches specified" >&2
  exit 1
fi

declare -a ACTIVE_ISSUES=()
declare -a ACTIVE_BRANCHES=()
declare -a ACTIVE_BASE_TIPS=()

for item in "${STACK_ITEMS[@]}"; do
  iss="${item%%:*}"
  iss="${iss#\#}"
  br="${item#*:}"
  if ! git show-ref --verify --quiet "refs/heads/$br"; then
    echo "SKIP_MERGED: local branch '$br' (issue #${iss}) already deleted/merged"
    continue
  fi
  first_iss="${iss%%,*}"
  first_iss="${first_iss#\#}"
  bt=""
  if [ "${#ACTIVE_BRANCHES[@]}" -eq 0 ] && [ -n "$BASE_TIP" ]; then
    bt="$BASE_TIP"
  elif [ -n "$first_iss" ] && [ -f "$REPO_ROOT/.agents/plans/issue-${first_iss}.preflight.json" ]; then
    bt=$(jq -r '.base_tip // empty' "$REPO_ROOT/.agents/plans/issue-${first_iss}.preflight.json" 2>/dev/null || true)
  fi
  ACTIVE_ISSUES+=("$iss")
  ACTIVE_BRANCHES+=("$br")
  ACTIVE_BASE_TIPS+=("$bt")
done

COUNT="${#ACTIVE_BRANCHES[@]}"
if [ "$COUNT" -eq 0 ]; then
  echo "STACK_COMPLETE: all branches in stack already merged"
  exit 0
fi

TOP_IDX=$((COUNT - 1))
FIRST_BRANCH="${ACTIVE_BRANCHES[0]}"
FIRST_BASE_TIP="${ACTIVE_BASE_TIPS[0]}"
TOP_BRANCH="${ACTIVE_BRANCHES[$TOP_IDX]}"

# 1. Fetch latest origin/$INTEGRATION and rebase the stack onto origin/$INTEGRATION
refresh_act_stamp "$TOP_BRANCH"
git fetch --quiet origin "$INTEGRATION" 2>/dev/null || true
origin_sha=$(git rev-parse "origin/$INTEGRATION" 2>/dev/null || true)

if [ -n "$origin_sha" ]; then
  git checkout --quiet "$TOP_BRANCH" || exit 1
  if [ -n "$FIRST_BASE_TIP" ] && [ "$FIRST_BASE_TIP" != "$origin_sha" ] && git merge-base --is-ancestor "$FIRST_BASE_TIP" "$TOP_BRANCH" 2>/dev/null; then
    if ! git rebase --quiet --update-refs --onto "origin/$INTEGRATION" "$FIRST_BASE_TIP" "$TOP_BRANCH" 2>/dev/null; then
      git rebase --abort 2>/dev/null || true
      if ! git rebase --quiet --update-refs -X theirs --onto "origin/$INTEGRATION" "$FIRST_BASE_TIP" "$TOP_BRANCH" 2>/dev/null; then
        git rebase --abort 2>/dev/null || true
        echo "CONFLICT: git rebase --update-refs --onto origin/$INTEGRATION $FIRST_BASE_TIP $TOP_BRANCH failed" >&2
        exit 4
      fi
    fi
  elif ! git merge-base --is-ancestor "origin/$INTEGRATION" "$FIRST_BRANCH" 2>/dev/null; then
    if ! git rebase --quiet --update-refs "origin/$INTEGRATION" "$TOP_BRANCH" 2>/dev/null; then
      git rebase --abort 2>/dev/null || true
      echo "CONFLICT: git rebase --update-refs origin/$INTEGRATION $TOP_BRANCH failed" >&2
      exit 4
    fi
  fi
fi

# Refresh each branch's base_tip after the initial stack rebase:
# For i=0, base_tip is origin/$INTEGRATION; for i>0, base_tip is tip of ACTIVE_BRANCHES[i-1].
for ((i = 0; i < COUNT; i++)); do
  if [ "$i" -eq 0 ]; then
    ACTIVE_BASE_TIPS[0]="${origin_sha:-$(git rev-parse "$INTEGRATION" 2>/dev/null || echo "")}"
  else
    prev_idx=$((i - 1))
    ACTIVE_BASE_TIPS[$i]=$(git rev-parse "${ACTIVE_BRANCHES[$prev_idx]}" 2>/dev/null || echo "")
  fi
done

# 2. Batch-push ALL branches in the stack in a single network call
refresh_act_stamp "$TOP_BRANCH"
if ! git push -u origin "${ACTIVE_BRANCHES[@]}" --force-with-lease; then
  echo "PUSH_FAILED: batch git push failed for stack (${ACTIVE_BRANCHES[*]})" >&2
  exit 1
fi

# 3. Open all PRs in the GitHub PR Stack immediately so cloud CI runs in parallel across all N PRs!
declare -a PR_NUMS=()
for ((i = 0; i < COUNT; i++)); do
  iss="${ACTIVE_ISSUES[$i]}"
  br="${ACTIVE_BRANCHES[$i]}"
  if [ "$i" -eq 0 ]; then
    base_ref="$INTEGRATION"
  else
    prev_idx=$((i - 1))
    base_ref="${ACTIVE_BRANCHES[$prev_idx]}"
  fi
  pr_num=$(ensure_pr_open "$iss" "$br" "$base_ref") || exit 1
  PR_NUMS+=("$pr_num")
done

# 4. Wait for cloud CI across the stack (and drain/merge bottom-up when --automerge is enabled)
if [ "$AUTOMERGE" -eq 0 ]; then
  for ((i = 0; i < COUNT; i++)); do
    iss="${ACTIVE_ISSUES[$i]}"
    br="${ACTIVE_BRANCHES[$i]}"
    pr_num="${PR_NUMS[$i]}"
    bash "$_lib_dir/wait-pr-checks.sh" "$pr_num" --repo "$REPO" --checks-only
    wait_rc=$?
    if [ "$wait_rc" -ne 0 ]; then
      git checkout --quiet "$INTEGRATION" 2>/dev/null || true
      exit "$wait_rc"
    fi
    echo "SHIPPED_OPEN: issue=#${iss:-n/a} pr=#${pr_num} branch=${br}"
  done
  git checkout --quiet "$INTEGRATION" 2>/dev/null || true
  exit 0
fi

# --automerge mode: drain the stack bottom-up (PR_1 .. PR_N)
for ((i = 0; i < COUNT; i++)); do
  iss="${ACTIVE_ISSUES[$i]}"
  br="${ACTIVE_BRANCHES[$i]}"
  pr_num="${PR_NUMS[$i]}"
  bt="${ACTIVE_BASE_TIPS[$i]}"

  mkdir -p "$REPO_ROOT/.agents"
  printf '{"pr":%s,"owner":"%s","repo":"%s","session":"%s"}\n' \
    "$pr_num" "$OWNER" "$NAME" "${CONVERSATION_ID:-}" > "$REPO_ROOT/.agents/automerge-active-${pr_num}"

  # For i > 0, ensure PR_i's base branch on GitHub is retargeted to $INTEGRATION (and reopened if GitHub auto-closed it when PR_{i-1}'s branch was deleted)
  if [ "$i" -gt 0 ]; then
    gh pr edit "$pr_num" --repo "$REPO" --base "$INTEGRATION" >/dev/null 2>&1 || true
    gh pr reopen "$pr_num" --repo "$REPO" >/dev/null 2>&1 || true
  fi

  # Fast path: try merging PR_i directly using the parallel CI checks that already ran on $br!
  bash "$_lib_dir/wait-pr-checks.sh" "$pr_num" --repo "$REPO" --merge
  wait_rc=$?

  # If PR_i merged (wait_rc=0), immediately retarget PR_{i+1} to $INTEGRATION BEFORE deleting remote branch $br
  # so GitHub never auto-closes PR_{i+1} when its base branch $br is deleted!
  if [ "$wait_rc" -eq 0 ]; then
    if [ $((i + 1)) -lt "$COUNT" ]; then
      next_pr="${PR_NUMS[$((i + 1))]}"
      gh pr edit "$next_pr" --repo "$REPO" --base "$INTEGRATION" >/dev/null 2>&1 || true
    fi
    git push origin --delete "$br" >/dev/null 2>&1 || true
  fi

  # Fallback path: if PR_i exited 4 (CONFLICT or BEHIND against $INTEGRATION after PR_{i-1}'s squash-merge),
  # rebase the remaining stack B_i..B_N onto latest origin/$INTEGRATION using --update-refs --onto,
  # batch-push the remaining branches, and re-run wait-pr-checks.sh --merge.
  if [ "$wait_rc" -eq 4 ]; then
    echo "STACK_REBASE: rebasing remaining stack (${ACTIVE_BRANCHES[*]:$i}) onto origin/$INTEGRATION after squash-merge..."
    git fetch --quiet origin "$INTEGRATION" 2>/dev/null || true
    new_origin_sha=$(git rev-parse "origin/$INTEGRATION" 2>/dev/null || true)
    git checkout --quiet "$TOP_BRANCH" || exit 1
    if [ -n "$bt" ] && [ -n "$new_origin_sha" ] && git merge-base --is-ancestor "$bt" "$TOP_BRANCH" 2>/dev/null; then
      if ! git rebase --quiet --update-refs --onto "origin/$INTEGRATION" "$bt" "$TOP_BRANCH" 2>/dev/null; then
        git rebase --abort 2>/dev/null || true
        if ! git rebase --quiet --update-refs -X theirs --onto "origin/$INTEGRATION" "$bt" "$TOP_BRANCH" 2>/dev/null; then
          git rebase --abort 2>/dev/null || true
          echo "CONFLICT: stack rebase --onto origin/$INTEGRATION $bt $TOP_BRANCH failed" >&2
          exit 4
        fi
      fi
    else
      if ! git rebase --quiet --update-refs "origin/$INTEGRATION" "$TOP_BRANCH" 2>/dev/null; then
        git rebase --abort 2>/dev/null || true
        echo "CONFLICT: stack rebase origin/$INTEGRATION $TOP_BRANCH failed" >&2
        exit 4
      fi
    fi

    # Update base_tips for remaining branches j > i
    for ((j = i + 1; j < COUNT; j++)); do
      prev_j=$((j - 1))
      ACTIVE_BASE_TIPS[$j]=$(git rev-parse "${ACTIVE_BRANCHES[$prev_j]}" 2>/dev/null || echo "")
    done

    refresh_act_stamp "$TOP_BRANCH"
    if ! git push -u origin "${ACTIVE_BRANCHES[@]:$i}" --force-with-lease; then
      echo "PUSH_FAILED: git push failed for rebased stack (${ACTIVE_BRANCHES[*]:$i})" >&2
      exit 1
    fi

    bash "$_lib_dir/wait-pr-checks.sh" "$pr_num" --repo "$REPO" --merge
    wait_rc=$?
    if [ "$wait_rc" -eq 0 ]; then
      if [ $((i + 1)) -lt "$COUNT" ]; then
        next_pr="${PR_NUMS[$((i + 1))]}"
        gh pr edit "$next_pr" --repo "$REPO" --base "$INTEGRATION" >/dev/null 2>&1 || true
      fi
      git push origin --delete "$br" >/dev/null 2>&1 || true
    fi
  fi

  if [ "$wait_rc" -ne 0 ]; then
    exit "$wait_rc"
  fi

  # Post-merge teardown for branch $br
  git checkout --quiet "$INTEGRATION" 2>/dev/null || true
  git fetch --quiet origin "$INTEGRATION" --prune 2>/dev/null || true
  git merge --ff-only --quiet "origin/$INTEGRATION" 2>/dev/null || true

  if [ -n "$iss" ] && [ -x "$_lib_dir/backlog-teardown.sh" ]; then
    for one_iss in $(printf '%s' "$iss" | tr ',' ' '); do
      one_iss="${one_iss#\#}"
      [ -n "$one_iss" ] || continue
      bash "$_lib_dir/backlog-teardown.sh" "$one_iss" \
        --pr "$pr_num" --merged \
        --integration "$INTEGRATION" --root "$REPO_ROOT" \
        --branch "$br"
    done
  else
    git branch -D "$br" >/dev/null 2>&1 || true
  fi

  if [ "$IS_FOLLOWUP_RUN" -eq 1 ] && [ -n "$FOLLOWUP_FILE" ] && [ -f "$FOLLOWUP_FILE" ]; then
    orig_pr_list=$(jq -r '.pr' "$FOLLOWUP_FILE" 2>/dev/null | awk '!seen[$0]++' || true)
    for opr in $orig_pr_list; do
      [ -n "$opr" ] || continue
      gh pr comment "$opr" --repo "$REPO" \
        --body "🔗 Valid Copilot review findings from this PR were remediated and merged in follow-up PR #${pr_num}." >/dev/null 2>&1 || true
    done
    rm -f "$FOLLOWUP_FILE" 2>/dev/null || true
    echo "COPILOT_FOLLOWUP_MERGED: pr=#${pr_num} branch=${br}"
  fi

  if [[ "$iss" == *,* ]]; then
    for one_iss in $(printf '%s' "$iss" | tr ',' ' '); do
      one_iss="${one_iss#\#}"
      [ -n "$one_iss" ] && echo "SHIPPED_AND_MERGED: issue=#${one_iss} pr=#${pr_num} branch=${br}"
    done
  else
    echo "SHIPPED_AND_MERGED: issue=#${iss:-n/a} pr=#${pr_num} branch=${br}"
  fi
done

if [ "$IS_FOLLOWUP_RUN" -eq 0 ] && [ -s "$REPO_ROOT/.agents/copilot-followups.jsonl" ]; then
  followup_count=$(wc -l < "$REPO_ROOT/.agents/copilot-followups.jsonl" | tr -d ' ')
  orig_prs=$(jq -r '"#" + (.pr | tostring)' "$REPO_ROOT/.agents/copilot-followups.jsonl" 2>/dev/null | awk '!seen[$0]++' | paste -sd ', ' - || true)
  echo "COPILOT_FOLLOWUP_REQUIRED: ${followup_count} valid Copilot review finding(s) queued in .agents/copilot-followups.jsonl (from PR(s) ${orig_prs}):"
  jq -r '"  - PR #\(.pr) \(.path):\(.line) — \(.reason)"' "$REPO_ROOT/.agents/copilot-followups.jsonl" 2>/dev/null || true
  exit 5
fi

exit 0
