#!/usr/bin/env bash
# wait-pr-checks.sh — Fast, deterministic PR CI + review-thread waiter and optional squash-merger.
#
# Why this exists instead of `gh pr checks --watch`:
#   1. GitHub's CheckRun webhook frequently leaves fast jobs stuck at `status: "IN_PROGRESS"` even after
#      `conclusion: "SUCCESS"` / `completedAt` is set (or after the parent Actions workflow run and
#      `CI Success` aggregator job have already completed with `success`), causing `gh pr checks --watch`
#      to hang for the full 15-minute (900s) timeout.
#   2. `gh pr checks --watch` without `--fail-fast` waits for the slowest E2E job before reporting an
#      early lint/typecheck failure, and does not check unresolved review threads.
#   3. Fetching `statusCheckRollup` + `reviewThreads` in a single GraphQL poll (and optionally merging
#      when `--merge` is passed) lets `/automerge`, `/work`, and `/backlog` complete the 95% green-CI
#      happy path in a single command without spawning a `remediator` subagent or burning 10 LLM turns.
#
# Usage:
#   wait-pr-checks.sh [<pr_number>] [--repo <owner>/<repo>] [--interval <sec>] [--timeout <sec>]
#                     [--checks-only] [--merge] [--watch] [--fail-fast]
#
# Exit codes:
#   0   All CI checks passed and 0 unresolved review threads (and PR merged if --merge was passed)
#   2   One or more CI checks failed (prints failing check details + run_id immediately)
#   3   One or more unresolved review threads exist (prints thread details)
#   4   PR is BEHIND or CONFLICTING/DIRTY when --merge is requested
#   124 Timed out waiting for pending checks
#   1   Usage or API error

set -uo pipefail

PR_NUM=""
REPO=""
INTERVAL=10
TIMEOUT=600
CHECKS_ONLY=0
DO_MERGE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --repo|-R)
      REPO="${2:-}"
      shift 2
      ;;
    --repo=*)
      REPO="${1#*=}"
      shift
      ;;
    --interval|-i)
      INTERVAL="${2:-10}"
      shift 2
      ;;
    --interval=*)
      INTERVAL="${1#*=}"
      shift
      ;;
    --timeout|-t)
      TIMEOUT="${2:-600}"
      shift 2
      ;;
    --timeout=*)
      TIMEOUT="${1#*=}"
      shift
      ;;
    --checks-only)
      CHECKS_ONLY=1
      shift
      ;;
    --merge)
      DO_MERGE=1
      shift
      ;;
    --watch|--fail-fast|--required)
      # Accepted for drop-in compatibility with `gh pr checks --watch --fail-fast`
      shift
      ;;
    -*)
      shift
      ;;
    *)
      if [ -z "$PR_NUM" ]; then
        PR_NUM="${1#\#}"
      fi
      shift
      ;;
  esac
done

case "$INTERVAL" in ''|*[!0-9]*) INTERVAL=10 ;; esac
case "$TIMEOUT" in ''|*[!0-9]*) TIMEOUT=600 ;; esac
[ "$INTERVAL" -lt 3 ] && INTERVAL=3

if [ -z "$REPO" ]; then
  REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
fi
if [ -z "$REPO" ] || [[ "$REPO" != */* ]]; then
  echo "wait-pr-checks: could not determine owner/repo (pass --repo <owner>/<repo>)" >&2
  exit 1
fi
OWNER="${REPO%%/*}"
NAME="${REPO##*/}"

if [ -z "$PR_NUM" ]; then
  PR_NUM=$(gh pr view --repo "$REPO" --json number -q .number 2>/dev/null || true)
fi
case "$PR_NUM" in
  ''|*[!0-9]*)
    echo "wait-pr-checks: valid PR number required" >&2
    exit 1
    ;;
esac

GRAPHQL_QUERY='
query($owner: String!, $name: String!, $pr: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $pr) {
      number
      state
      merged
      mergeable
      mergeStateStatus
      headRefName
      headRefOid
      reviewThreads(first: 50) {
        nodes {
          id
          isResolved
          isOutdated
          path
          line
          comments(first: 5) {
            nodes {
              databaseId
              body
              author { login }
            }
          }
        }
      }
      commits(last: 1) {
        nodes {
          commit {
            statusCheckRollup {
              state
              contexts(first: 100) {
                nodes {
                  __typename
                  ... on CheckRun {
                    name
                    status
                    conclusion
                    startedAt
                    completedAt
                    detailsUrl
                    checkSuite {
                      app { slug }
                      workflowRun {
                        databaseId
                        workflow { name }
                      }
                    }
                  }
                  ... on StatusContext {
                    context
                    state
                    targetUrl
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}'

start_ts=$(date +%s)
deadline=$((start_ts + TIMEOUT))
grace_checks_polls=0

while :; do
  now=$(date +%s)
  if [ "$now" -ge "$deadline" ]; then
    echo "TIMEOUT: PR #${PR_NUM} checks still pending after ${TIMEOUT}s" >&2
    exit 124
  fi

  resp=$(gh api graphql \
    -f query="$GRAPHQL_QUERY" \
    -F owner="$OWNER" \
    -F name="$NAME" \
    -F pr="$PR_NUM" 2>/dev/null || true)

  if [ -z "$resp" ]; then
    sleep "$INTERVAL"
    continue
  fi

  gql_err=$(printf '%s' "$resp" | jq -r '.errors[0].message // empty' 2>/dev/null || true)
  pr_found=$(printf '%s' "$resp" | jq -r '.data.repository.pullRequest.number // empty' 2>/dev/null || true)
  if [ -z "$pr_found" ]; then
    echo "ERROR: wait-pr-checks could not load PR #${PR_NUM} in ${REPO}: ${gql_err:-unknown GraphQL error}" >&2
    exit 1
  fi

  pr_state=$(printf '%s' "$resp" | jq -r '.data.repository.pullRequest.state // "UNKNOWN"')
  if [ "$pr_state" = "MERGED" ]; then
    repo_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    rm -f "${repo_root}/.agents/automerge-active-${PR_NUM}" "${repo_root}/.agents/automerge-active-${PR_NUM}".* 2>/dev/null || true
    echo "MERGED #${PR_NUM} (already merged)"
    exit 0
  elif [ "$pr_state" = "CLOSED" ]; then
    echo "BLOCKED: PR #${PR_NUM} is CLOSED without merge" >&2
    exit 1
  fi

  # Evaluate check contexts + review threads in jq.
  # Key invariant: a CheckRun with a non-null `conclusion` (e.g. "SUCCESS") or non-null `completedAt`
  # is treated as completed even if GitHub's `status` field is stuck at "IN_PROGRESS".
  # Also, if an aggregator gate job ("CI Success" / "All Checks Passed") has conclusion=="SUCCESS"
  # and 0 checks have failed, treat stuck sibling jobs in the same workflow as passed.
  eval_json=$(printf '%s' "$resp" | jq -c '
    .data.repository.pullRequest as $pr |
    (($pr.commits.nodes[0].commit.statusCheckRollup.contexts.nodes // []) | map(
      if .__typename == "CheckRun" then
        {
          name: .name,
          workflow: (.checkSuite.workflowRun.workflow.name // .checkSuite.app.slug // "check"),
          run_id: (.checkSuite.workflowRun.databaseId // null),
          url: (.detailsUrl // ""),
          status: (.status // ""),
          conclusion: (.conclusion // ""),
          completedAt: (.completedAt // null),
          bucket: (
            if (.conclusion == "FAILURE" or .conclusion == "TIMED_OUT" or .conclusion == "CANCELLED" or .conclusion == "ACTION_REQUIRED" or .conclusion == "STARTUP_FAILURE") then "fail"
            elif (.conclusion == "SUCCESS" or .conclusion == "NEUTRAL" or .conclusion == "SKIPPED") then "pass"
            elif (.completedAt != null and (.conclusion == "" or .conclusion == null)) then "pass"
            else "pending"
            end
          )
        }
      elif .__typename == "StatusContext" then
        {
          name: .context,
          workflow: "status",
          run_id: null,
          url: (.targetUrl // ""),
          status: .state,
          conclusion: .state,
          completedAt: null,
          bucket: (
            if (.state == "FAILURE" or .state == "ERROR") then "fail"
            elif .state == "SUCCESS" then "pass"
            else "pending"
            end
          )
        }
      else empty end
    )) as $checks |
    ($checks | map(select(.bucket == "fail"))) as $failed |
    ($checks | map(select(.bucket == "pending"))) as $pending |
    ($checks | map(select(.bucket == "pass"))) as $passed |
    ($passed | any(.name == "CI Success" or .name == "All Checks Passed" or .name == "ci-success")) as $gate_passed |
    (($pr.reviewThreads.nodes // []) | map(select(.isResolved == false))) as $unresolved |
    {
      total: ($checks | length),
      passed_count: ($passed | length),
      failed_count: ($failed | length),
      pending_count: (if ($failed | length) == 0 and $gate_passed then 0 else ($pending | length) end),
      raw_pending_run_ids: ($pending | map(.run_id) | map(select(. != null)) | unique),
      failed: $failed,
      pending: $pending,
      unresolved_count: ($unresolved | length),
      copilot_unresolved_count: ($unresolved | map(select((.comments.nodes[0].author.login // "") | ascii_downcase | test("copilot"))) | length),
      unresolved: ($unresolved | map({
        id: .id,
        thread_id: .id,
        comment_id: (.comments.nodes[0].databaseId // null),
        path: (.path // ""),
        line: (.line // 0),
        author: (.comments.nodes[0].author.login // "reviewer"),
        is_copilot: ((.comments.nodes[0].author.login // "") | ascii_downcase | test("copilot")),
        body: ((.comments.nodes[0].body // "") | split("\n")[0] | .[0:160]),
        full_body: (.comments.nodes[0].body // "")
      })),
      mergeable: ($pr.mergeable // "UNKNOWN"),
      mergeStateStatus: ($pr.mergeStateStatus // "UNKNOWN")
    }
  ')

  total=$(printf '%s' "$eval_json" | jq -r '.total')
  failed_count=$(printf '%s' "$eval_json" | jq -r '.failed_count')
  pending_count=$(printf '%s' "$eval_json" | jq -r '.pending_count')
  unresolved_count=$(printf '%s' "$eval_json" | jq -r '.unresolved_count')

  # Helper to persist and print unresolved review threads so callers can batch CI + review fixes in one push
  emit_unresolved_reviews() {
    local repo_root git_common ex_file copilot_count
    repo_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    git_common=$(git rev-parse --git-common-dir 2>/dev/null || echo "$repo_root/.git")
    mkdir -p "$repo_root/.agents" "$git_common/info" 2>/dev/null || true
    ex_file="$git_common/info/exclude"
    for pat in '.agents/copilot-followups.jsonl' '.agents/reviews-pending*'; do
      if [ -f "$ex_file" ] && ! grep -qxF "$pat" "$ex_file" 2>/dev/null; then
        printf '%s\n' "$pat" >> "$ex_file" 2>/dev/null || true
      fi
    done
    printf '%s\n' "$eval_json" | jq '.unresolved' > "${repo_root}/.agents/reviews-pending-${PR_NUM}.json" 2>/dev/null || true
    copilot_count=$(printf '%s' "$eval_json" | jq -r '.copilot_unresolved_count // 0')
    echo "REVIEWS_PENDING: PR #${PR_NUM} has ${unresolved_count} unresolved review thread(s) (copilot=${copilot_count}, saved=.agents/reviews-pending-${PR_NUM}.json):"
    printf '%s' "$eval_json" | jq -r '.unresolved[] | "  - [thread_id=\(.thread_id) comment_id=\(.comment_id // "n/a") copilot=\(.is_copilot)] \(.path):\(.line // 0) (@\(.author)): \(.body)"'
  }

  # 1. Fail-fast on any CI failure (and include unresolved review threads so both are fixed in ONE push)
  if [ "$failed_count" -gt 0 ]; then
    echo "CI_FAILED: PR #${PR_NUM} has ${failed_count} failing check(s):"
    printf '%s' "$eval_json" | jq -r '.failed[] | "  ✗ \(.name) (\(.workflow)) — run_id=\(.run_id // "n/a") url=\(.url)"'
    if [ "$CHECKS_ONLY" -eq 0 ] && [ "$unresolved_count" -gt 0 ]; then
      emit_unresolved_reviews
    fi
    exit 2
  fi

  # 1b. Fail-fast on unresolved review threads even while CI is still pending (avoids sitting idle
  #     for a full CI run that a review fix will invalidate anyway)
  if [ "$CHECKS_ONLY" -eq 0 ] && [ "$unresolved_count" -gt 0 ]; then
    emit_unresolved_reviews
    exit 3
  fi

  # 2. If checks appear pending, verify whether their parent GitHub Actions workflow run actually
  #    completed with `success` (handles stuck CheckRun status webhooks without a `CI Success` job).
  if [ "$pending_count" -gt 0 ]; then
    pending_run_ids=$(printf '%s' "$eval_json" | jq -r '.raw_pending_run_ids[]? // empty' 2>/dev/null || true)
    if [ -n "$pending_run_ids" ]; then
      all_runs_completed_ok=1
      for rid in $pending_run_ids; do
        rjson=$(gh run view "$rid" --repo "$REPO" --json status,conclusion 2>/dev/null || true)
        rstatus=$(printf '%s' "$rjson" | jq -r '.status // ""' 2>/dev/null || true)
        rconc=$(printf '%s' "$rjson" | jq -r '.conclusion // ""' 2>/dev/null || true)
        if [ "$rstatus" = "completed" ] && [ "$rconc" = "success" ]; then
          continue
        elif [ "$rstatus" = "completed" ] && [ -n "$rconc" ] && [ "$rconc" != "neutral" ] && [ "$rconc" != "skipped" ]; then
          echo "CI_FAILED: Workflow run ${rid} completed with conclusion=${rconc} on PR #${PR_NUM}"
          exit 2
        else
          all_runs_completed_ok=0
          break
        fi
      done
      if [ "$all_runs_completed_ok" -eq 1 ]; then
        pending_count=0
      fi
    fi
  fi

  # 3. If 0 checks have registered yet on a freshly-opened PR, wait briefly (up to 2 polls / 15s)
  #    for GitHub Actions to attach the workflow check suite.
  if [ "$total" -eq 0 ] && [ "$grace_checks_polls" -lt 2 ]; then
    grace_checks_polls=$((grace_checks_polls + 1))
    sleep 5
    continue
  fi

  # 4. If all checks are complete (and passed):
  if [ "$pending_count" -eq 0 ]; then
    repo_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    if [ "$CHECKS_ONLY" -eq 0 ] && [ "$unresolved_count" -gt 0 ]; then
      emit_unresolved_reviews
      exit 3
    fi

    rm -f "${repo_root}/.agents/reviews-pending-${PR_NUM}.json" 2>/dev/null || true
    passed_count=$(printf '%s' "$eval_json" | jq -r '.passed_count')
    echo "READY: PR #${PR_NUM} — all checks passing (${passed_count}/${total}), 0 unresolved review threads"

    if [ "$DO_MERGE" -eq 1 ]; then
      # Confirm mergeability (retry up to 5 times if GitHub is still computing `UNKNOWN`)
      m=$(printf '%s' "$eval_json" | jq -r '.mergeable')
      s=$(printf '%s' "$eval_json" | jq -r '.mergeStateStatus')
      if [ -z "$m" ] || [ "$m" = "UNKNOWN" ]; then
        for _i in 1 2 3 4 5; do
          sleep 3
          mj=$(gh pr view "$PR_NUM" --repo "$REPO" --json mergeable,mergeStateStatus 2>/dev/null || true)
          m=$(printf '%s' "$mj" | jq -r '.mergeable // "UNKNOWN"')
          s=$(printf '%s' "$mj" | jq -r '.mergeStateStatus // "UNKNOWN"')
          [ -n "$m" ] && [ "$m" != "UNKNOWN" ] && break
        done
      fi
      case "$m:$s" in
        CONFLICTING:*|*:DIRTY)
          echo "CONFLICT: PR #${PR_NUM} is not mergeable ($m/$s)" >&2
          exit 4
          ;;
        *:BEHIND)
          echo "BEHIND: PR #${PR_NUM} is behind base branch ($m/$s)" >&2
          exit 4
          ;;
        *:BLOCKED)
          echo "BLOCKED: PR #${PR_NUM} merge state is BLOCKED ($m/$s)" >&2
          exit 1
          ;;
      esac

      if ! gh pr merge "$PR_NUM" --squash --repo "$REPO"; then
        echo "MERGE_FAILED: gh pr merge failed for PR #${PR_NUM}" >&2
        exit 1
      fi
      state=$(gh pr view "$PR_NUM" --repo "$REPO" --json state -q .state 2>/dev/null || true)
      if [ "$state" != "MERGED" ]; then
        echo "MERGE_FAILED: gh pr merge returned 0 but state is ${state:-unreadable}" >&2
        exit 1
      fi
      repo_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
      rm -f "${repo_root}/.agents/automerge-active-${PR_NUM}" "${repo_root}/.agents/automerge-active-${PR_NUM}".* 2>/dev/null || true
      echo "MERGED #${PR_NUM}"
    fi
    exit 0
  fi

  sleep "$INTERVAL"
done
